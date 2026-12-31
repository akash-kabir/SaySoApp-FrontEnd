import 'dart:math' as math;
import 'dart:ui' as ui show Image, ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;

import '../../models/chat_models.dart';
import '../../shared/widgets/chat_prompts.dart';
import 'message_info_card.dart';
import 'reaction_sheet.dart';

/// Floating preview, reactions and actions for a selected chat message.
class MessageContextMenu extends StatelessWidget {
  const MessageContextMenu({
    super.key,
    required this.message,
    required this.maxBubbleWidth,
    required this.bubbleRect,
    this.preview,
    this.paragraph,
    this.confirmed = true,
    this.groupNames,
    this.readers = const {},
    required this.fallbackTop,
    this.fontSize = 16,
    required this.onDismiss,
    required this.onReaction,
    required this.onReply,
    required this.onForward,
    required this.onCopy,
    required this.onSelect,
    required this.onDelete,
    this.onUnsend,
  });

  final ChatMessage message;
  final double maxBubbleWidth;
  final Rect? bubbleRect;
  final ui.Image? preview;
  final Text? paragraph;
  final bool confirmed;
  final Map<String, String>? groupNames;
  final Set<String> readers;
  final double? fallbackTop;
  final double fontSize;
  final VoidCallback onDismiss;
  final ValueChanged<String> onReaction;
  final VoidCallback onReply;
  final VoidCallback onForward;
  final VoidCallback onCopy;
  final VoidCallback onSelect;
  final VoidCallback onDelete;
  final VoidCallback? onUnsend;

