import 'package:flutter/foundation.dart';

import 'api_service.dart';
import 'storage_service.dart';
import 'encryption_service.dart';

class AuthService extends ChangeNotifier {
  AuthService(this._storage, {ApiService? api, EncryptionService? encryption})
      : _api = api ?? ApiService(),
        _encryption = encryption ?? EncryptionService();

  final StorageService _storage;
  final ApiService _api;
  final EncryptionService _encryption;
  String? _token;
  String? _userId;

  bool get isAuthenticated => _token != null && _userId != null;
  String? get token => _token;
  String? get userId => _userId;
  ApiService get api => _api;
  EncryptionService get encryption => _encryption;

  Future<void> restoreSession() async {
    _token = _storage.getString('auth_token');
    _userId = _storage.getString('user_id');
    _api.setToken(_token);
    notifyListeners();
  }

  Future<void> ensureKeyRegistered() async {
    if (!isAuthenticated) return;
    await _encryption.rotateIfNeeded();
    final publicKey = await _encryption.publicKeyBase64();
    await _api.registerKey(publicKey);
  }

  Future<void> sendCode(String phoneNumber) => _api.sendCode(phoneNumber);

  Future<void> verifyCode(String phoneNumber, String code) async {
    final result = await _api.verifyCode(phoneNumber, code);
    _token = result['token'] as String;
    _userId = result['userId'] as String;
    _api.setToken(_token);
    await _storage.putString('auth_token', _token!);
    await _storage.putString('user_id', _userId!);

    await ensureKeyRegistered();
    notifyListeners();
  }

  Future<void> logout() async {
    _token = null;
    _userId = null;
    _api.setToken(null);
    await _storage.remove('auth_token');
    await _storage.remove('user_id');
    notifyListeners();
  }
}
