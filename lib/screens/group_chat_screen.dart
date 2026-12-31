import 'package:sayso_app/services/media/photo_compression.dart';
import '../models/message_format.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/chat/presentation/providers/chat_provider.dart' as domain;
import '../features/chat/presentation/providers/groups_provider.dart';
import '../features/chat/presentation/typing_signal.dart';
import '../features/chat/presentation/providers/conversations_provider.dart';
import '../features/chat/presentation/widgets/audio_bubble.dart';
import '../features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import '../services/api/api_service.dart';
import '../services/api/settings_sync_service.dart';
import '../services/notification/chat_alerts.dart';
import '../services/api/websocket_service.dart';
import '../components/chat/chat_composer.dart';
import '../components/chat/chat_page_route.dart';
import '../services/media/pending_media.dart';
import '../services/media/transfer_progress.dart';
import '../services/media/album_transfer.dart';
import '../services/media/attachment_payload.dart';
import '../services/media/media_service.dart';
import '../services/storage/storage_service.dart';
import '../services/storage/message_outbox.dart';
import '../models/chat_models.dart';
import 'group_info_screen.dart';
import '../models/group_confirmation.dart';
import '../components/user_avatar.dart';
import '../components/chat/chat_header.dart';
import '../components/chat/chat_background.dart';
import '../components/chat/chat_interactions.dart';
import '../components/chat/message_context_menu.dart';
import '../components/chat/message_selection_control.dart';
import '../components/chat/chat_timeline.dart';
import '../components/chat/group_timeline_row.dart';
import '../components/chat/group_member_directory.dart';
import '../components/chat/reply_thread.dart';
import '../models/reply_index.dart';
import '../components/chat/day_header_label.dart';
import '../components/chat/timeline_bubble.dart';
import '../components/chat/chat_media.dart';
import 'forward_to_screen.dart';

class GroupMessageStatus extends AnimatedWidget {
  const GroupMessageStatus({
    super.key,
    required this.entry,
    required GroupReceipts receipts,
    required this.names,
    required this.avatars,
  }) : super(listenable: receipts);

  final GroupTimelineRow entry;
  final Map<String, String> names;
  final Map<String, String> avatars;

  @override
  Widget build(BuildContext context) {
    final readers = (listenable as GroupReceipts).readers(entry.row.id);
    final status = entry.row.status;
    if (readers.isNotEmpty && status != MessageReceiptStatus.sending) {
      return ChatReceipt(
        status: status,
        seen: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final id in readers.take(3))
              Semantics(
                label: 'Seen by ${names[id] ?? 'a member'}',
                excludeSemantics: true,
                child: UserAvatar(
                  imageUrl: avatars[id] ?? '',
                  name: names[id] ?? 'Member',
                  identity: id,
                  size: 16,
                ),
              ),
            if (readers.length > 3)
              Text(' +${readers.length - 3}', style: const TextStyle(fontSize: 11)),
          ],
        ),
      );
    }
    if (status == MessageReceiptStatus.read) return const SizedBox.shrink();
    return ChatReceipt(status: status);
  }
}

class GroupChatScreen extends ConsumerStatefulWidget {
  final VoidCallback onBack;
  final String groupId;
  final String groupName;
  final String membersText;
  final String avatarUrl;
  final bool focusComposer;

  const GroupChatScreen({
    super.key,
    this.focusComposer = false,
    required this.onBack,
    required this.groupId,
    required this.groupName,
    this.membersText = '',
    this.avatarUrl = '',
  });

