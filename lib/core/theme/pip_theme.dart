import 'package:flutter/material.dart';

/// Centralized configuration and controls for the Pip mascot across themes.
@immutable
class PipTheme {
  final String name;
  final Color bodyColor;
  final Color eyeColor;
  final Color backgroundColor;

  const PipTheme({
    required this.name,
    required this.bodyColor,
    required this.eyeColor,
    required this.backgroundColor,
  });

  /// Preset Palettes
  static const PipTheme white = PipTheme(
    name: 'white',
    bodyColor: Color(0xFFF5F5F7), // Apple Ceramic
    eyeColor: Color(0xFF1C1C1E),
    backgroundColor: Color(0xFF000000),
  );

  static const PipTheme iosBlue = PipTheme(
    name: 'ios_blue',
    bodyColor: Color(0xFF007AFF),
    eyeColor: Color(0xFF007AFF),
    backgroundColor: Color(0xFFE5F1FF),
  );

  static const PipTheme tangerine = PipTheme(
    name: 'tangerine',
    bodyColor: Color(0xFFFF7A2F),
    eyeColor: Color(0xFF2B1408),
    backgroundColor: Color(0xFFFFE6D1),
  );

  static const PipTheme gold = PipTheme(
    name: 'gold',
    bodyColor: Color(0xFFFF7A2F),
    eyeColor: Color(0xFF2B1408),
    backgroundColor: Color(0xFFFFE6D1),
  );

  static const PipTheme plum = PipTheme(
    name: 'plum',
    bodyColor: Color(0xFF3A2470),
    eyeColor: Color(0xFFFFF6E6),
    backgroundColor: Color(0xFFE9E2F8),
  );

  static const PipTheme moss = PipTheme(
    name: 'moss',
    bodyColor: Color(0xFF2F5D3A),
    eyeColor: Color(0xFFF4F9E4),
    backgroundColor: Color(0xFFDFEEDA),
  );

  static const PipTheme sky = PipTheme(
    name: 'sky',
    bodyColor: Color(0xFF2A6FD6),
    eyeColor: Color(0xFFFFFFFF),
    backgroundColor: Color(0xFFD9E8FB),
  );

  static const PipTheme bubblegum = PipTheme(
    name: 'bubblegum',
    bodyColor: Color(0xFFFF5FA2),
    eyeColor: Color(0xFF3B0B25),
    backgroundColor: Color(0xFFFFDFEC),
  );

  static const Map<String, PipTheme> presets = {
    'white': white,
    'ios_blue': iosBlue,
    'blue': iosBlue,
    'sayso': iosBlue,
    'ink': iosBlue,
    'ink_dark': iosBlue,
    'tangerine': tangerine,
    'gold': gold,
    'plum': plum,
    'moss': moss,
    'sky': sky,
    'bubblegum': bubblegum,
  };

  /// Global reactive notifier for the active Pip theme
  static final ValueNotifier<PipTheme> active = ValueNotifier<PipTheme>(white);

  /// Resolve palette from dynamic input (PipTheme or String name)
  static PipTheme resolve(dynamic p) {
    if (p is PipTheme) return p;
    if (p is String) return presets[p] ?? active.value;
    return active.value;
  }
}
