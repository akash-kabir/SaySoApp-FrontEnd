import 'package:flutter/material.dart';

import 'app_colors.dart';

class AppTheme {
  static const Color black = Colors.black;
  static const Color white = Colors.white;

  // Brand & Dark Theme Palette (Chat Screen Match)
  static const Color primaryBlue = Color(0xFF007AFF); // iOS System Blue
  static const Color darkSurface = Color(0xFF1E1E20);
  static const Color darkBorder = Color(0xFF2C2C2E);

  static ThemeData get lightTheme {
    return ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryBlue,
        primary: primaryBlue,
        secondary: black,
        surface: white,
        onPrimary: white,
      ),
      scaffoldBackgroundColor: white,
      dividerColor: AppColors.light.divider,
      cardColor: AppColors.light.surface,
      useMaterial3: true,
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: AppColors.light.surface,
        surfaceTintColor: Colors.transparent,
      ),
      extensions: const [AppColors.light],
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryBlue,
          foregroundColor: white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          padding: const EdgeInsets.symmetric(vertical: 16),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        iconTheme: IconThemeData(color: black),
        titleTextStyle: TextStyle(
          color: black,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  static ThemeData get darkTheme {
    return ThemeData(
      colorScheme: const ColorScheme.dark(
        primary: primaryBlue,
        secondary: Colors.white,
        surface: darkSurface,
        onPrimary: Colors.white,
        onSurface: Colors.white,
        outline: darkBorder,
      ),
      scaffoldBackgroundColor: AppColors.dark.scaffoldBackground,
      cardColor: darkSurface,
      dividerColor: darkBorder,
      useMaterial3: true,
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: darkSurface,
        surfaceTintColor: Colors.transparent,
      ),
      extensions: const [AppColors.dark],
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryBlue,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          padding: const EdgeInsets.symmetric(vertical: 16),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF101010),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        iconTheme: IconThemeData(color: Colors.white),
        titleTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
