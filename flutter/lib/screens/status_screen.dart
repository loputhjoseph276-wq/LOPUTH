import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/status.dart';
import '../state/app_state.dart';

class StatusScreen extends StatefulWidget {
  const StatusScreen({super.key});

  @override
  State<StatusScreen> createState() => _StatusScreenState();
}

class _StatusScreenState extends State<StatusScreen> {
  bool _loading = true;
  List<StatusItem> _statuses = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final values = await context.read<AppState>().getStatuses();
      if (mounted) {
        setState(() {
          _statuses = values;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _createStatus() async {
    final state = context.read<AppState>();
    final controller = TextEditingController();
    final content = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create text status'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 500,
          maxLines: 4,
          decoration: const InputDecoration(hintText: 'What is happening?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Post'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted) return;
    if (content == null || content.isEmpty) return;
    try {
      await state.postStatus(kind: 'text', content: content);
      await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _openStatus(StatusItem status) async {
    try {
      final state = context.read<AppState>();
      final isOwnStatus = status.userId == state.currentUser?.id;
      if (isOwnStatus) {
        final viewers = await state.getStatusViewers(status.id);
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('${status.viewCount} views'),
            content: SizedBox(
              width: 360,
              child: viewers.isEmpty
                  ? const Text('No viewers yet')
                  : ListView(
                      shrinkWrap: true,
                      children: viewers
                          .map(
                            (viewer) => ListTile(
                              leading: const Icon(Icons.person_outline),
                              title: Text((viewer as Map)['user_id'] as String),
                            ),
                          )
                          .toList(),
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        );
        return;
      }
      await state.markStatusViewed(status.id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(status.userId),
          content: Text(status.content ?? 'Media status'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Status'),
      actions: [
        IconButton(
          tooltip: 'Post status',
          onPressed: _createStatus,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              children: [
                ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.add)),
                  title: const Text('My status'),
                  subtitle: const Text('Share a text update for 24 hours'),
                  onTap: _createStatus,
                ),
                const Divider(),
                ..._statuses.map(
                  (status) => ListTile(
                    leading: CircleAvatar(
                      child: Text(status.userId.characters.first),
                    ),
                    title: Text(status.userId),
                    subtitle: Text(
                      status.content ?? 'Media status',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text('${status.viewCount} views'),
                    onTap: () => _openStatus(status),
                  ),
                ),
              ],
            ),
          ),
  );
}
