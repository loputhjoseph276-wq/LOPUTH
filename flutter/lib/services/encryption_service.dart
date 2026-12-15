import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class CiphertextEnvelope {
  CiphertextEnvelope({
    required this.ciphertext,
    required this.nonce,
    required this.mac,
    required this.ephemeralPublicKey,
  });

  final String ciphertext;
  final String nonce;
  final String mac;
  final String ephemeralPublicKey;
}

class EncryptionService {
  EncryptionService({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _privateKeyStorageKey = 'loputh_x25519_private_key';
  static const _privateKeyHistoryStorageKey =
      'loputh_x25519_private_key_history';
  static const _keyRotatedAtStorageKey = 'loputh_x25519_rotated_at';
  static const keyRotationInterval = Duration(days: 30);
  final FlutterSecureStorage _secureStorage;
  final _x25519 = X25519();
  final _aesGcm = AesGcm.with256bits(nonceLength: 12);

  Future<SimpleKeyPair> ensureKeyPair() async {
    final stored = await _secureStorage.read(key: _privateKeyStorageKey);
    if (stored != null) {
      return _x25519.newKeyPairFromSeed(base64Decode(stored));
    }

    final pair = await _x25519.newKeyPair();
    final seed = await pair.extractPrivateKeyBytes();
    await _secureStorage.write(
      key: _privateKeyStorageKey,
      value: base64Encode(seed),
    );
    return pair;
  }

  Future<bool> rotateIfNeeded({
    Duration interval = keyRotationInterval,
  }) async {
    final rotatedAt = await _secureStorage.read(
      key: _keyRotatedAtStorageKey,
    );
    if (rotatedAt != null &&
        DateTime.now().difference(DateTime.parse(rotatedAt)) < interval) {
      return false;
    }

    final current = await ensureKeyPair();
    final currentSeed = await current.extractPrivateKeyBytes();
    final history = await _privateKeyHistory();
    history.add(base64Encode(currentSeed));

    final replacement = await _x25519.newKeyPair();
    final replacementSeed = await replacement.extractPrivateKeyBytes();
    await _secureStorage.write(
      key: _privateKeyHistoryStorageKey,
      value: jsonEncode(history),
    );
    await _secureStorage.write(
      key: _privateKeyStorageKey,
      value: base64Encode(replacementSeed),
    );
    await _secureStorage.write(
      key: _keyRotatedAtStorageKey,
      value: DateTime.now().toUtc().toIso8601String(),
    );
    return true;
  }

  Future<String> publicKeyBase64() async {
    final pair = await ensureKeyPair();
    final publicKey = await pair.extractPublicKey();
    return _base64PublicKey(publicKey);
  }

  Future<CiphertextEnvelope> encryptForRecipient(
    String recipientPublicKey,
    String plaintext,
  ) async {
    final ephemeralPair = await _x25519.newKeyPair();
    final recipient = SimplePublicKey(
      base64Decode(recipientPublicKey),
      type: KeyPairType.x25519,
    );
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: ephemeralPair,
      remotePublicKey: recipient,
    );
    final key = await _deriveKey(sharedSecret);
    final secretBox = await _aesGcm.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
    );
    final ephemeralPublicKey = await ephemeralPair.extractPublicKey();

    return CiphertextEnvelope(
      ciphertext: base64Encode(secretBox.cipherText),
      nonce: base64Encode(secretBox.nonce),
      mac: base64Encode(secretBox.mac.bytes),
      ephemeralPublicKey: _base64PublicKey(ephemeralPublicKey),
    );
  }

  Future<String> decryptMessage(
    String ephemeralPublicKey,
    String ciphertext,
    String nonce,
    String mac,
  ) async {
    final remote = SimplePublicKey(
      base64Decode(ephemeralPublicKey),
      type: KeyPairType.x25519,
    );
    final box = SecretBox(
      base64Decode(ciphertext),
      nonce: base64Decode(nonce),
      mac: Mac(base64Decode(mac)),
    );
    for (final pair in await _keyPairsForDecryption()) {
      try {
        final sharedSecret = await _x25519.sharedSecretKey(
          keyPair: pair,
          remotePublicKey: remote,
        );
        final key = await _deriveKey(sharedSecret);
        final clearText = await _aesGcm.decrypt(box, secretKey: key);
        return utf8.decode(clearText);
      } on SecretBoxAuthenticationError {
        continue;
      }
    }
    throw const FormatException('Message authentication failed');
  }

  Future<String> safetyNumber(
    String ownPublicKey,
    String peerPublicKey,
  ) async {
    final keys = [ownPublicKey, peerPublicKey]..sort();
    final hash = await Sha256().hash(
      utf8.encode('${keys[0]}:${keys[1]}'),
    );
    final digits = hash.bytes
        .take(10)
        .map((byte) => byte.toString().padLeft(3, '0'))
        .join();
    return '${digits.substring(0, 5)} ${digits.substring(5, 10)} '
        '${digits.substring(10, 15)} ${digits.substring(15, 20)} '
        '${digits.substring(20, 25)} ${digits.substring(25, 30)}';
  }

  Future<List<String>> _privateKeyHistory() async {
    final history = await _secureStorage.read(
      key: _privateKeyHistoryStorageKey,
    );
    if (history == null) return [];
    return (jsonDecode(history) as List)
        .map((value) => value.toString())
        .toList();
  }

  Future<List<SimpleKeyPair>> _keyPairsForDecryption() async {
    final current = await ensureKeyPair();
    final currentSeed = await current.extractPrivateKeyBytes();
    final seeds = [
      base64Encode(currentSeed),
      ...await _privateKeyHistory(),
    ];
    return Future.wait(
      seeds.map(
        (seed) => _x25519.newKeyPairFromSeed(base64Decode(seed)),
      ),
    );
  }

  Future<SecretKey> _deriveKey(SecretKey sharedSecret) {
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode('loputh-v1'),
    );
  }

  String _base64PublicKey(PublicKey publicKey) {
    if (publicKey is! SimplePublicKey) {
      throw StateError('Expected an X25519 public key');
    }
    return base64Encode(publicKey.bytes);
  }
}
