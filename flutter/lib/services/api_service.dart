import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiService {
  ApiService({String? baseUrl})
      : baseUrl = baseUrl ??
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
      _post('/auth/verify-code', {
        'phoneNumber': phoneNumber,
        'code': code,
      });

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
    final response =
        await _post(
      '/api/chats',
      {
        'participantIds': participantIds,
        if (clientChatId != null) 'clientChatId': clientChatId,
      },
      auth: true,
    );
    return response['chatId'] as String;
  }

  Future<List<dynamic>> getMessages(String chatId, {String? after}) async {
    final query = after == null ? '' : '?after=${Uri.encodeQueryComponent(after)}';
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
    await _post(
      '/api/messages',
      {
        'id': id,
        'chatId': chatId,
        'ciphertext': ciphertext,
        'nonce': nonce,
        'mac': mac,
        'clientTimestamp': clientTimestamp,
        'metadata': metadata,
      },
      auth: true,
    );
  }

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
