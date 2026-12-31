part of '../pip.dart';

// ===========================================================================
// Body shapes (radius offsets, one per outline point)
// ===========================================================================

/// harmonic helper: {'c3': .05, 's1': -.02} -> flat list of 12 numbers,
/// ordered [c1, s1, c2, s2, ... c6, s6].
List<double> _harm([Map<String, double>? o]) {
  final a = List<double>.filled(kHN * 2, 0);
  o?.forEach((key, v) {
    final k = int.parse(key.substring(1));
    final isSin = key[0] == 's';
    a[(k - 1) * 2 + (isSin ? 1 : 0)] = v;
  });
  return a;
}

List<double> _profileFromHarm(List<double> h) {
  final p = List<double>.filled(kN, 0);
  for (int i = 0; i < kN; i++) {
    double v = 0;
    for (int k = 1; k <= kHN; k++) {
      v +=
          h[(k - 1) * 2] * _cosTable[k][i] +
          h[(k - 1) * 2 + 1] * _sinTable[k][i];
    }
    p[i] = v;
  }
  return p;
}

// The cloud: 72 radius offsets (radius / 100 - 1), measured from a reference
// silhouette, starting at 3 o'clock and going clockwise. Asymmetric on
// purpose: one big puff top-left, smaller ones right and bottom.
final List<double> _cloudProfile = [
  0.031, 0.055, 0.071, 0.078, 0.077, 0.068, 0.051, 0.025, -0.01, -0.052, -0.094, -0.117,
  -0.113, -0.102, -0.093, -0.089, -0.086, -0.086, -0.088, -0.092, -0.099, -0.109, -0.124, -0.139,
  -0.136, -0.103, -0.058, -0.017, 0.015, 0.042, 0.062, 0.074, 0.08, 0.08, 0.074, 0.059,
  0.038, 0.01, -0.023, -0.064, -0.104, -0.123, -0.11, -0.081, -0.055, -0.034, -0.02, -0.016,
  -0.016, -0.023, -0.037, -0.057, -0.083, -0.115, -0.154, -0.193, -0.207, -0.186, -0.15, -0.115,
  -0.09, -0.072, -0.059, -0.053, -0.056, -0.065, -0.082, -0.104, -0.107, -0.077, -0.035, 0.002,
];

class PipShapeDef {
  final List<double> profile;
  final String style; // 'cloud' | 'classic'
  const PipShapeDef(this.profile, this.style);
}

final Map<String, PipShapeDef> pipShapes = {
  'cloud': PipShapeDef(_cloudProfile, 'cloud'),
  'round': PipShapeDef(_profileFromHarm(_harm()), 'classic'),
  'squircle': PipShapeDef(_profileFromHarm(_harm({'c4': -0.07})), 'classic'),
  'egg': PipShapeDef(
    _profileFromHarm(_harm({'s1': 0.11, 'c2': -0.04, 's3': -0.02})),
    'classic',
  ),
  'bloom': PipShapeDef(_profileFromHarm(_harm({'c6': 0.05})), 'classic'),
};

final List<String> kShapeNames = pipShapes.keys.toList(growable: false);