  @override
  ConsumerState<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends ConsumerState<GroupChatScreen>
    with SingleTickerProviderStateMixin, ChatInteractions<GroupChatScreen> {
  late final String _owner;
  late final _receipts = GroupReceipts(
    widget.groupId,
    _owner,
    cache: StorageService.userPrefsBox,
  );
  final _rows = <String, GroupTimelineRow>{};
  Iterable<GroupTimelineRow> get _timeline => _rows.values;
  bool _paging = false;
  int _syncRequest = 0;
  bool _caughtUp = false;
  String? _pendingRead;
  AppLifecycleListener? _groupLifecycle;
  StreamSubscription<dynamic>? _membership;
  StreamSubscription<Map<String, dynamic>>? _confirmations;
  String? _currentMembers;
  final _random = Random.secure();

  String _clientId(String prefix) {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    return '${prefix}_${base64Url.encode(bytes)}';
  }

  bool _olderAvailable = true;
  (int, String)? _oldestLocal;
  final TextEditingController _inputController = TextEditingController();
  late final _typing = TypingSignal(
    (active) => WebSocketService.sendTypingStatus(widget.groupId, active),
  );
  final FocusNode _focusNode = FocusNode();

  final _members = GroupMemberDirectory();
  int _memberRequest = 0;

  Future<void> _openChatInfo() async {
    final left = await Navigator.of(context).push<bool>(
      ChatPageRoute<bool>(
        builder: (_) => GroupInfoScreen(
          groupId: widget.groupId,
          initialName: widget.groupName,
          initialAvatarUrl: widget.avatarUrl,
        ),
      ),
    );
    if (mounted && left == true) widget.onBack();
  }

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
    _owner = StorageService.historyOwner;
    if (widget.groupId.isEmpty || _owner.isEmpty) return;
    unawaited(ChatAlerts.clear(_owner, widget.groupId));
    if (widget.focusComposer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
    // The inbox owns socket receipts even when a group opens via a deep link.
    ref.read(conversationsProvider.notifier);
    _members.loadMembers(StorageService.contactsBox.values, contacts: true);
    final groups = StorageService.userPrefsBox.get('local_groups');
    if (groups is List) {
      final group = groups.whereType<Map>()
          .where((g) => g['id'] == widget.groupId).firstOrNull;
      _members.loadCache(group?['memberMeta']);
      if (group != null && group['membershipOnly'] != true) {
        unreadBoundary.capture(
          (group['unreadCount'] as num?)?.toInt() ?? 0,
          group['lastMessageId']?.toString(),
        );
      }
    }
    _confirmations = StorageService.historyRepository
        .groupConfirmations(_owner, widget.groupId)
        .listen((row) {
          if (!mounted || _owner != StorageService.historyOwner) return;
          if (_confirmGroupMessage(row)) setState(() {});
        });
    _loadGroupMembers();
    _membership = StorageService.userPrefsBox
        .watch(key: 'local_groups')
        .listen((event) {
          if (!mounted || _owner != StorageService.historyOwner) return;
          final groups = event.value;
          if (groups is! List) return;
          final group = groups
              .whereType<Map>()
              .where((g) => g['id'] == widget.groupId)
              .firstOrNull;
          if (group == null) {
            if (ModalRoute.of(context)?.isCurrent == true &&
                StorageService.userPrefsBox.get(
                      'grp_paused_${widget.groupId}',
                    ) ==
                    true) {
              widget.onBack();
            }
            return;
          }
          final label = group['membersText']?.toString();
          if (_members.loadCache(group['memberMeta']) || label != _currentMembers) {
            setState(() => _currentMembers = label);
          }
        });
    _loadGroupMessages().then((_) async {
      if (mounted) await _syncGroupFromServer();
    }).whenComplete(finishInitialHistory);
    WebSocketService.removeListener(_onGroupWsEvent);
    WebSocketService.addListener(_onGroupWsEvent);
    WebSocketService.addReconnectCallback(_resumeGroup);
    _groupLifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(ChatAlerts.clear(_owner, widget.groupId));
        }
        _resumeGroup();
      },
      onPause: _typing.stop,
    );
  }

  void _resumeGroup() {
    if (!mounted || _owner != StorageService.historyOwner) return;
    unawaited(_loadGroupMembers());
    unawaited(_syncGroupFromServer());
  }

  Future<void> _loadGroupMembers() async {
    final gid = widget.groupId.trim();
    if (gid.isEmpty) return;
    final request = ++_memberRequest;
    try {
      final res = await ApiService.get('/groups/${Uri.encodeComponent(gid)}');
      if (!mounted ||
          request != _memberRequest ||
          _owner != StorageService.historyOwner ||
          res.statusCode != 200) {
        return;
      }
      final decoded = jsonDecode(res.body);
      final rawGroup = decoded is Map ? decoded['group'] : null;
      final members = rawGroup is Map ? rawGroup['members'] : null;
      if (members is! List) return;
      _receipts.restore(rawGroup as Map);
      if (_members.loadMembers(members)) setState(() {});
    } catch (_) {}
  }

  String _senderKeyFor(ChatMessage msg) {
    if (msg.isMe) return '__me__';
    final sid = _rows[msg.id]?.senderId ?? '';
    if (sid.isNotEmpty && sid != 'peer') return sid;
    return msg.senderName ?? '__peer__';
  }

  String _resolveSenderName(ChatMessage msg) {
    final sid = _rows[msg.id]?.senderId ?? '';
    final fromDir = sid.isNotEmpty ? _members.names[sid] : null;
    if (fromDir != null && fromDir.isNotEmpty) return fromDir;
    final n = msg.senderName?.trim() ?? '';
    if (n.isNotEmpty && n != widget.groupName) return n;
    return '';
  }

  String _resolveSenderAvatar(ChatMessage msg) =>
      _members.photo(_rows[msg.id]?.senderId, msg.senderAvatar);

  Future<void> _syncGroupFromServer() async {
    if (!mounted || _owner != StorageService.historyOwner) return;
    final request = ++_syncRequest;
    _caughtUp = false;
    _pendingRead = null;
    final latest = await GroupsService.fetchGroupHistory(
      widget.groupId,
      _owner,
    );
    if (!mounted ||
        request != _syncRequest ||
        _owner != StorageService.historyOwner) {
      return;
    }
    // Show successfully saved pages even when an earlier page needs a retry.
    await _loadGroupMessages();
    if (!mounted ||
        request != _syncRequest ||
        latest == null ||
        _owner != StorageService.historyOwner) {
      return;
    }
    _caughtUp = true;
    _queueVisibleRead(latest);
  }

  void _queueVisibleRead(String id) {
    if (!mounted || !_caughtUp) return;
    _pendingRead = id;
    WidgetsBinding.instance.addPostFrameCallback((_) => _markVisibleRead());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _markVisibleRead() {
    if (replyingToMessage != null) return;
    final id = _pendingRead;
    if (!mounted ||
        id == null ||
        _owner != StorageService.historyOwner ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true ||
        !scrollController.hasClients ||
        scrollController.offset > 1) {
      return;
    }
    // The app lock hides the router behind an Offstage widget.
    RenderObject? node = context.findRenderObject();
    while (node != null) {
      if (node is RenderOffstage && node.offstage) return;
      node = node.parent;
    }
    // Unsent bubbles have no server ID to use as a read position.
    final lastVisible = _timeline.where(
      (entry) => entry.canChangeOnServer && entry.media?.isPollVote != true,
    ).lastOrNull;
    if (lastVisible?.row.id != id) return;
    _pendingRead = null;
    unawaited(GroupsService.markGroupRead(widget.groupId, _owner, id));
  }

  String _formatDurationLabel(int durationMs) {
    final totalSec = durationMs > 0
        ? (durationMs / 1000).round().clamp(1, 35999)
        : 0;
    return voiceTime(totalSec);
  }

  domain.ChatMessage _buildFallbackAudioDomainMsg(ChatMessage msg) {
    return domain.ChatMessage(
      id: msg.id,
      senderId:
          _rows[msg.id]?.senderId ??
          (msg.isMe ? StorageService.historyOwner : 'peer'),
      text: jsonEncode({
        'sayso_type': 'media',
        'media_type': 'audio',
        'duration_ms': parseVoiceDurationMs(msg.voiceDuration),
      }),
      isMe: msg.isMe,
      timestamp: _rows[msg.id]?.time ?? DateTime.now(),
    );
  }

  Future<void> _loadGroupMessages({bool older = false}) async {
    if (_paging ||
        older && !_olderAvailable ||
        _owner.isEmpty ||
        older && (_timeline.isEmpty || _oldestLocal == null)) {
      return;
    }
    _paging = true;
    try {
      final repo = StorageService.historyRepository;
      final raw = older
          ? await repo.loadBefore(
              _owner,
              'group',
              widget.groupId,
              beforeTsMs: _oldestLocal!.$1,
              beforeId: _oldestLocal!.$2,
            )
          : await repo.loadLatest(_owner, 'group', widget.groupId);
      if (!mounted || _owner != StorageService.historyOwner) return;
      _olderAvailable = raw.length == 100;
      if (raw.isNotEmpty) {
        _oldestLocal = (
          (raw.first['timestampMs'] as num?)?.toInt() ?? 0,
          raw.first['id'].toString(),
        );
      }
      final existing = groupTimelineIds(_rows);
      for (final m in raw) {
        final id = m['id']?.toString() ?? '';
        if (m['isMe'] == true && m['pending'] != true) {
          if (_confirmGroupMessage(m)) {
            existing.add(id);
          }
        }
        if (!existing.add(id)) continue;
        if (m['isMe'] == true &&
            m['pending'] == true &&
            !MessageOutbox.instance.contains(_owner, widget.groupId, id) &&
            !PendingMedia(_owner, widget.groupId, id).busy) {
          m['status'] = 'failed';
          m['pending'] = false;
        }
        _rows[id] = groupTimelineRow(id, m, live: false);
      }
      sortGroupTimeline(_rows);
      setState(() {});
    } finally {
      _paging = false;
    }
  }

  void _persistGroupMessages() {
    if (_owner.isEmpty || _owner != StorageService.historyOwner) {
      return;
    }
    final serialized = [
      for (final entry in _timeline) ?entry.takeChanges(_owner),
    ];
    if (serialized.isNotEmpty) {
      StorageService.historyRepository
          .upsertBatch(_owner, 'group', widget.groupId, serialized)
          .then<void>(
            (_) {},
            onError: (Object e) {
              for (final snapshot in serialized) {
                _rows[snapshot['id']]?.saveFailed(snapshot);
              }
              debugPrint('Group history save failed');
            },
          );
    }
    _updateGroupPreview();
  }

  void _updateGroupPreview() {
    final groups = List<dynamic>.from(
      StorageService.userPrefsBox.get('local_groups') ?? const [],
    );
    final idx = groups.indexWhere(
      (g) => g is Map && g['id']?.toString() == widget.groupId,
    );
    if (idx == -1 &&
        StorageService.userPrefsBox.get('grp_paused_${widget.groupId}') ==
            true) {
      return;
    }
    final last = _timeline.lastOrNull;
    final lastMsg = last?.row;
    final lastDomain = last?.media;
    final preview = lastMsg == null
        ? 'Group created'
        : (lastDomain != null
              ? lastDomain.previewText
              : (lastMsg.isVoiceNote
                    ? 'Voice message'
                    : (lastMsg.hasPhotos ? 'Photo' : lastMsg.text)));
    final existingMap = (idx != -1 && groups[idx] is Map)
        ? Map<String, dynamic>.from(groups[idx] as Map)
        : <String, dynamic>{};
    if (lastMsg != null) existingMap.remove('membershipOnly');
    final entry = {
      ...existingMap,
      'id': widget.groupId,
      'name': widget.groupName,
      if (existingMap['membersText'] == null && widget.membersText.isNotEmpty)
        'membersText': widget.membersText,
      if (widget.avatarUrl.isNotEmpty) 'avatarUrl': widget.avatarUrl,
      'lastMessageText': preview,
      'lastMessageId': lastMsg?.id,
      'lastMessageTime': DateTime.now().toIso8601String(),
      'unreadCount': existingMap['unreadCount'] ?? 0,
    };
    if (idx != -1) {
      groups[idx] = entry;
    } else {
      groups.insert(0, entry);
    }
    StorageService.userPrefsBox.put('local_groups', groups);
  }

  void _onGroupWsEvent(Map<String, dynamic> event) {
    if (!mounted || _owner != StorageService.historyOwner) return;
    final type = event['type']?.toString();
    if (type == 'group_read' || type == 'status_update') {
      _receipts.apply(event, _rows);
      return;
    }
    if (type == 'message_sent') {
      final row = groupSocketConfirmation(widget.groupId, event);
      if (row != null && _confirmGroupMessage(row)) setState(() {});
      return;
    }
    if (type == 'group_updated' && event['group_id'] == widget.groupId) {
      GroupsService.syncGroups();
      return;
    }
    if (type == 'group_send_rejected' &&
        event['receiver_id'] == widget.groupId) {
      final id = event['client_id']?.toString();
      if (id == null || !_keepFailedSend(id)) return;
      GroupsService.syncGroups();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Message not sent. Check who’s in the group and try again.',
          ),
        ),
      );
      return;
    }
    // A reaction or deletion may immediately follow a post still being saved.
    if (type == 'delete_message' || type == 'reaction') {
      if (event.containsKey('receiver_id') &&
          messageEventThread(event, _owner) != ('group', widget.groupId)) {
        return;
      }
      final id = event['message_id']?.toString() ?? '';
      final pending = GroupsService.pendingIncoming(widget.groupId, id);
      if (pending != null) {
        pending.then<void>((_) => _onGroupWsEvent(event), onError: (Object _) {});
        return;
      }
    }
    if (type == 'delete_message') {
      final mid = event['message_id']?.toString();
      if (mid != null && _rows.containsKey(mid)) {
        _deleteLocalMessagesByIds({mid});
      }
      return;
    }
    if (type == 'reaction') {
      final mid = event['message_id']?.toString();
      final emoji = event['reaction']?.toString() ?? '';
      final entry = _rows[mid];
      if (entry != null && (entry.row.singleReaction ?? '') != emoji) {
        setState(() => entry.react(emoji.isEmpty ? null : emoji));
        _persistGroupMessages();
      }
      return;
    }
    if (type != 'message') return;
    if (event['receiver_id']?.toString() != widget.groupId) return;
    unawaited(_receiveGroupMessage(event));
  }

  Future<void> _receiveGroupMessage(Map<String, dynamic> event) async {
    final group = widget.groupId;
    final Map<String, dynamic> row;
    try {
      final saved = await GroupsService.storeIncoming(group, event);
      if (saved == null) return;
      row = saved;
    } catch (_) {
      if (mounted && widget.groupId == group) _syncGroupFromServer();
      return;
    }
    if (!mounted ||
        _owner != StorageService.historyOwner ||
        widget.groupId != group) {
      return;
    }
    if (row['missingKey'] == true) {
      _syncGroupFromServer();
      return;
    }
    final id = row['id'] as String;
    if (_rows.containsKey(id) ||
        StorageService.historyRepository.blocked(
          _owner,
          'group',
          group,
          id,
          timestamp: row['timestampMs'] as int,
        )) {
      return;
    }
    final entry = groupTimelineRow(id, row, live: true);
    if (!entry.row.isMe && !entry.row.isDeleted && entry.media?.isPollVote != true) {
      noteIncoming(id);
    }
    if (!entry.row.isMe && (entry.media?.album?.index ?? 0) == 0) {
      markNewMessage(id);
    }
    setState(() => _rows[id] = entry);
    if (_caughtUp) {
      _queueVisibleRead(id);
    } else {
      _syncGroupFromServer();
    }
    if (!scrollController.hasClients || scrollController.offset <= 1) {
      scrollToBottom();
    }
  }

  void _onScroll() {
    if (!scrollController.hasClients) return;
    if (_pendingRead != null) _markVisibleRead();
    if (scrollController.position.extentAfter < 200) {
      _loadGroupMessages(older: true);
    }
  }

  bool _confirmGroupMessage(Map<String, dynamic> row) {
    final clientId = row['clientId']?.toString();
    final id = row['id']?.toString();
    if (id == null) return false;
    if (row['status'] == 'delivered') _receipts.delivered(_rows[id]);
    if (clientId == null) return false;
    final local = confirmOutgoingGroupMessage(_rows, clientId, id, saved: row);
    if (local == null) return false;
    if (selectedMessageIds.remove(clientId)) selectedMessageIds.add(id);
    if (replyingToMessage?.id == clientId) {
      replyingToMessage = local.copyWith(id: id);
    }
    return true;
  }

  bool _keepFailedSend(String id) {
    if (!mounted ||
        _owner != StorageService.historyOwner ||
        _rows[id]?.fail() != true) {
      return false;
    }
    setState(() {});
    _persistGroupMessages();
    return true;
  }

  Future<void> _sendEncryptedGroup(String clientId, String payload) async {
    final groupId = widget.groupId;
    final media = _rows[clientId]?.media?.mediaPayload;
    if (media != null && !PendingMedia.ready(media)) {
      _keepFailedSend(clientId);
      return;
    }
    var outbound = GroupsService.encryptEnvelope(groupId, payload);
    if (outbound == null && media == null) {
      await GroupsService.syncGroups();
      if (!mounted ||
          _owner != StorageService.historyOwner ||
          groupId != widget.groupId) {
        return;
      }
      outbound = GroupsService.encryptEnvelope(groupId, payload);
    }
    if (outbound == null) {
      if (!_keepFailedSend(clientId)) return;
      if (media != null) unawaited(GroupsService.syncGroups());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Message not sent. Group membership is updating. Try again shortly.',
          ),
        ),
      );
      return;
    }
    final row = _rows[clientId]?.outboxRow;
    if (_owner != StorageService.historyOwner || row == null) return;
    try {
      await MessageOutbox.instance.enqueueGroup(
        account: _owner,
        peer: groupId,
        row: row,
        payload: outbound,
        mediaId: PendingMedia.trackedId(media),
      );
      if (_owner != StorageService.historyOwner) return;
      SettingsSyncService.setChatHidden(groupId, false);
      if (!WebSocketService.isConnected) {
        unawaited(WebSocketService.connect());
      }
    } catch (_) {
      if (!mounted || _owner != StorageService.historyOwner) return;
      setState(() => _rows[clientId]?.fail());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not save the group message. Check available storage.',
          ),
        ),
      );
    }
  }

  void _startReplyTo(ChatMessage msg, {bool focus = true}) {
    if (msg.isDeleted || _rows[msg.id]?.media?.isDeleted == true) return;
    if (timestampsVisible) return;
    setState(() {
      replyingToMessage = msg;
    });
    if (focus) {
      _focusNode.requestFocus();
    } else {
      _focusNode.unfocus();
    }
  }

  Future<void> _sendMessage() async {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;

    final now = DateTime.now();

    final newId = _clientId('user');
    markNewMessage(newId);

    final reply = replyingToMessage;
    final message = ChatMessage(
      id: newId,
      text: text,
      timestamp: messageTime(now),
      isMe: true,
      status: MessageReceiptStatus.sending,
      replyToId: reply?.id,
      replyToSender: reply == null
          ? null
          : (reply.isMe ? 'You' : (reply.senderName ?? 'Group Chat')),
      replyToText: reply == null ? null : _replyPreview(reply),
    );
    _typing.stop();
    setState(() {
      _rows[newId] = GroupTimelineRow.outgoing(message, now);
      _inputController.clear();
    });

    _persistGroupMessages();
    scrollToBottom();

    final textPayload = jsonEncode({
      'text': text,
      'replyToId': ?message.replyToId,
      'replyToSender': ?message.replyToSender,
      'replyToText': ?message.replyToText,
    });
    await _sendEncryptedGroup(newId, textPayload);
  }

  Future<void> _sendGroupMediaMessage({
    required String msgId,
    required String mediaJson,
    bool isVoiceNote = false,
    String? voiceDuration,
    Map<String, GroupTimelineRow>? batch,
  }) async {
    final now = batch == null || batch.isEmpty
        ? DateTime.now()
        : batch.values.first.time.add(Duration(milliseconds: batch.length));
    final replyTo = replyingToMessage;
    if (replyTo != null) {
      mediaJson = jsonEncode({
        ...jsonDecode(mediaJson) as Map<String, dynamic>,
        'replyToId': replyTo.id,
        'replyToSender': replyTo.isMe ? 'You' : _resolveSenderName(replyTo),
        'replyToText': _replyPreview(replyTo),
      });
    }

    final media = domain.ChatMessage(
      id: msgId,
      senderId: StorageService.getCachedToken('user_id') ?? 'me',
      text: mediaJson,
      status: domain.MessageStatus.sending,
      isMe: true,
      timestamp: now,
    );
    final message = ChatMessage(
      id: msgId,
      text: '',
      timestamp: messageTime(now),
      isMe: true,
      isVoiceNote: isVoiceNote,
      voiceDuration: voiceDuration,
      status: MessageReceiptStatus.sending,
      replyToId: replyTo?.id,
      replyToSender: replyTo == null
          ? null
          : (replyTo.isMe ? 'You' : (replyTo.senderName ?? 'Group Chat')),
      replyToText: replyTo == null ? null : _replyPreview(replyTo),
    );
    final entry = GroupTimelineRow.outgoing(
      message,
      now,
      media: media,
    );
    if (batch != null) {
      batch[msgId] = entry;
      return;
    }
    _rows[msgId] = entry;
    if (mounted) {
      markNewMessage(msgId);
      setState(() {});
      _persistGroupMessages();
      scrollToBottom();
    }

    await _uploadGroup(msgId);
  }

  Future<void> _stageGroup(
    String id,
    Uint8List bytes,
    Map<String, dynamic> metadata,
    int version, {
    String? videoPath,
    Map<String, GroupTimelineRow>? batch,
  }) async {
    if (!mounted || _owner != StorageService.historyOwner) return;
    if (!GroupsService.canSendAttachment(widget.groupId, version)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Check the group members and choose the attachment again.',
          ),
        ),
      );
      return;
    }
    final staged = PendingMedia(_owner, widget.groupId, id);
    String? videoNonce;
    try {
      final data = await staged.stage(bytes, {
        ...metadata,
        'size': bytes.length,
        'upload_version': version,
      });
      if (!mounted || _owner != StorageService.historyOwner) {
        await staged.discard();
        return;
      }
      final audio = data['media_type'] == 'audio';
      if (videoPath != null) {
        videoNonce = data['nonce'] as String;
        MediaService.rememberVideo(videoNonce, videoPath);
      }
      await _sendGroupMediaMessage(
        msgId: id,
        mediaJson: jsonEncode(data),
        batch: batch,
        isVoiceNote: audio,
        voiceDuration: audio
            ? _formatDurationLabel(data['duration_ms'] as int)
            : null,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save attachment. Check available storage.',
            ),
          ),
        );
      }
    } finally {
      if (videoNonce != null && batch?[id] == null) {
        MediaService.forgetPreview(videoNonce);
      }
    }
  }

  bool _canRetryAttachment(String id) {
    final data = _rows[id]?.media?.mediaPayload;
    return data?['pending_upload'] == true &&
        GroupsService.canSendAttachment(
          widget.groupId,
          data?['upload_version'],
        );
  }

  Future<void> _uploadGroup(String id, {Future<void>? previous}) async {
    final group = widget.groupId;
    final staged = PendingMedia(_owner, group, id);
    final entry = _rows[id];
    final data = entry?.media?.mediaPayload;
    if (entry == null || data == null || staged.busy) return;
    bool current() =>
        mounted &&
        _owner == StorageService.historyOwner &&
        widget.groupId == group &&
        identical(_rows[id], entry) &&
        GroupsService.canSendAttachment(group, data['upload_version']);
    if (entry.failed) {
      if (!current()) return;
      setState(entry.retryUpload);
      _persistGroupMessages();
    }
    try {
      final ready = await staged.upload(data, current: current);
      if (previous != null) await previous;
      if (current()) await staged.cacheUploaded(ready);
      if (!current()) throw StateError('Membership changed');
      final payload = jsonEncode(ready);
      setState(() => entry.finishUpload(
        payload,
        imageUrl: ready['media_type'] == 'image' ? ready['url'] as String : null,
      ));
      _persistGroupMessages();
      await _sendEncryptedGroup(id, payload);
      if (entry.failed && current() &&
          !MessageOutbox.instance.contains(_owner, group, id)) {
        setState(() => entry.restoreDraft(data));
        _persistGroupMessages();
        return;
      }
      await staged.discard();
    } catch (_) {
      if (mounted &&
          _keepFailedSend(id) &&
          data['upload_version'] != GroupsService.keyVersion(group)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Group membership changed. Choose the attachment again to send to the new members.',
            ),
          ),
        );
      }
    } finally {
      TransferProgress.active.finish(data['nonce']?.toString());
    }
  }

  Future<void> _showAttachmentPicker() async {
    final version = GroupsService.keyVersion(widget.groupId);
    final picked = await AttachmentComposer.pick(context);
    if (!mounted || picked == null || _owner != StorageService.historyOwner) return;
    if (picked is PickedGallery) {
      if (picked.files.isEmpty) return;
      HapticFeedback.lightImpact();
      await _sendLocalPhotos(picked.files, version);
      return;
    }

    final msgId = _clientId('grp_att');
    if (picked is PickedFileAttachment) {
      HapticFeedback.lightImpact();
      await _stageGroup(
        msgId,
        picked.bytes,
        fileFields(picked.fileName, picked.bytes.length),
        version,
        videoPath: AttachmentComposer.isVideoPath(picked.fileName) ? picked.path : null,
      );
    }
  }

  Future<void> _sendLocalPhotos(List<File> files, int version) async {
    // The grid can reuse up to four compressed previews while sending.
    final batch = <String, GroupTimelineRow>{};
    final group = widget.groupId;
    for (final file in files) {
      if (!mounted || _owner != StorageService.historyOwner) break;
      final PickedFileAttachment? item;
      try {
        item = await AttachmentComposer.readFile(file);
        if (item == null) {
          if (!mounted) break;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('File exceeds the 100 MB limit.')),
          );
          continue;
        }
      } on FileSystemException {
        if (!mounted) break;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open that file. Choose it again.'),
          ),
        );
        continue;
      }
      final video = AttachmentComposer.isVideoPath(item.path);
      final bytes = video ? item.bytes : await compressPhoto(item.bytes);
      final id = _clientId(video ? 'grp_vid' : 'grp_img');
      await _stageGroup(
        id,
        bytes,
        video
            ? fileFields(item.fileName, bytes.length)
            : {
                'media_type': 'image',
                'thumbnail': await MediaService.photoPreview(bytes),
              },
        version,
        videoPath: video ? item.path : null,
        batch: batch,
      );
      final nonce = batch[id]?.media?.mediaNonce;
      if (!video && nonce != null && _owner == StorageService.historyOwner) {
        MediaService.rememberPhoto(nonce, bytes);
      }
    }
    if (batch.isEmpty) return;
    if (!mounted ||
        _owner != StorageService.historyOwner ||
        widget.groupId != group) {
      for (final id in batch.keys) {
        MediaService.forgetPreview(batch[id]?.media?.mediaNonce);
        await PendingMedia(_owner, group, id).discard();
      }
      return;
    }
    GroupTimelineRow.labelAlbum(batch.values);
    if (batch.isNotEmpty) markNewMessage(batch.keys.last);
    setState(() => _rows.addAll(batch));
    _persistGroupMessages();
    scrollToBottom();
    try {
      await transferAlbum(
        batch.keys.toList(),
        isPhoto: (id) => batch[id]?.media?.isImage == true,
        transfer: (id, previous) async {
          if (!mounted ||
              _owner != StorageService.historyOwner ||
              widget.groupId != group) {
            return;
          }
          await _uploadGroup(id, previous: previous);
        },
      );
    } finally {
      for (final entry in batch.values) {
        MediaService.forgetPreview(entry.media?.mediaNonce);
      }
    }
  }

  VoiceSender _prepareVoice() {
    final version = GroupsService.keyVersion(widget.groupId);
    return (result) async {
      if (!mounted || _owner != StorageService.historyOwner) return;
      await _stageGroup(
        _clientId('voice'),
        result.audioBytes,
        voiceFields(result.durationMs, result.waveforms),
        version,
      );
    };
  }

  void _deleteLocalMessagesByIds(Set<String> ids) {
    if (ids.isEmpty) return;
    for (final id in ids) {
      final removed = _rows.remove(id);
      if (removed?.media?.mediaPayload?['pending_upload'] == true) {
        unawaited(PendingMedia(_owner, widget.groupId, id).discard());
      }
      unawaited(MessageOutbox.instance.remove(_owner, widget.groupId, id));
      StorageService.historyRepository.markDeleted(
        _owner,
        'group',
        widget.groupId,
        id,
      );
    }
    setState(() => selectedMessageIds.removeAll(ids));
    _persistGroupMessages();
  }

  void _deleteSelectedMessages() {
    if (selectedMessageIds.isEmpty) return;
    HapticFeedback.mediumImpact();
    _deleteLocalMessagesByIds(Set<String>.from(selectedMessageIds));
  }

  void _copySelectedMessages() => copySelection(
    _timeline
        .where((entry) => selectedMessageIds.contains(entry.row.id))
        .map((entry) => _replyPreview(entry.row)),
  );

  bool _canChangeOnServer(String id) => _rows[id]?.canChangeOnServer == true;

  void _changeUnavailable() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not send that change. Try again when connected.')),
    );
  }

  void _applyReaction(String messageId, String emoji) {
    final entry = _rows[messageId];
    if (entry != null) {
      final isSameReaction = entry.row.singleReaction == emoji;
      final newEmoji = isSameReaction ? null : emoji;
      if (!_canChangeOnServer(messageId) ||
          !WebSocketService.sendReaction(widget.groupId, messageId, newEmoji ?? '')) {
        dismissMenu();
        _changeUnavailable();
        return;
      }
      HapticFeedback.selectionClick();
      setState(() {
        entry.react(newEmoji);
        resetMenu();
      });
      _persistGroupMessages();
    }
  }

  ChatMessage? _findMenuMessage() {
    if (menuMessageId == null) return null;
    final entry = _rows[menuMessageId];
    if (entry == null) return null;
    final localMatch = entry.row;
    if (localMatch.text.isEmpty) {
      final dom = entry.media;
      final label = dom != null
          ? dom.previewText
          : (localMatch.isVoiceNote
                ? '🎤 Voice message (${localMatch.voiceDuration ?? '0:00'})'
                : (localMatch.hasPhotos ? '📷 Photo' : localMatch.text));
      return localMatch.copyWith(text: label);
    }
    return localMatch;
  }

  void _removeReaction(String messageId) {
    final emoji = _rows[messageId]?.row.singleReaction;
    if (emoji != null) _applyReaction(messageId, emoji);
  }

  @override
  void dispose() {
    _typing.stop();
    WebSocketService.removeListener(_onGroupWsEvent);
    WebSocketService.removeReconnectCallback(_resumeGroup);
    _membership?.cancel();
    _confirmations?.cancel();
    _receipts.dispose();
    _groupLifecycle?.dispose();
    scrollController.removeListener(_onScroll);
    _inputController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  double _maxBubbleWidth = 280.0;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    _maxBubbleWidth = screenWidth * 0.82;
    final replies = ReplyIndex([for (final entry in _timeline) entry.row]);
    final mediaById = {
      for (final entry in _rows.values) entry.row.id: ?entry.media,
    };
    final allMedia = mediaById.values.toList();
    final stacks = <String, List<domain.ChatMessage>>{};

    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      body: Stack(
        children: [
          if (widget.groupId.isNotEmpty)
            Positioned.fill(child: ChatBackground.layer(widget.groupId)),
          ChatViewport(
            header: _buildTopHeader(),
            jump: jumpButton(),
            composer: _buildBottomInputBar(),
            thread: replyingToMessage == null
                ? null
                : _buildReplyWall(replyingToMessage!, replies, allMedia),
            timeline: (composerHeight) => Builder(
                  builder: (context) {
                    final displayMessages = <ChatMessage>[];
                    final messageTimes = <DateTime>[];
                    for (final entry in _timeline) {
                      if (entry.media?.isPollVote == true) continue;
                      displayMessages.add(entry.row);
                      messageTimes.add(entry.time);
                    }
                    final unread = unreadBoundary.indexIn(displayMessages);
                    final lastOutgoingIndex = displayMessages.lastIndexWhere(
                      (m) => m.isMe && !m.isDeleted,
                    );
                    final latestOutgoing = lastOutgoingIndex < 0
                        ? null
                        : _rows[displayMessages[lastOutgoingIndex].id];
                    _receipts.latestOutgoing = latestOutgoing?.row.id;
                    final Map<String, int> rowIndexById = {
                      for (int i = 0; i < displayMessages.length; i++)
                        displayMessages[i].timelineId: displayMessages.length - 1 - i,
                    };
                    final timeline = timestampGestures(
                      child: RepaintBoundary(
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ListView.builder(
                            controller: scrollController,
                            reverse: true,
                            shrinkWrap: displayMessages.length <= 20,
                            scrollCacheExtent: const ScrollCacheExtent.viewport(0.5),
                            physics: isDraggingTimestamps
                                ? const NeverScrollableScrollPhysics()
                                : const ChatScrollPhysics(
                                    parent: ClampingScrollPhysics(),
                                  ),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: EdgeInsets.only(
                              top: ChatHeader.height(context),
                              bottom: composerHeight + 6,
                            ),
                            itemCount: displayMessages.length,
                            findChildIndexCallback: (Key key) {
                              if (key is ValueKey<String>) {
                                final v = key.value;
                                if (v.startsWith('row_')) {
                                  return rowIndexById[v.substring(4)];
                                }
                                if (v.startsWith('stack_skip_')) {
                                  return rowIndexById[v.substring(11)];
                                }
                              }
                              return null;
                            },
                            itemBuilder: (context, index) {
                              final msgIndex = displayMessages.length - 1 - index;
                              final msg = displayMessages[msgIndex];
                              final nextMsg =
                                  msgIndex < displayMessages.length - 1
                                  ? displayMessages[msgIndex + 1]
                                  : null;

                              if (shouldSkipMediaRow(
                                msgIndex,
                                rows: displayMessages,
                                times: messageTimes,
                                replies: replies,
                                byId: mediaById,
                                stacks: stacks,
                                isGroup: true,
                              )) {
                                return SizedBox.shrink(key: ValueKey('stack_skip_${msg.timelineId}'));
                              }
                              final currDomain = mediaById[msg.id];
                              final start = msgIndex + 1 - (stacks[msg.id]?.length ?? 1);
                              final prevMsg = start > 0 ? displayMessages[start - 1] : null;
                              final hasTimeGapFromPrev = hasTimelineGapBefore(messageTimes, start);
                              final day = startsChatDay(messageTimes, start) ? messageTimes[start] : null;
                              final hasTimeGapToNext = hasTimelineGapBefore(messageTimes, msgIndex + 1);
                              final currSenderKey = _senderKeyFor(msg);
                              final isFirstInGroup =
                                  prevMsg == null || !replies.canGroup(prevMsg, msg) ||
                                  _senderKeyFor(prevMsg) != currSenderKey ||
                                  hasTimeGapFromPrev;
                              final isLastInGroup =
                                  nextMsg == null || !replies.canGroup(msg, nextMsg) ||
                                  _senderKeyFor(nextMsg) != currSenderKey ||
                                  hasTimeGapToNext;
                              final isSelected = selectedMessageIds.contains(
                                msg.id,
                              );

                              final double topPadding = hasTimeGapFromPrev
                                  ? 10.0
                                  : (isFirstInGroup ? 6.0 : 1.5);
                              final double bottomPadding = isLastInGroup
                                  ? 5.0
                                  : 1.5;

                              return timestampRow(
                                day: day,
                                startsUnread: unread >= start && unread <= msgIndex,
                                message: msg,
                                child: Padding(
                                  key: ValueKey(msg.timelineId),
                                  padding: const EdgeInsets.only(left: 12, right: 14),
                                  child: LinkedReply(
                                    index: replies,
                                    message: msg,
                                    previous: prevMsg,
                                    next: nextMsg,
                                    senderKey: _senderKeyFor,
                                    sender: _resolveSenderName,
                                    avatar: _resolveSenderAvatar,
                                    preview: _replyPreview,
                                    open: isSelectionMode ? null : (row) => _startReplyTo(row, focus: false),
                                    child: Padding(
                                      padding: EdgeInsets.only(
                                        top: topPadding,
                                        bottom: bottomPadding,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: msg.isMe
                                            ? CrossAxisAlignment.end
                                            : CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              MessageSelectionControl(
                                                visible: isSelectionMode,
                                                selected: isSelected,
                                                onTap: () => toggleMessageSelection(msg.id),
                                              ),
                                              Expanded(
                                                child: Builder(
                                                  builder: (bubbleContext) {
                                                    return RepaintBoundary(child: GestureDetector(
                                                      onTapDown: (details) {
                                                        tapDownPosition =
                                                            details.globalPosition;
                                                      },
                                                      onTap: () {
                                                        if (isSelectionMode) {
                                                          toggleMessageSelection(
                                                            msg.id,
                                                          );
                                                        } else {
                                                          showBubbleMenu(msg, bubbleContext);
                                                        }
                                                      },
                                                      onDoubleTap: () =>
                                                          _applyReaction(
                                                            msg.id,
                                                            '❤️',
                                                          ),
                                                      onLongPress: () =>
                                                          onMessageHold(msg),
                                                      child: ChatBubbleBody(
                                                        // Media stacks and poll totals can change independently.
                                                        inputs: currDomain?.isMedia == true ? null : (
                                                          context.colors, msg, isFirstInGroup, isLastInGroup, isSelected,
                                                          isSelectionMode, currDomain?.isDeleted,
                                                          _maxBubbleWidth, _resolveSenderName(msg), _resolveSenderAvatar(msg),
                                                        ),
                                                        buildBody: () => _buildBubbleBody(
                                                          msg, isFirstInGroup, isLastInGroup, isSelected,
                                                          allMedia, stacks[msg.id],
                                                        ),
                                                      ),
                                                    ));
                                                  },
                                                ),
                                              ),
                                            ],
                                          ),
                                          reactionBadge(msg, _removeReaction),
                                          if (_rows[msg.id]?.failed == true)
                                            ChatReceipt.failed(
                                              onRetry: _canRetryAttachment(msg.id)
                                                  ? () => _uploadGroup(msg.id)
                                                  : null,
                                            )
                                          else if (msgIndex == lastOutgoingIndex && latestOutgoing != null)
                                            GroupMessageStatus(
                                              entry: latestOutgoing,
                                              receipts: _receipts,
                                              names: _members.names,
                                              avatars: _members.avatars,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    );
                    return historyLayer(timeline,
                      empty: displayMessages.isEmpty,
                      inset: composerHeight,
                    );
                  },
                ),
          ),

          menuLayer(() {
            final menuMsg = _findMenuMessage();
            if (menuMsg == null) return null;
            return MessageContextMenu(
              key: ValueKey('ctx_menu_$menuMessageId'),
              message: menuMsg,
              confirmed: _canChangeOnServer(menuMsg.id),
              groupNames: _members.names,
              readers: _receipts.readers(menuMsg.id),
              maxBubbleWidth: _maxBubbleWidth,
              bubbleRect: menuBubbleRect,
              preview: menuPreview,
              paragraph: menuText,
              fallbackTop: menuTop,
              onDismiss: dismissMenu,
              onReaction: (emoji) => _applyReaction(menuMsg.id, emoji),
              onReply: () => _startReplyTo(menuMsg),
              onForward: () {
                final target =
                    mediaById[menuMsg.id] ??
                    domain.ChatMessage(
                      id: menuMsg.id,
                      senderId: StorageService.getCachedToken('user_id') ?? 'me',
                      text: menuMsg.text,
                      isMe: menuMsg.isMe,
                    );
                dismissMenu();
                ForwardToScreen.forward(context, ref, [target], owner: _owner);
              },
              onCopy: () => copyMessage(menuMsg),
              onSelect: () => enterSelectionModeWith(menuMsg.id),
              onDelete: () {
                _deleteLocalMessagesByIds({menuMsg.id});
                dismissMenu();
              },
              onUnsend: _canChangeOnServer(menuMsg.id)
                  ? () {
                      dismissMenu();
                      if (WebSocketService.sendDeleteMessage(widget.groupId, menuMsg.id)) {
                        _deleteLocalMessagesByIds({menuMsg.id});
                      } else {
                        _changeUnavailable();
                      }
                    }
                  : null,
            );
          }),
        ],
      ),
    );
  }

  Widget _buildTopHeader() => ChatHeader(
    chatId: widget.groupId,
    isGroup: true,
    name: widget.groupName,
    avatarUrl: widget.avatarUrl,
    presence: _currentMembers ??
        (widget.membersText.isNotEmpty ? widget.membersText : 'Group'),
    online: false,
    selectedCount: selectedMessageIds.length,
    onBack: isSelectionMode ? clearSelection : widget.onBack,
    onProfile: _openChatInfo,
  );

  Widget _buildBottomInputBar() => ChatComposer(
    controller: _inputController,
    onChanged: _typing.changed,
    focusNode: _focusNode,
    hint: replyHint(replyingToMessage, _replyPreview),
    onAttach: _showAttachmentPicker,
    onSend: _sendMessage,
    prepareVoice: _prepareVoice,
    selection: isSelectionMode
        ? ChatSelectionBar(
            onCopy: _copySelectedMessages,
            onDelete: _deleteSelectedMessages,
          )
        : null,
  );

  Widget? _buildMedia(
    ChatMessage msg,
    List<domain.ChatMessage> allMedia, {
    List<domain.ChatMessage>? stack,
  }) =>
      buildChatMedia(
        _rows[msg.id]?.media,
        isMe: msg.isMe,
        isGroup: true,
        allMessages: allMedia,
        stack: stack,
      );

  Widget _buildBubbleBody(
    ChatMessage msg,
    bool isFirstInGroup,
    bool isLastInGroup,
    bool isSelected,
    List<domain.ChatMessage> allMedia,
    List<domain.ChatMessage>? stack,
  ) {
    final domainMsg = _rows[msg.id]?.media;
    final media = _buildMedia(msg, allMedia, stack: stack);
    return buildTimelineBubble(
      context,
      msg,
      showTail: isLastInGroup,
      selected: isSelected,
      deleted: domainMsg?.isDeleted == true,
      maxWidth: msg.isMe ? _maxBubbleWidth : _maxBubbleWidth - 32,
      swipeEnabled: !isSelectionMode && !isDraggingTimestamps,
      onReply: () => _startReplyTo(msg),
      media: media,
      voice: media == null && msg.isVoiceNote
          ? AudioBubble(
              msg: domainMsg ?? _buildFallbackAudioDomainMsg(msg),
              isMe: msg.isMe,
            )
          : null,
      withSender: msg.isMe
          ? null
          : (child) => _wrapWithGroupSenderChrome(
              msg,
              child,
              isFirstInGroup: isFirstInGroup,
              isLastInGroup: isLastInGroup,
            ),
    );
  }

  Widget _wrapWithGroupSenderChrome(
    ChatMessage msg,
    Widget content, {
    required bool isFirstInGroup,
    required bool isLastInGroup,
  }) {
    return groupSenderChrome(
      context,
      content,
      senderKey: _senderKeyFor(msg),
      senderName: _resolveSenderName(msg),
      senderAvatar: _resolveSenderAvatar(msg),
      isFirstInGroup: isFirstInGroup,
      isLastInGroup: isLastInGroup,
    );
  }

  String _replyPreview(ChatMessage row) =>
      replyPreview(row, _rows[row.id]?.media?.previewText);

  void _closeReplies() {
    if (menuMessageId != null) return;
    _focusNode.unfocus();
    setState(() => replyingToMessage = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => _markVisibleRead());
  }

  Widget _buildReplyWall(
    ChatMessage selected,
    ReplyIndex index,
    List<domain.ChatMessage> allMedia,
  ) {
    final target = replyTarget(index, selected, _closeReplies);
    if (target == null) return const SizedBox.shrink();
    return ReplyWall(
      senderKey: _senderKeyFor,
      timeOf: (row) => _rows[row.id]?.time,
      index: index,
      target: target,
      failed: (row) => _rows[row.id]?.failed == true,
      media: (row) => _buildMedia(row, allMedia),
      preview: _replyPreview,
      onMessageTap: showBubbleMenu,
      onDoubleTap: (row) => _applyReaction(row.id, '❤️'),
      close: _closeReplies,
      sender: _resolveSenderName,
      avatar: _resolveSenderAvatar,
    );
  }
}
