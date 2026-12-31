import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'storage/storage_service.dart';

class DeviceLock {
  static const channel = MethodChannel('com.kiazzen.sayso/device');
  static bool _busy = false;
  static ValueListenable<Box> get changes =>
      StorageService.userPrefsBox.listenable(
        keys: ['privacy_settings', 'is_logged_in'],
      );

  static bool get app {
    if (StorageService.getCachedToken('access_token') == null) return false;
    final value = StorageService.userPrefsBox.get('privacy_settings');
    return value is Map && value['appLockEnabled'] == true;
  }

  static Future<bool> authenticate() async {
    if (_busy) return false;
    _busy = true;
    try {
      return await channel.invokeMethod<bool>('authenticate') == true;
    } finally {
      _busy = false;
    }
  }

  static Future<bool> confirmChange(BuildContext context) async {
    try {
      if (await authenticate()) return context.mounted;
    } on PlatformException catch (e) {
      if (context.mounted && e.code == 'NO_LOCK') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Set up a device screen lock first.')),
        );
      }
    } on MissingPluginException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Device authentication is unavailable.'),
          ),
        );
      }
    }
    return false;
  }

  static Future<void> protectWindow() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await channel.invokeMethod<void>('protectWindow', app);
    } on PlatformException {
      debugPrint('Sayso could not update screen capture protection.');
    } on MissingPluginException {
      // A prewarmed engine may not have an attached Android activity yet.
    }
  }
}
