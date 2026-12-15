import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/chat.dart';
import '../models/contact.dart';
import '../models/user.dart';
import '../services/auth_service.dart';
import '../services/storage_service.dart';
import '../services/sync_service.dart';

class AppState extends ChangeNotifier {
  static const apiUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue:
        'https://loputh-backend-production-ad36b1a3.up.railway.app',
  );
  static const wsUrl = String.fromEnvironment(
    'WS_BASE_URL',
    defaultValue:
        'wss://loputh-backend-production-ad36b1a3.up.railway.app/ws',
  );

  AppState({
    required StorageService storage,
    required AuthService auth,
    required SyncService sync,
  })  : _storage = storage,
        _auth = auth,
        _sync = sync;

  final StorageService _storage;
  final AuthService _auth;
  final SyncService _sync;
  final Uuid _uuid = const Uuid();

  bool loading = true;
  bool online = false;
  User? currentUser;
  List<Contact> contacts = [];
  List<Chat> chats = [];
  String? lastError;

  StreamSubscription<dynamic>? _connectivitySubscription;
  StreamSubscription<PresenceEvent>? _presenceSubscription;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    await _auth.restoreSession();
    contacts = _storage.cachedContacts();
    chats = _storage.cachedChats();
    currentUser = _auth.isAuthenticated
        ? User(
            id: _auth.userId!,
            phoneNumber: '',
            publicKey: null,
          )
        : null;

    _presenceSubscription = _sync.presenceEvents.listen(_handlePresence);
    _connectivitySubscription =
        Connectivity().onConnectivityChanged.listen(_handleConnectivity);

    if (_auth.isAuthenticated) {
      await _sync.start();
      online = _sync.isOnline;
      if (online) {
        await _refreshFromNetwork();
      }
    }

    loading = false;
    notifyListeners();
  }

  Future<void> verifyCode(String phoneNumber, String code) async {
    await _auth.verifyCode(phoneNumber, code);
    currentUser = User(
      id: _auth.userId!,
      phoneNumber: phoneNumber,
      publicKey: null,
    );
    await _sync.start();
    online = _sync.isOnline;
    await _refreshFromNetwork();
    notifyListeners();
  }

  Future<void> refreshContacts() async {
    try {
      final rawContacts = await _auth.api.getContacts();
      contacts = rawContacts
          .map((value) => Contact.fromJson(
                Map<String, dynamic>.from(value as Map),
              ))
          .toList();
      for (final contact in contacts) {
        if (contact.publicKey != null) {
          _sync.checkKeyChange(contact.id, contact.publicKey!);
        }
      }
      await _storage.saveContacts(contacts);
      lastError = null;
      notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> refreshChats() async {
    try {
      final rawChats = await _auth.api.getChats();
      chats = rawChats
          .map((value) => Chat.fromJson(
                Map<String, dynamic>.from(value as Map),
              ))
          .toList();
      await _storage.saveChats(chats);
      lastError = null;
      notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
      rethrow;
    }

  }

  Future<void> logout() async {
    await _sync.stop();
    await _auth.logout();
    await _storage.clearCaches();
    currentUser = null;
    contacts = [];
    chats = [];
    online = false;
    lastError = null;
    notifyListeners();
  }

  Future<void> syncMissedMessages() async {
    for (final chat in chats) {
      try {
        await _sync.syncMessages(chat.id);
      } catch (error) {
        lastError = error.toString();
      }
    }
    notifyListeners();
  }

  Future<void> flushOutbox() async {
    try {
      await flushPendingChats();
      await _sync.syncPending();
      lastError = null;
      notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<String> createChat(String participantId) async {
    if (online) {
      try {
        final chatId = await _auth.api.createChat([participantId]);
        final chat = Chat(
          id: chatId,
          memberIds: [currentUser!.id, participantId],
          createdAt: DateTime.now().toUtc().toIso8601String(),
        );
        chats = [...chats, chat];
        await _storage.saveChats(chats);
        notifyListeners();
        return chatId;
      } catch (error) {
        lastError = error.toString();
      }
    }

    final chat = Chat(
      id: 'c_${_uuid.v4()}',
      memberIds: [currentUser!.id, participantId],
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    chats = [...chats, chat];
    await _storage.saveChats(chats);
    await _storage.queueChat(chat);
    notifyListeners();
    return chat.id;
  }

  Future<void> flushPendingChats() async {
    for (final chat in _storage.pendingChats()) {
      final participantIds = chat.memberIds
          .where((userId) => userId != currentUser?.id)
          .toList();
      await _auth.api.createChat(
        participantIds,
        clientChatId: chat.id,
      );
      await _storage.removePendingChat(chat.id);
    }
  }

  Future<void> _refreshFromNetwork() async {
    try {
      await _auth.ensureKeyRegistered();
    } catch (error) {
      lastError = error.toString();
    }
    try {
      await refreshContacts();
    } catch (_) {
      // Cached contacts remain available; lastError is exposed to the UI.
    }
    try {
      await refreshChats();
    } catch (_) {
      // Cached chats remain available; lastError is exposed to the UI.
    }
    try {
      await flushOutbox();
    } catch (error) {
      lastError = error.toString();
    }
    await syncMissedMessages();
  }

  void _handleConnectivity(List<ConnectivityResult> results) {
    online = results.any((result) => result != ConnectivityResult.none);
    notifyListeners();
    if (online) {
      unawaited(_refreshFromNetwork());
    }
  }

  void _handlePresence(PresenceEvent event) {
    final index = contacts.indexWhere((contact) => contact.id == event.userId);
    if (index == -1) return;
    contacts[index] = contacts[index].copyWith(
      online: event.online,
      lastSeen: event.lastSeen,
      clearLastSeen: event.lastSeen == null,
    );
    unawaited(_storage.saveContacts(contacts));
    notifyListeners();
  }

  Future<void> disposeState() async {
    await _connectivitySubscription?.cancel();
    await _presenceSubscription?.cancel();
    await _sync.stop();
  }

  @override
  void dispose() {
    unawaited(disposeState());
    super.dispose();
  }
}
