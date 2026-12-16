import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../models/media.dart';
import '../models/message.dart';
import '../services/auth_service.dart';
import '../services/sync_service.dart';
import '../state/app_state.dart';
import 'security_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    required this.chatId,
    required this.recipientId,
    required this.recipientPublicKey,
    this.isGroup = false,
    this.initialCallEvent,
    super.key,
  });

  final String chatId;
  final String recipientId;
  final String recipientPublicKey;
  final bool isGroup;
  final Map<String, dynamic>? initialCallEvent;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _text = TextEditingController();
  bool _loading = true;
  bool _recording = false;
  bool _callMuted = false;
  bool _callSpeaker = false;
  bool _peerTyping = false;
  String? _activeCallKind;
  DateTime? _callStartedAt;
  List<Message> _messages = [];
  final Set<String> _selectedMessageIds = {};
  Message? _replyTo;
  Timer? _typingTimer;
  Timer? _typingDebounce;
  Timer? _draftTimer;
  StreamSubscription<Message>? _messageSubscription;
  StreamSubscription<Map<String, dynamic>>? _callSubscription;
  StreamSubscription<void>? _callEndedSubscription;
  StreamSubscription<Map<String, dynamic>>? _eventSubscription;

  @override
  void initState() {
    super.initState();
    _text.text = context.read<AppState>().draftForChat(widget.chatId);
    _text.addListener(_onComposerChanged);
    _load();
    _messageSubscription = context.read<SyncService>().messageEvents.listen((
      message,
    ) {
      if (message.chatId == widget.chatId && mounted) {
        setState(
          () => _messages = context.read<SyncService>().messagesForChat(
            widget.chatId,
          ),
        );
      }
    });
    if (widget.initialCallEvent != null) {
      unawaited(_answerIncomingCall(widget.initialCallEvent!));
    } else {
      _callSubscription = context.read<AppState>().incomingCallOffers.listen((
        event,
      ) {
        unawaited(_handleIncomingCall(event));
      });
    }
    _callEndedSubscription = context.read<AppState>().callEnded.listen((_) {
      if (!mounted || _activeCallKind == null) return;
      final startedAt = _callStartedAt;
      final kind = _activeCallKind;
      setState(() {
        _activeCallKind = null;
        _callStartedAt = null;
        _callMuted = false;
        _callSpeaker = false;
      });
      unawaited(
        context.read<AppState>().logCall({
          'chatId': widget.chatId,
          'kind': kind,
          'status': 'completed',
          'durationSeconds': startedAt == null
              ? 0
              : DateTime.now().difference(startedAt).inSeconds,
        }),
      );
    });
    final sync = context.read<SyncService>();
    final userId = context.read<AuthService>().userId;
    _eventSubscription = sync.events.listen((event) {
      if (event['chatId'] != widget.chatId || !mounted) return;
      if (event['type'] == 'typing') {
        setState(
          () => _peerTyping =
              event['typing'] == true && event['userId'] != userId,
        );
      } else {
        setState(() => _messages = sync.messagesForChat(widget.chatId));
      }
    });
  }

  Future<void> _handleIncomingCall(Map<String, dynamic> event) async {
    if (event['fromUserId'] != widget.recipientId || !mounted) return;
    final state = context.read<AppState>();
    final video = event['kind'] == 'video';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(video ? 'Incoming video call' : 'Incoming voice call'),
        content: Text('Call from ${widget.recipientId}?'),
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
        await state.endCall(widget.recipientId);
      }
      return;
    }
    await _answerIncomingCall(event);
  }

  Future<void> _answerIncomingCall(Map<String, dynamic> event) async {
    if (!mounted) return;
    final state = context.read<AppState>();
    final video = event['kind'] == 'video';
    try {
      await state.answerCall(event);
      if (mounted) {
        setState(() {
          _activeCallKind = video ? 'video' : 'voice';
          _callStartedAt = DateTime.now();
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _startCall(bool video) async {
    final state = context.read<AppState>();
    try {
      await state.startCall(widget.recipientId, video);
      if (mounted) {
        setState(() {
          _activeCallKind = video ? 'video' : 'voice';
          _callStartedAt = DateTime.now();
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _endCall() async {
    final state = context.read<AppState>();
    final kind = _activeCallKind;
    final startedAt = _callStartedAt;
    try {
      await state.endCall(widget.recipientId);
      if (kind != null) {
        await state.logCall({
          'chatId': widget.chatId,
          'kind': kind,
          'status': 'completed',
          'durationSeconds': startedAt == null
              ? 0
              : DateTime.now().difference(startedAt).inSeconds,
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
      return;
    }
    if (mounted) {
      setState(() {
        _activeCallKind = null;
        _callStartedAt = null;
        _callMuted = false;
      });
    }
  }

  Future<void> _toggleMute() async {
    final state = context.read<AppState>();
    final muted = !_callMuted;
    await state.toggleCallMute(muted);
    if (mounted) setState(() => _callMuted = muted);
  }

  Future<void> _toggleSpeaker() async {
    final enabled = !_callSpeaker;
    await context.read<AppState>().setCallSpeaker(enabled);
    if (mounted) setState(() => _callSpeaker = enabled);
  }

  Future<void> _setDisappearingTimer(int seconds) async {
    final state = context.read<AppState>();
    try {
      await state.updateChatSettings(widget.chatId, {
        'disappearingSeconds': seconds,
      });
      await state.refreshChats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              seconds == 0
                  ? 'Disappearing messages turned off'
                  : 'Disappearing messages timer updated',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _blockRecipient() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Block this contact?'),
        content: const Text(
          'They will no longer be able to contact you through this chat.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Block'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final state = context.read<AppState>();
      await state.block(widget.recipientId);
      await state.refreshChats();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _reportRecipient() async {
    final controller = TextEditingController();
    final details = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Report contact'),
        content: TextField(
          controller: controller,
          maxLength: 1000,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'Describe the issue',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Submit report'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (details == null || details.isEmpty || !mounted) return;
    try {
      await context.read<AppState>().report(
        userId: widget.recipientId,
        chatId: widget.chatId,
        reason: 'user_report',
        details: details,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Report submitted')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _load() async {
    final sync = context.read<SyncService>();
    final appState = context.read<AppState>();
    try {
      if (widget.isGroup) {
        await appState.ensureGroupSenderKey(widget.chatId);
      }
      await sync.syncMessages(widget.chatId);
      await appState.markChatRead(widget.chatId);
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  void _onComposerChanged() {
    final state = context.read<AppState>();
    _draftTimer?.cancel();
    _draftTimer = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(state.saveDraft(widget.chatId, _text.text)),
    );
    _typingDebounce?.cancel();
    final typing = _text.text.isNotEmpty;
    _typingDebounce = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(state.sendTyping(widget.chatId, typing)),
    );
    _typingTimer?.cancel();
    if (typing) {
      _typingTimer = Timer(
        const Duration(seconds: 2),
        () => unawaited(state.sendTyping(widget.chatId, false)),
      );
    }
  }

  Future<void> _send() async {
    final plaintext = _text.text.trim();
    if (plaintext.isEmpty) return;
    final reply = _replyTo;
    _text.clear();
    setState(() => _replyTo = null);
    final state = context.read<AppState>();
    try {
      if (widget.isGroup) {
        await state.sendGroupMessage(
          chatId: widget.chatId,
          plaintext: plaintext,
          replyToMessageId: reply?.id,
        );
      } else {
        await state.sendMessage(
          chatId: widget.chatId,
          recipientPublicKey: widget.recipientPublicKey,
          plaintext: plaintext,
          replyToMessageId: reply?.id,
        );
      }
      await state.saveDraft(widget.chatId, '');
      await state.sendTyping(widget.chatId, false);
      if (mounted) {
        setState(
          () => _messages = context.read<SyncService>().messagesForChat(
            widget.chatId,
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _showActions(Message message) async {
    if (_selectedMessageIds.isNotEmpty) {
      setState(() {
        if (!_selectedMessageIds.add(message.id)) {
          _selectedMessageIds.remove(message.id);
        }
      });
      return;
    }

    final isMine = message.senderId == context.read<AuthService>().userId;
    final selection = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            _action('Reply', 'reply', Icons.reply),
            _action('React', 'react', Icons.add_reaction_outlined),
            _action('Select', 'select', Icons.check_box_outlined),
            _action('Copy', 'copy', Icons.copy),
            if (isMine && !widget.isGroup) _action('Edit', 'edit', Icons.edit),
            if (message.kind == 'text' && !widget.isGroup)
              _action('Forward', 'forward', Icons.forward),
            _action('Star', 'star', Icons.star_outline),
            _action('Pin', 'pin', Icons.push_pin_outlined),
            _action('Delete for me', 'delete_me', Icons.delete_outline),
            if (isMine &&
                DateTime.now().difference(
                      DateTime.tryParse(message.clientTimestamp) ??
                          DateTime.now(),
                    ) <
                    const Duration(minutes: 15))
              _action('Delete for everyone', 'delete_everyone', Icons.delete),
          ],
        ),
      ),
    );
    if (!mounted || selection == null) return;
    await _performAction(selection, message);
  }

  ListTile _action(String title, String value, IconData icon) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    onTap: () => Navigator.pop(context, value),
  );

  Future<void> _performAction(String action, Message message) async {
    final state = context.read<AppState>();
    final sync = context.read<SyncService>();
    try {
      switch (action) {
        case 'reply':
          setState(() => _replyTo = message);
          break;
        case 'select':
          setState(() => _selectedMessageIds.add(message.id));
          break;
        case 'react':
          final emoji = await showModalBottomSheet<String>(
            context: context,
            builder: (context) => Wrap(
              children: ['👍', '❤️', '😂', '😮', '😢', '🙏']
                  .map(
                    (value) => IconButton(
                      onPressed: () => Navigator.pop(context, value),
                      icon: Text(value, style: const TextStyle(fontSize: 24)),
                    ),
                  )
                  .toList(),
            ),
          );
          if (emoji == null) return;
          await state.react(message.id, emoji);
          final reactions = Map<String, dynamic>.from(message.reactions);
          reactions[emoji] = (reactions[emoji] as int? ?? 0) + 1;
          await _saveMessage(message.copyWith(reactions: reactions));
          break;
        case 'copy':
          await Clipboard.setData(ClipboardData(text: message.plaintext));
          break;
        case 'edit':
          final edited = await _editDialog(message.plaintext);
          if (edited == null || edited.trim().isEmpty) return;
          await state.editPlaintext(
            messageId: message.id,
            recipientPublicKey: widget.recipientPublicKey,
            plaintext: edited.trim(),
          );
          await _reloadLocal();
          break;
        case 'forward':
          await _forwardText(message);
          break;
        case 'star':
          await state.starMessage(message.id);
          await _saveMessage(message.copyWith(starred: true));
          break;
        case 'pin':
          await state.pinMessage(message.id);
          await _saveMessage(message.copyWith(pinned: true));
          break;
        case 'delete_me':
          await state.deleteMessage(message.id, 'me');
          await sync.removeLocalMessage(widget.chatId, message.id);
          await _reloadLocal();
          break;
        case 'delete_everyone':
          await state.deleteMessage(message.id, 'everyone');
          await _saveMessage(
            message.copyWith(
              plaintext: 'This message was deleted',
              deletedForEveryoneAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
          await _reloadLocal();
          break;
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<String?> _editDialog(String original) async {
    final controller = TextEditingController(text: original);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit message'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 5,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    return value;
  }

  Future<void> _forwardText(Message message) async {
    final state = context.read<AppState>();
    final auth = context.read<AuthService>();
    final candidates = state.chats.where(
      (chat) => chat.id != widget.chatId && chat.type == 'direct',
    );
    if (candidates.isEmpty) {
      throw StateError('Create another direct chat before forwarding.');
    }
    final selectedChatId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Forward to'),
        children: candidates
            .map(
              (chat) => SimpleDialogOption(
                onPressed: () => Navigator.pop(context, chat.id),
                child: Text(chat.title ?? chat.id),
              ),
            )
            .toList(),
      ),
    );
    if (selectedChatId == null) return;
    final chat = candidates.firstWhere((item) => item.id == selectedChatId);
    final recipientId = chat.memberIds.firstWhere(
      (memberId) => memberId != auth.userId,
    );
    final recipient = state.contacts.firstWhere(
      (contact) => contact.id == recipientId,
      orElse: () => throw StateError('Recipient details are unavailable.'),
    );
    final publicKey = recipient.publicKey;
    if (publicKey == null) {
      throw StateError('Recipient has not registered an encryption key.');
    }
    await state.sendMessage(
      chatId: chat.id,
      recipientPublicKey: publicKey,
      plaintext: message.plaintext,
      kind: 'text',
      forwardedFrom: message.id,
    );
  }

  Future<void> _saveMessage(Message message) =>
      context.read<SyncService>().saveLocalMessage(message);

  Future<void> _reloadLocal() async {
    if (!mounted) return;
    setState(() {
      _messages = context.read<SyncService>().messagesForChat(widget.chatId);
    });
  }

  Future<void> _attach() async {
    final state = context.read<AppState>();
    final kind = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            _action('Photo', 'image', Icons.image_outlined),
            _action('Video', 'video', Icons.video_file_outlined),
            _action('Document', 'document', Icons.attach_file),
          ],
        ),
      ),
    );
    if (kind == null) return;
    try {
      final item = switch (kind) {
        'image' => await state.pickImage(),
        'video' => await state.pickVideo(),
        _ => await state.pickDocument(),
      };
      if (item != null) await _sendMedia(item);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _sendMedia(MediaItem item) async {
    final state = context.read<AppState>();
    final mediaId = await state.uploadMedia(item, {
      widget.recipientId: widget.recipientPublicKey,
    });
    await state.sendMessage(
      chatId: widget.chatId,
      recipientPublicKey: widget.recipientPublicKey,
      plaintext: item.fileName,
      kind: item.kind,
      mediaId: mediaId,
      replyToMessageId: _replyTo?.id,
    );
    if (mounted) {
      setState(() {
        _replyTo = null;
        _messages = context.read<SyncService>().messagesForChat(widget.chatId);
      });
    }
  }

  Future<void> _toggleVoiceNote() async {
    final state = context.read<AppState>();
    try {
      if (!_recording) {
        await state.startVoiceNote();
        setState(() => _recording = true);
        return;
      }
      final path = await state.stopVoiceNote();
      setState(() => _recording = false);
      if (path == null) return;
      await _sendMedia(
        MediaItem(
          id: '',
          kind: 'voice',
          fileName: 'voice-note.m4a',
          mimeType: 'audio/mp4',
          localPath: path,
          ciphertext: null,
          nonce: null,
          mac: null,
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _recording = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _openMedia(Message message) async {
    if (message.mediaId == null) return;
    final state = context.read<AppState>();
    try {
      final bytes = await state.downloadMedia(message.mediaId!);
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/${message.mediaId}';
      final outputPath = '$path${message.kind == 'voice' ? '.m4a' : ''}';
      await File(outputPath).writeAsBytes(bytes, flush: true);
      if (message.kind == 'voice') {
        await state.playVoiceNote(outputPath);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded ${message.plaintext}')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _deleteSelected() async {
    final ids = _selectedMessageIds.toList();
    final state = context.read<AppState>();
    final sync = context.read<SyncService>();
    for (final id in ids) {
      await state.deleteMessage(id, 'me');
      await sync.removeLocalMessage(widget.chatId, id);
    }
    if (mounted) {
      setState(() {
        _selectedMessageIds.clear();
        _messages = sync.messagesForChat(widget.chatId);
      });
    }
  }

  Future<void> openSecurity() async {
    final auth = context.read<AuthService>();
    final sync = context.read<SyncService>();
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
    _typingTimer?.cancel();
    _typingDebounce?.cancel();
    _draftTimer?.cancel();
    _messageSubscription?.cancel();
    _callSubscription?.cancel();
    _callEndedSubscription?.cancel();
    _eventSubscription?.cancel();
    _text.removeListener(_onComposerChanged);
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedMessageIds.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: selected
            ? Text('${_selectedMessageIds.length} selected')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.isGroup ? 'Group chat' : widget.recipientId),
                  if (_peerTyping)
                    const Text('typing...', style: TextStyle(fontSize: 12)),
                ],
              ),
        leading: selected
            ? IconButton(
                onPressed: () => setState(_selectedMessageIds.clear),
                icon: const Icon(Icons.close),
              )
            : null,
        actions: [
          if (selected)
            IconButton(
              tooltip: 'Delete for me',
              onPressed: _deleteSelected,
              icon: const Icon(Icons.delete_outline),
            )
          else if (_activeCallKind != null) ...[
            IconButton(
              tooltip: _callMuted ? 'Unmute' : 'Mute',
              onPressed: _toggleMute,
              icon: Icon(_callMuted ? Icons.mic_off : Icons.mic),
            ),
            IconButton(
              tooltip: _callSpeaker ? 'Use earpiece' : 'Use speaker',
              onPressed: _toggleSpeaker,
              icon: Icon(_callSpeaker ? Icons.volume_up : Icons.hearing),
            ),
            if (_activeCallKind == 'video')
              IconButton(
                tooltip: 'Flip camera',
                onPressed: context.read<AppState>().switchCallCamera,
                icon: const Icon(Icons.flip_camera_android),
              ),
            IconButton(
              tooltip: 'End call',
              onPressed: _endCall,
              icon: const Icon(Icons.call_end, color: Colors.red),
            ),
          ] else if (!widget.isGroup) ...[
            IconButton(
              tooltip: 'Voice call',
              onPressed: () => _startCall(false),
              icon: const Icon(Icons.call),
            ),
            IconButton(
              tooltip: 'Video call',
              onPressed: () => _startCall(true),
              icon: const Icon(Icons.videocam_outlined),
            ),
            IconButton(
              tooltip: 'Encryption security',
              onPressed: openSecurity,
              icon: const Icon(Icons.lock_outline),
            ),
          ],
          if (!selected)
            PopupMenuButton<int>(
              tooltip: 'Disappearing messages',
              onSelected: (seconds) => unawaited(
                _setDisappearingTimer(seconds),
              ),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 0, child: Text('Timer off')),
                PopupMenuItem(
                  value: 86400,
                  child: Text('24 hours'),
                ),
                PopupMenuItem(
                  value: 604800,
                  child: Text('7 days'),
                ),
                PopupMenuItem(
                  value: 7776000,
                  child: Text('90 days'),
                ),
              ],
              icon: const Icon(Icons.timer_outlined),
            ),
          if (!selected && !widget.isGroup && _activeCallKind == null)
            PopupMenuButton<String>(
              tooltip: 'Contact actions',
              onSelected: (action) {
                if (action == 'block') {
                  unawaited(_blockRecipient());
                } else {
                  unawaited(_reportRecipient());
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'block', child: Text('Block contact')),
                PopupMenuItem(value: 'report', child: Text('Report contact')),
              ],
              icon: const Icon(Icons.more_vert),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_activeCallKind != null) _buildActiveCall(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    reverse: true,
                    itemCount: _messages.length,
                    itemBuilder: (_, index) {
                      final message = _messages.reversed.elementAt(index);
                      final quoted = _messages.where(
                        (item) => item.id == message.replyToMessageId,
                      );
                      final isMine =
                          message.senderId ==
                          context.read<AuthService>().userId;
                      return Align(
                        alignment: isMine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: GestureDetector(
                            onLongPress: () {
                              _showActions(message);
                            },
                            onTap: () {
                              if (_selectedMessageIds.isNotEmpty) {
                                setState(() {
                                  if (!_selectedMessageIds.add(message.id)) {
                                    _selectedMessageIds.remove(message.id);
                                  }
                                });
                              } else if (message.mediaId != null) {
                                _openMedia(message);
                              }
                            },
                            child: Card(
                              color: _selectedMessageIds.contains(message.id)
                                  ? Theme.of(
                                      context,
                                    ).colorScheme.primaryContainer
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (quoted.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        margin: const EdgeInsets.only(
                                          bottom: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          border: Border(
                                            left: BorderSide(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                              width: 3,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          quoted.first.plaintext,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    if (message.mediaId != null)
                                      Row(
                                        children: [
                                          const Icon(Icons.download),
                                          const SizedBox(width: 8),
                                          Text(message.kind.toUpperCase()),
                                        ],
                                      ),
                                    Text(message.plaintext),
                                    if (message.editedAt != null)
                                      const Text(
                                        'edited',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                    if (message.reactions.isNotEmpty)
                                      Text(
                                        message.reactions.entries
                                            .map(
                                              (entry) =>
                                                  '${entry.key} ${entry.value}',
                                            )
                                            .join('  '),
                                      ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (message.starred)
                                          const Icon(Icons.star, size: 14),
                                        if (message.pinned)
                                          const Icon(Icons.push_pin, size: 14),
                                        Text(message.deliveryStatus),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_replyTo != null)
            ListTile(
              dense: true,
              title: Text('Replying to ${_replyTo!.plaintext}'),
              trailing: IconButton(
                onPressed: () => setState(() => _replyTo = null),
                icon: const Icon(Icons.close),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                if (!widget.isGroup) ...[
                  IconButton(
                    tooltip: 'Attach media',
                    onPressed: _attach,
                    icon: const Icon(Icons.attach_file),
                  ),
                  IconButton(
                    tooltip: _recording
                        ? 'Stop voice note'
                        : 'Record voice note',
                    onPressed: _toggleVoiceNote,
                    icon: Icon(_recording ? Icons.stop : Icons.mic),
                  ),
                ],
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

  Widget _buildActiveCall() {
    if (_activeCallKind != 'video') {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: const Center(child: Icon(Icons.call, size: 36)),
      );
    }
    final state = context.read<AppState>();
    return SizedBox(
      height: 240,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RTCVideoView(
            state.remoteCallRenderer,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          ),
          Positioned(
            right: 12,
            top: 12,
            width: 96,
            height: 144,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: RTCVideoView(
                state.localCallRenderer,
                mirror: true,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
