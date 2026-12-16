import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:uuid/uuid.dart';

import '../models/message.dart';
import 'auth_service.dart';
import 'group_key_service.dart';
import 'storage_service.dart';
import 'websocket_service.dart';

class PresenceEvent {
  PresenceEvent({
    required this.userId,
    required this.online,
    required this.lastSeen,
  });

  final String userId;
  final bool online;
  final String? lastSeen;
}

class SyncService {
  SyncService(this._storage, this._auth, {String? wsUrl})
    : _wsUrl = wsUrl,
      _webSocket = WebSocketService(),
      _groupKeys = GroupKeyService(_auth.api, _auth.encryption, _storage);

  final StorageService _storage;
  final AuthService _auth;
  final WebSocketService _webSocket;
  final GroupKeyService _groupKeys;
  final String? _wsUrl;
  final Set<String> keyChangedUsers = {};
  final StreamController<Message> _messageController =
      StreamController<Message>.broadcast();
  final StreamController<PresenceEvent> _presenceController =
      StreamController<PresenceEvent>.broadcast();
  final StreamController<Map<String, dynamic>> _eventController =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<dynamic>? _connectivitySubscription;
  StreamSubscription<Map<String, dynamic>>? _webSocketSubscription;
  bool isOnline = false;
  bool _started = false;

  Stream<Message> get messageEvents => _messageController.stream;
  Stream<PresenceEvent> get presenceEvents => _presenceController.stream;
  Stream<Map<String, dynamic>> get events => _eventController.stream;

  void sendEvent(Map<String, dynamic> event) => _webSocket.send(event);

