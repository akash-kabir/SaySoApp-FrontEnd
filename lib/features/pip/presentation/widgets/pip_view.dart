part of '../../pip.dart';

class _ViewBox {
  static const double minX = -140, minY = -130, width = 280, height = 270;
}

/// Radial "shine" gradient standing in for pip.js's `<radialGradient>`
/// (cx .35 cy .25 r .95 — white fading to a faint dark edge).
Shader _shineShader(Rect bounds) {
  return const RadialGradient(
    center: Alignment(
      -0.3,
      -0.5,
    ), // roughly cx=.35, cy=.25 in a 0..1 box, mapped to -1..1
    radius: 0.95,
    colors: [Color(0x33FFFFFF), Color(0x00FFFFFF), Color(0x29000000)],
    stops: [0.0, 0.55, 1.0],
  ).createShader(bounds);
}

class PipPainter extends CustomPainter {
  PipPainter(this.controller) : super(repaint: controller);
  final PipController controller;

  @override
  void paint(Canvas canvas, Size size) {
    final f = controller.snapshot;
    if (size.width <= 0 || size.height <= 0) return;
    final scale = math.min(
      size.width / _ViewBox.width,
      size.height / _ViewBox.height,
    );
    if (scale <= 0) return;
    final offsetX = (size.width - _ViewBox.width * scale) / 2;
    final offsetY = (size.height - _ViewBox.height * scale) / 2;

    canvas.save();
    canvas.translate(
      offsetX - _ViewBox.minX * scale,
      offsetY - _ViewBox.minY * scale,
    );
    canvas.scale(scale);

    // --- shadow --------------------------------------------------------------
    if (f.shadowOpacity > 0.001 && f.shadowRx > 0 && f.shadowRy > 0) {
      final paint = Paint()
        ..color = f.shadowColor.withValues(
          alpha: _clampD(f.shadowOpacity, 0, 1),
        );
      canvas.drawOval(
        Rect.fromCenter(
          center: f.shadowCenter,
          width: f.shadowRx * 2,
          height: f.shadowRy * 2,
        ),
        paint,
      );
    }

    // --- the `g` group: translate + rotate ------------------------------------
    canvas.save();
    canvas.translate(f.gTranslate.dx, f.gTranslate.dy);
    canvas.rotate(f.gRotate);

    Path? bodyPath;
    Path bodyPathFor() => bodyPath ??= _cutout(
      smoothClosedPath(f.bodyPoints),
      f.cutoutCenter,
      f.cutoutR,
    );

    void drawBell() {
      if (!f.bellVisible) return;
      canvas.save();
      canvas.translate(f.bellTranslate.dx, f.bellTranslate.dy);
      canvas.scale(f.bellScale);
      if (f.bellHaloOpacity > 0.001) {
        final halo = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = f.bellHaloColor.withValues(
            alpha: _clampD(f.bellHaloOpacity, 0, 1),
          );
        canvas.drawPath(kBellPath, halo);
      }
      if (f.bellFillOpacity > 0.001) {
        final fillPaint = Paint()
          ..color = kBellRed.withValues(
            alpha: _clampD(f.bellFillOpacity, 0, 1),
          );
        canvas.drawPath(kBellPath, fillPaint);
      }
      if (f.bellStrokeOpacity > 0.001) {
        final strokePaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = f.bellStrokeColor.withValues(
            alpha: _clampD(f.bellStrokeOpacity, 0, 1),
          );
        canvas.drawPath(kBellPath, strokePaint);
      }
      canvas.restore();
    }

    if (f.bellVisible && !f.bellFront) drawBell();

    // --- body + transparent eyes layer ----------------------------------------
    final transparentEyes = controller.transparentEyes;
    if (transparentEyes) {
      canvas.saveLayer(null, Paint());
    }

    final bp = bodyPathFor();
    if (f.bodyOpacity > 0.001) {
      final paint = Paint()
        ..color = f.bodyColor.withValues(
          alpha: _clampD(f.bodyOpacity * f.bodyFillOpacity, 0, 1),
        );
      canvas.drawPath(bp, paint);
    }
    if (f.shineOpacity > 0.001) {
      final bounds = bp.getBounds();
      if (!bounds.isEmpty) {
        final shine = Paint()
          ..shader = _shineShader(bounds)
          ..colorFilter = ColorFilter.mode(
            Colors.white.withValues(alpha: _clampD(f.shineOpacity, 0, 1)),
            BlendMode.dstIn,
          );
        canvas.drawPath(bp, shine);
      }
    }

    // --- eyes ------------------------------------------------------------------
    for (final ed in f.eyes) {
      if (ed.opacity <= 0.001) continue;
      canvas.save();
      canvas.translate(ed.ex, ed.ey);
      canvas.scale(1, ed.scaleY);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = ed.strokeWidth;
      if (transparentEyes) {
        paint.blendMode = BlendMode.clear;
      } else {
        paint.color = ed.color.withValues(alpha: _clampD(ed.opacity, 0, 1));
      }
      canvas.drawPath(eyePath(ed.len, ed.ang, ed.bend), paint);
      canvas.restore();
    }

    if (transparentEyes) {
      canvas.restore();
    }

    // --- lens fill (a success/failure disc filling in behind a badge) ----------
    if (f.lensFillColor != null && f.lensFillOpacity > 0.001 && f.lensR > 0) {
      final paint = Paint()
        ..color = f.lensFillColor!.withValues(
          alpha: _clampD(f.lensFillOpacity, 0, 1),
        );
      canvas.drawCircle(f.lensCenter, f.lensR, paint);
    }

    // --- marks (arrow shafts, key teeth, lock strokes, handles...) -------------
    for (final md in f.marks) {
      if (md.opacity <= 0.001) continue;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(0.0, md.m.w)
        ..color = md.color.withValues(alpha: _clampD(md.opacity, 0, 1));
      canvas.drawPath(markPath(md.m), paint);
    }

    // --- lens halo (soft backdrop so the badge reads over a dark body too) -----
    if (f.lensHaloOpacity > 0.001 && f.lensR > 0) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = f.lensHaloWidth
        ..color = f.lensHaloColor.withValues(
          alpha: _clampD(f.lensHaloOpacity, 0, 1),
        );
      canvas.drawCircle(f.lensCenter, f.lensR, paint);
    }

