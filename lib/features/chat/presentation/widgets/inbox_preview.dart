import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sayso_app/components/chat/chat_background.dart';
import 'package:sayso_app/components/chat/chat_media.dart';
import 'package:sayso_app/components/chat/chat_timeline.dart';
import 'package:sayso_app/components/chat/day_header_label.dart';
import 'package:sayso_app/components/chat/group_member_directory.dart';
import 'package:sayso_app/components/chat/group_timeline_row.dart';
import 'package:sayso_app/components/chat/reply_thread.dart';
import 'package:sayso_app/components/chat/timeline_bubble.dart';
import 'package:sayso_app/components/user_avatar.dart';
import 'package:sayso_app/core/theme/app_colors.dart';
import 'package:sayso_app/models/chat_models.dart';
import 'package:sayso_app/models/reply_index.dart';
import 'package:sayso_app/providers/chat_providers.dart';
import 'package:sayso_app/services/storage/history_repository.dart' as history;
import 'package:sayso_app/services/storage/storage_service.dart';
import '../providers/chat_provider.dart' as domain;

enum PreviewAction { read, pin, info }

Future<PreviewAction?> showInboxPreview(BuildContext context, ChatItem chat) {
  final owner = StorageService.historyOwner;
  final reduced = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<PreviewAction>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black38,
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 230),
    transitionBuilder: (context, animation, _, child) {
      if (reduced) return child;
      final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: progress,
        child: ScaleTransition(
          scale: Tween(begin: .91, end: 1.0).animate(progress),
          child: child,
        ),
      );
    },
    pageBuilder: (context, animation, _) {
      final colors = context.colors;
      Widget action(PreviewAction value, String title, IconData icon) =>
          InkWell(
            onTap: () => Navigator.pop(context, value),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(fontSize: 16, color: colors.textPrimary),
                    ),
                  ),
                  Icon(icon, size: 20, color: colors.textPrimary),
                ],
              ),
            ),
          );
      Widget panel(double width) => Material(
        color: colors.scaffoldBackground,
        elevation: 10,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(22),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  UserAvatar(
                    name: chat.name,
                    identity: chat.id,
                    imageUrl: chat.avatarUrl,
                    size: 30,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      chat.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: .5, color: colors.divider),
            Expanded(
              child: ChatBackground.layer(
                chat.id,
                child: _PreviewMessages(owner, chat, width),
              ),
            ),
          ],
        ),
      );

      final options = Material(
        color: colors.card,
        elevation: 8,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(18),
        child: SingleChildScrollView(
          primary: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (chat.unreadCount > 0) ...[
                action(
                  PreviewAction.read,
                  'Mark as read',
                  CupertinoIcons.envelope_open,
                ),
                Divider(height: 1, thickness: .5, color: colors.divider),
              ],
              action(
                PreviewAction.pin,
                chat.isPinned ? 'Unpin' : 'Pin',
                chat.isPinned ? CupertinoIcons.pin_slash : CupertinoIcons.pin,
              ),
              Divider(height: 1, thickness: .5, color: colors.divider),
              action(
                PreviewAction.info,
                chat.isGroup ? 'Group info' : 'Contact info',
                CupertinoIcons.info_circle,
              ),
            ],
          ),
        ),
      );

      return Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: panel(bounds.maxWidth)),
                          const SizedBox(height: 10),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: 260,
                              maxHeight: bounds.maxHeight * .43,
                            ),
                            child: options,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _PreviewMessages extends ConsumerStatefulWidget {
  const _PreviewMessages(this.owner, this.chat, this.width);

  final String owner;
  final ChatItem chat;
  final double width;

  @override
  ConsumerState<_PreviewMessages> createState() => _PreviewMessagesState();
}

class _PreviewMessagesState extends ConsumerState<_PreviewMessages> {
  static const _pageSize = 40;
  late final _history = _PreviewHistory(widget.chat);
  final _session = StorageService.sessionVersion;
  Map<String, dynamic>? _oldest;
  bool _more = true;
  bool _loading = false;
  bool _failed = false;

