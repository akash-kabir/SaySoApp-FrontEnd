import 'package:flutter/material.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'imessage_bubble.dart';

/// Animated 3-dot pulse typing indicator matching iOS / Telegram bubbles.
class TypingIndicatorBubble extends StatefulWidget {
  final String? senderName;

  const TypingIndicatorBubble({super.key, this.senderName});

  @override
  State<TypingIndicatorBubble> createState() => _TypingIndicatorBubbleState();
}

class _TypingIndicatorBubbleState extends State<TypingIndicatorBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animController.stop();
    } else if (!_animController.isAnimating) {
      _animController.repeat();
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 14, 5),
      child: Align(
        alignment: Alignment.centerLeft,
        child: IMessageBubble(
          isMe: false,
          color: context.colors.bubbleIncoming,
          child: SizedBox(
            height: 20,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.senderName != null) ...[
                  Flexible(
                    child: Text(
                      '${widget.senderName} is typing ',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Semantics(
                  label: 'Typing',
                  child: AnimatedBuilder(
                    animation: _animController,
                    builder: (context, _) {
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: List.generate(3, (index) {
                          final double delay = index * 0.22;
                          final double value =
                              ((_animController.value - delay) % 1.0).clamp(
                                0.0,
                                1.0,
                              );
                          final double bounce = (1.0 - (value - 0.5).abs() * 2)
                              .clamp(0.0, 1.0);
                          final double scale = reduced
                              ? 1.0
                              : 0.7 + 0.5 * bounce;

                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 2.0,
                            ),
                            child: Transform.scale(
                              scale: scale,
                              child: Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: context.colors.textSecondary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          );
                        }),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
