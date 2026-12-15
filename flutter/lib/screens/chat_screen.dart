import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/message.dart';
import '../services/sync_service.dart';
import '../services/auth_service.dart';
import 'security_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    required this.chatId,
    required this.recipientId,
    required this.recipientPublicKey,
    super.key,
  });

  final String chatId;
  final String recipientId;
  final String recipientPublicKey;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _text = TextEditingController();
  bool _loading = true;
  List<Message> _messages = [];
  StreamSubscription<Message>? _messageSubscription;

  @override
  void initState() {
    super.initState();
    _load();
    _messageSubscription =
        context.read<SyncService>().messageEvents.listen((message) {
      if (message.chatId == widget.chatId && mounted) {
        setState(() => _messages = context
            .read<SyncService>()
            .messagesForChat(widget.chatId));
      }
    });
  }

  Future<void> _load() async {
    final sync = context.read<SyncService>();
    try {
      await sync.syncMessages(widget.chatId);
      if (!mounted) return;
      setState(() {
        _messages = sync.messagesForChat(widget.chatId);
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _messages = sync.messagesForChat(widget.chatId);
          _loading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    }
  }

  Future<void> _send() async {
    final plaintext = _text.text.trim();
    if (plaintext.isEmpty) return;
    _text.clear();
    final sync = context.read<SyncService>();
    try {
      await sync.sendMessage(
        chatId: widget.chatId,
        recipientPublicKey: widget.recipientPublicKey,
        plaintext: plaintext,
      );
      if (mounted) {
        setState(() => _messages = sync.messagesForChat(widget.chatId));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    }
  }

  Future<void> openSecurity() async {
    final auth = context.read<AuthService>();
    final sync = context.read<SyncService>();
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SecurityScreen(
          auth: auth,
          sync: sync,
          recipientId: widget.recipientId,
          recipientPublicKey: widget.recipientPublicKey,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _messageSubscription?.cancel();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.recipientId),
        actions: [
          IconButton(
            tooltip: 'Encryption security',
            onPressed: openSecurity,
            icon: const Icon(Icons.lock_outline),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    reverse: true,
                    itemCount: _messages.length,
                    itemBuilder: (_, index) {
                      final message = _messages.reversed.elementAt(index);
                      return Align(
                        alignment: Alignment.centerRight,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: Card(
                            child: ListTile(
                              leading: const Icon(Icons.lock_outline),
                              title: Text(message.plaintext),
                              subtitle: Text(message.status),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    decoration: const InputDecoration(
                      hintText: 'Encrypted message',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _send,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