  bool get _current =>
      mounted &&
      _session == StorageService.sessionVersion &&
      widget.owner == StorageService.historyOwner;

  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  // Read local history only. Joining the live chat would clear notifications
  // and start sending read receipts as messages come into view.
  Future<void> _loadPage() async {
    if (!_current || _loading || !_more || widget.owner.isEmpty) return;
    _loading = true;
    final store = StorageService.historyRepository;
    final kind = widget.chat.isGroup ? 'group' : 'direct';
    final cursor = _oldest;
    try {
      final page = cursor == null
          ? await store.loadLatest(
              widget.owner,
              kind,
              widget.chat.id,
              limit: _pageSize,
            )
          : await store.loadBefore(
              widget.owner,
              kind,
              widget.chat.id,
              beforeTsMs: history.messageTime(cursor),
              beforeId: (cursor['id'] ?? cursor['serverId']).toString(),
              limit: _pageSize,
            );
      if (!_current) return;
      if (page.isNotEmpty) {
        _history.prepend(page);
        _oldest = page.first;
      }
      _more = page.length == _pageSize;
      _failed = false;
    } catch (_) {
      _failed = true;
    } finally {
      _loading = false;
      if (_current) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    final count = _history.rows.length;
    if (count == 0 && (!_more || widget.owner.isEmpty)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
            widget.chat.message.isEmpty
                ? 'No messages yet'
                : widget.chat.message,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.colors.textSecondary),
          ),
        ),
      );
    }
    final font = ref.watch(
      appearanceSettingsProvider.select((s) => s.fontSize),
    );
    return ListView.builder(
      reverse: true,
      primary: false,
      padding: const EdgeInsets.fromLTRB(12, 4, 14, 10),
      itemCount: count + (_more ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == count) {
          if (_failed) {
            return TextButton(
              onPressed: _loadPage,
              child: const Text('Couldn’t load messages. Retry'),
            );
          }
          // The lazy list builds this row just before the oldest visible page.
          _loadPage();
          return const SizedBox.shrink();
        }
        return _history.buildRow(context, count - 1 - i, widget.width, font);
      },
    );
  }
}

class _PreviewHistory {
  final ChatItem chat;
  final members = GroupMemberDirectory();
  final groups = <String, GroupTimelineRow>{};
  final stacks = <String, List<domain.ChatMessage>>{};
  final timeline = ChatTimeline();
  List<ChatMessage> rows = const [];
  late List<DateTime> times;
  late ReplyIndex replies;
  Map<String, domain.ChatMessage> byId = {};
  late List<domain.ChatMessage> allMedia;
  int lastRead = -1;

  _PreviewHistory(this.chat) {
    if (!chat.isGroup) return;
    members.loadMembers(StorageService.contactsBox.values, contacts: true);
    final group = (StorageService.userPrefsBox.get('local_groups') as List?)
        ?.whereType<Map>()
        .where((g) => g['id'] == chat.id)
        .firstOrNull;
    members.loadCache(group?['memberMeta']);
  }

