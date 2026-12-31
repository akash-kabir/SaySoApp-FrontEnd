import 'package:flutter/material.dart';

/// Keep the slot mounted so removal can finish and old reactions don't
/// animate when a message scrolls back into view.
class ReactionMotion extends StatelessWidget {
  const ReactionMotion({super.key, required this.emoji, required this.child});

  final String? emoji;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child ?? const SizedBox.shrink();
    }
    // Animate the space only when adding/removing a badge. Swapping an
    // emoji in place should never move its message or the rows below it.
    return TweenAnimationBuilder<double>(
      tween: Tween(end: child == null ? 0.0 : 1.0),
      duration: const Duration(milliseconds: 145),
      curve: Curves.easeOutCubic,
      builder: (_, height, badge) => Align(
        widthFactor: 1,
        heightFactor: height,
        alignment: Alignment.topCenter,
        child: badge,
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 215),
        reverseDuration: const Duration(milliseconds: 145),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeOutQuad,
        transitionBuilder: _transition,
        child: child == null
            ? null
            : KeyedSubtree(key: ValueKey(emoji), child: child!),
      ),
    );
  }

  static Widget _transition(Widget child, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (_, badge) {
        final leaving = animation.status == AnimationStatus.reverse;
        return IgnorePointer(
          ignoring: leaving,
          child: Opacity(
            opacity: animation.value.clamp(0.0, 1.0),
            child: Transform.scale(
              alignment: Alignment.topCenter,
              scale: .45 + .55 * animation.value,
              child: badge,
            ),
          ),
        );
      },
    );
  }
}
