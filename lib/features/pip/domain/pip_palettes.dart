part of '../pip.dart';

// ===========================================================================
// Palettes
// ===========================================================================

class PipPalette {
  final Color body;
  final Color eye;
  final Color bg;
  const PipPalette({required this.body, required this.eye, required this.bg});
}

PipPalette _resolvePalette(dynamic p) {
  if (p is PipPalette) return p;
  final pt = PipTheme.resolve(p);
  return PipPalette(
    body: pt.bodyColor,
    eye: pt.eyeColor,
    bg: pt.backgroundColor,
  );
}
