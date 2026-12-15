import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:uuid/uuid.dart';

import '../models/message.dart';
import 'auth_service.dart';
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
  SyncService(
    this._storage,
    this._auth, {
    String? wsUrl,
  })  : _wsUrl = wsUrl,
        _webSocket = WebSocketService();

  final StorageService _storage;
  final AuthService _auth;
  final WebSocketService _webSocket;
  final String? _wsUrl;
  final Set<String> keyChangedUsers = {};
  final StreamController<Message> _messageController =
      StreamController<Message>.broadcast();
  final StreamController<PresenceEvent> _presenceController =
      StreamController<PresenceEvent>.broadcast();
  StreamSubscription<dynamic>? _connectivitySubscription;
  StreamSubscription<Map<String, dynamic>>? _webSocketSubscription;
  bool isOnline = false;
  bool _started = false;

  Stream<Message> get messageEvents => _messageController.stream;
  Stream<PresenceEvent> get presenceEvents => _presenceController.stream;

  Future<void> start() async {
    if (!_auth.isAuthenticated || _started) {
      return;
    }
    _started = true;
    await _connect();
    _webSocketSubscription = _webSocket.messages.listen(_handleSocketMessage);
    _connectivitySubscription =
        Connectivity().onConnectivityChanged.listen((results) {
      final online = results.any((result) => result != ConnectivityResult.none);
      if (online && !isOnline) {
        isOnline = true;
        unawaited(_connect().then((_) => syncPending()));
      } else if (!online) {
        isOnline = false;
      }
    });
  }

  Future<void> _connect() async {
    final results = await Connectivity().checkConnectivity();
    isOnline = results.any((result) => result != ConnectivityResult.none);
    if (isOnline) {
      _webSocket.connect(
        _auth.api.baseUrl,
        _auth.token!,
        wsUrl: _wsUrl,
      );
    }
  }

  Future<void> sendMessage({
    required String chatId,
    required String recipientPublicKey,
    required String plaintext,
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
      plaintext: plaintext,
      status: 'pending',
    );
    await _storage.saveMessage(message);
    await _storage.queueMessage(message);
    if (isOnline) {
      await syncPending();
    }
  }

  Future<void> syncPending() async {
    for (final message in _storage.pendingMessages()) {
      await _auth.api.postMessage(
        id: message.id,
        chatId: message.chatId,
        ciphertext: message.ciphertext,
        nonce: message.nonce,
        mac: message.mac,
        clientTimestamp: message.clientTimestamp,
        metadata: {
          'ephemeralPublicKey': message.ephemeralPublicKey,
        },
      );
      await _storage.markSent(message);
      _messageController.add(message.copyWith(status: 'sent'));
    }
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
        await _storage.saveMessage(existing.copyWith(status: 'sent'));
        continue;
      }
      final metadata = json['metadata'] is String
          ? jsonDecode(json['metadata'] as String) as Map<String, dynamic>
          : json['metadata'] as Map<String, dynamic>;
      final plaintext = await _auth.encryption.decryptMessage(
        metadata['ephemeralPublicKey'] as String,
        json['ciphertext'] as String,
        json['nonce'] as String,
        json['mac'] as String,
      );
      final message = Message.fromServer(json, plaintext);
      await _storage.saveMessage(message);
    }

  }

  List<Message> messagesForChat(String chatId) =>
      _storage.messagesForChat(chatId);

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
    final metadata = raw['metadata'] as Map<String, dynamic>;
    final plaintext = await _auth.encryption.decryptMessage(
      metadata['ephemeralPublicKey'] as String,
      raw['ciphertext'] as String,
      raw['nonce'] as String,
      raw['mac'] as String,
    );
    final message = Message(
      id: raw['id'] as String,
      chatId: raw['chatId'] as String,
      senderId: raw['senderId'] as String,
      ciphertext: raw['ciphertext'] as String,
      nonce: raw['nonce'] as String,
      mac: raw['mac'] as String,
      ephemeralPublicKey: metadata['ephemeralPublicKey'] as String,
      clientTimestamp: raw['clientTimestamp'] as String,
      plaintext: plaintext,
      status: 'sent',
    );
    await _storage.saveMessage(message);
    _messageController.add(message);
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

  Future<void> markSafetyNumberVerified(
    String userId,
    String safetyNumber,
  ) =>
      _storage.saveSafetyNumberVerified(userId, safetyNumber);

  Future<void> dispose() async {
    await stop();
    await _webSocket.dispose();
    await _messageController.close();
    await _presenceController.close();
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
