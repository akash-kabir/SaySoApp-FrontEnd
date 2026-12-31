import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../models/chat_models.dart';
import '../../models/reply_index.dart';
import '../user_avatar.dart';
import 'imessage_bubble.dart';
import 'reaction_motion.dart';

String replyLabel(int count) => count == 1 ? '1 Reply' : '$count Replies';

// Below the rounded edge of a text bubble, centered on group avatars.
const _threadX = 14.0;

String replyPreview(ChatMessage row, String? mediaPreview) {
  if (row.isDeleted) return 'This message was deleted';
  if (mediaPreview != null) return mediaPreview;
  if (row.text.isNotEmpty) return row.text;
  if (row.isVoiceNote) return 'Voice message';
  return row.hasPhotos ? 'Photo' : 'Attachment';
}

String replyHint(ChatMessage? target, String Function(ChatMessage) preview) {
  if (target == null) return 'Message';
  if (target.replyToId?.isNotEmpty != true) return 'Reply';
  final text = preview(target).replaceAll(RegExp(r'\s+'), ' ').trim();
  return text.isEmpty ? 'Reply' : 'Reply to “$text”';
}

/// Wrap the whole timeline row so the line includes spacing and receipts.
class LinkedReply extends StatelessWidget {
  const LinkedReply({
    super.key,
    required this.index,
    required this.message,
    required this.previous,
    this.next,
    this.avatar,
    this.senderKey,
    this.sender,
    required this.preview,
    required this.open,
    required this.child,
  });

  final ReplyIndex index;
  final ChatMessage message;
  final ChatMessage? previous, next;
  final String Function(ChatMessage) preview;
  final String Function(ChatMessage)? avatar, sender, senderKey;
  final ValueChanged<ChatMessage>? open;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (message.isDeleted || !index.linked(message)) return child;
    final colors = context.colors;
    final blue = context.isDarkMode
        ? const Color(0xFF69B4FF)
        : colors.bubbleOutgoing;
    final root = index.rootOf(message);
    final isReply = root.id != message.id;
    final count = index.count(root);
    final group = avatar != null;
    final isLegacy = !isReply && message.replyToText?.isNotEmpty == true;
    final mine = isLegacy ? message.replyToSender == 'You' : root.isMe;
    final connected =
        isReply && previous != null && index.rootOf(previous!).id == root.id;
    final continues =
        next != null &&
        index.parentOf(next!) != null &&
        index.rootOf(next!).id == root.id;
    final ghost = isLegacy || (isReply && !connected);
    final link = isReply || isLegacy;
    // Keep every segment on the root's side, including the first reply.
    // Adding a second reply should only extend the existing connector.
    final right = mine;
    final line = Color.alphaBlend(
      colors.textSecondary.withValues(alpha: context.isDarkMode ? .36 : .23),
      colors.scaffoldBackground,
    );
    final groupAvatar = group && !mine;
    final side = mine ? Alignment.centerRight : Alignment.centerLeft;

