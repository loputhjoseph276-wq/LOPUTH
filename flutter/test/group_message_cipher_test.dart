import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loputh/services/group_key_service.dart';

void main() {
  test('sender key decrypts for members and rejects a different key', () async {
    final cipher = GroupMessageCipher();
    final senderKey = List<int>.generate(32, (index) => index);
    final outsiderKey = List<int>.generate(32, (index) => 255 - index);
    const plaintext = 'group secret';

    final envelope = await cipher.encrypt(plaintext, senderKey, 'key-1');
    final received = await cipher.decrypt(
      envelope.ciphertext,
      base64Decode(envelope.nonce),
      base64Decode(envelope.mac),
      senderKey,
    );

    expect(received, plaintext);
    await expectLater(
      cipher.decrypt(
        envelope.ciphertext,
        base64Decode(envelope.nonce),
        base64Decode(envelope.mac),
        outsiderKey,
      ),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });
}
