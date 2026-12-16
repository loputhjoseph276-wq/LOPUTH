import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

import 'api_service.dart';
import 'encryption_service.dart';
import 'storage_service.dart';

class GroupKeyService {
  GroupKeyService(this._api, this._encryption, this._storage);

  final ApiService _api;
  final EncryptionService _encryption;
  final StorageService _storage;
  final GroupMessageCipher _cipher = GroupMessageCipher();

  Future<String> createAndDistribute({
    required String chatId,
    required String senderId,
    required Map<String, String> memberPublicKeys,
  }) async {
    if (!memberPublicKeys.containsKey(senderId)) {
      throw ArgumentError.value(
        memberPublicKeys,
        'memberPublicKeys',
        'The sender public key must be included.',
      );
    }

    final membershipVersion = await _api.getGroupMembershipVersion(chatId);
    final keyId = const Uuid().v4();
    final keyBytes = await SecretKeyData.random(length: 32).extractBytes();
    final encodedKey = base64Encode(keyBytes);

    for (final entry in memberPublicKeys.entries) {
      if (entry.key == senderId) continue;
      if (entry.value.isEmpty) {
        throw ArgumentError.value(
          entry.value,
          'memberPublicKeys[${entry.key}]',
          'A registered public key is required for every group member.',
        );
      }
      final envelope = await _encryption.encryptForRecipient(
        entry.value,
        encodedKey,
      );
      await _api.postSenderKey(
        chatId: chatId,
        recipientId: entry.key,
        keyId: keyId,
        ciphertext: envelope.ciphertext,
        nonce: envelope.nonce,
        mac: envelope.mac,
        ephemeralPublicKey: envelope.ephemeralPublicKey,
        membershipVersion: membershipVersion,
      );
    }

    await _storage.saveGroupSenderKey(
      chatId: chatId,
      senderId: senderId,
      keyId: keyId,
      key: encodedKey,
      membershipVersion: membershipVersion,
    );
    await _storage.saveGroupSenderMembers(
      chatId: chatId,
      senderId: senderId,
      memberIds: memberPublicKeys.keys.toList(),
    );
    return keyId;
  }

  Future<List<Map<String, dynamic>>> receivePending(String chatId) async {
    final envelopes = await _api.getSenderKeys(chatId);
    final received = <Map<String, dynamic>>[];
    for (final raw in envelopes) {
      final envelope = Map<String, dynamic>.from(raw as Map);
      final keyId = envelope['key_id'] as String;
      final senderId = envelope['sender_id'] as String;
      final encodedKey = await _encryption.decryptMessage(
        envelope['ephemeralPublicKey'] as String,
        envelope['ciphertext'] as String,
        envelope['nonce'] as String,
        envelope['mac'] as String,
      );
      if (base64Decode(encodedKey).length != 32) {
        throw const FormatException('Invalid group sender-key length');
      }
      await _storage.saveGroupSenderKeyEnvelope(
        chatId: chatId,
        senderId: senderId,
        keyId: keyId,
        key: encodedKey,
      );
      received.add({'keyId': keyId, 'senderId': senderId, 'key': encodedKey});
    }
    return received;
  }

  String? currentKeyId({required String chatId, required String senderId}) =>
      _storage.currentGroupSenderKeyId(chatId: chatId, senderId: senderId);

  Future<GroupCiphertextEnvelope> encrypt({
    required String chatId,
    required String senderId,
    required String plaintext,
  }) async {
    final keyId = currentKeyId(chatId: chatId, senderId: senderId);
    if (keyId == null) {
      throw StateError('No group sender key is available for this chat.');
    }
    final encodedKey = _storage.groupSenderKey(
      chatId: chatId,
      senderId: senderId,
      keyId: keyId,
    );
    if (encodedKey == null) {
      throw StateError('The current group sender key is missing locally.');
    }
    return _cipher.encrypt(plaintext, base64Decode(encodedKey), keyId);
  }

  Future<String> decrypt({
    required String chatId,
    required String senderId,
    required String keyId,
    required String ciphertext,
    required String nonce,
    required String mac,
  }) async {
    var encodedKey = _storage.groupSenderKey(
      chatId: chatId,
      senderId: senderId,
      keyId: keyId,
    );
    if (encodedKey == null) {
      await receivePending(chatId);
      encodedKey = _storage.groupSenderKey(
        chatId: chatId,
        senderId: senderId,
        keyId: keyId,
      );
    }
    if (encodedKey == null) {
      throw StateError('Sender key $keyId is unavailable for this group.');
    }
    return _cipher.decrypt(
      ciphertext,
      base64Decode(nonce),
      base64Decode(mac),
      base64Decode(encodedKey),
    );
  }
}

class GroupCiphertextEnvelope {
  const GroupCiphertextEnvelope({
    required this.keyId,
    required this.ciphertext,
    required this.nonce,
    required this.mac,
  });

  final String keyId;
  final String ciphertext;
  final String nonce;
  final String mac;
}

class GroupMessageCipher {
  GroupMessageCipher() : _aesGcm = AesGcm.with256bits(nonceLength: 12);

  final AesGcm _aesGcm;

  Future<GroupCiphertextEnvelope> encrypt(
    String plaintext,
    List<int> senderKey,
    String keyId,
  ) async {
    if (senderKey.length != 32) {
      throw ArgumentError.value(senderKey.length, 'senderKey.length');
    }
    final box = await _aesGcm.encrypt(
      utf8.encode(plaintext),
      secretKey: SecretKey(senderKey),
    );
    return GroupCiphertextEnvelope(
      keyId: keyId,
      ciphertext: base64Encode(box.cipherText),
      nonce: base64Encode(box.nonce),
      mac: base64Encode(box.mac.bytes),
    );
  }

  Future<String> decrypt(
    String ciphertext,
    List<int> nonce,
    List<int> mac,
    List<int> senderKey,
  ) async {
    if (senderKey.length != 32) {
      throw ArgumentError.value(senderKey.length, 'senderKey.length');
    }
    final clearBytes = await _aesGcm.decrypt(
      SecretBox(base64Decode(ciphertext), nonce: nonce, mac: Mac(mac)),
      secretKey: SecretKey(senderKey),
    );
    return utf8.decode(clearBytes);
  }
}
