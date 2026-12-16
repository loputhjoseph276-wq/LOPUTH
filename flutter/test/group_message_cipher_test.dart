import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loputh/services/group_key_service.dart';

void main() {
  test('sender key decrypts for each member and rejects an outsider', () async {
    final cipher = GroupMessageCipher();
    final senderKey = List<int>.generate(32, (index) => index);
    final outsiderKey = List<int>.generate(32, (index) => 255 - index);
    const plaintext = 'group secret';

    final envelope = await cipher.encrypt(plaintext, senderKey, 'key-1');
    for (final memberKey in [senderKey, senderKey]) {
      final received = await cipher.decrypt(
        envelope.ciphertext,
        base64Decode(envelope.nonce),
        base64Decode(envelope.mac),
        memberKey,
      );
      expect(received, plaintext);
    }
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
