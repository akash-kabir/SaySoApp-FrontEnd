import 'package:flutter/material.dart';

/// Saved profile images keep their original colour. These are for new initials.
const avatarGradients = <(Color, Color)>[
  (Color(0xFF668CDF), Color(0xFF3456A2)),
  (Color(0xFFE17B65), Color(0xFFAC3C31)),
  (Color(0xFF42A693), Color(0xFF146859)),
  (Color(0xFF9B81D6), Color(0xFF603DA1)),
  (Color(0xFFD99936), Color(0xFF965506)),
  (Color(0xFFDC719F), Color(0xFFA32E68)),
  (Color(0xFF499FCD), Color(0xFF146193)),
  (Color(0xFF8496AF), Color(0xFF465774)),
  (Color(0xFF8BA345), Color(0xFF50661E)),
  (Color(0xFF7875EB), Color(0xFF3B35A8)),
  (Color(0xFFBD6CC6), Color(0xFF81308D)),
  (Color(0xFFBD886E), Color(0xFF754732)),
  (Color(0xFF3E8ECB), Color(0xFF294987)),
  (Color(0xFFEA8854), Color(0xFFB3411C)),
  (Color(0xFF39A6AB), Color(0xFF026070)),
  (Color(0xFFB27ADC), Color(0xFF793598)),
  (Color(0xFFBE9D44), Color(0xFF805709)),
  (Color(0xFFE36481), Color(0xFF9F2445)),
  (Color(0xFF5589CB), Color(0xFF35408D)),
  (Color(0xFF6D9DA1), Color(0xFF355662)),
  (Color(0xFF67AC74), Color(0xFF28653D)),
  (Color(0xFF9274EF), Color(0xFF542CB4)),
  (Color(0xFFC576A1), Color(0xFF813663)),
  (Color(0xFFC18A59), Color(0xFF7E472B)),
];

final _initial = RegExp(r'[\p{L}\p{N}]', unicode: true);

String extractInitialAlphanumeric(String input) {
  final match = _initial.firstMatch(input);
  return match == null
      ? ''
      : input.substring(match.start).characters.first.toUpperCase();
}

// Keep a person's colour stable across restarts, screens and local renames.
(Color, Color) avatarGradient(String seed) {
  var hash = 0;
  for (final unit in seed.trim().codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return avatarGradients[hash % avatarGradients.length];
}
