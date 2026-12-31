import 'dart:async';
import 'dart:convert';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/chat/presentation/providers/chat_provider.dart' as domain;
import '../features/chat/presentation/typing_signal.dart';
import '../features/chat/presentation/widgets/rich_attachment_bubbles.dart';
import '../features/chat/presentation/providers/conversations_provider.dart' show conversationsProvider, typingUsersProvider;
import '../features/contacts/domain/contact_model.dart';
import '../services/api/api_service.dart';
import '../services/api/websocket_service.dart';
import '../services/media/attachment_payload.dart';
import '../components/chat/chat_composer.dart';
import '../services/storage/storage_service.dart';
import '../services/notification/chat_alerts.dart';
import '../models/chat_models.dart';
import '../providers/chat_providers.dart';
import '../components/chat/chat_interactions.dart';
import '../components/chat/message_context_menu.dart';
import '../components/chat/message_selection_control.dart';
import '../components/chat/chat_timeline.dart';
import '../components/chat/reply_thread.dart';
import '../components/chat/day_header_label.dart';
import '../components/chat/chat_header.dart';
import '../components/chat/chat_background.dart';
import '../components/chat/typing_indicator_bubble.dart';
import '../components/chat/timeline_bubble.dart';
import '../components/chat/chat_media.dart';
import 'forward_to_screen.dart';

class DirectChatScreen extends ConsumerStatefulWidget {
  final VoidCallback onBack;
  final VoidCallback onProfileClick;
  final String contactName;
  final String avatarUrl;
  final SaysoContact peer;
  final bool focusComposer;

  const DirectChatScreen({
    super.key,
    required this.onBack,
    required this.onProfileClick,
    this.contactName = 'Sayso User',
    this.avatarUrl = '',
    required this.peer,
    this.focusComposer = false,
  });

  @override
  ConsumerState<DirectChatScreen> createState() => _DirectChatScreenState();
}

