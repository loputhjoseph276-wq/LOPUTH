import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';

class ChannelScreen extends StatefulWidget {
  const ChannelScreen({super.key});

  @override
  State<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends State<ChannelScreen> {
  final _codeController = TextEditingController();
  bool _loading = false;
  List<Map<String, dynamic>> _channels = [];

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  Future<void> _search() async {
    setState(() => _loading = true);
    try {
      final channels = await context.read<AppState>().discoverChannels(
        _codeController.text.trim(),
      );
      if (mounted) {
        setState(
          () => _channels = channels
              .map((channel) => Map<String, dynamic>.from(channel as Map))
              .toList(),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createChannel() async {
    final name = TextEditingController();
    final code = TextEditingController();
    final values = await showDialog<List<String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create channel'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Channel name'),
            ),
            TextField(
              controller: code,
              maxLength: 64,
              decoration: const InputDecoration(labelText: 'Invite code'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, [name.text.trim(), code.text.trim()]),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    final channelName = name.text.trim();
    final inviteCode = code.text.trim();
    name.dispose();
    code.dispose();
    if (!mounted || values == null) return;
    if (channelName.isEmpty || inviteCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name and invite code are required')),
      );
      return;
    }
    try {
      final state = context.read<AppState>();
      await state.createChannel(channelName, inviteCode);
      await state.refreshChats();
      _codeController.text = inviteCode;
      await _search();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _toggleSubscription(Map<String, dynamic> channel) async {
    final state = context.read<AppState>();
    final role = channel['member_role'] as String?;
    final channelId = channel['id'] as String;
    try {
      if (role == 'subscriber') {
        await state.unsubscribeChannel(channelId);
      } else {
        await state.subscribeChannel(channelId);
      }
      await state.refreshChats();
      await _search();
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
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Channels'),
      actions: [
        IconButton(
          tooltip: 'Create channel',
          onPressed: _createChannel,
          icon: const Icon(Icons.add),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _codeController,
                  decoration: const InputDecoration(
                    labelText: 'Invite code (blank to discover)',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              IconButton(
                tooltip: 'Search channels',
                onPressed: _search,
                icon: const Icon(Icons.search),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text(
            'Subscribers can read; only channel admins can post. Channel message encryption and posting UI are not yet available.',
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _channels.isEmpty
              ? const Center(child: Text('No channels found'))
              : ListView(
                  children: _channels.map((channel) {
                    final role = channel['member_role'] as String?;
                    final title = channel['title'] as String? ?? 'Channel';
                    final inviteCode = channel['invite_code'] as String? ?? '';
                    return ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.campaign_outlined),
                      ),
                      title: Text(title),
                      subtitle: Text('Invite code: $inviteCode'),
                      trailing: role == 'owner' || role == 'admin'
                          ? Text(role!)
                          : TextButton(
                              onPressed: () => _toggleSubscription(channel),
                              child: Text(
                                role == 'subscriber' ? 'Unsubscribe' : 'Join',
                              ),
                            ),
                    );
                  }).toList(),
                ),
        ),
      ],
    ),
  );
}
