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
    this.replyToMessageId,
    this.groupKeyId,
    this.editedAt,
    this.deletedForEveryoneAt,
    this.expiresAt,
    this.forwardedFrom,
    this.kind = 'text',
    this.mediaId,
    this.deliveryStatus = 'sent',
    this.callLog,
    this.starred = false,
    this.pinned = false,
    this.reactions = const {},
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
  final String? replyToMessageId;
  final String? groupKeyId;
  final String? editedAt;
  final String? deletedForEveryoneAt;
  final String? expiresAt;
  final String? forwardedFrom;
  final String kind;
  final String? mediaId;
  final String deliveryStatus;
  final Map<String, dynamic>? callLog;
  final bool starred;
  final bool pinned;
  final Map<String, dynamic> reactions;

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
    'replyToMessageId': replyToMessageId,
    'groupKeyId': groupKeyId,
    'editedAt': editedAt,
    'deletedForEveryoneAt': deletedForEveryoneAt,
    'expiresAt': expiresAt,
    'forwardedFrom': forwardedFrom,
    'kind': kind,
    'mediaId': mediaId,
    'deliveryStatus': deliveryStatus,
    'callLog': callLog,
    'starred': starred,
    'pinned': pinned,
    'reactions': reactions,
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
    replyToMessageId: json['replyToMessageId'] as String?,
    groupKeyId: json['groupKeyId'] as String?,
    editedAt: json['editedAt'] as String?,
    deletedForEveryoneAt: json['deletedForEveryoneAt'] as String?,
    expiresAt: json['expiresAt'] as String?,
    forwardedFrom: json['forwardedFrom'] as String?,
    kind: json['kind'] as String? ?? 'text',
    mediaId: json['mediaId'] as String?,
    deliveryStatus: json['deliveryStatus'] as String? ?? 'sent',
    callLog: json['callLog'] == null
        ? null
        : Map<String, dynamic>.from(json['callLog'] as Map),
    starred: json['starred'] as bool? ?? false,
    pinned: json['pinned'] as bool? ?? false,
    reactions: json['reactions'] == null
        ? const {}
        : Map<String, dynamic>.from(json['reactions'] as Map),
  );

  factory Message.fromServer(Map<String, dynamic> json, String plaintext) {
    final rawMetadata = json['metadata'];
    final metadata = rawMetadata is String
        ? jsonDecode(rawMetadata) as Map<String, dynamic>
        : rawMetadata as Map<String, dynamic>;
    final rawReactions = json['reactions'];
    final reactions = rawReactions == null
        ? const <String, dynamic>{}
        : rawReactions is String
        ? Map<String, dynamic>.from(jsonDecode(rawReactions) as Map)
        : Map<String, dynamic>.from(rawReactions as Map);
    return Message(
      id: json['id'] as String,
      chatId: json['chat_id'] as String,
      senderId: json['sender_id'] as String,
      ciphertext: json['ciphertext'] as String,
      nonce: json['nonce'] as String,
      mac: json['mac'] as String,
      ephemeralPublicKey: metadata['ephemeralPublicKey'] as String? ?? '',
      clientTimestamp: json['client_timestamp'] as String,
      plaintext: plaintext,
      status: 'sent',
      replyToMessageId:
          json['reply_to_message_id'] as String? ??
          metadata['replyToMessageId'] as String?,
      groupKeyId: metadata['groupKeyId'] as String?,
      editedAt: json['edited_at'] as String?,
      deletedForEveryoneAt: json['deleted_for_everyone_at'] as String?,
      expiresAt: json['expires_at'] as String?,
      forwardedFrom: json['forwarded_from'] as String?,
      kind: json['kind'] as String? ?? metadata['kind'] as String? ?? 'text',
      mediaId: json['media_id'] as String? ?? metadata['mediaId'] as String?,
      deliveryStatus: json['delivery_status'] as String? ?? 'sent',
      reactions: reactions,
      starred: json['starred'] == true || json['starred'] == 1,
      pinned: json['pinned'] == true || json['pinned'] == 1,
      callLog: json['call_log'] == null
          ? null
          : Map<String, dynamic>.from(
              jsonDecode(json['call_log'] as String) as Map,
            ),
    );
  }

  Message copyWith({
    String? plaintext,
    String? status,
    String? ciphertext,
    String? nonce,
    String? mac,
    String? ephemeralPublicKey,
    String? editedAt,
    String? groupKeyId,
    String? deletedForEveryoneAt,
    String? expiresAt,
    String? deliveryStatus,
    bool? starred,
    bool? pinned,
    Map<String, dynamic>? reactions,
  }) => Message(
    id: id,
    chatId: chatId,
    senderId: senderId,
    ciphertext: ciphertext ?? this.ciphertext,
    nonce: nonce ?? this.nonce,
    mac: mac ?? this.mac,
    ephemeralPublicKey: ephemeralPublicKey ?? this.ephemeralPublicKey,
    clientTimestamp: clientTimestamp,
    plaintext: plaintext ?? this.plaintext,
    status: status ?? this.status,
    replyToMessageId: replyToMessageId,
    groupKeyId: groupKeyId ?? this.groupKeyId,
    editedAt: editedAt ?? this.editedAt,
    deletedForEveryoneAt: deletedForEveryoneAt ?? this.deletedForEveryoneAt,
    expiresAt: expiresAt ?? this.expiresAt,
    forwardedFrom: forwardedFrom,
    kind: kind,
    mediaId: mediaId,
    deliveryStatus: deliveryStatus ?? this.deliveryStatus,
    callLog: callLog,
    starred: starred ?? this.starred,
    pinned: pinned ?? this.pinned,
    reactions: reactions ?? this.reactions,
  );
}