    Widget lead(Widget header, {bool label = false}) => Stack(
      children: [
        header,
        Positioned(
          left: right ? null : _threadX - 1,
          right: right ? _threadX - 1 : null,
          bottom: 0,
          top: label ? 1 : null,
          height: label ? null : 12,
          width: 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: line,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(1),
              ),
            ),
          ),
        ),
      ],
    );

    Widget counter({bool besideLine = false}) => Align(
      alignment: root.isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: open == null ? null : () => open!(root),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              !root.isMe && group
                  ? 48
                  : besideLine && !root.isMe
                  ? 28
                  : 16,
              0,
              besideLine && root.isMe ? 28 : 16,
              8,
            ),
            child: Text(
              replyLabel(count),
              style: TextStyle(
                fontSize: 13,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: blue,
              ),
            ),
          ),
        ),
      ),
    );

    if (!link) {
      return Column(
        children: [
          child,
          if (count > 0)
            continues
                ? lead(counter(besideLine: true), label: true)
                : counter(),
        ],
      );
    }
    final row = CustomPaint(
      painter: _ThreadLine(
        line,
        right: right,
        end: !continues,
        sameSide: message.isMe == right,
        avatar: group && !right,
      ),
      child: child,
    );
    if (!ghost) return row;

    final quoted = isLegacy
        ? (index.find(message.replyToId)?.isDeleted == true
              ? 'This message was deleted'
              : message.replyToText!)
        : preview(root);
    final color = mine ? blue : colors.textSecondary;
    final showCount = isReply && count > 1;
    final outlined = Align(
      alignment: side,
      child: GestureDetector(
        onTap: isReply && open != null ? () => open!(root) : null,
        child: Semantics(
          label: 'In reply to',
          button: isReply && open != null,
          child: Padding(
            padding: EdgeInsets.only(top: 10, bottom: showCount ? 4 : 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (groupAvatar && !isLegacy)
                  SizedBox(
                    width: 32,
                    child: Center(
                      child: UserAvatar(
                        identity: senderKey?.call(root),
                        imageUrl: avatar!(root),
                        name: sender?.call(root),
                        size: 21,
                      ),
                    ),
                  )
                else if (groupAvatar)
                  const SizedBox(width: 32),
                Flexible(
                  child: IMessageBubble(
                    isMe: mine,
                    maxWidth: MediaQuery.sizeOf(context).width * .71,
                    color: colors.scaffoldBackground,
                    borderColor: color.withValues(alpha: .32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    child: Text(
                      quoted,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.24,
                        letterSpacing: -.14,
                        color: color,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Column(
      children: [
        showCount ? outlined : lead(outlined),
        if (showCount) lead(counter(besideLine: true), label: true),
        row,
        if (isLegacy && count > 0) counter(),
      ],
    );
  }
}

/// Adjacent cells meet at their boundaries. A loop marks a reply on the
/// opposite side, without drawing a horizontal rule through the conversation.
class _ThreadLine extends CustomPainter {
  const _ThreadLine(
    this.color, {
    required this.right,
    required this.end,
    required this.sameSide,
    required this.avatar,
  });
  final Color color;
  final bool right, end, sameSide, avatar;

  @override
  void paint(Canvas canvas, Size size) {
    // Same-side bubbles interrupt the line. The next row resumes it.
    if (sameSide && !avatar) return;
    canvas.save();
    if (right) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final h = size.height;
    const x = _threadX;
    final path = Path();
    path.moveTo(x, 0);
    if (sameSide) {
      path.lineTo(x, end ? (h - 38).clamp(0.0, h) : h);
    } else if (end) {
      // Finish opposite the last bubble, above any delivery receipt.
      final y = (h * .5).clamp(0.0, 26.0);
      final radius = y.clamp(0.0, 16.0);
      path.lineTo(x, y - radius);
      path.quadraticBezierTo(x, y, x + radius, y);
      path.lineTo(x + 28, y);
    } else {
      final mid = h * .47;
      path.lineTo(x, mid - 12);
      path.cubicTo(x, mid + 9, x + 14, mid + 8, x + 12, mid);
      path.cubicTo(x + 10, mid - 8, x, mid - 5, x, mid + 11);
      path.lineTo(x, h);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThreadLine old) =>
      color != old.color ||
      right != old.right ||
      end != old.end ||
      sameSide != old.sameSide ||
      avatar != old.avatar;
}

/// Frost the whole conversation, including the area behind the composer.
class ReplyBackdrop extends StatelessWidget {
  const ReplyBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: ColoredBox(
          color: context.colors.scaffoldBackground.withValues(alpha: .68),
        ),
      ),
    );
  }
}

/// Shares the conversation's existing composer, draft and send path.
class ReplyWall extends StatelessWidget {
  const ReplyWall({
    super.key,
    required this.index,
    required this.target,
    required this.preview,
    required this.onMessageTap,
    this.onDoubleTap,
    required this.close,
    this.senderKey,
    this.timeOf,
    this.sender,
    this.avatar,
    this.media,
    this.failed,
    this.fontSize = 16,
  });

  final ReplyIndex index;
  final ChatMessage target;
  final String Function(ChatMessage) preview;
  final String Function(ChatMessage)? sender, avatar;
  final Widget? Function(ChatMessage)? media;
  final bool Function(ChatMessage)? failed;
  final void Function(ChatMessage, BuildContext) onMessageTap;
  final ValueChanged<ChatMessage>? onDoubleTap;
  final VoidCallback close;
  final String Function(ChatMessage)? senderKey;
  final DateTime? Function(ChatMessage)? timeOf;
  final double fontSize;

  bool _grouped(ChatMessage a, ChatMessage b) {
    if (!index.canGroup(a, b) || senderKey?.call(a) != senderKey?.call(b)) {
      return false;
    }
    final start = timeOf?.call(a);
    final end = timeOf?.call(b);
    return start == null ||
        end == null ||
        end.difference(start).inMinutes.abs() < 2;
  }

  @override
  Widget build(BuildContext context) {
    final rows = index.thread(target);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: close,
        child: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 44, bottom: 6),
                child: TweenAnimationBuilder<double>(
                  duration: duration,
                  tween: Tween(begin: 0, end: 1),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, child) => Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, (1 - t) * 8),
                      child: child,
                    ),
                  ),
                  child: ListView.builder(
                    primary: false,
                    reverse: true,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final pos = rows.length - 1 - i;
                      final row = rows[pos];
                      return _bubble(
                        context,
                        row,
                        first: pos == 0 || !_grouped(rows[pos - 1], row),
                        last: i == 0 || !_grouped(row, rows[pos + 1]),
                      );
                    },
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 8,
                child: IconButton(
                  tooltip: 'Close replies',
                  icon: const Icon(CupertinoIcons.xmark_circle_fill, size: 23),
                  color: context.colors.textSecondary.withValues(alpha: .65),
                  onPressed: close,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(
    BuildContext context,
    ChatMessage row, {
    required bool first,
    required bool last,
  }) {
    final colors = context.colors;
    final name = !row.isMe ? sender?.call(row) ?? '' : '';
    final attachment = media?.call(row);
    final selected = row.id == target.id;
    return Padding(
      key: ValueKey(row.timelineId),
      padding: EdgeInsets.only(top: first ? 5 : 1.5, bottom: last ? 5 : 1.5),
      child: Align(
        alignment: row.isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Semantics(
          button: true,
          selected: selected,
          label: 'Message actions',
          child: Builder(
            builder: (bubble) => RepaintBoundary(
              child: GestureDetector(
                onTap: () => onMessageTap(row, bubble),
                onDoubleTap: onDoubleTap == null
                    ? null
                    : () => onDoubleTap!(row),
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (!row.isMe && avatar != null) ...[
                      if (last)
                        UserAvatar(
                          identity: senderKey?.call(row),
                          imageUrl: avatar!(row),
                          name: name,
                          size: 28,
                        )
                      else
                        const SizedBox(width: 28),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Column(
                        crossAxisAlignment: row.isMe
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          if (first && name.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 12,
                                bottom: 3,
                              ),
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          if (attachment != null)
                            HeroMode(enabled: false, child: attachment)
                          else
                            IMessageBubble(
                              isMe: row.isMe,
                              showTail: last,
                              maxWidth: MediaQuery.sizeOf(context).width * .77,
                              color: colors.bubble(row.isMe),
                              child: Text(
                                preview(row),
                                style: TextStyle(
                                  color: colors.bubbleText(row.isMe),
                                  fontSize: fontSize,
                                  letterSpacing: -.2,
                                  height: 1.3,
                                ),
                              ),
                            ),
                          ReactionMotion(
                            emoji: row.singleReaction,
                            child: row.singleReaction == null
                                ? null
                                : Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    child: Text(row.singleReaction!),
                                  ),
                          ),
                          if (row.isMe && failed?.call(row) == true)
                            const Padding(
                              padding: EdgeInsets.only(top: 3),
                              child: Text(
                                'Not sent',
                                style: TextStyle(
                                  color: Color(0xFFFF453A),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
