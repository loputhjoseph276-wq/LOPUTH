import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../state/app_state.dart';

class QrDiscoveryScreen extends StatefulWidget {
  const QrDiscoveryScreen({super.key});

  @override
  State<QrDiscoveryScreen> createState() => _QrDiscoveryScreenState();
}

class _QrDiscoveryScreenState extends State<QrDiscoveryScreen> {
  bool _scanning = false;
  bool _handledScan = false;
  String? _payload;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPayload();
  }

  Future<void> _loadPayload() async {
    try {
      final payload = await context.read<AppState>().ownQrPayload();
      if (mounted) setState(() => _payload = payload);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _handleScan(BarcodeCapture capture) {
    if (_handledScan) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value == null) continue;
      try {
        final decoded = jsonDecode(value);
        if (decoded is! Map ||
            decoded['userId'] is! String ||
            decoded['publicKey'] is! String ||
            (decoded['userId'] as String).isEmpty ||
            (decoded['userId'] as String).length > 128 ||
            (decoded['publicKey'] as String).isEmpty ||
            decoded['userId'] == context.read<AppState>().currentUser?.id) {
          continue;
        }
        if (base64Decode(decoded['publicKey'] as String).length != 32) {
          continue;
        }
        _handledScan = true;
        Navigator.of(context).pop({
          'id': decoded['userId'],
          'publicKey': decoded['publicKey'],
          'phoneNumber': decoded['phoneNumber'] ?? decoded['userId'],
        });
        return;
      } on FormatException {
        continue;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('QR contact discovery'),
      actions: [
        TextButton(
          onPressed: () => setState(() => _scanning = !_scanning),
          child: Text(_scanning ? 'My QR' : 'Scan'),
        ),
      ],
    ),
    body: Center(
      child: _scanning
          ? SizedBox(
              width: 320,
              height: 320,
              child: MobileScanner(onDetect: _handleScan),
            )
          : _error != null
          ? Padding(padding: const EdgeInsets.all(24), child: Text(_error!))
          : _payload == null
          ? const CircularProgressIndicator()
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                QrImageView(data: _payload!, size: 240),
                const SizedBox(height: 16),
                const Text('Let another LOPUTH user scan this code'),
              ],
            ),
    ),
  );
}