    // --- loading3: ten round-capped segments ------------------------------------
    if (f.loader3Opacity > 0.001 && f.lensR > 0) {
      for (int i = 0; i < kLoader3Segs; i++) {
        final fill = f.loader3Fill[i];
        if (fill <= 0.001) continue;
        final half = 0.15 * (1 - _clampD(f.loader3Done, 0, 1));
        final a0 = -math.pi / 2 + i * kTau / kLoader3Segs + half;
        final a1 = a0 + (kTau / kLoader3Segs - 2 * half) * fill;
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = f.lensRingWidth
          ..color = f.loader3Color.withValues(
            alpha: _clampD(f.loader3Opacity, 0, 1),
          );
        canvas.drawArc(
          Rect.fromCircle(center: f.lensCenter, radius: f.lensR),
          a0,
          a1 - a0,
          false,
          paint,
        );
      }
    }

    // --- lens ring: the searching lens, or a badge's progress ring -------------
    if (f.lensRingOpacity > 0.001 && f.lensR > 0) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = f.lensRingWidth
        ..strokeCap = f.lensRingDashed ? StrokeCap.round : StrokeCap.butt
        ..color = f.lensRingColor.withValues(
          alpha: _clampD(f.lensRingOpacity, 0, 1),
        );
      if (f.lensRingDashed) {
        final start = f.lensRingRotationDeg * math.pi / 180;
        final sweep = f.lensRingProgress * kTau;
        if (sweep > 0.001) {
          canvas.drawArc(
            Rect.fromCircle(center: f.lensCenter, radius: f.lensR),
            start,
            sweep,
            false,
            paint,
          );
        }
      } else {
        canvas.drawCircle(f.lensCenter, f.lensR, paint);
      }
    }

    if (f.bellVisible && f.bellFront) drawBell();

    canvas.restore(); // undo the `g` transform

    // --- loading2: the halo ring, drawn in absolute space -----------------------
    if (f.loader2On > 0.001) {
      const ringRadius = 118.0;
      const gap = 0.055;
      final chaseTrail = 4.0;
      final complete = !f.loader2Indeterminate && f.loader2Progress >= 0.999;
      final donePulse = complete
          ? 0.55 + 0.45 * math.sin(f.loader2FormT * 3.4)
          : 0.0;
      for (int i = 0; i < 10; i++) {
        final start = -math.pi / 2 + i * kTau / 10 + gap;
        final end = -math.pi / 2 + (i + 1) * kTau / 10 - gap;
        double a1;
        double bright;
        if (f.loader2Indeterminate) {
          a1 = end;
          final behind = ((f.loader2ChaseHead - i) % 10 + 10) % 10;
          bright = _clampD(1 - behind / chaseTrail, 0, 1);
        } else {
          final fillT = _clampD(f.loader2Progress * 10 - i, 0, 1);
          a1 = start + (end - start) * fillT;
          bright = math.max(fillT, donePulse);
        }
        final sweep = a1 - start;
        if (sweep.abs() < 0.0001) continue;
        final glow = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 20
          ..color = f.loader2Color.withValues(
            alpha: _clampD(f.loader2On * bright * 0.22, 0, 1),
          );
        canvas.drawArc(
          const Rect.fromLTRB(-ringRadius, -ringRadius, ringRadius, ringRadius),
          start,
          sweep,
          false,
          glow,
        );
        final seg = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 7
          ..color = f.loader2Color.withValues(
            alpha: _clampD(f.loader2On * (0.13 + 0.87 * bright), 0, 1),
          );
        canvas.drawArc(
          const Rect.fromLTRB(-ringRadius, -ringRadius, ringRadius, ringRadius),
          start,
          sweep,
          false,
          seg,
        );
      }
    }

    canvas.restore(); // undo the viewBox transform
  }

  Path _cutout(Path body, Offset center, double r) {
    if (r <= 0.001) return body;
    final hole = Path()..addOval(Rect.fromCircle(center: center, radius: r));
    return Path.combine(PathOperation.difference, body, hole);
  }

  @override
  bool shouldRepaint(covariant PipPainter oldDelegate) => true;
}

