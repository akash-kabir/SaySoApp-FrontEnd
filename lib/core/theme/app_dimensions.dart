import 'package:flutter/material.dart';

/// Centralized spacing, padding, corner radii, and component dimension constants.
abstract class AppDimensions {
  // ── Corner Radii ───────────────────────────────────────────────────────────
  static const double radiusMedium = 12.0;
  static const double radiusCard = 18.0;
  static const double radiusButton = 26.0;
  static const double radiusCircular = 999.0;

  static final BorderRadius borderRadiusMedium = BorderRadius.circular(
    radiusMedium,
  );
  static final BorderRadius borderRadiusCard = BorderRadius.circular(
    radiusCard,
  );
  static final BorderRadius borderRadiusButton = BorderRadius.circular(
    radiusButton,
  );

  // ── Standard Spacing & Padding ─────────────────────────────────────────────
  static const double spaceXs = 4.0;
  static const double spaceSm = 8.0;
  static const double spaceMd = 12.0;
  static const double spaceLg = 16.0;
  static const double spaceXl = 20.0;
  static const double space2xl = 24.0;

  // ── Component Sizes ────────────────────────────────────────────────────────
  static const double buttonHeight = 52.0;
  static const double iconSizeSmall = 18.0;
}
