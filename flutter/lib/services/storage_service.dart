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

  Future<void> putString(String key, String value) =>
      _settings.put(key, value);

  Future<void> remove(String key) => _settings.delete(key);

  Future<void> saveMessage(Message message) =>
      _messages.put('${message.chatId}:${message.id}', message.toJson());

  List<Message> messagesForChat(String chatId) => _messages.values
      .map((value) => Message.fromJson(Map<String, dynamic>.from(value)))
      .where((message) => message.chatId == chatId)
      .toList()
    ..sort((a, b) => a.clientTimestamp.compareTo(b.clientTimestamp));

  Future<void> queueMessage(Message message) =>
      _outbox.put(message.id, message.toJson());

  List<Message> pendingMessages() => _outbox.values
      .map((value) => Message.fromJson(Map<String, dynamic>.from(value)))
      .toList();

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
      await _chats.put(chat.id, {
        'id': chat.id,
        'memberIds': chat.memberIds,
        'created_at': chat.createdAt,
      });
    }
  }

  List<Chat> cachedChats() => _chats.values
      .map((value) => Chat.fromJson(Map<String, dynamic>.from(value)))
      .toList();

  Future<void> queueChat(Chat chat) =>
      _pendingChats.put(chat.id, {
        'id': chat.id,
        'memberIds': chat.memberIds,
        'created_at': chat.createdAt,
      });

  List<Chat> pendingChats() => _pendingChats.values
      .map((value) => Chat.fromJson(Map<String, dynamic>.from(value)))
      .toList();

  Future<void> removePendingChat(String id) => _pendingChats.delete(id);

  Future<void> clearCaches() async {
    await _contacts.clear();
    await _chats.clear();
    await _pendingChats.clear();
  }

  Future<void> savePublicKey(String userId, String publicKey) =>
      _settings.put('public_key:$userId', publicKey);

  String? publicKey(String userId) =>
      _settings.get('public_key:$userId') as String?;

  Future<void> saveSafetyNumberVerified(
    String userId,
    String safetyNumber,
  ) =>
      _settings.put('safety_number:$userId', safetyNumber);

  String? safetyNumber(String userId) =>
      _settings.get('safety_number:$userId') as String?;

  Future<void> removeSafetyNumber(String userId) =>
      _settings.delete('safety_number:$userId');
}
