import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/sync_service.dart';

class SecurityScreen extends StatefulWidget {
  const SecurityScreen({
    required this.auth,
    required this.sync,
    required this.recipientId,
    required this.recipientPublicKey,
    super.key,
  });

  final AuthService auth;
  final SyncService sync;
  final String recipientId;
  final String recipientPublicKey;

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  String? _safetyNumber;
  bool _verified = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ownPublicKey = await widget.auth.encryption.publicKeyBase64();
    final safetyNumber = await widget.auth.encryption.safetyNumber(
      ownPublicKey,
      widget.recipientPublicKey,
    );
    if (!mounted) return;
    setState(() {
      _safetyNumber = safetyNumber;
      _verified = widget.sync.isSafetyNumberVerified(
        widget.recipientId,
        safetyNumber,
      );
    });
  }

  Future<void> _verify() async {
    await widget.sync.markSafetyNumberVerified(
      widget.recipientId,
      _safetyNumber!,
    );
    if (!mounted) return;
    setState(() => _verified = true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Encryption security')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.lock_outline),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Messages use X25519 key exchange and AES-256-GCM.',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Text(
              'Safety number',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              _safetyNumber ?? 'Generating...',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Compare this number with your contact through a trusted channel.',
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _safetyNumber == null || _verified ? null : _verify,
              icon: Icon(_verified ? Icons.verified : Icons.verified_outlined),
              label: Text(_verified ? 'Verified' : 'Mark as verified'),
            ),
          ],
        ),
      ),
    );
  }
}
