import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';

import '../models/chat.dart';
import '../models/contact.dart';
import '../models/message.dart';

class StorageService {
  StorageService._(
    this._settings,
    this._messages,
    this._outbox,
    this._contacts,
    this._chats,
    this._pendingChats,
  );

  final Box<dynamic> _settings;
  final Box<dynamic> _messages;
  final Box<dynamic> _outbox;
  final Box<dynamic> _contacts;
  final Box<dynamic> _chats;
  final Box<dynamic> _pendingChats;

  static Future<StorageService> init() async {
    await Hive.initFlutter();
    final settings = await Hive.openBox<dynamic>('settings');
    final messages = await Hive.openBox<dynamic>('messages');
    final outbox = await Hive.openBox<dynamic>('outbox');
    final contacts = await Hive.openBox<dynamic>('contacts');
    final chats = await Hive.openBox<dynamic>('chats');
    final pendingChats = await Hive.openBox<dynamic>('pending_chats');
    return StorageService._(
      settings,
      messages,
      outbox,
      contacts,
      chats,
      pendingChats,
    );
  }

  String? getString(String key) => _settings.get(key) as String?;

  Future<void> putString(String key, String value) => _settings.put(key, value);

  Future<void> remove(String key) => _settings.delete(key);

  Future<void> saveGroupSenderKey({
    required String chatId,
    required String senderId,
    required String keyId,
    required String key,
    required int membershipVersion,
  }) async {
    await _settings.put(_groupKeyStorageKey(chatId, senderId, keyId), key);
    await _settings.put(_groupCurrentKeyStorageKey(chatId, senderId), keyId);
    await _settings.put(
      _groupKeyVersionStorageKey(chatId, senderId, keyId),
      membershipVersion,
    );
  }

  Future<void> saveGroupSenderMembers({
    required String chatId,
    required String senderId,
    required List<String> memberIds,
  }) => _settings.put(
    _groupMembersStorageKey(chatId, senderId),
    jsonEncode(memberIds.toSet().toList()..sort()),
  );

  List<String>? groupSenderMembers({
    required String chatId,
    required String senderId,
  }) {
    final value = _settings.get(_groupMembersStorageKey(chatId, senderId));
    if (value is! String) return null;
    final decoded = jsonDecode(value);
    if (decoded is! List || decoded.any((member) => member is! String)) {
      return null;
    }
    return decoded.cast<String>()..sort();
  }

  Future<void> saveGroupSenderKeyEnvelope({
    required String chatId,
    required String senderId,
    required String keyId,
    required String key,
  }) => _settings.put(_groupKeyStorageKey(chatId, senderId, keyId), key);

  String? groupSenderKey({
    required String chatId,
    required String senderId,
    required String keyId,
  }) => _settings.get(_groupKeyStorageKey(chatId, senderId, keyId)) as String?;

  int? groupSenderKeyMembershipVersion({
    required String chatId,
    required String senderId,
    required String keyId,
  }) => _settings.get(
    _groupKeyVersionStorageKey(chatId, senderId, keyId),
  ) as int?;

  String? currentGroupSenderKeyId({
    required String chatId,
    required String senderId,
  }) => _settings.get(_groupCurrentKeyStorageKey(chatId, senderId)) as String?;

  String _groupKeyStorageKey(String chatId, String senderId, String keyId) =>
      'group_sender_key:$chatId:$senderId:$keyId';

  String _groupCurrentKeyStorageKey(String chatId, String senderId) =>
      'group_sender_current:$chatId:$senderId';

  String _groupKeyVersionStorageKey(
    String chatId,
    String senderId,
    String keyId,
  ) => 'group_sender_version:$chatId:$senderId:$keyId';

  String _groupMembersStorageKey(String chatId, String senderId) =>
      'group_sender_members:$chatId:$senderId';

  Future<void> saveMessage(Message message) =>
      _messages.put('${message.chatId}:${message.id}', message.toJson());

  Future<void> removeMessage(String chatId, String messageId) async {
    await _messages.delete('$chatId:$messageId');
    await _outbox.delete(messageId);
  }

  List<Message> messagesForChat(String chatId) =>
      _messages.values
          .map((value) => Message.fromJson(Map<String, dynamic>.from(value)))
          .where(
            (message) =>
                message.chatId == chatId && !_isExpired(message.expiresAt),
          )
          .toList()
        ..sort((a, b) => a.clientTimestamp.compareTo(b.clientTimestamp));

  List<Message> allMessages() => _messages.values
      .map((value) => Message.fromJson(Map<String, dynamic>.from(value)))
      .where((message) => !_isExpired(message.expiresAt))
      .toList();

  Future<void> queueMessage(Message message) =>
      _outbox.put(message.id, message.toJson());

  List<Message> pendingMessages() => _outbox.values
      .map((value) => Message.fromJson(Map<String, dynamic>.from(value)))
      .where((message) => !_isExpired(message.expiresAt))
      .toList();

  bool _isExpired(String? value) {
    final expiresAt = value == null ? null : DateTime.tryParse(value);
    return expiresAt != null && !expiresAt.isAfter(DateTime.now());
  }

  Future<void> removePending(String id) => _outbox.delete(id);

  Future<void> markSent(Message message) async {
    await saveMessage(message.copyWith(status: 'sent'));
    await removePending(message.id);
  }

  Future<void> saveContacts(List<Contact> contacts) async {
    await _contacts.clear();
    for (final contact in contacts) {
      await _contacts.put(contact.id, contact.toJson());
    }
  }

  List<Contact> cachedContacts() => _contacts.values
      .map((value) => Contact.fromJson(Map<String, dynamic>.from(value)))
      .toList();

  Future<void> saveChats(List<Chat> chats) async {
    await _chats.clear();
    for (final chat in chats) {
      await _chats.put(chat.id, chat.toJson());
    }
  }

  List<Chat> cachedChats() => _chats.values
      .map((value) => Chat.fromJson(Map<String, dynamic>.from(value)))
      .toList();

  Future<void> queueChat(Chat chat) => _pendingChats.put(chat.id, chat.toJson());

  List<Chat> pendingChats() => _pendingChats.values
      .map((value) => Chat.fromJson(Map<String, dynamic>.from(value)))
      .toList();

  Future<void> removePendingChat(String id) => _pendingChats.delete(id);

  Future<void> clearCaches() async {
    await _contacts.clear();
    await _chats.clear();
    await _pendingChats.clear();
  }

  Future<void> clearAll() async {
    await _settings.clear();
    await _messages.clear();
    await _outbox.clear();
    await _contacts.clear();
    await _chats.clear();
    await _pendingChats.clear();
  }

  Map<String, dynamic> exportData() => {
    'contacts': _contacts.values.toList(),
    'chats': _chats.values.toList(),
    'messages': _messages.values.toList(),
    'pendingMessages': _outbox.values.toList(),
    'pendingChats': _pendingChats.values.toList(),
    'preferences': {
      'theme_mode': _settings.get('theme_mode'),
      'notifications_enabled': _settings.get('notifications_enabled'),
    },
  };

  Future<void> savePublicKey(String userId, String publicKey) =>
      _settings.put('public_key:$userId', publicKey);

  String? publicKey(String userId) =>
      _settings.get('public_key:$userId') as String?;

  Future<void> saveSafetyNumberVerified(String userId, String safetyNumber) =>
      _settings.put('safety_number:$userId', safetyNumber);

  String? safetyNumber(String userId) =>
      _settings.get('safety_number:$userId') as String?;

  Future<void> removeSafetyNumber(String userId) =>
      _settings.delete('safety_number:$userId');
}
