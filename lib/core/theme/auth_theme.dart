import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_dimensions.dart';
import 'app_palette.dart';
import 'app_typography.dart';

/// The sign-in flow always uses the dark palette.
abstract final class AuthTheme {
  static const CupertinoThemeData cupertinoTheme = CupertinoThemeData(
    brightness: Brightness.dark,
    primaryColor: AppPalette.primary,
    scaffoldBackgroundColor: AppPalette.background,
    barBackgroundColor: AppPalette.background,
    textTheme: CupertinoTextThemeData(
      primaryColor: AppPalette.textPrimary,
      textStyle: TextStyle(color: AppPalette.textPrimary),
    ),
  );

  // ── Material 3 Dark Theme ───────────────────────────────────────────────────
  static final ThemeData darkTheme = ThemeData(
    brightness: Brightness.dark,
    platform: TargetPlatform.iOS,
    scaffoldBackgroundColor: AppPalette.background,
    colorScheme: const ColorScheme.dark(
      surface: AppPalette.background,
      primary: AppPalette.primary,
      secondary: AppPalette.surfaceSecondary,
      error: AppPalette.error,
      onPrimary: Colors.white,
      onSurface: AppPalette.textPrimary,
      onError: Colors.white,
    ),
    typography: Typography.material2021(platform: TargetPlatform.iOS),
    cupertinoOverrideTheme: cupertinoTheme,
    useMaterial3: true,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppPalette.background,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: AppTypography.titleSmall,
      iconTheme: IconThemeData(color: AppPalette.textPrimary),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppPalette.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        minimumSize: const Size.fromHeight(AppDimensions.buttonHeight),
        shape: RoundedRectangleBorder(
          borderRadius: AppDimensions.borderRadiusButton,
        ),
        textStyle: AppTypography.button,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppPalette.textPrimary,
        minimumSize: const Size.fromHeight(AppDimensions.buttonHeight),
        side: const BorderSide(color: AppPalette.border, width: 1),
        shape: RoundedRectangleBorder(
          borderRadius: AppDimensions.borderRadiusButton,
        ),
        textStyle: AppTypography.button,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppPalette.surfaceSecondary,
      border: OutlineInputBorder(
        borderRadius: AppDimensions.borderRadiusMedium,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppDimensions.borderRadiusMedium,
        borderSide: const BorderSide(color: AppPalette.primary, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.spaceLg,
        vertical: AppDimensions.spaceMd,
      ),
      hintStyle: AppTypography.bodyMedium.copyWith(
        color: AppPalette.textTertiary,
      ),
    ),
  );
}
