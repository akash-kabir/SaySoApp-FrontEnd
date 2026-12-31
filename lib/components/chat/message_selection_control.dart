import 'package:flutter/cupertino.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;
import '../../core/theme/app_palette.dart';

/// Keep the selection icon and its gesture recognizer out of normal scrolling.
class MessageSelectionControl extends StatelessWidget {
  const MessageSelectionControl({
    super.key,
    required this.visible,
    required this.selected,
    required this.onTap,
  });

  final bool visible;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) {
        if (progress == 0) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: Alignment.centerRight,
            widthFactor: progress,
            heightFactor: 1,
            child: Opacity(
              opacity: progress,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: visible ? onTap : null,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12, bottom: 7),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    transitionBuilder: (child, animation) =>
                        ScaleTransition(scale: animation, child: child),
                    child: Icon(
                      selected
                          ? CupertinoIcons.checkmark_circle_fill
                          : CupertinoIcons.circle,
                      key: ValueKey(selected),
                      color: selected
                          ? AppPalette.primaryDark
                          : context.colors.textTertiary,
                      size: 22,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
