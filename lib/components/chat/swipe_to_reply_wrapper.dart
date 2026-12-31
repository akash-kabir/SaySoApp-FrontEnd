import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;
import '../../core/theme/app_palette.dart';

/// Interactive swipe-right-to-reply gesture container with haptic feedback
/// and spring-back animation matching iOS/Telegram messaging experience.
class SwipeToReplyWrapper extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final bool enabled;

  const SwipeToReplyWrapper({
    super.key,
    required this.child,
    required this.onReply,
    this.enabled = true,
  });

  @override
  State<SwipeToReplyWrapper> createState() => _SwipeToReplyWrapperState();
}

class _SwipeToReplyWrapperState extends State<SwipeToReplyWrapper>
    with SingleTickerProviderStateMixin {
  AnimationController? _snap;
  double _snapFrom = 0;
  double _dragOffset = 0.0;
  bool _hasTriggeredHaptic = false;

  static const double _threshold = 38.0;
  static const double _maxDrag = 60.0;

  @override
  void dispose() {
    _snap?.dispose();
    super.dispose();
  }

  void _snapBack() {
    _hasTriggeredHaptic = false;
    if (_dragOffset == 0) return;
    _snapFrom = _dragOffset;
    final snap = _snap ??=
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          final progress = Curves.easeOutBack.transform(_snap!.value);
          setState(() => _dragOffset = _snapFrom * (1 - progress));
        });
    snap.forward(from: 0);
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    _snap?.stop();
    final delta = details.primaryDelta ?? 0.0;
    if (_dragOffset + delta >= 0) {
      double newOffset = _dragOffset + delta;
      if (newOffset > _maxDrag) {
        newOffset = _maxDrag + (newOffset - _maxDrag) * 0.2;
      }
      setState(() {
        _dragOffset = newOffset;
      });

      if (_dragOffset >= _threshold && !_hasTriggeredHaptic) {
        HapticFeedback.lightImpact();
        _hasTriggeredHaptic = true;
      }
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (!widget.enabled) return;
    if (_dragOffset >= _threshold) {
      widget.onReply();
    }
    _snapBack();
  }

  void _onHorizontalDragCancel() => _snapBack();

  @override
  Widget build(BuildContext context) {
    if (_dragOffset == 0) {
      return GestureDetector(
        onHorizontalDragUpdate: _onHorizontalDragUpdate,
        onHorizontalDragEnd: _onHorizontalDragEnd,
        onHorizontalDragCancel: _onHorizontalDragCancel,
        behavior: HitTestBehavior.translucent,
        child: widget.child,
      );
    }

    final progress = (_dragOffset / _threshold).clamp(0.0, 1.0);

    return GestureDetector(
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onHorizontalDragCancel: _onHorizontalDragCancel,
      behavior: HitTestBehavior.translucent,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: [
          if (_dragOffset > 0)
            Positioned(
              left: 2,
              child: Opacity(
                opacity: progress,
                child: Transform.scale(
                  scale: 0.6 + 0.4 * progress,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: context.colors.inputBackground,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.3),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Icon(
                        CupertinoIcons.reply,
                        color: AppPalette.primaryDark,
                        size: 16,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dragOffset, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
