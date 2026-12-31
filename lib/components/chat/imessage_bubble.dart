import 'dart:math' show min;

import 'package:flutter/material.dart';

/// Authentic iMessage-style speech bubble with a smooth curved tail on the
/// bottom-left (incoming) or bottom-right (outgoing) when [showTail] is true.
class IMessageBubble extends StatelessWidget {
  final Widget child;
  final Color color;
  final Color borderColor;
  final bool isMe;
  final bool showTail;
  final double maxWidth;
  final EdgeInsetsGeometry padding;

  const IMessageBubble({
    super.key,
    required this.child,
    required this.color,
    required this.isMe,
    this.showTail = true,
    this.borderColor = Colors.transparent,
    this.maxWidth = 280,
    this.padding = const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
  });

  static const double tailWidth = 6.0;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _IMessageBubblePainter(
        color: color,
        borderColor: borderColor,
        isMe: isMe,
        showTail: showTail,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth + tailWidth),
        child: Padding(
          padding: EdgeInsets.only(
            left: isMe ? 0 : tailWidth,
            right: isMe ? tailWidth : 0,
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class _IMessageBubblePainter extends CustomPainter {
  final Color color;
  final Color borderColor;
  final bool isMe;
  final bool showTail;

  const _IMessageBubblePainter({
    required this.color,
    required this.borderColor,
    required this.isMe,
    required this.showTail,
  });

  Path _outline(Size size) {
    final w = size.width;
    final h = size.height;
    final right = w - IMessageBubble.tailWidth;
    if (right <= 0 || h <= 0) return Path();
    final r = min(19.0, min(h, right) / 2);
    final corner = Radius.circular(r);
    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(right - r, 0)
      ..arcToPoint(Offset(right, r), radius: corner);
    if (showTail && r >= 12) {
      path
        ..lineTo(right, h - 12)
        ..cubicTo(right, h - 5, right + 2, h - 2, w, h - 0.5)
        ..cubicTo(w - 4, h, right - 3, h - 1, right - 7, h - 3.25)
        ..quadraticBezierTo(right - 11, h, right - r, h);
    } else {
      path
        ..lineTo(right, h - r)
        ..arcToPoint(Offset(right - r, h), radius: corner);
    }
    path
      ..lineTo(r, h)
      ..arcToPoint(Offset(0, h - r), radius: corner)
      ..lineTo(0, r)
      ..arcToPoint(Offset(r, 0), radius: corner)
      ..close();
    if (isMe) return path;
    final mirror = Matrix4.diagonal3Values(-1, 1, 1)..setEntry(0, 3, w);
    return path.transform(mirror.storage);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _outline(size);
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(path, fillPaint);

    if (borderColor.a > 0) {
      final strokePaint = Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..isAntiAlias = true;
      canvas.drawPath(path, strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _IMessageBubblePainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.isMe != isMe ||
        oldDelegate.showTail != showTail;
  }
}

/// Clips media/image bubbles with the exact same iMessage curved tail/lip.
class IMessageBubbleClipper extends CustomClipper<Path> {
  final bool isMe;
  final bool showTail;

  const IMessageBubbleClipper({required this.isMe, this.showTail = true});

  @override
  Path getClip(Size size) {
    final painter = _IMessageBubblePainter(
      color: Colors.transparent,
      borderColor: Colors.transparent,
      isMe: isMe,
      showTail: showTail,
    );
    return painter._outline(size);
  }

  @override
  bool shouldReclip(covariant IMessageBubbleClipper oldClipper) {
    return oldClipper.isMe != isMe || oldClipper.showTail != showTail;
  }
}