// ===========================================================================
// The widget
// ===========================================================================

/// Renders a [PipController]'s current frame and keeps it ticking.
///
///   final pip = PipController();
///   ...
///   Pip(controller: pip, size: 220)
///
/// If you don't need to reach the controller from outside (no [setState],
/// [setTask], `runTask`...), you can skip creating one and just configure
/// the widget directly; it will own and dispose its own controller.
///
/// Give it a size, or place it inside something that already constrains its
/// size (a [SizedBox], [AspectRatio], `Expanded`...).
class Pip extends StatefulWidget {
  const Pip({
    super.key,
    this.controller,
    this.size,
    this.state = 'idle',
    this.shape = 'cloud',
    this.palette,
    this.flat = true,
    this.follow = true,
    this.wander = true,
    this.blink = true,
    this.motion = PipMotion.auto,
  });

  /// Drive Pip from outside. If omitted, an internally-owned controller is
  /// created from the [state]/[shape]/[palette]/... parameters below.
  final PipController? controller;

  /// Side length in logical pixels. Leave null to fill the parent's
  /// constraints (wrap in a [SizedBox] or similar if the parent is
  /// unbounded).
  final double? size;

  final String state;
  final String shape;

  /// A name from [PipTheme.presets], or a [PipPalette].
  final dynamic palette;
  final bool flat;
  final bool follow;
  final bool wander;
  final bool blink;
  final PipMotion motion;

  @override
  State<Pip> createState() => _PipState();
}

class _PipState extends State<Pip> with SingleTickerProviderStateMixin {
  late PipController _controller;
  bool _ownsController = false;
  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;
  final GlobalKey _paintKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _adoptController();
    _ticker = createTicker(_onTick)..start();
  }

  void _adoptController() {
    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
    } else {
      _controller = PipController(
        state: widget.state,
        shape: widget.shape,
        palette: widget.palette,
        flat: widget.flat,
        follow: widget.follow,
        wander: widget.wander,
        blink: widget.blink,
        motion: widget.motion,
      );
      _ownsController = true;
    }
  }

  void _onTick(Duration elapsed) {
    final deltaMs = (elapsed - _lastElapsed).inMicroseconds / 1000.0;
    _lastElapsed = elapsed;
    final dt = deltaMs <= 0 ? 0.016 : math.min(0.05, deltaMs / 1000.0);
    _controller.tick(dt);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.systemReducedMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  }

  @override
  void didUpdateWidget(covariant Pip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      if (_ownsController) _controller.dispose();
      _adoptController();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _handlePointer(PointerEvent e) {
    if (!_controller.follow) return;
    final box = _paintKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final w = box.size.width, h = box.size.height;
    if (w <= 0 || h <= 0) return;
    final local = e.localPosition;
    final nx = ((local.dx - w / 2) / (w * 0.7)).clamp(-1.0, 1.0);
    final ny = ((local.dy - h / 2) / (h * 0.7)).clamp(-1.0, 1.0);
    _controller.updatePointer(Offset(nx, ny));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.palette != null && _controller.paletteName != widget.palette) {
      _controller.setPalette(widget.palette);
    }
    Widget core = CustomPaint(key: _paintKey, painter: PipPainter(_controller));
    if (widget.size != null) {
      core = SizedBox(width: widget.size, height: widget.size, child: core);
    }
    return MouseRegion(
      onHover: _handlePointer,
      onExit: (_) => _controller.clearPointer(),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerMove: _handlePointer,
        child: core,
      ),
    );
  }
}
