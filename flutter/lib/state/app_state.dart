import 'dart:convert';
import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uuid/uuid.dart';

import '../models/chat.dart';
import '../models/contact.dart';
import '../models/message.dart';
import '../models/media.dart';
import '../models/payment.dart';
import '../models/status.dart';
import '../models/user.dart';
import '../services/auth_service.dart';
import '../services/bot_service.dart';
import '../services/call_service.dart';
import '../services/local_search_service.dart';
import '../services/media_service.dart';
import '../services/group_key_service.dart';
import '../services/notification_service.dart';
import '../services/payment_service.dart';
import '../services/storage_service.dart';
import '../services/story_service.dart';
import '../services/sync_service.dart';

class AppState extends ChangeNotifier {
  static const apiUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://loputh-backend-production.up.railway.app',
  );
  static const wsUrl = String.fromEnvironment(
    'WS_BASE_URL',
    defaultValue: 'wss://loputh-backend-production.up.railway.app/ws',
  );

  AppState({
    required StorageService storage,
    required AuthService auth,
    required SyncService sync,
    NotificationService? notifications,
  }) : _storage = storage,
       _auth = auth,
       _sync = sync,
       _notifications = notifications {
    _media = MediaService(auth.api, auth.encryption);
    _groupKeys = GroupKeyService(auth.api, auth.encryption, storage);
    _stories = StoryService(auth.api);
    _bots = BotService(auth.api);
    _localSearch = LocalSearchService(storage);
    _calls = CallService(sync);
  }

  final StorageService _storage;
  final AuthService _auth;
  final SyncService _sync;
  final NotificationService? _notifications;
  late final MediaService _media;
  late final GroupKeyService _groupKeys;
  late final StoryService _stories;
  late final BotService _bots;
  late final LocalSearchService _localSearch;
  late final CallService _calls;
  final Uuid _uuid = const Uuid();

  bool loading = true;
  bool online = false;
  User? currentUser;
  List<Contact> contacts = [];
  List<Chat> chats = [];
  String? lastError;
  ThemeMode themeMode = ThemeMode.system;
  bool notificationsEnabled = true;
  String lastSeenPrivacy = 'everyone';
  String profilePhotoPrivacy = 'everyone';
  String statusPrivacy = 'contacts';
  bool readReceiptsEnabled = true;
  Stream<String> get notificationChatIds =>
      _notifications?.openedChatIds ?? const Stream<String>.empty();
  Stream<Map<String, dynamic>> get incomingCallOffers => _calls.incomingOffers;
  Stream<void> get callEnded => _calls.callEnded;

  StreamSubscription<dynamic>? _connectivitySubscription;
  StreamSubscription<PresenceEvent>? _presenceSubscription;
  StreamSubscription<Map<String, dynamic>>? _eventSubscription;
  StreamSubscription<Message>? _messageSubscription;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    await _auth.restoreSession();
    themeMode = ThemeMode.values.firstWhere(
      (mode) => mode.name == _storage.getString('theme_mode'),
      orElse: () => ThemeMode.system,
    );
    notificationsEnabled =
        _storage.getString('notifications_enabled') != 'false';
    contacts = _storage.cachedContacts();
    chats = _storage.cachedChats();
    currentUser = _auth.isAuthenticated
        ? User(id: _auth.userId!, phoneNumber: '', publicKey: null)
        : null;

    _presenceSubscription = _sync.presenceEvents.listen(_handlePresence);
    _eventSubscription = _sync.events.listen(_handleEvent);
    _messageSubscription = _sync.messageEvents.listen(_handleMessage);
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
      _handleConnectivity,
    );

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

  Future<void> sendMessage({
    required String chatId,
    required String recipientPublicKey,
    required String plaintext,
    String? replyToMessageId,
    String kind = 'text',
    String? mediaId,
    String? forwardedFrom,
  }) => _sync.sendMessage(
    chatId: chatId,
    recipientPublicKey: recipientPublicKey,
    plaintext: plaintext,
    replyToMessageId: replyToMessageId,
    kind: kind,
    mediaId: mediaId,
    forwardedFrom: forwardedFrom,
  );

  Future<void> sendGroupMessage({
    required String chatId,
    required String plaintext,
    String? replyToMessageId,
  }) => _sync.sendGroupMessage(
    chatId: chatId,
    plaintext: plaintext,
    replyToMessageId: replyToMessageId,
  );

  Future<void> refreshContacts() async {
    try {
      final rawContacts = await _auth.api.getContacts();
      contacts = rawContacts
          .map(
            (value) =>
                Contact.fromJson(Map<String, dynamic>.from(value as Map)),
          )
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
          .map(
            (value) => Chat.fromJson(Map<String, dynamic>.from(value as Map)),
          )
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

  Future<void> react(String messageId, String emoji) =>
      _auth.api.react(messageId, emoji);

  Future<void> editMessage({
    required String messageId,
    required String ciphertext,
    required String nonce,
    required String mac,
    required Map<String, dynamic> metadata,
  }) => _auth.api.editMessage(
    messageId: messageId,
    ciphertext: ciphertext,
    nonce: nonce,
    mac: mac,
    metadata: metadata,
  );

  Future<void> editPlaintext({
    required String messageId,
    required String recipientPublicKey,
    required String plaintext,
  }) async {
    final envelope = await _auth.encryption.encryptForRecipient(
      recipientPublicKey,
      plaintext,
    );
    await editMessage(
      messageId: messageId,
      ciphertext: envelope.ciphertext,
      nonce: envelope.nonce,
      mac: envelope.mac,
      metadata: {'ephemeralPublicKey': envelope.ephemeralPublicKey},
    );
    final existing = _storage.allMessages().where(
      (message) => message.id == messageId,
    );
    if (existing.isNotEmpty) {
      await _storage.saveMessage(
        existing.first.copyWith(
          plaintext: plaintext,
          ciphertext: envelope.ciphertext,
          nonce: envelope.nonce,
          mac: envelope.mac,
          ephemeralPublicKey: envelope.ephemeralPublicKey,
          editedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
    }
  }

  Future<void> deleteMessage(String messageId, String scope) =>
      _auth.api.deleteMessage(messageId, scope);

  Future<void> starMessage(String messageId) =>
      _auth.api.starMessage(messageId);

  Future<void> unstarMessage(String messageId) =>
      _auth.api.unstarMessage(messageId);

  Future<void> pinMessage(String messageId) => _auth.api.pinMessage(messageId);

  Future<void> unpinMessage(String messageId) =>
      _auth.api.unpinMessage(messageId);

  Future<String> forwardMessage(String messageId, String chatId) =>
      _auth.api.forwardMessage(messageId, chatId);

  Future<void> updateChatSettings(
    String chatId,
    Map<String, dynamic> settings,
  ) => _auth.api.updateChatSettings(chatId, settings);

  Future<void> markChatRead(String chatId) => _auth.api.markChatRead(chatId);

  String draftForChat(String chatId) =>
      _storage.getString('draft:$chatId') ?? '';

  Future<void> saveDraft(String chatId, String draft) async {
    if (draft.isEmpty) {
      await _storage.remove('draft:$chatId');
    } else {
      await _storage.putString('draft:$chatId', draft);
    }
  }

  Future<String> createGroup(String name, List<String> memberIds) async {
    final chatId = await _auth.api.createGroup(name, memberIds);
    await refreshContacts();
    await refreshChats();
    await ensureGroupSenderKey(chatId);
    return chatId;
  }

  Future<String> ownQrPayload() async => jsonEncode({
    'userId': _auth.userId!,
    'publicKey': await _auth.encryption.publicKeyBase64(),
  });

  Future<void> addGroupMember(String chatId, String userId) async {
    await _auth.api.addGroupMember(chatId, userId);
    await refreshContacts();
    await refreshChats();
    await rotateGroupSenderKey(chatId);
  }

  Future<void> removeGroupMember(String chatId, String userId) async {
    await _auth.api.removeGroupMember(chatId, userId);
    await refreshChats();
    await rotateGroupSenderKey(chatId);
  }

  Future<void> leaveGroup(String chatId) async {
    await _auth.api.leaveGroup(chatId);
    chats.removeWhere((chat) => chat.id == chatId);
    await _storage.saveChats(chats);
    notifyListeners();
  }

  Future<String> ensureGroupSenderKey(
    String chatId, {
    bool refreshRemote = true,
  }) async {
    final senderId = _auth.userId!;
    if (online) {
      if (refreshRemote) await refreshChats();
      await _groupKeys.receivePending(chatId);
    }
    final keyId = _groupKeys.currentKeyId(chatId: chatId, senderId: senderId);
    final chatMatches = chats.where((chat) => chat.id == chatId);
    final chat = chatMatches.isEmpty ? null : chatMatches.first;
    if (chat == null || chat.type != 'group') {
      throw StateError('Group is not available in the local chat list.');
    }
    final currentMembers = {...chat.memberIds, senderId}.toList()..sort();
    final previousMembers = _storage.groupSenderMembers(
      chatId: chatId,
      senderId: senderId,
    );
    final remoteMembershipVersion = online
        ? await _auth.api.getGroupMembershipVersion(chatId)
        : null;
    final localMembershipVersion = keyId == null
        ? null
        : _storage.groupSenderKeyMembershipVersion(
            chatId: chatId,
            senderId: senderId,
            keyId: keyId,
          );
    final membershipVersionMatches = online
        ? localMembershipVersion == remoteMembershipVersion
        : localMembershipVersion != null;
    final membersMatch =
        previousMembers != null &&
        previousMembers.length == currentMembers.length &&
        previousMembers.asMap().entries.every(
          (entry) => entry.value == currentMembers[entry.key],
        );
    if (keyId != null &&
        membersMatch &&
        membershipVersionMatches) {
      return keyId;
    }
    if (!online) {
      throw StateError(
        'Connect to the internet to initialize or rotate group sender keys.',
      );
    }
    await refreshContacts();
    return rotateGroupSenderKey(chatId);
  }

  Future<String> rotateGroupSenderKey(String chatId) async {
    final chatMatches = chats.where((chat) => chat.id == chatId);
    final chat = chatMatches.isEmpty ? null : chatMatches.first;
    if (chat == null || chat.type != 'group') {
      throw StateError('Group is not available in the local chat list.');
    }
    final ownId = _auth.userId!;
    final memberPublicKeys = <String, String>{
      ownId: await _auth.encryption.publicKeyBase64(),
    };
    for (final memberId in chat.memberIds.where((id) => id != ownId)) {
      final matches = contacts.where((contact) => contact.id == memberId);
      if (matches.isEmpty || matches.first.publicKey == null) {
        throw StateError(
          'Group member $memberId has not registered an encryption key.',
        );
      }
      memberPublicKeys[memberId] = matches.first.publicKey!;
    }
    return _groupKeys.createAndDistribute(
      chatId: chatId,
      senderId: ownId,
      memberPublicKeys: memberPublicKeys,
    );
  }

  Future<void> setGroupMemberRole(String chatId, String userId, String role) =>
      _auth.api.setGroupMemberRole(chatId, userId, role);

  Future<String> distributeGroupSenderKey(
    String chatId,
    Map<String, String> memberPublicKeys,
  ) async {
    final members = Map<String, String>.from(memberPublicKeys);
    if (!members.containsKey(_auth.userId!)) {
      members[_auth.userId!] = await _auth.encryption.publicKeyBase64();
    }
    return _groupKeys.createAndDistribute(
      chatId: chatId,
      senderId: _auth.userId!,
      memberPublicKeys: members,
    );
  }

  Future<List<Map<String, dynamic>>> receiveGroupSenderKeys(String chatId) =>
      _groupKeys.receivePending(chatId);

  Future<String> createChannel(String name, String inviteCode) =>
      _auth.api.createChannel(name, inviteCode);

  Future<void> subscribeChannel(String channelId) =>
      _auth.api.subscribeChannel(channelId);

  Future<void> unsubscribeChannel(String channelId) =>
      _auth.api.unsubscribeChannel(channelId);

  Future<List<dynamic>> discoverChannels(String code) =>
      _auth.api.discoverChannels(code);

  Future<String> postStatus({
    required String kind,
    String? content,
    String? mediaId,
  }) => _stories.postStatus(kind: kind, content: content, mediaId: mediaId);

  Future<List<StatusItem>> getStatuses() => _stories.getStatuses();

  Future<void> markStatusViewed(String statusId) =>
      _stories.markViewed(statusId);

  Future<List<dynamic>> getStatusViewers(String statusId) =>
      _auth.api.getStatusViewers(statusId);

  Future<void> block(String userId) => _auth.api.block(userId);

  Future<void> unblock(String userId) => _auth.api.unblock(userId);

  Future<List<dynamic>> getBlockedUsers() => _auth.api.getBlockedUsers();

  Future<void> report({
    String? userId,
    String? chatId,
    required String reason,
    String? details,
  }) => _auth.api.report(
    userId: userId,
    chatId: chatId,
    reason: reason,
    details: details,
  );

  Future<void> updatePrivacy(Map<String, dynamic> settings) async {
    final nextLastSeen = settings['lastSeen'] as String? ?? lastSeenPrivacy;
    final nextProfilePhoto =
        settings['profilePhoto'] as String? ?? profilePhotoPrivacy;
    final nextStatus = settings['status'] as String? ?? statusPrivacy;
    final nextReadReceipts =
        settings['readReceipts'] as bool? ?? readReceiptsEnabled;
    await _auth.api.updatePrivacy({
      'lastSeen': nextLastSeen,
      'profilePhoto': nextProfilePhoto,
      'status': nextStatus,
      'readReceipts': nextReadReceipts,
    });
    lastSeenPrivacy = nextLastSeen;
    profilePhotoPrivacy = nextProfilePhoto;
    statusPrivacy = nextStatus;
    readReceiptsEnabled = nextReadReceipts;
    notifyListeners();
  }

  Future<Map<String, dynamic>> createBot(String name) =>
      _bots.createBot(name).then((bot) => bot.toJson());

  Future<void> botWebhook({
    required String token,
    required String chatId,
    required String eventType,
    required Map<String, dynamic> payload,
  }) => _bots.webhook(
    token: token,
    chatId: chatId,
    eventType: eventType,
    payload: payload,
  );

  Future<void> botButton({
    required String botId,
    required String chatId,
    required String buttonId,
  }) => _bots.button(botId: botId, chatId: chatId, buttonId: buttonId);

  Future<PaymentRequest> requestPayment({
    required String chatId,
    required String recipientId,
    required String provider,
    required int amountMinor,
  }) => StubPaymentAdapter(
    _auth.api,
    provider,
  ).request(chatId: chatId, recipientId: recipientId, amountMinor: amountMinor);

  Future<void> logCall(Map<String, dynamic> call) => _auth.api.logCall(call);

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    await _storage.putString('theme_mode', mode.name);
    notifyListeners();
  }

  Future<void> setNotificationsEnabled(bool enabled) async {
    notificationsEnabled = enabled;
    if (enabled) {
      await _notifications?.requestPermission();
    }
    await _storage.putString(
      'notifications_enabled',
      enabled ? 'true' : 'false',
    );
    notifyListeners();
  }

  Future<void> clearLocalData() async {
    await _sync.stop();
    await _auth.logout();
    await _storage.clearAll();
    currentUser = null;
    contacts = [];
    chats = [];
    online = false;
    notifyListeners();
  }

  Map<String, dynamic> exportLocalData() => _storage.exportData();

  Future<String> uploadMedia(
    MediaItem item,
    Map<String, String> recipientPublicKeys,
  ) async {
    final keys = Map<String, String>.from(recipientPublicKeys);
    if (!keys.containsKey(_auth.userId!)) {
      keys[_auth.userId!] = await _auth.encryption.publicKeyBase64();
    }
    return _media.upload(item, keys);
  }

  Future<List<int>> downloadMedia(String mediaId) => _media.download(mediaId);

  Future<MediaItem?> pickImage() => _media.pickImage();

  Future<MediaItem?> pickVideo() => _media.pickVideo();

  Future<MediaItem?> pickDocument() => _media.pickDocument();

  Future<String?> startVoiceNote() => _media.startVoiceNote();

  Future<String?> stopVoiceNote() => _media.stopVoiceNote();

  Future<void> playVoiceNote(String path) => _media.playVoiceNote(path);

  List<Message> searchLocal(String query) => _localSearch.search(query);

  Future<void> sendTyping(String chatId, bool typing) async {
    _sync.sendEvent({'type': 'typing', 'chatId': chatId, 'typing': typing});
  }

  Future<void> startCall(String peerUserId, bool video) =>
      _calls.startCall(peerUserId, video);

  Future<void> answerCall(Map<String, dynamic> event) =>
      _calls.answerCall(event);

  Future<void> endCall(String peerUserId) => _calls.endCall(peerUserId);

  Future<void> toggleCallMute(bool muted) => _calls.toggleMute(muted);

  Future<void> setCallSpeaker(bool enabled) => _calls.setSpeaker(enabled);

  Future<void> switchCallCamera() => _calls.switchCamera();

  RTCVideoRenderer get localCallRenderer => _calls.localRenderer;
  RTCVideoRenderer get remoteCallRenderer => _calls.remoteRenderer;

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
      await _auth.api.createChat(participantIds, clientChatId: chat.id);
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
      final settings = await _auth.api.getPrivacy();
      lastSeenPrivacy = settings['lastSeen'] as String? ?? 'everyone';
      profilePhotoPrivacy = settings['profilePhoto'] as String? ?? 'everyone';
      statusPrivacy = settings['status'] as String? ?? 'contacts';
      readReceiptsEnabled = settings['readReceipts'] as bool? ?? true;
    } catch (error) {
      lastError = error.toString();
    }
    try {
      for (final chat in chats.where((chat) => chat.type == 'group')) {
        await ensureGroupSenderKey(chat.id, refreshRemote: false);
      }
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

  void _handleMessage(Message message) {
    final appIsForeground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (notificationsEnabled &&
        !appIsForeground &&
        message.senderId != currentUser?.id) {
      final chat = chats.where((item) => item.id == message.chatId);
      final muted =
          chat.isNotEmpty &&
          chat.first.mutedUntil != null &&
          DateTime.tryParse(chat.first.mutedUntil!)?.isAfter(DateTime.now()) ==
              true;
      if (!muted) {
        final notification = _notifications?.showMessage(
          chatId: message.chatId,
          title: message.senderId,
          body: message.plaintext,
        );
        if (notification != null) unawaited(notification);
      }
    }
  }

  void _handleEvent(Map<String, dynamic> event) {
    final eventType = event['type'];
    final chatId = event['chatId'];
    if (eventType == 'sync_error' && event['message'] is String) {
      lastError = event['message'] as String;
      notifyListeners();
      return;
    }
    if (eventType == 'sender_key' &&
        chatId is String &&
        chats.any((chat) => chat.id == chatId)) {
      unawaited(_receiveGroupKeys(chatId));
    }
    if ((eventType == 'group_member_added' ||
            eventType == 'group_member_removed') &&
        chatId is String) {
      unawaited(_refreshAndRotateGroupKey(chatId));
    }
    if (event['type'] is String &&
        ((event['type'] as String).startsWith('call-') ||
            event['type'] == 'ice-candidate')) {
      unawaited(_calls.handleEvent(event));
    }
    notifyListeners();
  }

  Future<void> _receiveGroupKeys(String chatId) async {
    try {
      await _groupKeys.receivePending(chatId);
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
    }
  }

  Future<void> _refreshAndRotateGroupKey(String chatId) async {
    try {
      await refreshContacts();
      await refreshChats();
      if (chats.any((chat) => chat.id == chatId && chat.type == 'group')) {
        await rotateGroupSenderKey(chatId);
      }
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
    }
  }

  Future<void> disposeState() async {
    await _connectivitySubscription?.cancel();
    await _presenceSubscription?.cancel();
    await _eventSubscription?.cancel();
    await _messageSubscription?.cancel();
    await _calls.dispose();
    await _sync.stop();
    await _notifications?.dispose();
  }

  @override
  void dispose() {
    unawaited(disposeState());
    super.dispose();
  }
}