  static const _bubblePadding = EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 11,
  );

  double _estimateBubbleHeight(TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: message.text, style: style),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxBubbleWidth - _bubblePadding.horizontal);
    final height = painter.height + _bubblePadding.vertical;
    painter.dispose();
    return height;
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final menuHeight = message.isMe && onUnsend != null ? 330.0 : 284.0;
    const reactionHeight = 48.0;
    const gap = 10.0;
    final style = TextStyle(
      color: context.colors.bubbleText(message.isMe),
      fontSize: fontSize,
      letterSpacing: -0.2,
      height: 1.3,
    );
    final start = bubbleRect?.top ?? fallbackTop ?? 200.0;
    final height = bubbleRect?.height ?? _estimateBubbleHeight(style);
    final top = pad.top + 12;
    final bottom = pad.bottom + 16;
    final available =
        screen.height - MediaQuery.viewInsetsOf(context).bottom - top - bottom;
    final actionSpace = math.max(
      48.0,
      available - reactionHeight - 2 * gap - 64,
    );
    final cardHeight = math.min(menuHeight, actionSpace);
    final minTop = top + reactionHeight + gap;
    final maxTop = top + available - cardHeight - gap - height;

    // Tall previews extend behind the pinned card. Otherwise move only
    // far enough to fit the reactions above and the actions below the bubble.
    final tall = maxTop < minTop;
    final target = tall ? minTop : start.clamp(minTop, maxTop);
    // Reveal the first line in place instead of sliding in from offscreen.
    final fadeIn = tall && start < minTop;
    final maxHeight = tall
        ? math.max(
            48.0,
            math.min(screen.height * .72, available - reactionHeight - gap),
          )
        : available;
    // Leave enough scroll space to lift the last line clear of the actions.
    final overlap = tall
        ? math.max(
            0.0,
            math.min(height, maxHeight) +
                minTop +
                gap -
                (top + available - cardHeight),
          )
        : 0.0;
    final left = message.isMe ? null : 12.0;
    final right = message.isMe ? 14.0 : null;
    final reactionLeft = math.max(8.0, (screen.width - 310) / 2);

    // Reuse the static contents while the overlay moves and fades in.
    final bubble = RepaintBoundary(
      child: _preview(context, style, maxHeight, overlap),
    );
    final reactions = RepaintBoundary(child: _reactions(context));
    final actions = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: cardHeight),
      child: RepaintBoundary(
        child: SingleChildScrollView(primary: false, child: _actions(context)),
      ),
    );
    return _MenuMotion(
      onDismiss: onDismiss,
      builder: (t, phase, close) {
        // Lay out at the final coordinates once. Move only the painted layers.
        final dy = fadeIn ? 0.0 : (start - target) * (1 - t);
        // Stagger the controls on the same reversible clock. Only the emoji
        // strip gets a small spring, so the text never overshoots its anchor.
        final strip = Curves.easeOutBack.transform(phase);
        final controls = const Interval(.10, 1, curve: Curves.easeOutCubic)
            .transform(phase);
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: close,
                behavior: HitTestBehavior.opaque,
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 12 * t, sigmaY: 12 * t),
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.55 * t),
                  ),
                ),
              ),
            ),
            Positioned(
              top: target,
              left: preview == null && paragraph == null
                  ? left
                  : bubbleRect!.left,
              right: preview == null && paragraph == null ? right : null,
              child: fadeIn
                  ? Opacity(opacity: t, child: bubble)
                  : Transform.translate(offset: Offset(0, dy), child: bubble),
            ),
            Positioned(
              top: tall ? top : target - reactionHeight - gap,
              left: reactionLeft,
              child: Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, (tall ? 0.0 : dy) + 6 * (1 - t)),
                  child: Transform.scale(
                    alignment: Alignment.bottomCenter,
                    scale: .90 + .10 * strip,
                    child: reactions,
                  ),
                ),
              ),
            ),
            Positioned(
              top: tall ? null : target + height + gap,
              bottom: tall ? bottom : null,
              left: left,
              right: right,
              child: Opacity(
                opacity: controls,
                child: Transform.translate(
                  offset: Offset(0, (tall ? 0.0 : dy) - 8 * (1 - controls)),
                  child: Transform.scale(
                    alignment: message.isMe
                        ? Alignment.topRight
                        : Alignment.topLeft,
                    scale: .93 + .07 * controls,
                    child: actions,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _preview(
    BuildContext context,
    TextStyle style,
    double maxHeight,
    double overlap,
  ) {
    final scrollPadding = EdgeInsets.only(bottom: overlap);
    if (preview != null) {
      return SizedBox(
        width: bubbleRect!.width,
        height: math.min(maxHeight, bubbleRect!.height),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(overlap > 0 ? 20 : 0),
          child: SingleChildScrollView(
            primary: false,
            physics: const ClampingScrollPhysics(),
            padding: scrollPadding,
            child: RawImage(
              image: preview,
              width: bubbleRect!.width,
              height: bubbleRect!.height,
              fit: BoxFit.fill,
            ),
          ),
        ),
      );
    }
    final radius = BorderRadius.circular(20);
    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: paragraph == null ? maxBubbleWidth : bubbleRect!.width,
          maxHeight: maxHeight,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: SingleChildScrollView(
            primary: false,
            physics: const ClampingScrollPhysics(),
            // The clearance for the menu is outside the painted bubble.
            padding: scrollPadding,
            child: Container(
              padding: paragraph == null
                  ? _bubblePadding
                  : const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              decoration: BoxDecoration(
                color: message.isMe
                    ? context.colors.bubbleOutgoing
                    : context.colors.bubbleIncoming,
                borderRadius: radius,
              ),
              child: paragraph ?? Text(message.text, style: style),
            ),
          ),
        ),
      ),
    );
  }

  BoxDecoration _decoration(BuildContext context, double radius) {
    return BoxDecoration(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.45),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ],
    );
  }

  Future<void> _customReaction(BuildContext context) async {
    final emoji = await showChatSheet<String>(
      context: context,
      showHandle: false,
      builder: (_) => const ReactionSheet(),
    );
    if (context.mounted && emoji != null) onReaction(emoji);
  }

  Widget _reactions(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        width: math.min(310.0, MediaQuery.sizeOf(context).width - 16),
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: _decoration(context, 28),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final emoji in ['❤️', '😂', '🔥', '👀', '🫠', '👍'])
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onReaction(emoji),
                  child: Center(
                    child: Text(
                      emoji,
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(fontSize: 25),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: IconButton(
                tooltip: 'More reactions',
                onPressed: () => _customReaction(context),
                icon: const Icon(CupertinoIcons.plus),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    Widget item(
      IconData icon,
      String title,
      VoidCallback onTap, {
      Color? color,
    }) {
      color ??= context.colors.textPrimary;
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontSize: 15,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              Icon(icon, color: color, size: 18),
            ],
          ),
        ),
      );
    }

    final divider = Divider(
      height: 0.5,
      thickness: 0.5,
      color: context.colors.divider,
    );
    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: _decoration(context, 16),
        child: MessageInfoCard(
          timestamp: message.timestamp,
          initial: MessageReceipts.cached(message.id),
          delivered: message.status == MessageReceiptStatus.delivered,
          seen: message.status == MessageReceiptStatus.read,
          onLoad: message.isMe && !message.isDeleted && confirmed
              ? () => MessageReceipts.load(message.id)
              : null,
          groupNames: groupNames,
          readers: readers,
          actions: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              item(CupertinoIcons.reply, 'Reply', () {
                onDismiss();
                onReply();
              }),
              divider,
              item(CupertinoIcons.paperplane, 'Forward', onForward),
              divider,
              item(CupertinoIcons.doc_on_doc, 'Copy', onCopy),
              divider,
              item(CupertinoIcons.checkmark_circle, 'Select', onSelect),
              divider,
              item(CupertinoIcons.trash, 'Delete for you', onDelete),
              if (message.isMe && onUnsend != null) ...[
                divider,
                item(
                  CupertinoIcons.arrow_uturn_left,
                  'Unsend',
                  onUnsend!,
                  color: const Color(0xFFFF453A),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuMotion extends StatefulWidget {
  const _MenuMotion({required this.onDismiss, required this.builder});
  final VoidCallback onDismiss;
  final Widget Function(double progress, double phase, VoidCallback close) builder;

  @override
  State<_MenuMotion> createState() => _MenuMotionState();
}

class _MenuMotionState extends State<_MenuMotion>
    with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    reverseDuration: const Duration(milliseconds: 135),
  )..forward();
  late final progress = CurvedAnimation(
    parent: motion,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutQuad,
  );

  void close() {
    if (motion.status == AnimationStatus.reverse) return;
    if (MediaQuery.disableAnimationsOf(context) || motion.isDismissed) {
      widget.onDismiss();
      return;
    }
    motion.reverse().then((_) {
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void dispose() {
    progress.dispose();
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: AnimatedBuilder(
        animation: progress,
        builder: (_, _) => AbsorbPointer(
          absorbing: motion.status == AnimationStatus.reverse,
          child: widget.builder(
            reduced ? 1 : progress.value,
            reduced ? 1 : motion.value,
            close,
          ),
        ),
      ),
    );
  }
}
