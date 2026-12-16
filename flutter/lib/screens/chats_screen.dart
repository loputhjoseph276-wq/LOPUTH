import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/chat.dart';
import '../services/auth_service.dart';
import '../services/sync_service.dart';
import '../state/app_state.dart';
import 'chat_screen.dart';
import 'settings_screen.dart';
import 'status_screen.dart';
import 'qr_discovery_screen.dart';
import 'channel_screen.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _contacts = [];
  List<Chat> _chats = [];
  Set<String> _statusUserIds = {};
  String _query = '';
  StreamSubscription<String>? _notificationSubscription;
  StreamSubscription<Map<String, dynamic>>? _incomingCallSubscription;

  @override
  void initState() {
    super.initState();
    _load();
    _notificationSubscription = context
        .read<AppState>()
        .notificationChatIds
        .listen((chatId) {
          unawaited(_openNotifiedChat(chatId));
        });
    _incomingCallSubscription = context
        .read<AppState>()
        .incomingCallOffers
        .listen((event) {
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            unawaited(_handleListIncomingCall(event));
          }
        });
  }

  Future<void> _handleListIncomingCall(Map<String, dynamic> event) async {
    final callerId = event['fromUserId'] as String?;
    if (callerId == null || !mounted) return;
    var contact = _contacts.where((item) => item['id'] == callerId);
    if (contact.isEmpty) {
      try {
        await context.read<AppState>().refreshContacts();
        if (!mounted) return;
        _contacts = context
            .read<AppState>()
            .contacts
            .map((item) => item.toJson())
            .toList();
        contact = _contacts.where((item) => item['id'] == callerId);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(error.toString())));
        }
        return;
      }
    }
    if (contact.isEmpty) return;
    final recipient = contact.first;
    final publicKey =
        (recipient['publicKey'] ?? recipient['public_key']) as String? ?? '';
    final state = context.read<AppState>();
    late final String chatId;
    try {
      chatId = await state.createChat(callerId);
      if (!mounted) return;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
      return;
    }
    final video = event['kind'] == 'video';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(video ? 'Incoming video call' : 'Incoming voice call'),
        content: Text('Call from ${recipient['phoneNumber'] ?? callerId}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Answer'),
          ),
        ],
      ),
    );
    if (accepted != true) {
      if (accepted == false) {
        try {
          await state.endCall(callerId);
          await state.logCall({
            'chatId': chatId,
            'kind': video ? 'video' : 'voice',
            'status': 'missed',
            'durationSeconds': 0,
          });
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(error.toString())));
          }
        }
      }
      return;
    }
    if (!mounted) return;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chatId: chatId,
            recipientId: callerId,
            recipientPublicKey: publicKey,
            initialCallEvent: event,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _openNotifiedChat(String chatId) async {
    var match = _chats.where((chat) => chat.id == chatId);
    if (match.isEmpty) {
      await _load();
      match = _chats.where((chat) => chat.id == chatId);
    }
    if (mounted && match.isNotEmpty) {
      await _openExistingChat(match.first);
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _statusUserIds = {};
    try {
      final appState = context.read<AppState>();
      await appState.refreshContacts();
      await appState.refreshChats();
      try {
        final statuses = await appState.getStatuses();
        _statusUserIds = statuses.map((status) => status.userId).toSet();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
      if (!mounted) return;
      setState(() {
        _contacts = appState.contacts
            .map((contact) => contact.toJson())
            .toList();
        _chats = appState.chats;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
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

  Widget _contactAvatar(String userId) {
    final avatar = const CircleAvatar(child: Icon(Icons.person));
    if (!_statusUserIds.contains(userId)) return avatar;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).colorScheme.tertiary,
          width: 2,
        ),
      ),
      child: avatar,
    );
  }

  Future<void> _openContact(Map<String, dynamic> contact) async {
    final sync = context.read<SyncService>();
    final userId = contact['id'] as String;
    final publicKey =
        (contact['publicKey'] ?? contact['public_key']) as String?;
    if (publicKey == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Contact has not registered an encryption key'),
        ),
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
    if (chat.type == 'channel') {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ChannelScreen()),
      );
      return;
    }
    if (chat.type == 'group') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chatId: chat.id,
            recipientId: '',
            recipientPublicKey: '',
            isGroup: true,
          ),
        ),
      );
      return;
    }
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
        const SnackBar(
          content: Text('Contact has not registered an encryption key'),
        ),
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

  Future<void> _createGroup() async {
    final nameController = TextEditingController();
    final selected = <String>{};
    final group = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Create group'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  onChanged: (_) => setDialogState(() {}),
                  decoration: const InputDecoration(labelText: 'Group name'),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: _contacts
                        .where(
                          (contact) =>
                              (contact['publicKey'] ?? contact['public_key'])
                                  is String,
                        )
                        .map((contact) {
                          final id = contact['id'] as String;
                          return CheckboxListTile(
                            title: Text(
                              (contact['displayName'] ??
                                      contact['phoneNumber'] ??
                                      contact['phone_number'] ??
                                      id)
                                  .toString(),
                            ),
                            value: selected.contains(id),
                            onChanged: (checked) => setDialogState(() {
                              if (checked == true) {
                                selected.add(id);
                              } else {
                                selected.remove(id);
                              }
                            }),
                          );
                        })
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selected.isEmpty || nameController.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, {
                      'name': nameController.text.trim(),
                      'members': selected.toList(),
                    }),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    nameController.dispose();
    if (group == null || !mounted) return;
    try {
      final state = context.read<AppState>();
      final chatId = await state.createGroup(
        group['name'] as String,
        List<String>.from(group['members'] as List),
      );
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chatId: chatId,
            recipientId: '',
            recipientPublicKey: '',
            isGroup: true,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  @override
  void dispose() {
    _notificationSubscription?.cancel();
    _incomingCallSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('LOPUTH'),
        actions: [
          IconButton(
            tooltip: 'Create group',
            onPressed: _createGroup,
            icon: const Icon(Icons.group_add),
          ),
          IconButton(
            tooltip: 'Channels',
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const ChannelScreen())),
            icon: const Icon(Icons.campaign_outlined),
          ),
          IconButton(
            tooltip: 'QR contact discovery',
            onPressed: () async {
              final contact = await Navigator.of(context)
                  .push<Map<String, dynamic>>(
                    MaterialPageRoute(
                      builder: (_) => const QrDiscoveryScreen(),
                    ),
                  );
              if (contact != null && mounted) await _openContact(contact);
            },
            icon: const Icon(Icons.qr_code),
          ),
          IconButton(
            tooltip: 'Status',
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const StatusScreen())),
            icon: const Icon(Icons.circle_outlined),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
            icon: const Icon(Icons.settings),
          ),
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
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search contacts and chats',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) => setState(() => _query = value),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Contacts',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  ..._contacts
                      .where((contact) {
                        final query = _query.toLowerCase();
                        return query.isEmpty ||
                            (contact['phoneNumber'] ??
                                    contact['phone_number'] ??
                                    '')
                                .toString()
                                .toLowerCase()
                                .contains(query) ||
                            (contact['displayName'] ?? '')
                                .toString()
                                .toLowerCase()
                                .contains(query) ||
                            (contact['username'] ?? '')
                                .toString()
                                .toLowerCase()
                                .contains(query);
                      })
                      .map(
                        (contact) => ListTile(
                          leading: _contactAvatar(contact['id'] as String),
                          title: Text(
                            (contact['phoneNumber'] ?? contact['phone_number'])
                                as String,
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
                  ...appState.chats
                      .where((chat) {
                        final query = _query.toLowerCase();
                        return query.isEmpty ||
                            (chat.title ?? chat.id).toLowerCase().contains(
                              query,
                            );
                      })
                      .map(
                        (chat) => ListTile(
                          leading: const CircleAvatar(child: Icon(Icons.chat)),
                          title: Text(chat.title ?? chat.id),
                          subtitle: Text('${chat.memberIds.length} members'),
                          trailing: chat.unreadCount > 0
                              ? CircleAvatar(
                                  radius: 12,
                                  child: Text(
                                    chat.unreadCount.toString(),
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                )
                              : null,
                          onTap: () => _openExistingChat(chat),
                        ),
                      ),
                ],
              ),
            ),
    );
  }
}
