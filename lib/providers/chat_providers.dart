import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/api/settings_sync_service.dart';
import '../services/api/websocket_service.dart';
import '../services/storage/storage_service.dart';

/// Persisted app language code
class AppLanguageNotifier extends Notifier<String> {
  @override
  String build() =>
      StorageService.userPrefsBox
          .get('app_language', defaultValue: 'en')
          ?.toString() ??
      'en';
}

final appLanguageProvider = NotifierProvider<AppLanguageNotifier, String>(
  AppLanguageNotifier.new,
);

class AppearanceSettingsState {
  final double fontSize;
  final bool pinGrid;

  const AppearanceSettingsState({this.fontSize = 15.0, this.pinGrid = false});

  AppearanceSettingsState copyWith({double? fontSize, bool? pinGrid}) {
    return AppearanceSettingsState(
      fontSize: fontSize ?? this.fontSize,
      pinGrid: pinGrid ?? this.pinGrid,
    );
  }
}

class AppearanceSettingsNotifier extends Notifier<AppearanceSettingsState> {
  @override
  AppearanceSettingsState build() {
    final prefs = StorageService.userPrefsBox;
    final fontSize =
        (prefs.get('appearance_font_size') as num?)?.toDouble() ?? 15.0;
    return AppearanceSettingsState(
      fontSize: fontSize.clamp(12.0, 22.0),
      pinGrid: prefs.get('appearance_pin_grid') == true,
    );
  }

  void setFontSize(double size) {
    state = state.copyWith(fontSize: size);
    StorageService.userPrefsBox.put('appearance_font_size', size);
  }

  void setPinGrid(bool value) {
    state = state.copyWith(pinGrid: value);
    StorageService.userPrefsBox.put('appearance_pin_grid', value);
  }
}

final appearanceSettingsProvider =
    NotifierProvider<AppearanceSettingsNotifier, AppearanceSettingsState>(
      AppearanceSettingsNotifier.new,
    );

class PrivacySettingsState {
  final bool readReceipts;
  final bool appLockEnabled;

  const PrivacySettingsState({
    this.readReceipts = true,
    this.appLockEnabled = false,
  });

  PrivacySettingsState copyWith({bool? readReceipts, bool? appLockEnabled}) =>
      PrivacySettingsState(
        readReceipts: readReceipts ?? this.readReceipts,
        appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      );
}

class PrivacySettingsNotifier extends Notifier<PrivacySettingsState> {
  static const _boxKey = 'privacy_settings';

  @override
  PrivacySettingsState build() {
    final prefs = StorageService.userPrefsBox;
    final raw = prefs.get(_boxKey);
    return PrivacySettingsState(
      readReceipts:
          prefs.get(
            'privacy_read_receipts',
            defaultValue: raw is! Map || raw['readReceipts'] != false,
          ) ==
          true,
      appLockEnabled: raw is Map && raw['appLockEnabled'] == true,
    );
  }

  void toggleReadReceipts(bool enabled) {
    state = state.copyWith(readReceipts: enabled);
    final prefs = StorageService.userPrefsBox;
    prefs.put('privacy_read_receipts', enabled);
    if (!enabled) WebSocketService.discardPendingReads();
    final existing = prefs.get(_boxKey);
    prefs.put(_boxKey, {
      if (existing is Map) ...existing,
      'readReceipts': enabled,
    });
    SettingsSyncService.pushPrivacy({'readReceipts': enabled});
  }

  Future<void> toggleAppLock(bool enabled) async {
    final prefs = StorageService.userPrefsBox;
    final existing = prefs.get(_boxKey);
    await prefs.put(_boxKey, {
      if (existing is Map) ...existing,
      'appLockEnabled': enabled,
    });
    if (ref.mounted) state = state.copyWith(appLockEnabled: enabled);
    await StorageService.syncNotificationPrivacy();
  }
}

final privacySettingsProvider =
    NotifierProvider<PrivacySettingsNotifier, PrivacySettingsState>(
      PrivacySettingsNotifier.new,
    );
