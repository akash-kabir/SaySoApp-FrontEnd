import 'package:flutter/material.dart';

/// Semantic color palette for Sayso.
/// Single source of truth for all colors across both Light and Dark themes.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color primary;
  final Color scaffoldBackground;
  final Color surface;
  final Color card;
  final Color border;
  final Color inputBackground;
  final Color divider;
  final Color bubbleOutgoing;
  final Color bubbleIncoming;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color textOnPrimary;

  const AppColors({
    required this.primary,
    required this.scaffoldBackground,
    required this.surface,
    required this.card,
    required this.border,
    required this.inputBackground,
    required this.divider,
    required this.bubbleOutgoing,
    required this.bubbleIncoming,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textOnPrimary,
  });

  /// Dark theme palette
  static const dark = AppColors(
    primary: Color(0xFF007AFF), // iOS System Blue
    scaffoldBackground: Color(0xFF101010), // Deep black #101010
    surface: Color(0xFF1E1E20),
    card: Color(0xFF1E1E20),
    border: Color(0xFF2C2C2E),
    inputBackground: Color(0xFF1E1E1E),
    divider: Color(0x1FFFFFFF),
    bubbleOutgoing: Color(0xFF0066D6),
    bubbleIncoming: Color(0xFF1E1E20),
    textPrimary: Colors.white,
    textSecondary: Color(0xFFACACB2),
    textTertiary: Color(0xFF98989F),
    textOnPrimary: Colors.white,
  );

  /// Light theme palette
  static const light = AppColors(
    primary: Color(0xFF007AFF), // iOS System Blue
    scaffoldBackground: Colors.white,
    surface: Color(0xFFF7F7F8),
    card: Colors.white,
    border: Color(0xFFE5E5EA),
    inputBackground: Color(0xFFF2F2F7),
    divider: Color(0xFFEEEEEE),
    bubbleOutgoing: Color(0xFF0066D6),
    bubbleIncoming: Color(0xFFE9E9EB),
    textPrimary: Colors.black,
    textSecondary: Color(0xFF5E5E65),
    textTertiary: Color(0xFF707078),
    textOnPrimary: Colors.white,
  );

  Color bubble(bool isMe) => isMe ? bubbleOutgoing : bubbleIncoming;
  Color bubbleText(bool isMe) => isMe ? textOnPrimary : textPrimary;

  @override
  AppColors copyWith({
    Color? primary,
    Color? scaffoldBackground,
    Color? surface,
    Color? card,
    Color? border,
    Color? inputBackground,
    Color? divider,
    Color? bubbleOutgoing,
    Color? bubbleIncoming,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? textOnPrimary,
  }) {
    return AppColors(
      primary: primary ?? this.primary,
      scaffoldBackground: scaffoldBackground ?? this.scaffoldBackground,
      surface: surface ?? this.surface,
      card: card ?? this.card,
      border: border ?? this.border,
      inputBackground: inputBackground ?? this.inputBackground,
      divider: divider ?? this.divider,
      bubbleOutgoing: bubbleOutgoing ?? this.bubbleOutgoing,
      bubbleIncoming: bubbleIncoming ?? this.bubbleIncoming,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      textOnPrimary: textOnPrimary ?? this.textOnPrimary,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      primary: Color.lerp(primary, other.primary, t) ?? primary,
      scaffoldBackground:
          Color.lerp(scaffoldBackground, other.scaffoldBackground, t) ??
          scaffoldBackground,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      card: Color.lerp(card, other.card, t) ?? card,
      border: Color.lerp(border, other.border, t) ?? border,
      inputBackground:
          Color.lerp(inputBackground, other.inputBackground, t) ??
          inputBackground,
      divider: Color.lerp(divider, other.divider, t) ?? divider,
      bubbleOutgoing:
          Color.lerp(bubbleOutgoing, other.bubbleOutgoing, t) ?? bubbleOutgoing,
      bubbleIncoming:
          Color.lerp(bubbleIncoming, other.bubbleIncoming, t) ?? bubbleIncoming,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      textTertiary:
          Color.lerp(textTertiary, other.textTertiary, t) ?? textTertiary,
      textOnPrimary:
          Color.lerp(textOnPrimary, other.textOnPrimary, t) ?? textOnPrimary,
    );
  }
}

/// Convenience extension on [BuildContext] to access semantic tokens.
extension BuildContextColors on BuildContext {
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? AppColors.dark
          : AppColors.light);

  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;
}
