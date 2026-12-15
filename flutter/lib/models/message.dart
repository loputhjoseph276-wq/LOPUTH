import 'dart:convert';

class Message {
  Message({
    required this.id,
    required this.chatId,
    required this.senderId,
    required this.ciphertext,
    required this.nonce,
    required this.mac,
    required this.ephemeralPublicKey,
    required this.clientTimestamp,
    required this.plaintext,
    required this.status,
  });

  final String id;
  final String chatId;
  final String senderId;
  final String ciphertext;
  final String nonce;
  final String mac;
  final String ephemeralPublicKey;
  final String clientTimestamp;
  final String plaintext;
  final String status;

  Map<String, dynamic> toJson() => {
        'id': id,
        'chatId': chatId,
        'senderId': senderId,
        'ciphertext': ciphertext,
        'nonce': nonce,
        'mac': mac,
        'ephemeralPublicKey': ephemeralPublicKey,
        'clientTimestamp': clientTimestamp,
        'plaintext': plaintext,
        'status': status,
      };

  factory Message.fromJson(Map<String, dynamic> json) => Message(
        id: json['id'] as String,
        chatId: json['chatId'] as String,
        senderId: json['senderId'] as String,
        ciphertext: json['ciphertext'] as String,
        nonce: json['nonce'] as String,
        mac: json['mac'] as String,
        ephemeralPublicKey: json['ephemeralPublicKey'] as String,
        clientTimestamp: json['clientTimestamp'] as String,
        plaintext: json['plaintext'] as String,
        status: json['status'] as String,
      );

  factory Message.fromServer(
    Map<String, dynamic> json,
    String plaintext,
  ) {
    final rawMetadata = json['metadata'];
    final metadata = rawMetadata is String
        ? jsonDecode(rawMetadata) as Map<String, dynamic>
        : rawMetadata as Map<String, dynamic>;
    return Message(
      id: json['id'] as String,
      chatId: json['chat_id'] as String,
      senderId: json['sender_id'] as String,
      ciphertext: json['ciphertext'] as String,
      nonce: json['nonce'] as String,
      mac: json['mac'] as String,
      ephemeralPublicKey: metadata['ephemeralPublicKey'] as String,
      clientTimestamp: json['client_timestamp'] as String,
      plaintext: plaintext,
      status: 'sent',
    );
  }

  Message copyWith({String? plaintext, String? status}) => Message(
        id: id,
        chatId: chatId,
        senderId: senderId,
        ciphertext: ciphertext,
        nonce: nonce,
        mac: mac,
        ephemeralPublicKey: ephemeralPublicKey,
        clientTimestamp: clientTimestamp,
        plaintext: plaintext ?? this.plaintext,
        status: status ?? this.status,
      );
}