  Future<void> start() async {
    if (!_auth.isAuthenticated || _started) {
      return;
    }
    _started = true;
    await _connect();
    _webSocketSubscription = _webSocket.messages.listen(_handleSocketMessage);
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      results,
    ) {
      final online = results.any((result) => result != ConnectivityResult.none);
      if (online && !isOnline) {
        isOnline = true;
        unawaited(_reconnect());
      } else if (!online) {
        isOnline = false;
      }
    });
  }

  Future<void> _connect() async {
    final results = await Connectivity().checkConnectivity();
    isOnline = results.any((result) => result != ConnectivityResult.none);
    if (isOnline) {
      _webSocket.connect(_auth.api.baseUrl, _auth.token!, wsUrl: _wsUrl);
    }
  }

  Future<void> _reconnect() async {
    try {
      await _connect();
    } catch (error) {
      _eventController.add({
        'type': 'sync_error',
        'message': error.toString(),
      });
    }
  }

  Future<void> sendMessage({
    required String chatId,
    required String recipientPublicKey,
    required String plaintext,
    String? replyToMessageId,
    String kind = 'text',
    String? mediaId,
    String? forwardedFrom,
  }) async {
    final envelope = await _auth.encryption.encryptForRecipient(
      recipientPublicKey,
      plaintext,
    );
    final message = Message(
      id: const Uuid().v4(),
      chatId: chatId,
      senderId: _auth.userId!,
      ciphertext: envelope.ciphertext,
      nonce: envelope.nonce,
      mac: envelope.mac,
      ephemeralPublicKey: envelope.ephemeralPublicKey,
      clientTimestamp: DateTime.now().toUtc().toIso8601String(),
      expiresAt: _expiryForChat(chatId),
      plaintext: plaintext,
      status: 'pending',
      replyToMessageId: replyToMessageId,
      kind: kind,
      mediaId: mediaId,
      forwardedFrom: forwardedFrom,
    );
    await _storage.saveMessage(message);
    await _storage.queueMessage(message);
    if (isOnline) {
      await syncPending();
    }
  }

  Future<void> sendGroupMessage({
    required String chatId,
    required String plaintext,
    String? replyToMessageId,
    String kind = 'text',
    String? mediaId,
    String? forwardedFrom,
  }) async {
    final senderId = _auth.userId!;
    final envelope = await _groupKeys.encrypt(
      chatId: chatId,
      senderId: senderId,
      plaintext: plaintext,
    );
    final message = Message(
      id: const Uuid().v4(),
      chatId: chatId,
      senderId: senderId,
      ciphertext: envelope.ciphertext,
      nonce: envelope.nonce,
      mac: envelope.mac,
      ephemeralPublicKey: '',
      clientTimestamp: DateTime.now().toUtc().toIso8601String(),
      expiresAt: _expiryForChat(chatId),
      plaintext: plaintext,
      status: 'pending',
      replyToMessageId: replyToMessageId,
      groupKeyId: envelope.keyId,
      kind: kind,
      mediaId: mediaId,
      forwardedFrom: forwardedFrom,
    );
    await _storage.saveMessage(message);
    await _storage.queueMessage(message);
    if (isOnline) await syncPending();
  }

  Future<void> syncPending() async {
    for (var message in _storage.pendingMessages()) {
      final currentGroupKeyId = message.groupKeyId == null
          ? null
          : _groupKeys.currentKeyId(
              chatId: message.chatId,
              senderId: message.senderId,
            );
      if (message.groupKeyId != null &&
          currentGroupKeyId != null &&
          message.groupKeyId != currentGroupKeyId) {
        final replacement = await _groupKeys.encrypt(
          chatId: message.chatId,
          senderId: message.senderId,
          plaintext: message.plaintext,
        );
        message = message.copyWith(
          ciphertext: replacement.ciphertext,
          nonce: replacement.nonce,
          mac: replacement.mac,
          ephemeralPublicKey: '',
          groupKeyId: replacement.keyId,
        );
        await _storage.saveMessage(message);
        await _storage.queueMessage(message);
      }
      await _auth.api.postMessage(
        id: message.id,
        chatId: message.chatId,
        ciphertext: message.ciphertext,
        nonce: message.nonce,
        mac: message.mac,
        clientTimestamp: message.clientTimestamp,
        metadata: {
          'ephemeralPublicKey': message.ephemeralPublicKey,
          'groupKeyId': message.groupKeyId,
          'replyToMessageId': message.replyToMessageId,
          'kind': message.kind,
          'mediaId': message.mediaId,
          'forwardedFrom': message.forwardedFrom,
        },
      );
      await _storage.markSent(message);
      _messageController.add(message.copyWith(status: 'sent'));
    }
  }

  String? _expiryForChat(String chatId) {
    final chats = _storage.cachedChats().where((chat) => chat.id == chatId);
    if (chats.isEmpty || chats.first.disappearingSeconds <= 0) return null;
    return DateTime.now()
        .add(Duration(seconds: chats.first.disappearingSeconds))
        .toUtc()
        .toIso8601String();
  }

  Future<void> syncMessages(String chatId) async {
    final serverMessages = await _auth.api.getMessages(chatId);
    for (final raw in serverMessages) {
      final json = Map<String, dynamic>.from(raw as Map);
      final matches = _storage
          .messagesForChat(chatId)
          .where((message) => message.id == json['id'])
          .toList();
      if (matches.isNotEmpty) {
        final existing = matches.first;
        await _storage.saveMessage(
          Message.fromServer(json, existing.plaintext),
        );
        continue;
      }
      if (json['kind'] == 'call') {
        final rawCallLog = json['call_log'];
        final callLog = rawCallLog is String
            ? jsonDecode(rawCallLog) as Map<String, dynamic>
            : Map<String, dynamic>.from(rawCallLog as Map);
        final message = Message.fromServer(
          json,
          callLog['kind'] == 'video' ? 'Video call' : 'Voice call',
        );
        await _storage.saveMessage(message);
        continue;
      }
      final metadata = json['metadata'] is String
          ? jsonDecode(json['metadata'] as String) as Map<String, dynamic>
          : json['metadata'] as Map<String, dynamic>;
      final groupKeyId = metadata['groupKeyId'] as String?;
      final plaintext = groupKeyId == null
          ? await _auth.encryption.decryptMessage(
              metadata['ephemeralPublicKey'] as String,
              json['ciphertext'] as String,
              json['nonce'] as String,
              json['mac'] as String,
            )
          : await _groupKeys.decrypt(
              chatId: chatId,
              senderId: json['sender_id'] as String,
              keyId: groupKeyId,
              ciphertext: json['ciphertext'] as String,
              nonce: json['nonce'] as String,
              mac: json['mac'] as String,
            );
      final message = Message.fromServer(json, plaintext);
      await _storage.saveMessage(message);
      sendEvent({
        'type': 'receipt',
        'messageId': message.id,
        'receipt': 'delivered',
      });
    }
  }

  List<Message> messagesForChat(String chatId) =>
      _storage.messagesForChat(chatId);

  Future<void> saveLocalMessage(Message message) =>
      _storage.saveMessage(message);

  Future<void> removeLocalMessage(String chatId, String messageId) =>
      _storage.removeMessage(chatId, messageId);

  Future<void> _handleSocketMessage(Map<String, dynamic> event) async {
    if (event['type'] == 'presence') {
      _presenceController.add(
        PresenceEvent(
          userId: event['userId'] as String,
          online: event['online'] as bool,
          lastSeen: event['lastSeen'] as String?,
        ),
      );
      return;
    }
    if (event['type'] != 'message') {
      await _applyChatEvent(event);
      _eventController.add(event);
      return;
    }
    final raw = Map<String, dynamic>.from(event['message'] as Map);
    if (raw['senderId'] == _auth.userId) {
      final matches = _storage
          .messagesForChat(raw['chatId'] as String)
          .where((message) => message.id == raw['id'])
          .toList();
      if (matches.isNotEmpty) {
        _messageController.add(matches.first);
      }
      return;
    }
    final rawMetadata = raw['metadata'];
    final metadata = rawMetadata is String
        ? jsonDecode(rawMetadata) as Map<String, dynamic>
        : Map<String, dynamic>.from(rawMetadata as Map);
    final groupKeyId = metadata['groupKeyId'] as String?;
    final plaintext = groupKeyId == null
        ? await _auth.encryption.decryptMessage(
            metadata['ephemeralPublicKey'] as String,
            raw['ciphertext'] as String,
            raw['nonce'] as String,
            raw['mac'] as String,
          )
        : await _groupKeys.decrypt(
            chatId: raw['chatId'] as String,
            senderId: raw['senderId'] as String,
            keyId: groupKeyId,
            ciphertext: raw['ciphertext'] as String,
            nonce: raw['nonce'] as String,
            mac: raw['mac'] as String,
          );
    final message = Message(
      id: raw['id'] as String,
      chatId: raw['chatId'] as String,
      senderId: raw['senderId'] as String,
      ciphertext: raw['ciphertext'] as String,
      nonce: raw['nonce'] as String,
      mac: raw['mac'] as String,
      ephemeralPublicKey: metadata['ephemeralPublicKey'] as String? ?? '',
      clientTimestamp: raw['clientTimestamp'] as String,
      expiresAt: raw['expiresAt'] as String?,
      plaintext: plaintext,
      status: 'sent',
      replyToMessageId: metadata['replyToMessageId'] as String?,
      groupKeyId: groupKeyId,
      kind: metadata['kind'] as String? ?? 'text',
      mediaId: metadata['mediaId'] as String?,
      forwardedFrom: metadata['forwardedFrom'] as String?,
    );
    await _storage.saveMessage(message);
    sendEvent({
      'type': 'receipt',
      'messageId': message.id,
      'receipt': 'delivered',
    });
    _messageController.add(message);
  }

  Future<void> _applyChatEvent(Map<String, dynamic> event) async {
    final messageId = event['messageId'];
    final chatId = event['chatId'];
    if (messageId is! String || chatId is! String) return;
    final matches = _storage
        .messagesForChat(chatId)
        .where((message) => message.id == messageId);
    if (matches.isEmpty) return;
    final message = matches.first;
    switch (event['type']) {
      case 'reaction':
      case 'reaction_remove':
        final emoji = event['emoji'];
        if (emoji is! String) return;
        final reactions = Map<String, dynamic>.from(message.reactions);
        final count = reactions[emoji] as int? ?? 0;
        if (event['type'] == 'reaction') {
          reactions[emoji] = count + 1;
        } else if (count <= 1) {
          reactions.remove(emoji);
        } else {
          reactions[emoji] = count - 1;
        }
        await _storage.saveMessage(message.copyWith(reactions: reactions));
        break;
      case 'message_edit':
        final rawMetadata = event['metadata'];
        final metadata = rawMetadata is String
            ? jsonDecode(rawMetadata) as Map<String, dynamic>
            : Map<String, dynamic>.from(rawMetadata as Map);
        final plaintext = await _auth.encryption.decryptMessage(
          metadata['ephemeralPublicKey'] as String,
          event['ciphertext'] as String,
          event['nonce'] as String,
          event['mac'] as String,
        );
        await _storage.saveMessage(
          message.copyWith(
            plaintext: plaintext,
            ciphertext: event['ciphertext'] as String,
            nonce: event['nonce'] as String,
            mac: event['mac'] as String,
            ephemeralPublicKey: metadata['ephemeralPublicKey'] as String,
            editedAt: DateTime.now().toUtc().toIso8601String(),
          ),
        );
        break;
      case 'message_delete':
        if (event['scope'] == 'everyone') {
          await _storage.saveMessage(
            message.copyWith(
              plaintext: 'This message was deleted',
              deletedForEveryoneAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
        }
        break;
      case 'receipt':
        await _storage.saveMessage(
          message.copyWith(deliveryStatus: event['receipt'] as String?),
        );
        break;
    }
  }

  bool checkKeyChange(String userId, String publicKey) {
    final stored = _storage.publicKey(userId);
    if (stored == null) {
      unawaited(_storage.savePublicKey(userId, publicKey));
      return false;
    }
    if (stored != publicKey) {
      keyChangedUsers.add(userId);
      unawaited(_storage.removeSafetyNumber(userId));
      return true;
    }
    return false;
  }

  Future<void> acceptKeyChange(String userId, String publicKey) async {
    await _storage.savePublicKey(userId, publicKey);
    await _storage.removeSafetyNumber(userId);
    keyChangedUsers.remove(userId);
  }

  bool isSafetyNumberVerified(String userId, String safetyNumber) =>
      _storage.safetyNumber(userId) == safetyNumber;

  Future<void> markSafetyNumberVerified(String userId, String safetyNumber) =>
      _storage.saveSafetyNumberVerified(userId, safetyNumber);

  Future<void> dispose() async {
    await stop();
    await _webSocket.dispose();
    await _messageController.close();
    await _presenceController.close();
    await _eventController.close();
  }

  Future<void> stop() async {
    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    await _webSocketSubscription?.cancel();
    _webSocketSubscription = null;
    await _webSocket.disconnect();
    isOnline = false;
    _started = false;
  }
}
