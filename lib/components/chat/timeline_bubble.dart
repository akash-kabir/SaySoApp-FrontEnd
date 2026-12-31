import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;
import '../../core/theme/app_palette.dart';
import '../../models/chat_models.dart';
import '../../services/api/websocket_service.dart';
import '../user_avatar.dart';
import 'fullscreen_image_viewer.dart';
import 'imessage_bubble.dart';
import 'reaction_motion.dart';
import 'swipe_to_reply_wrapper.dart';

class ChatReceipt extends StatelessWidget {
  const ChatReceipt({super.key, required this.status, this.seen})
    : onRetry = null;
  const ChatReceipt.failed({super.key, this.onRetry})
    : status = null,
      seen = null;

  final MessageReceiptStatus? status;
  final Widget? seen;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (status == MessageReceiptStatus.sending && seen == null) {
      return ValueListenableBuilder(
        valueListenable: WebSocketService.connection,
        builder: (context, state, _) => _receipt(context, state),
      );
    }
    return _receipt(context, ChatConnection.normal);
  }

  Widget _receipt(BuildContext context, ChatConnection connection) {
    final failed = status == null;
    final sending = status == MessageReceiptStatus.sending && seen == null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final label = switch (status) {
      null => onRetry == null ? 'Not sent' : 'Failed · Tap to retry',
      MessageReceiptStatus.sending =>
        connection == ChatConnection.offline
            ? 'Waiting for connection'
            : 'Sending…',
      MessageReceiptStatus.sent => 'Sent',
      MessageReceiptStatus.delivered => 'Delivered',
      MessageReceiptStatus.read => 'Seen',
    };
    const errorColor = Color(0xFFFF453A);
    final text =
        seen ??
        Text(
          label,
          style: TextStyle(
            color: failed ? errorColor : context.colors.textSecondary,
            fontSize: 11.5,
            height: 1.3,
            fontWeight: FontWeight.w500,
          ),
        );
    final content = failed
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                onRetry == null ? Icons.error_outline : Icons.refresh_rounded,
                size: 15,
                color: errorColor,
              ),
              const SizedBox(width: 4),
              Flexible(child: text),
            ],
          )
        : text;
    return Padding(
      padding: const EdgeInsets.only(top: 4, right: 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 16),
        child: TweenAnimationBuilder<double>(
          key: ValueKey(seen == null ? label : 'seen'),
          tween: Tween(begin: 0, end: 1),
          // Reserve the line immediately, but skip the flash for fast ACKs.
          duration: reduced
              ? Duration.zero
              : Duration(milliseconds: sending ? 270 : 155),
          curve: sending && !reduced
              ? const Interval(.55, 1, curve: Curves.easeOutCubic)
              : Curves.easeOutCubic,
          builder: (_, t, child) => Opacity(
            opacity: sending ? t : .45 + .55 * t,
            child: failed
                ? Transform.scale(
                    scale: .94 + .06 * t,
                    alignment: Alignment.centerRight,
                    child: child,
                  )
                : Transform.translate(
                    offset: Offset(0, 3 * (1 - t)),
                    child: child,
                  ),
          ),
          child: onRetry == null
              ? content
              : Semantics(
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onRetry,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: content,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

Widget buildTimelineBubble(
  BuildContext context,
  ChatMessage message, {
  required bool showTail,
  required bool selected,
  required bool deleted,
  required double maxWidth,
  required bool swipeEnabled,
  required VoidCallback onReply,
  double fontSize = 16,
  Widget? media,
  Widget? voice,
  Widget Function(Widget)? withSender,
}) {
  final outgoing = message.isMe;
  final alignment = outgoing ? Alignment.centerRight : Alignment.centerLeft;
  Widget swipe(Widget child) => Align(
    alignment: alignment,
    child: SwipeToReplyWrapper(
      enabled: swipeEnabled,
      onReply: onReply,
      child: child,
    ),
  );

  // For group attachments the avatar stays still during a swipe.
  if (media != null) {
    final bubble = swipe(media);
    return withSender == null
        ? bubble
        : Align(alignment: alignment, child: withSender(bubble));
  }

  final border = selected ? AppPalette.primaryDark : Colors.transparent;
  final colors = context.colors;
  final textColor = outgoing
      ? (deleted ? Colors.white70 : colors.textOnPrimary)
      : (deleted ? colors.textSecondary : colors.textPrimary);
  final content =
      voice ??
      (!outgoing && message.hasPhotos
          ? _legacyPhoto(context, message, border)
          : IMessageBubble(
              isMe: outgoing,
              showTail: showTail,
              color: outgoing ? colors.bubbleOutgoing : colors.bubbleIncoming,
              borderColor: border,
              maxWidth: maxWidth,
              child: Text(
                message.text,
                key: ValueKey(message.id),
                style: TextStyle(
                  color: textColor,
                  fontSize: fontSize,
                  fontStyle: deleted ? FontStyle.italic : FontStyle.normal,
                  letterSpacing: -0.15,
                  height: 1.27,
                ),
              ),
            ));
  return swipe(withSender?.call(content) ?? content);
}

Widget _legacyPhoto(BuildContext context, ChatMessage message, Color border) {
  final tag = 'img_${message.id}';
  final url = message.photoUrls.first;
  return Container(
    decoration: BoxDecoration(
      border: Border.all(color: border, width: 1.5),
      borderRadius: BorderRadius.circular(19.5),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: GestureDetector(
        onTap: () =>
            FullscreenImageViewer.open(context, imageUrl: url, heroTag: tag),
        child: Hero(
          tag: tag,
          child: CachedNetworkImage(
            imageUrl: url,
            width: 250,
            height: 185,
            fit: BoxFit.cover,
          ),
        ),
      ),
    ),
  );
}

Widget groupSenderChrome(
  BuildContext context,
  Widget content, {
  required String senderKey,
  required String senderName,
  required String senderAvatar,
  required bool isFirstInGroup,
  required bool isLastInGroup,
}) {
  return Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: const EdgeInsets.only(right: 4, bottom: 1),
        child: isLastInGroup
            ? UserAvatar(
                imageUrl: senderAvatar,
                name: senderName,
                identity: senderKey,
                size: 28,
              )
            : const SizedBox(width: 28, height: 28),
      ),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isFirstInGroup && senderName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 17, bottom: 3),
                child: Text(
                  senderName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            content,
          ],
        ),
      ),
    ],
  );
}

Widget timelineReaction(
  BuildContext context,
  ChatMessage msg, {
  bool isSelectionMode = false,
  ValueChanged<String>? remove,
}) {
  final emoji = msg.singleReaction;
  return Transform.translate(
    key: ValueKey(msg.timelineId),
    offset: const Offset(0, -6),
    child: ReactionMotion(
      emoji: emoji,
      child: emoji == null
          ? null
          : AnimatedPadding(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.only(
                left: msg.isMe ? 0 : (isSelectionMode ? 32.0 : 0.0) + 8.0,
                right: msg.isMe ? 8.0 : 0.0,
              ),
              child: GestureDetector(
                onTap: remove == null ? null : () => remove(msg.id),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: context.colors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: context.colors.scaffoldBackground,
                      width: 2,
                    ),
                  ),
                  child: Text(emoji, style: const TextStyle(fontSize: 13)),
                ),
              ),
            ),
    ),
  );
}