  void prepend(List<Map<String, dynamic>> records) {
    // An album or reply can straddle the page boundary.
    stacks.clear();
    if (!chat.isGroup) {
      timeline.update([
        ...records.map(domain.ChatMessage.fromMap),
        ...byId.values,
      ], chat.name);
      rows = timeline.rows;
      times = timeline.times;
      byId = timeline.byId;
      allMedia = byId.values.toList();
      replies = timeline.replies;
      lastRead = timeline.lastReadOutgoingIndex;
      return;
    }
    for (final record in records) {
      final id = record['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      // Never revive a removed attachment from older cached fields.
      final removed =
          record['isDeleted'] == true ||
          record['status'] == 'deleted' ||
          record['text'] == '[deleted]';
      groups[id] = groupTimelineRow(
        id,
        removed
            ? {
                ...record,
                'text': 'This message was deleted',
                'isDeleted': true,
                'mediaJson': null,
                'audioJson': null,
                'hasPhotos': false,
                'photoUrls': null,
                'singleReaction': null,
              }
            : record,
        live: false,
      );
    }
    sortGroupTimeline(groups);
    rows = [for (final entry in groups.values) entry.row];
    times = [for (final entry in groups.values) entry.time];
    byId = {for (final entry in groups.values) entry.row.id: ?entry.media};
    allMedia = byId.values.toList();
    replies = ReplyIndex(rows);
  }

  String senderKey(ChatMessage row) {
    if (row.isMe) return '__me__';
    final id = groups[row.id]?.senderId ?? '';
    return id.isEmpty || id == 'peer' ? row.senderName ?? '__peer__' : id;
  }

  String name(ChatMessage row) =>
      members.names[senderKey(row)] ?? row.senderName ?? '';
  String photo(ChatMessage row) =>
      members.photo(groups[row.id]?.senderId, row.senderAvatar);

  Widget buildRow(BuildContext context, int i, double width, double font) {
    if (shouldSkipMediaRow(
      i,
      rows: rows,
      times: times,
      replies: replies,
      byId: byId,
      stacks: stacks,
      isGroup: chat.isGroup,
    )) {
      return const SizedBox.shrink();
    }
    final msg = rows[i];
    final stack = stacks[msg.id];
    final start = i + 1 - (stack?.length ?? 1);
    final previous = start == 0 ? null : rows[start - 1];
    final next = i + 1 == rows.length ? null : rows[i + 1];
    final gap = hasTimelineGapBefore(times, start);
    bool sameSender(ChatMessage other) =>
        !chat.isGroup || senderKey(other) == senderKey(msg);
    final first =
        previous == null ||
        gap ||
        !sameSender(previous) ||
        !replies.canGroup(previous, msg);
    final last =
        next == null ||
        hasTimelineGapBefore(times, i + 1) ||
        !sameSender(next) ||
        !replies.canGroup(msg, next);
    final source = byId[msg.id];
    final bubble = buildTimelineBubble(
      context,
      msg,
      showTail: last,
      selected: false,
      deleted: msg.isDeleted,
      maxWidth: chat.isGroup ? width * .82 - (msg.isMe ? 0 : 32) : width * .78,
      fontSize: chat.isGroup ? 16 : font,
      swipeEnabled: false,
      onReply: () {},
      media: buildChatMedia(
        source,
        isMe: msg.isMe,
        isGroup: chat.isGroup,
        allMessages: allMedia,
        stack: stack,
      ),
      withSender: !chat.isGroup || msg.isMe
          ? null
          : (child) => groupSenderChrome(
              context,
              child,
              senderKey: senderKey(msg),
              senderName: name(msg),
              senderAvatar: photo(msg),
              isFirstInGroup: first,
              isLastInGroup: last,
            ),
    );

    // Leave scrolling on the outer ListView. Media taps, replies and reactions
    // cannot open a viewer, download files or mutate the conversation.
    return IgnorePointer(
      child: Column(
        children: [
          if (startsChatDay(times, start)) ChatDayHeading(times[start]),
          LinkedReply(
            index: replies,
            message: msg,
            previous: previous,
            next: next,
            preview: (row) => replyPreview(row, byId[row.id]?.previewText),
            avatar: chat.isGroup ? photo : null,
            sender: chat.isGroup ? name : null,
            senderKey: chat.isGroup ? senderKey : null,
            open: null,
            child: Padding(
              padding: EdgeInsets.only(
                top: gap
                    ? 10
                    : first
                    ? 6
                    : 1.5,
                bottom: last ? 5 : 1.5,
              ),
              child: Column(
                crossAxisAlignment: msg.isMe
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  bubble,
                  if (msg.singleReaction != null)
                    timelineReaction(context, msg),
                  if (!chat.isGroup &&
                      msg.isMe &&
                      !msg.isDeleted &&
                      (i == lastRead || i == rows.length - 1))
                    source?.status == domain.MessageStatus.failed
                        ? const ChatReceipt.failed()
                        : ChatReceipt(status: msg.status),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
