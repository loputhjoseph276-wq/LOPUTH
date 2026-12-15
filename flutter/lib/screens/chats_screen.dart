import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat.dart';
import '../services/auth_service.dart';
import '../services/sync_service.dart';
import '../state/app_state.dart';
import 'chat_screen.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _contacts = [];
  List<Chat> _chats = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final appState = context.read<AppState>();
      await appState.refreshContacts();
      await appState.refreshChats();
      if (!mounted) return;
      setState(() {
        _contacts = appState.contacts
            .map((contact) => contact.toJson())
            .toList();
        _chats = appState.chats;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    } finally {
      if (mounted) {
        final appState = context.read<AppState>();
        setState(() {
          _contacts = appState.contacts
              .map((contact) => contact.toJson())
              .toList();
          _chats = appState.chats;
          _loading = false;
        });
      }
    }
  }

  Future<void> _openContact(Map<String, dynamic> contact) async {
    final sync = context.read<SyncService>();
    final userId = contact['id'] as String;
    final publicKey =
        (contact['publicKey'] ?? contact['public_key']) as String?;
    if (publicKey == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Contact has not registered an encryption key')),
      );
      return;
    }

    if (sync.checkKeyChange(userId, publicKey)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Encryption key changed'),
          content: const Text(
            'This contact has a different encryption key. Verify the change before continuing.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await sync.acceptKeyChange(userId, publicKey);
    }

    if (!mounted) return;
    final appState = context.read<AppState>();
    final chatId = await appState.createChat(userId);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          chatId: chatId,
          recipientId: userId,
          recipientPublicKey: publicKey,
        ),
      ),
    );
  }

  Future<void> _openExistingChat(Chat chat) async {
    final auth = context.read<AuthService>();
    final recipient = _contacts.firstWhere(
      (contact) =>
          contact['id'] != auth.userId &&
          chat.memberIds.contains(contact['id']),
      orElse: () => {},
    );
    if (recipient.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Recipient details are unavailable')),
      );
      return;
    }
    final publicKey =
        (recipient['publicKey'] ?? recipient['public_key']) as String?;
    if (publicKey == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Contact has not registered an encryption key')),
      );
      return;
    }

    final sync = context.read<SyncService>();
    final recipientId = recipient['id'] as String;
    if (sync.checkKeyChange(recipientId, publicKey)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Encryption key changed'),
          content: const Text(
            'This contact has a different encryption key. Verify the change before continuing.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await sync.acceptKeyChange(recipientId, publicKey);
    }

    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          chatId: chat.id,
          recipientId: recipientId,
          recipientPublicKey: publicKey,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('LOPUTH'),
        actions: [
          IconButton(
            tooltip: 'Log out',
            onPressed: appState.logout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Contacts',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  ..._contacts.map(
                    (contact) => ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person)),
                      title: Text(
                        (contact['phoneNumber'] ??
                                contact['phone_number']) as String,
                      ),
                      trailing: const Icon(Icons.lock_outline),
                      onTap: () => _openContact(contact),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Chats',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  ..._chats.map(
                    (chat) => ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.chat)),
                      title: Text(chat.id),
                      subtitle: Text('${chat.memberIds.length} members'),
                      onTap: () => _openExistingChat(chat),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
