import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiService {
  ApiService({String? baseUrl})
    : baseUrl =
          baseUrl ??
          const String.fromEnvironment(
            'API_BASE_URL',
            defaultValue: 'http://localhost:3000',
          );

  final String baseUrl;
  String? _token;

  void setToken(String? token) => _token = token;

  Future<void> sendCode(String phoneNumber) async {
    await _post('/auth/send-code', {'phoneNumber': phoneNumber});
  }

  Future<Map<String, dynamic>> verifyCode(
    String phoneNumber,
    String code,
  ) async =>
      _post('/auth/verify-code', {'phoneNumber': phoneNumber, 'code': code});

  Future<void> registerKey(String publicKey) async {
    await _post('/auth/register-key', {'publicKey': publicKey}, auth: true);
  }

  Future<List<dynamic>> getContacts() async {
    final response = await _get('/api/contacts');
    return response['contacts'] as List<dynamic>;
  }

  Future<List<dynamic>> getChats() async {
    final response = await _get('/api/chats');
    return response['chats'] as List<dynamic>;
  }

  Future<String> createChat(
    List<String> participantIds, {
    String? clientChatId,
  }) async {
    final response = await _post('/api/chats', {
      'participantIds': participantIds,
      if (clientChatId != null) 'clientChatId': clientChatId,
    }, auth: true);
    return response['chatId'] as String;
  }

  Future<List<dynamic>> getMessages(String chatId, {String? after}) async {
    final query = after == null
        ? ''
        : '?after=${Uri.encodeQueryComponent(after)}';
    final response = await _get('/api/chats/$chatId/messages$query');
    return response['messages'] as List<dynamic>;
  }

  Future<void> postMessage({
    required String id,
    required String chatId,
    required String ciphertext,
    required String nonce,
    required String mac,
    required String clientTimestamp,
    required Map<String, dynamic> metadata,
  }) async {
    await _post('/api/messages', {
      'id': id,
      'chatId': chatId,
      'ciphertext': ciphertext,
      'nonce': nonce,
      'mac': mac,
      'clientTimestamp': clientTimestamp,
      'metadata': metadata,
    }, auth: true);
  }

  Future<void> react(String messageId, String emoji) =>
      _post('/api/messages/$messageId/reactions', {'emoji': emoji}, auth: true);

  Future<void> removeReaction(String messageId, String emoji) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/api/messages/$messageId/reactions/$emoji'),
      headers: _headers(auth: true),
    );
    _decode(response);
  }

  Future<void> editMessage({
    required String messageId,
    required String ciphertext,
    required String nonce,
    required String mac,
    required Map<String, dynamic> metadata,
  }) => _post('/api/messages/$messageId/edit', {
    'ciphertext': ciphertext,
    'nonce': nonce,
    'mac': mac,
    'metadata': metadata,
  }, auth: true);

  Future<void> deleteMessage(String messageId, String scope) =>
      _post('/api/messages/$messageId/delete', {'scope': scope}, auth: true);

  Future<String> forwardMessage(String messageId, String chatId) async {
    final response = await _post('/api/messages/$messageId/forward', {
      'chatId': chatId,
    }, auth: true);
    return response['id'] as String;
  }

  Future<void> starMessage(String messageId) =>
      _post('/api/messages/$messageId/star', {}, auth: true);

  Future<void> unstarMessage(String messageId) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/api/messages/$messageId/star'),
      headers: _headers(auth: true),
    );
    _decode(response);
  }

  Future<void> pinMessage(String messageId) =>
      _post('/api/messages/$messageId/pin', {}, auth: true);

  Future<void> unpinMessage(String messageId) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/api/messages/$messageId/pin'),
      headers: _headers(auth: true),
    );
    _decode(response);
  }

  Future<void> updateChatSettings(
    String chatId,
    Map<String, dynamic> settings,
  ) => _post('/api/chats/$chatId/settings', settings, auth: true);

  Future<void> markChatRead(String chatId) =>
      _post('/api/chats/$chatId/read', {}, auth: true);

  Future<String> postMedia({
    required List<int> ciphertext,
    required String kind,
    required String fileName,
    required String mimeType,
    required String nonce,
    required String mac,
    required List<String> recipientIds,
    required Map<String, dynamic> recipientKeys,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/media'),
      headers: {
        'authorization': 'Bearer $_token',
        'content-type': 'application/octet-stream',
        'x-media-kind': kind,
        'x-file-name': fileName,
        'x-mime-type': mimeType,
        'x-media-nonce': nonce,
        'x-media-mac': mac,
        'x-recipient-ids': jsonEncode(recipientIds),
        'x-media-keys': jsonEncode(recipientKeys),
      },
      body: ciphertext,
    );
    return (_decode(response)['mediaId'] as String);
  }

  Future<Map<String, dynamic>> getMedia(String mediaId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/media/$mediaId'),
      headers: _headers(auth: true),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException('Media download failed', response.statusCode);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<String> createGroup(String name, List<String> memberIds) async {
    final response = await _post('/api/groups', {
      'name': name,
      'memberIds': memberIds,
    }, auth: true);
    return response['chatId'] as String;
  }

  Future<void> addGroupMember(String chatId, String userId) =>
      _post('/api/groups/$chatId/members', {'userId': userId}, auth: true);

  Future<void> removeGroupMember(String chatId, String userId) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/api/groups/$chatId/members/$userId'),
      headers: _headers(auth: true),
    );
    _decode(response);
  }

  Future<void> leaveGroup(String chatId) =>
      _post('/api/groups/$chatId/leave', {}, auth: true);

  Future<void> setGroupMemberRole(String chatId, String userId, String role) =>
      _put('/api/groups/$chatId/members/$userId/role', {
        'role': role,
      }, auth: true);

  Future<void> postSenderKey({
    required String chatId,
    required String recipientId,
    required String keyId,
    required String ciphertext,
    required String nonce,
    required String mac,
    required String ephemeralPublicKey,
    required int membershipVersion,
  }) => _post('/api/groups/$chatId/sender-keys', {
    'recipientId': recipientId,
    'keyId': keyId,
    'ciphertext': ciphertext,
    'nonce': nonce,
    'mac': mac,
    'ephemeralPublicKey': ephemeralPublicKey,
    'membershipVersion': membershipVersion,
  }, auth: true);

  Future<int> getGroupMembershipVersion(String chatId) async {
    final response = await _get('/api/groups/$chatId/sender-keys/state');
    return response['membershipVersion'] as int;
  }

  Future<List<dynamic>> getSenderKeys(String chatId) async {
    final response = await _get('/api/groups/$chatId/sender-keys');
    return response['keys'] as List<dynamic>;
  }

  Future<String> createChannel(String name, String inviteCode) async {
    final response = await _post('/api/channels', {
      'name': name,
      'inviteCode': inviteCode,
    }, auth: true);
    return response['chatId'] as String;
  }

  Future<void> subscribeChannel(String channelId) =>
      _post('/api/channels/$channelId/subscribe', {}, auth: true);

  Future<void> unsubscribeChannel(String channelId) =>
      _post('/api/channels/$channelId/unsubscribe', {}, auth: true);

  Future<List<dynamic>> discoverChannels(String code) async {
    final response = await _get(
      '/api/channels/discover?code=${Uri.encodeQueryComponent(code)}',
    );
    return response['channels'] as List<dynamic>;
  }

  Future<String> postStatus({
    required String kind,
    String? content,
    String? mediaId,
  }) async {
    final response = await _post('/api/statuses', {
      'kind': kind,
      'content': content,
      'mediaId': mediaId,
    }, auth: true);
    return response['id'] as String;
  }

  Future<List<dynamic>> getStatuses() async {
    final response = await _get('/api/statuses');
    return response['statuses'] as List<dynamic>;
  }

  Future<void> viewStatus(String statusId) =>
      _post('/api/statuses/$statusId/view', {}, auth: true);

  Future<List<dynamic>> getStatusViewers(String statusId) async {
    final response = await _get('/api/statuses/$statusId/viewers');
    return response['viewers'] as List<dynamic>;
  }

  Future<void> block(String userId) =>
      _post('/api/blocks/$userId', {}, auth: true);

  Future<List<dynamic>> getBlockedUsers() async {
    final response = await _get('/api/blocks');
    return response['blocks'] as List<dynamic>;
  }

  Future<void> unblock(String userId) async {
    final response = await http.delete(
      Uri.parse('$baseUrl/api/blocks/$userId'),
      headers: _headers(auth: true),
    );
    _decode(response);
  }

  Future<void> report({
    String? userId,
    String? chatId,
    required String reason,
    String? details,
  }) => _post('/api/reports', {
    'userId': userId,
    'chatId': chatId,
    'reason': reason,
    'details': details,
  }, auth: true);

  Future<void> updatePrivacy(Map<String, dynamic> settings) =>
      _post('/api/privacy', settings, auth: true);

  Future<Map<String, dynamic>> getPrivacy() async => _get('/api/privacy');

  Future<Map<String, dynamic>> createBot(String name) async =>
      _post('/api/bots', {'name': name}, auth: true);

  Future<void> botWebhook({
    required String token,
    required String chatId,
    required String eventType,
    required Map<String, dynamic> payload,
  }) => _post('/api/bots/webhook', {
    'token': token,
    'chatId': chatId,
    'eventType': eventType,
    'payload': payload,
  }, auth: true);

  Future<void> botButton({
    required String botId,
    required String chatId,
    required String buttonId,
  }) => _post('/api/bots/$botId/button', {
    'chatId': chatId,
    'buttonId': buttonId,
  }, auth: true);

  Future<Map<String, dynamic>> requestPayment({
    required String chatId,
    required String recipientId,
    required String provider,
    required int amountMinor,
  }) => _post('/api/payments/request', {
    'chatId': chatId,
    'recipientId': recipientId,
    'provider': provider,
    'amountMinor': amountMinor,
  }, auth: true);

  Future<void> logCall(Map<String, dynamic> call) =>
      _post('/api/calls/log', call, auth: true);

  Future<Map<String, dynamic>> _get(String path) async {
    final response = await http.get(
      Uri.parse('$baseUrl$path'),
      headers: _headers(auth: true),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    bool auth = false,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl$path'),
      headers: _headers(auth: auth),
      body: jsonEncode(body),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> _put(
    String path,
    Map<String, dynamic> body, {
    bool auth = false,
  }) async {
    final response = await http.put(
      Uri.parse('$baseUrl$path'),
      headers: _headers(auth: auth),
      body: jsonEncode(body),
    );
    return _decode(response);
  }

  Map<String, String> _headers({bool auth = false}) => {
    'content-type': 'application/json',
    if (auth && _token != null) 'authorization': 'Bearer $_token',
  };

  Map<String, dynamic> _decode(http.Response response) {
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        decoded['error'] as String? ?? 'Request failed',
        response.statusCode,
      );
    }
    return decoded;
  }
}

class ApiException implements Exception {
  ApiException(this.message, this.statusCode);

  final String message;
  final int statusCode;

  @override
  String toString() => message;
}
