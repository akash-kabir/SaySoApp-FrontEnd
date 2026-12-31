part of '../pip.dart';

// ===========================================================================
// Small math & color helpers
// ===========================================================================

double _clampD(double v, double a, double b) => math.min(b, math.max(a, v));
double _lerp(double a, double b, double k) => a + (b - a) * k;
double _frac(double v) => v - v.floorToDouble();
double _easeOut3(double x) => 1 - math.pow(1 - x, 3).toDouble();
double _easeIn3(double x) => x * x * x;
double _smoothstep(double x) => x * x * (3 - 2 * x);
double _easeOutBack(double x, [double c = 2.4]) =>
    1 +
    (c + 1) * math.pow(x - 1, 3).toDouble() +
    c * math.pow(x - 1, 2).toDouble();
double _rand(math.Random r, double a, double b) => a + r.nextDouble() * (b - a);

Color _lerpColor(Color a, Color b, double t) =>
    Color.lerp(a, b, t.clamp(0.0, 1.0))!;

// cos/sin of k*theta for each of the 72 outline points, computed once.
final List<Float64List> _cosTable = _buildTrig(true);
final List<Float64List> _sinTable = _buildTrig(false);
List<Float64List> _buildTrig(bool useCos) {
  final table = List<Float64List>.generate(kHN + 1, (_) => Float64List(kN));
  for (int k = 1; k <= kHN; k++) {
    for (int i = 0; i < kN; i++) {
      table[k][i] = useCos
          ? math.cos(k * i * kTau / kN)
          : math.sin(k * i * kTau / kN);
    }
  }
  return table;
}

List<double> _colorToRgb(Color c) => [c.r * 255.0, c.g * 255.0, c.b * 255.0];
Color _rgbToColor(List<double> rgb) => Color.fromARGB(
  255,
  rgb[0].round().clamp(0, 255),
  rgb[1].round().clamp(0, 255),
  rgb[2].round().clamp(0, 255),
);
List<double> _lerpRgb(List<double> a, List<double> b, double k) => [
  _lerp(a[0], b[0], k),
  _lerp(a[1], b[1], k),
  _lerp(a[2], b[2], k),
];
double _hypot3(List<double> a, List<double> b) {
  final dx = a[0] - b[0], dy = a[1] - b[1], dz = a[2] - b[2];
  return math.sqrt(dx * dx + dy * dy + dz * dz);
}
