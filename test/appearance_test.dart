import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/core/theme/app_colors.dart';
import 'package:sayso_app/core/theme/app_theme.dart';
import 'package:sayso_app/core/theme/screen_theme.dart';
import 'package:sayso_app/core/theme/theme_provider.dart';
import 'package:sayso_app/screens/appearance_settings_screen.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

// The persistence test uses real Hive files. Keep disk IO out of the
// widget test's simulated clock.
class _PreviewTheme extends ThemeNotifier {
  @override
  ThemeMode build() => ThemeMode.system;

  @override
  Future<void> setTheme(ThemeMode mode) async {
    state = mode;
  }
}

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sayso_appearance');
    StorageService.userPrefsBox = await Hive.openBox(
      'appearance',
      path: dir.path,
    );
  });
  tearDown(() async {
    await StorageService.userPrefsBox.deleteFromDisk();
    await dir.delete();
  });

  test('prefer the active choice, then legacy, then System', () {
    expect(resolveThemeMode(null, null), ThemeMode.system);
    expect(resolveThemeMode('bad', 1), ThemeMode.system);
    expect(resolveThemeMode('broken', 'light'), ThemeMode.light);
    expect(resolveThemeMode('system', 'dark'), ThemeMode.system);
    expect(resolveThemeMode('dark', 'light'), ThemeMode.dark);
  });

  test('each choice survives reopening the preferences', () async {
    final prefs = StorageService.userPrefsBox;
    await prefs.put('appearance_theme_mode', 'dark');
    for (final mode in [ThemeMode.light, ThemeMode.dark, ThemeMode.system]) {
      final container = ProviderContainer();
      await container.read(themeModeProvider.notifier).setTheme(mode);
      container.dispose();
      await StorageService.userPrefsBox.close();
      StorageService.userPrefsBox = await Hive.openBox(
        'appearance',
        path: dir.path,
      );
      final fresh = ProviderContainer();
      expect(fresh.read(themeModeProvider), mode);
      fresh.dispose();
    }
  });

  testWidgets('preview follows the phone and respects manual overrides', (
    tester,
  ) async {
    final phone = tester.platformDispatcher;
    addTearDown(phone.clearPlatformBrightnessTestValue);
    phone.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [themeModeProvider.overrideWith(_PreviewTheme.new)],
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ref.watch(themeModeProvider),
            themeAnimationDuration: Duration.zero,
            home: const AppearanceSettingsScreen(),
          ),
        ),
      ),
    );
    Color? preview() => tester.widget<Text>(find.text('10:42 PM')).style!.color;
    expect(preview(), AppColors.light.textSecondary);
    phone.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(preview(), AppColors.dark.textSecondary);
    await tester.tap(find.text('Light Mode'));
    await tester.pumpAndSettle();
    expect(preview(), AppColors.light.textSecondary);
    phone.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    phone.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(preview(), AppColors.light.textSecondary);
    await tester.tap(find.text('Match System'));
    await tester.pumpAndSettle();
    expect(preview(), AppColors.dark.textSecondary);
  });

  testWidgets('auth route stays dark and returns to a light app', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: Text('Inbox')),
      ),
    );
    final inbox = find.text('Inbox');
    Navigator.of(tester.element(inbox)).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            const ScreenTheme.auth(child: Scaffold(body: Text('Auth'))),
      ),
    );
    await tester.pumpAndSettle();
    final auth = tester.element(find.text('Auth'));
    expect(Theme.of(auth).brightness, Brightness.dark);
    Navigator.of(auth).pop();
    await tester.pumpAndSettle();
    expect(tester.element(inbox).colors.scaffoldBackground, Colors.white);
  });

  test('message text and file details keep readable contrast', () {
    for (final colors in [AppColors.light, AppColors.dark]) {
      for (final isMe in [true, false]) {
        final background = colors.bubble(isMe).computeLuminance();
        for (final ink in [
          colors.bubbleText(isMe),
          if (!isMe) colors.textSecondary,
        ]) {
          final foreground = ink.computeLuminance();
          final ratio = (foreground + 0.05) / (background + 0.05);
          expect(ratio > 1 ? ratio : 1 / ratio, greaterThanOrEqualTo(4.5));
        }
      }
    }
  });
}
