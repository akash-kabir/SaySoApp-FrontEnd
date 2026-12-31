part of '../pip.dart';

// ===========================================================================
// Render-ready snapshot, rebuilt every tick. The painter draws purely from
// this (mirrors the SVG attributes pip.js sets each frame).
// ===========================================================================

class PipEyeDraw {
  final double ex, ey, len, ang, bend, strokeWidth, scaleY;
  final Color color;
  final double opacity;
  const PipEyeDraw(
    this.ex,
    this.ey,
    this.len,
    this.ang,
    this.bend,
    this.strokeWidth,
    this.scaleY,
    this.color,
    this.opacity,
  );
}

class PipMarkDraw {
  final PipMarkPart m;
  final Color color;
  final double opacity;
  const PipMarkDraw(this.m, this.color, this.opacity);
}

class PipFrameSnapshot {
  // shadow (unrotated, absolute local space)
  Offset shadowCenter = Offset.zero;
  double shadowRx = 0, shadowRy = 0, shadowOpacity = 0;
  Color shadowColor = Colors.black;

  // the `g` group transform
  Offset gTranslate = Offset.zero;
  double gRotate = 0;

  // body + shine
  List<Offset> bodyPoints = const [];
  double bodyOpacity = 1;
  double bodyFillOpacity = 1;
  Color bodyColor = Colors.black;
  double shineOpacity = 0;
  double cutoutR = 0;
  Offset cutoutCenter = Offset.zero;

  // eyes
  List<PipEyeDraw> eyes = const [];

  // extra strokes
  List<PipMarkDraw> marks = const [];

  // lens fill / halo / ring
  Offset lensCenter = Offset.zero;
  double lensR = 0;
  Color? lensFillColor;
  double lensFillOpacity = 0;
  double lensHaloWidth = 0, lensHaloOpacity = 0;
  Color lensHaloColor = kLoaderGraphite;
  double lensRingWidth = 0,
      lensRingOpacity = 0,
      lensRingProgress = 1,
      lensRingRotationDeg = -90;
  bool lensRingDashed = false;
  Color lensRingColor = kLoaderGraphite;

  // loading3 segments
  List<double> loader3Fill = List<double>.filled(kLoader3Segs, 0);
  double loader3Done = 0;
  Color loader3Color = kLoaderGraphite;
  double loader3Opacity = 0;

  // bell
  bool bellVisible = false;
  bool bellFront = false;
  Offset bellTranslate = Offset.zero;
  double bellScale = 1;
  double bellFillOpacity = 0, bellStrokeOpacity = 0, bellHaloOpacity = 0;
  Color bellStrokeColor = kBellBlack;
  Color bellHaloColor = Colors.white;

  // loading2 halo ring (absolute, not subject to g transform)
  double loader2On = 0; // 0..1, how much the halo ring should show
  bool loader2Indeterminate = true;
  double loader2Progress = 0;
  double loader2ChaseHead = 0;
  Color loader2Color = Colors.black;
  double loader2FormT = 0;
}
