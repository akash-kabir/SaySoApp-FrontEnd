import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/storage/storage_service.dart';

ThemeMode resolveThemeMode(Object? saved, Object? legacy) {
  for (final value in [saved, legacy]) {
    for (final mode in ThemeMode.values) {
      if (mode.name == value) return mode;
    }
  }
  return ThemeMode.system;
}

class ThemeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final prefs = StorageService.userPrefsBox;
    return resolveThemeMode(
      prefs.get('theme_mode'),
      prefs.get('appearance_theme_mode'),
    );
  }

  Future<void> setTheme(ThemeMode mode) async {
    final previous = state;
    state = mode;
    try {
      await StorageService.userPrefsBox.put('theme_mode', mode.name);
    } catch (_) {
      if (ref.mounted && state == mode) state = previous;
      rethrow;
    }
  }
}

final themeModeProvider = NotifierProvider<ThemeNotifier, ThemeMode>(
  () => ThemeNotifier(),
);
