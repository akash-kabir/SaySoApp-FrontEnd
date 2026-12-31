part of '../pip.dart';

// ===========================================================================
// Geometry & Task pictogram form helpers
// ===========================================================================

/// Closed Catmull-Rom spline through the points, as cubic Béziers.
Path smoothClosedPath(List<Offset> p) {
  final path = Path();
  final n = p.length;
  if (n == 0) return path;
  path.moveTo(p[0].dx, p[0].dy);
  for (int i = 0; i < n; i++) {
    final p0 = p[(i - 1 + n) % n];
    final p1 = p[i];
    final p2 = p[(i + 1) % n];
    final p3 = p[(i + 2) % n];
    path.cubicTo(
      p1.dx + (p2.dx - p0.dx) / 6,
      p1.dy + (p2.dy - p0.dy) / 6,
      p2.dx - (p3.dx - p1.dx) / 6,
      p2.dy - (p3.dy - p1.dy) / 6,
      p2.dx,
      p2.dy,
    );
  }
  path.close();
  return path;
}

/// An eye is a curve through the origin ± len along `ang` degrees off
/// vertical, bent by `bend`.
Path eyePath(double len, double angDeg, double bend) {
  final a = angDeg * math.pi / 180;
  final dx = math.sin(a), dy = math.cos(a);
  final nx = -math.cos(a), ny = math.sin(a);
  final path = Path();
  path.moveTo(-dx * len, -dy * len);
  path.quadraticBezierTo(nx * bend * 2, ny * bend * 2, dx * len, dy * len);
  return path;
}

double radiusAt(double theta, List<double> hh) {
  double r = 1;
  for (int k = 1; k <= kHN; k++) {
    r +=
        hh[(k - 1) * 2] * math.cos(k * theta) +
        hh[(k - 1) * 2 + 1] * math.sin(k * theta);
  }
  return r;
}

/// Distance from a rounded box's centre to its edge, along a unit direction
/// (bisection on the box's signed distance function).
double boxRadius(
  double ux,
  double uy,
  double ax,
  double ay,
  double cr,
  double rotDeg,
) {
  final th = rotDeg * math.pi / 180;
  final c = math.cos(th), s = math.sin(th);
  final lx = ux * c + uy * s;
  final ly = -ux * s + uy * c;
  final r = math.min(cr, math.min(ax, ay));
  final hx = ax - r, hy = ay - r;
  double lo = 0, hi = 260;
  for (int i = 0; i < 22; i++) {
    final mid = (lo + hi) / 2;
    final qx = (lx * mid).abs() - hx;
    final qy = (ly * mid).abs() - hy;
    final sd =
        math.sqrt(
          math.max(qx, 0) * math.max(qx, 0) + math.max(qy, 0) * math.max(qy, 0),
        ) +
        math.min(math.max(qx, qy), 0) -
        r;
    if (sd < 0) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return (lo + hi) / 2;
}

/// The bell's fixed silhouette, centred on its own local origin.
Path bellShapePath() {
  final path = Path();
  path.moveTo(6, -4);
  path.arcToPoint(
    const Offset(-6, -4),
    radius: const Radius.circular(6),
    clockwise: false,
  );
  path.relativeCubicTo(0, 7, -3, 9, -3, 9);
  path.relativeLineTo(18, 0);
  path.cubicTo(9, 5, 6, 3, 6, -4);
  path.moveTo(1.73, 9);
  path.arcToPoint(
    const Offset(-1.73, 9),
    radius: const Radius.circular(2),
    clockwise: true,
  );
  return path;
}

final Path kBellPath = bellShapePath();

class _EyePart {
  double x = 0, y = 0, len = 0.01, w = 24, ang = 0, bend = 0, a = 0.5, on = 0;
}

class PipMarkPart {
  double x1 = 0,
      y1 = 0,
      x2 = 0.01,
      y2 = 0,
      bend = 0,
      arch = 0,
      w = 8,
      a = 0,
      on = 0;
}

class _RingPart {
  double x = 0, y = 0, r = 0, w = 8, a = 0, progress = 0, done = 0;
}

class _BodyPart {
  double kind = 0,
      cx = 0,
      cy = 0,
      ax = 12,
      ay = 12,
      cr = 12,
      rot = 0,
      s = 0.6,
      a = 1,
      ring = 0,
      ringW = 0;
}

class _Form {
  final _BodyPart body = _BodyPart();
  final List<_EyePart> eye = [_EyePart(), _EyePart()];
  final List<PipMarkPart> mark = List.generate(kMarks, (_) => PipMarkPart());
  final _RingPart lens = _RingPart();
}
