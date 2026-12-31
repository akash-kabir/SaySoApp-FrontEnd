import 'package:flutter/material.dart';

/// Fixed brand and authentication colors. For adaptive UI use context.colors.
abstract final class AppPalette {
  static const Color primary = Color(0xFF007AFF);
  static const Color primaryDark = Color(0xFF0A84FF);
  static const Color primaryLight = Color(0xFF409CFF);
  static const Color background = Color(0xFF101010);
  static const Color surface = Color(0xFF1E1E20);
  static const Color surfaceSecondary = Color(0xFF1E1E1E);
  static const Color surfaceTertiary = Color(0xFF3A3A3C);
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textHighContrast = Color(0xFFF2F2F7);
  static const Color textSecondary = Color(0xFF8E8E93);
  static const Color textTertiary = Color(0xFF636366);
  static const Color textDisabled = Color(0xFF48484A);
  static const Color success = Color(0xFF34C759);
  static const Color online = Color(0xFF34C759);
  static const Color error = Color(0xFFE52E2E);
  static const Color warning = Color(0xFFFF9500);
  static const Color border = Color(0x26FFFFFF);
  static const Color borderSubtle = Color(0x14FFFFFF);
}
