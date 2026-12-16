import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            title: const Text('Theme'),
            trailing: DropdownButton<ThemeMode>(
              value: state.themeMode,
              onChanged: (mode) {
                if (mode != null) state.setThemeMode(mode);
              },
              items: const [
                DropdownMenuItem(
                  value: ThemeMode.system,
                  child: Text('System'),
                ),
                DropdownMenuItem(value: ThemeMode.light, child: Text('Light')),
                DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('Message notifications'),
            value: state.notificationsEnabled,
            onChanged: (enabled) =>
                unawaited(_setNotifications(context, state, enabled)),
          ),
          _privacyTile(
            context,
            state,
            title: 'Last seen',
            setting: 'lastSeen',
            value: state.lastSeenPrivacy,
          ),
          _privacyTile(
            context,
            state,
            title: 'Profile photo',
            setting: 'profilePhoto',
            value: state.profilePhotoPrivacy,
          ),
          _privacyTile(
            context,
            state,
            title: 'Status',
            setting: 'status',
            value: state.statusPrivacy,
          ),
          SwitchListTile(
            title: const Text('Read receipts'),
            value: state.readReceiptsEnabled,
            onChanged: (enabled) => unawaited(
              _updatePrivacy(context, state, {'readReceipts': enabled}),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.block),
            title: const Text('Blocked contacts'),
            onTap: () => unawaited(_showBlockedUsers(context, state)),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('Export local data'),
            onTap: () => _showExport(context, state),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Clear local data'),
            onTap: () => _confirmClear(context, state),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Log out'),
            onTap: state.logout,
          ),
        ],
      ),
    );
  }

  Widget _privacyTile(
    BuildContext context,
    AppState state, {
    required String title,
    required String setting,
    required String value,
  }) => ListTile(
    title: Text(title),
    trailing: DropdownButton<String>(
      value: value,
      items: const [
        DropdownMenuItem(value: 'everyone', child: Text('Everyone')),
        DropdownMenuItem(value: 'contacts', child: Text('Contacts')),
        DropdownMenuItem(value: 'nobody', child: Text('Nobody')),
      ],
      onChanged: (selected) {
        if (selected != null) {
          unawaited(_updatePrivacy(context, state, {setting: selected}));
        }
      },
    ),
  );

  Future<void> _setNotifications(
    BuildContext context,
    AppState state,
    bool enabled,
  ) async {
    try {
      await state.setNotificationsEnabled(enabled);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _updatePrivacy(
    BuildContext context,
    AppState state,
    Map<String, dynamic> setting,
  ) async {
    try {
      await state.updatePrivacy(setting);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _showBlockedUsers(BuildContext context, AppState state) async {
    try {
      final blocked = (await state.getBlockedUsers())
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Blocked contacts'),
            content: SizedBox(
              width: 420,
              child: blocked.isEmpty
                  ? const Text('No blocked contacts')
                  : ListView(
                      shrinkWrap: true,
                      children: blocked.map((user) {
                        final userId = user['userId'] as String;
                        return ListTile(
                          title: Text(
                            (user['displayName'] as String?) ??
                                (user['phoneNumber'] as String?) ??
                                userId,
                          ),
                          trailing: TextButton(
                            onPressed: () async {
                              try {
                                await state.unblock(userId);
                                await state.refreshChats();
                                setDialogState(
                                  () => blocked.removeWhere(
                                    (item) => item['userId'] == userId,
                                  ),
                                );
                              } catch (error) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(error.toString())),
                                  );
                                }
                              }
                            },
                            child: const Text('Unblock'),
                          ),
                        );
                      }).toList(),
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _showExport(BuildContext context, AppState state) async {
    final data = const JsonEncoder.withIndent(
      '  ',
    ).convert(state.exportLocalData());
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Local data export'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(child: SelectableText(data)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context, AppState state) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear local data?'),
        content: const Text(
          'This removes cached messages and signs you out. Data already synced to the server is not deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear data'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await state.clearLocalData();
      if (context.mounted) Navigator.pop(context);
    }
  }
}