class _DirectChatScreenState extends ConsumerState<DirectChatScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, ChatInteractions<DirectChatScreen> {
  late final domain.ChatNotifier _chatNotifier;
  late final String _owner;
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  late final _typing = TypingSignal(
    (active) => WebSocketService.sendTypingStatus(widget.peer.id, active),
  );
  bool _isPeerOnline = false;
  DateTime? _peerLastSeen;
  Timer? _presenceTimer;
  void _presenceEvent(Map<String,dynamic> e){
   if(mounted && e['type']=='presence_changed' && e['peer_id']==widget.peer.id) _fetchPresence();
  }
  void _onWsReconnected() {
    if (!mounted) return;
    WebSocketService.watchPresence(widget.peer.id);
    _fetchPresence();
    _queueVisibleReads();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _typing.stop();
    if (state == AppLifecycleState.resumed && mounted) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        unawaited(ChatAlerts.clear(_owner, widget.peer.id));
      }
      WebSocketService.watchPresence(widget.peer.id);
      _chatNotifier.refreshOnResume(widget.peer.id);
      _fetchPresence();
      _queueVisibleReads();
    }
  }
  final _timeline = ChatTimeline();
  Map<String, domain.ChatMessage> get _domainMessagesById => _timeline.byId;
  List<domain.ChatMessage> _allDomainMessages = const [];
  final Map<String, List<domain.ChatMessage>> _imageStacksById = {};

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
    _owner = StorageService.historyOwner;
    _chatNotifier = ref.read(domain.chatProvider.notifier);
    final chat = ref.read(conversationsProvider)
        .where((chat) => chat.peer.id == widget.peer.id).firstOrNull;
    unreadBoundary.capture(chat?.unreadCount ?? 0, chat?.lastMessageId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _chatNotifier.initChat(widget.peer).whenComplete(finishInitialHistory);
      if (widget.focusComposer) _focusNode.requestFocus();
      unawaited(ChatAlerts.clear(_owner, widget.peer.id));
      _fetchPresence();
    });
    WidgetsBinding.instance.addObserver(this);
    WebSocketService.addListener(_presenceEvent);
    WebSocketService.addReconnectCallback(_onWsReconnected);
    WebSocketService.watchPresence(widget.peer.id);
    _presenceTimer = Timer.periodic(
      const Duration(minutes: 2),
      (_) => _fetchPresence(),
    );
  }

  Future<void> _fetchPresence() async {
    try {
      final res = await ApiService.get('/users/${widget.peer.id}/presence');
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (!mounted) return;
        setState(() {
          _isPeerOnline = data['is_online'] == true;
          final lastSeenStr = data['last_seen']?.toString();
          _peerLastSeen = (lastSeenStr != null && lastSeenStr.isNotEmpty)
              ? DateTime.tryParse(lastSeenStr)?.toLocal()
              : null;
        });
      }
    } catch (_) {}
  }

  String _formatPresenceLabel() {
    if (_isPeerOnline) return 'Online';
    if (_peerLastSeen == null) return '';
    final diff = DateTime.now().difference(_peerLastSeen!);
    if (diff.inMinutes < 1) return 'Last seen just now';
    if (diff.inMinutes < 60) return 'Last seen ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Last seen ${diff.inHours}h ago';
    return 'Offline';
  }

  // ListView prebuilds offscreen bubbles. Only acknowledge rows that
  // intersect the foreground viewport after layout, never the entire thread.
  final _readRows = <String, (BuildContext, double)>{};
  final _readSent = <String>{};
  bool _readCheckScheduled = false;

  void _queueVisibleReads() {
    if (replyingToMessage != null || _readCheckScheduled || _readRows.isEmpty) return;
    _readCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readCheckScheduled = false;
      if (!mounted || replyingToMessage != null || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true ||
          StorageService.userPrefsBox.get('privacy_read_receipts', defaultValue: true) != true) {
        return;
      }
      final peer = widget.peer.id;
      final owner = StorageService.historyOwner;
      if (owner.isEmpty) return;
      // Skip layout and history lookups for rows already acknowledged.
      bool needsReceipt(domain.ChatMessage msg) =>
          msg.senderId == peer && !msg.isMe && !msg.isDeleted &&
          msg.status != domain.MessageStatus.read &&
          msg.status != domain.MessageStatus.sent && !_readSent.contains(msg.id);
      _readRows.removeWhere((id, row) {
        if (!row.$1.mounted) return true;
        final stack = _imageStacksById[id];
        if (stack != null) return !stack.any(needsReceipt);
        final msg = _domainMessagesById[id];
        return msg == null || !needsReceipt(msg);
      });
      final ids = <String>[];
      for (final entry in _readRows.entries) {
        final (row, composerHeight) = entry.value;
        final render = row.findRenderObject();
        if (render is! RenderBox || !render.attached || !render.hasSize) continue;
        final viewport = RenderAbstractViewport.maybeOf(render);
        if (viewport == null) continue;
        final rect = render.localToGlobal(Offset.zero, ancestor: viewport) & render.size;
        final visible = viewport.paintBounds.deflate(1);
        if (rect.bottom <= ChatHeader.height(context)) continue;
        if (rect.top >= visible.bottom - composerHeight) continue;
        if (!rect.overlaps(visible)) continue;
        RenderObject? ancestor = render;
        while (ancestor != null && !(ancestor is RenderOffstage && ancestor.offstage)) {
          ancestor = ancestor.parent;
        }
        if (ancestor != null) return;
        for (final msg in _imageStacksById[entry.key] ??
            <domain.ChatMessage>[?_domainMessagesById[entry.key]]) {
          if (!needsReceipt(msg) ||
              !StorageService.historyRepository.contains(owner, 'direct', peer, msg.id)) {
            continue;
          }
          if (_readSent.add(msg.id)) ids.add(msg.id);
        }
      }
      if (ids.isNotEmpty) WebSocketService.sendReadAck(peer, ids);
    });
  }

  void _onScroll() {
    if (!scrollController.hasClients) return;
    _queueVisibleReads();
    if (scrollController.position.maxScrollExtent > 300 &&
        scrollController.position.pixels >=
            scrollController.position.maxScrollExtent - 200) {
      _chatNotifier.loadMoreHistory();
    }
  }

  domain.ChatMessage? get _replyDomain {
    final row = _timeline.replies.find(replyingToMessage?.id);
    if (row == null || row.isDeleted) return null;
    return _timeline.byId[row.id];
  }

  void _startReplyTo(ChatMessage msg, {bool focus = true}) {
    if (msg.isDeleted || _domainMessagesById[msg.id]?.isDeleted == true) return;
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

  void _sendMessage() {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;

    if (!_chatNotifier.isOpenFor(widget.peer.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot send message: contact unavailable'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    _typing.stop();
    final replyDomain = _replyDomain;
    if (replyingToMessage != null && replyDomain == null) return;
    _chatNotifier.sendMessage(text, replyTo: replyDomain);
    _inputController.clear();
    if (replyDomain == null) scrollToBottom();
  }

  Future<void> _showAttachmentPicker() async {
    final peer = widget.peer.id;
    final replyDomain = _replyDomain;
    final notifier = ref.read(domain.chatProvider.notifier);
    final picked = await AttachmentComposer.pick(context);
    if (!mounted || picked == null || !notifier.isOpenFor(peer)) return;

    if (picked is PickedFileAttachment) {
      HapticFeedback.lightImpact();
      final ok = await notifier.sendFile(
        picked.bytes,
        picked.fileName,
        localPath: picked.path,
        replyTo: replyDomain,
      );
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to upload document. Please retry.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      if (mounted) scrollToBottom();
      return;
    }

    if (picked is! PickedGallery) return;
    final files = picked.files;
    if (files.isEmpty) return;
    HapticFeedback.lightImpact();
    final ok = await notifier.sendAttachments(files.length, (i) async {
      final file = await AttachmentComposer.readFile(files[i]);
      if (file == null) return null;
      return (
        file.bytes,
        AttachmentComposer.isVideoPath(file.path)
            ? fileFields(file.fileName, file.bytes.length)
            : {'media_type': 'image', 'caption': ''},
      );
    }, sourcePath: (i) => files[i].path, replyTo: replyDomain);
    if (!ok && mounted && notifier.isOpenFor(peer)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Some attachments could not be sent. Check the 100 MB limit and try again.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  VoiceSender _prepareVoice() {
    final peer = widget.peer.id;
    return (result) async {
      if (!mounted || !_chatNotifier.isOpenFor(peer)) return;
      final ok = await _chatNotifier.sendVoiceNote(
        result.audioBytes,
        result.durationMs,
        result.waveforms,
        replyTo: _replyDomain,
      );
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to upload voice note. Please retry.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    };
  }

  void _deleteSelectedMessages() {
    if (selectedMessageIds.isEmpty) return;
    HapticFeedback.mediumImpact();
    final idsToDelete = <String>{};
    for (final id in selectedMessageIds) {
      final stack = _imageStacksById[id];
      if (stack != null && stack.isNotEmpty) {
        idsToDelete.addAll(stack.map((m) => m.id));
      } else {
        idsToDelete.add(id);
      }
    }
    ref
        .read(domain.chatProvider.notifier)
        .deleteMessages(idsToDelete.toList());
    clearSelection();
  }

  void _starSelectedMessages() {
    final count = selectedMessageIds.length;
    HapticFeedback.lightImpact();
    ref
        .read(domain.chatProvider.notifier)
        .toggleStarMessages(selectedMessageIds.toList());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$count message${count > 1 ? 's' : ''} starred updated'),
        duration: const Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
      ),
    );
    clearSelection();
  }

  void _copySelectedMessages() => copySelection(
    ref.read(domain.chatProvider).messages
        .where((m) => selectedMessageIds.contains(m.id))
        .map((m) => m.previewText),
  );

  void _forwardSelectedMessages() {
    if (selectedMessageIds.isEmpty) return;
    HapticFeedback.lightImpact();
    final msgs = ref
        .read(domain.chatProvider)
        .messages
        .where((m) => selectedMessageIds.contains(m.id))
        .toList();
    clearSelection();
    if (msgs.isNotEmpty) {
      ForwardToScreen.forward(context, ref, msgs, owner: _owner);
    }
  }

  void _changeUnavailable() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(WebSocketService.isConnected
          ? 'Wait for the message to send, then try again.'
          : 'You’re offline. Reconnect and try again.')),
    );
  }

  void _applyReaction(String messageId, String emoji) {
    if (_chatNotifier.toggleReaction(messageId, emoji)) {
      HapticFeedback.selectionClick();
    } else {
      _changeUnavailable();
    }
    dismissMenu();
  }

  ChatMessage? _findMenuMessage() {
    if (menuMessageId == null) return null;
    final match = _domainMessagesById[menuMessageId];
    if (match == null) return null;
    final dt = match.timestamp;
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return ChatMessage(
      id: match.id,
      text: match.previewText,
      timestamp: '$hour:$minute',
      isMe: match.isMe,
      isDeleted: match.isDeleted,
      status: switch (match.status) {
        domain.MessageStatus.read => MessageReceiptStatus.read,
        domain.MessageStatus.delivered => MessageReceiptStatus.delivered,
        _ => MessageReceiptStatus.sent,
      },
      singleReaction: match.reaction,
    );
  }

  void _removeReaction(String messageId) {
    final existing = _domainMessagesById[messageId]?.reaction;
    if (existing != null && existing.isNotEmpty) {
      _applyReaction(messageId, existing);
    }
  }

  @override
  void dispose() {
    _chatNotifier.clearActiveChat();
    _typing.stop();
    scrollController.removeListener(_onScroll);
    _presenceTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    WebSocketService.removeListener(_presenceEvent);
    WebSocketService.removeReconnectCallback(_onWsReconnected);
    WebSocketService.watchPresence('');
    _inputController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  double _maxBubbleWidth = 280.0;

  @override
  Widget build(BuildContext context) {
    ref.listen(domain.chatProvider, (_, next) {
      final id = next.newMessageId;
      if (id == null || !_chatNotifier.isOpenFor(widget.peer.id)) return;
      if (next.messages.lastOrNull case final message?
          when message.id == id && !message.isMe && !message.isDeleted) {
        noteIncoming(id);
      }
      markNewMessage(id);
    });
    final screenWidth = MediaQuery.sizeOf(context).width;
    _maxBubbleWidth = (screenWidth - 68.0).clamp(200.0, screenWidth * 0.78);
    final chatFontSize = ref.watch(
      appearanceSettingsProvider.select((s) => s.fontSize),
    );

    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      body: Stack(
        children: [
            Positioned.fill(child: ChatBackground.layer(widget.peer.id)),
          ChatViewport(
            header: _buildTopHeader(),
            jump: jumpButton(),
            composer: _buildBottomInputBar(),
            thread: replyingToMessage == null
                ? null
                : _buildReplyWall(replyingToMessage!),
            timeline: (composerHeight) => Consumer(
                  builder: (context, ref, _) {
                    final List<ChatMessage> displayMessages;
                    final List<DateTime> messageTimes;
                    final bool peerTypingNow;
                    final messages = ref.watch(
                      domain.chatProvider.select((state) => state.messages),
                    );
                    peerTypingNow = ref.watch(
                      typingUsersProvider.select(
                        (m) => m[widget.peer.id] ?? false,
                      ),
                    );
                    _timeline.update(messages, widget.contactName);
                    _allDomainMessages = messages;
                    messageTimes = _timeline.times;
                    displayMessages = _timeline.rows;
                    final unread = _chatNotifier.isOpenFor(widget.peer.id)
                        ? unreadBoundary.indexIn(displayMessages)
                        : -1;
                    final replies = _timeline.replies;
                    final lastReadOutgoingIndex = _timeline.lastReadOutgoingIndex;
                    final int typingOffset = peerTypingNow ? 1 : 0;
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
                            parent: BouncingScrollPhysics(),
                          ),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.only(
                      top: ChatHeader.height(context),
                      bottom: composerHeight + 6,
                    ),
                    itemCount: displayMessages.length + typingOffset,
                    findChildIndexCallback: (Key key) {
                      if (key is ValueKey<String>) {
                        final v = key.value;
                        if (v.startsWith('row_')) {
                          return _timeline.reversedIndex(v.substring(4), typingOffset);
                        }
                        if (v.startsWith('stack_skip_')) {
                          return _timeline.reversedIndex(v.substring(11), typingOffset);
                        }
                      }
                      return null;
                    },
                    itemBuilder: (context, index) {
                if (peerTypingNow && index == 0) {
                  return const TypingIndicatorBubble(
                    key: ValueKey('typing_indicator_row'),
                  );
                }
                final msgIndex =
                    displayMessages.length - 1 - (index - typingOffset);
                final msg = displayMessages[msgIndex];
                final nextMsg = msgIndex < displayMessages.length - 1 ? displayMessages[msgIndex + 1] : null;

                if (shouldSkipMediaRow(
                  msgIndex,
                  rows: displayMessages,
                  times: messageTimes,
                  replies: replies,
                  byId: _domainMessagesById,
                  stacks: _imageStacksById,
                  isGroup: false,
                )) {
                  return SizedBox.shrink(key: ValueKey('stack_skip_${msg.timelineId}'));
                }
                final currDomain = _domainMessagesById[msg.id];
                final start = msgIndex + 1 - (_imageStacksById[msg.id]?.length ?? 1);
                final prevMsg = start > 0 ? displayMessages[start - 1] : null;
                final hasTimeGapFromPrev = hasTimelineGapBefore(messageTimes, start);
                final day = startsChatDay(messageTimes, start) ? messageTimes[start] : null;
                final hasTimeGapToNext = hasTimelineGapBefore(messageTimes, msgIndex + 1);
                final isFirstInGroup = prevMsg == null || hasTimeGapFromPrev ||
                    !replies.canGroup(prevMsg, msg);
                final isLastInGroup = nextMsg == null || hasTimeGapToNext ||
                    !replies.canGroup(msg, nextMsg);
                final isSelected = selectedMessageIds.contains(msg.id);

                final double topPadding = hasTimeGapFromPrev ? 10.0 : (isFirstInGroup ? 6.0 : 1.5);
                final double bottomPadding = isLastInGroup ? 5.0 : 1.5;

                return timestampRow(
                  day: day,
                  startsUnread: unread >= start && unread <= msgIndex,
                  message: msg,
                  bottom: bottomPadding + 6.0,
                  onLayout: msg.isMe ? null : (rowContext) {
                    _readRows[msg.id] = (rowContext, composerHeight);
                    _queueVisibleReads();
                  },
                  child: Padding(
                    key: ValueKey(msg.timelineId),
                    padding: const EdgeInsets.only(left: 12, right: 14),
                    child: LinkedReply(
                      index: replies,
                      message: msg,
                      previous: prevMsg,
                      next: nextMsg,
                      preview: _replyPreview,
                      open: isSelectionMode ? null : (row) => _startReplyTo(row, focus: false),
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: topPadding,
                          bottom: bottomPadding,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment:
                              msg.isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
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
                                          tapDownPosition = details.globalPosition;
                                        },
                                        onTap: () {
                                          if (isSelectionMode) {
                                            toggleMessageSelection(msg.id);
                                          } else {
                                            showBubbleMenu(msg, bubbleContext);
                                          }
                                        },
                                    onDoubleTap: () => _applyReaction(msg.id, '❤️'),
                                    onLongPress: () => onMessageHold(msg),
                                    child: ChatBubbleBody(
                                      // Media stacks and poll totals can change independently.
                                      inputs: currDomain?.isMedia == true ? null : (
                                        context.colors, msg, isFirstInGroup, isLastInGroup, isSelected,
                                        isSelectionMode, currDomain?.isDeleted,
                                        _maxBubbleWidth, chatFontSize, isDraggingTimestamps,
                                      ),
                                      buildBody: () => _buildBubbleBody(
                                        msg, isLastInGroup, isSelected, chatFontSize,
                                      ),
                                    ),
                                      ));
                                    },
                                  ),
                                ),
                              ],
                            ),
                            reactionBadge(msg, _removeReaction),
                            if (currDomain?.status == domain.MessageStatus.failed)
                              ChatReceipt.failed(
                                onRetry: () {
                                  final target = _domainMessagesById[msg.id];
                                  if (target != null) {
                                    ref
                                        .read(domain.chatProvider.notifier)
                                        .resendMessage(target.id);
                                  }
                                },
                              )
                            else if (msgIndex == lastReadOutgoingIndex ||
                                (msgIndex == displayMessages.length - 1 &&
                                    msg.isMe &&
                                    currDomain?.status != domain.MessageStatus.deleted &&
                                    msg.status != MessageReceiptStatus.read))
                              ChatReceipt(status: msg.status),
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
                      empty: displayMessages.isEmpty && !peerTypingNow,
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
              confirmed: _domainMessagesById[menuMsg.id]?.canChangeOnServer == true,
              maxBubbleWidth: _maxBubbleWidth,
              bubbleRect: menuBubbleRect,
              preview: menuPreview,
              paragraph: menuText,
              fallbackTop: menuTop,
              fontSize: chatFontSize,
              onDismiss: dismissMenu,
              onReaction: (emoji) => _applyReaction(menuMsg.id, emoji),
              onReply: () => _startReplyTo(menuMsg),
              onForward: () {
                final target = _domainMessagesById[menuMsg.id];
                dismissMenu();
                if (target != null) {
                  ForwardToScreen.forward(context, ref, [target], owner: _owner);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Forwarding is available for synced chats'),
                      duration: Duration(seconds: 1),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              },
              onCopy: () => copyMessage(menuMsg),
              onSelect: () => enterSelectionModeWith(menuMsg.id),
              onDelete: () {
                final target = _domainMessagesById[menuMsg.id];
                if (target != null) {
                  ref.read(domain.chatProvider.notifier).deleteMessage(target);
                }
                dismissMenu();
              },
              onUnsend:
                      _domainMessagesById[menuMsg.id]?.canChangeOnServer == true
                  ? () {
                      if (!_chatNotifier.deleteMessageForEveryone(menuMsg.id)) {
                        _changeUnavailable();
                      }
                      dismissMenu();
                    }
                  : null,
            );
          }),
        ],
      ),
    );
  }

  Widget _buildTopHeader() => ChatHeader(
    chatId: widget.peer.id,
    name: widget.contactName,
    avatarUrl: widget.avatarUrl,
    presence: _formatPresenceLabel(),
    online: _isPeerOnline,
    selectedCount: selectedMessageIds.length,
    onBack: isSelectionMode ? clearSelection : widget.onBack,
    onProfile: widget.onProfileClick,
  );

  Widget _buildBottomInputBar() => ChatComposer(
    controller: _inputController,
    focusNode: _focusNode,
    hint: replyHint(replyingToMessage, _replyPreview),
    onAttach: _showAttachmentPicker,
    onSend: _sendMessage,
    prepareVoice: _prepareVoice,
    onChanged: _typing.changed,
    selection: isSelectionMode
        ? ChatSelectionBar(
            onStar: _starSelectedMessages,
            onForward: _forwardSelectedMessages,
            onCopy: _copySelectedMessages,
            onDelete: _deleteSelectedMessages,
          )
        : null,
  );

  Widget? _buildMedia(ChatMessage msg, {bool inThread = false}) =>
      buildChatMedia(
        _domainMessagesById[msg.id],
        isMe: msg.isMe,
        isGroup: false,
        allMessages: _allDomainMessages,
        stack: inThread ? null : _imageStacksById[msg.id],
      );

  Widget _buildBubbleBody(
    ChatMessage msg,
    bool isLastInGroup,
    bool isSelected,
    double chatFontSize,
  ) {
    final domainMsg = _domainMessagesById[msg.id];
    return buildTimelineBubble(
      context,
      msg,
      showTail: isLastInGroup,
      selected: isSelected,
      deleted: domainMsg?.isDeleted == true,
      maxWidth: _maxBubbleWidth,
      fontSize: chatFontSize,
      swipeEnabled: !isSelectionMode && !isDraggingTimestamps,
      onReply: () => _startReplyTo(msg),
      media: _buildMedia(msg),
    );
  }

  String _replyPreview(ChatMessage row) =>
      replyPreview(row, _domainMessagesById[row.id]?.previewText);

  void _closeReplies() {
    if (menuMessageId != null) return;
    _focusNode.unfocus();
    setState(() => replyingToMessage = null);
    _queueVisibleReads();
  }

  Widget _buildReplyWall(ChatMessage selected) {
    final messages = ref.watch(domain.chatProvider.select((state) => state.messages));
    _timeline.update(messages, widget.contactName);
    final index = _timeline.replies;
    final target = replyTarget(index, selected, _closeReplies);
    if (target == null) return const SizedBox.shrink();
    return ReplyWall(
      timeOf: (row) => _timeline.byId[row.id]?.timestamp,
      index: index,
      target: target,
      failed: (row) => _domainMessagesById[row.id]?.status == domain.MessageStatus.failed,
      media: (row) => _buildMedia(row, inThread: true),
      fontSize: ref.watch(appearanceSettingsProvider.select((s) => s.fontSize)),
      preview: _replyPreview,
      onMessageTap: showBubbleMenu,
      onDoubleTap: (row) => _applyReaction(row.id, '❤️'),
      close: _closeReplies,
    );
  }
}
