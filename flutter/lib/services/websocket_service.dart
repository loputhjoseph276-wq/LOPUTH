import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

class WebSocketService {
  WebSocketChannel? _channel;
  final _controller = StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get messages => _controller.stream;

  void send(Map<String, dynamic> event) {
    _channel?.sink.add(jsonEncode(event));
  }

  void connect(String baseUrl, String token, {String? wsUrl}) {
    if (wsUrl != null && wsUrl.isNotEmpty) {
      final uri = Uri.parse(wsUrl).replace(queryParameters: {'token': token});
      _channel = WebSocketChannel.connect(uri);
      _subscribe();
      return;
    }

    final uri = Uri.parse(baseUrl);
    final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = Uri(
      scheme: wsScheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '/ws',
      queryParameters: {'token': token},
    );
    _channel = WebSocketChannel.connect(wsUri);
    _subscribe();
  }

  void _subscribe() {
    _channel!.stream.listen((event) {
      final decoded = jsonDecode(event as String) as Map<String, dynamic>;
      _controller.add(decoded);
    }, onError: _controller.addError);
  }

  Future<void> disconnect() async {
    await _channel?.sink.close();
    _channel = null;
  }

  Future<void> dispose() async {
    await disconnect();
    await _controller.close();
  }
}
