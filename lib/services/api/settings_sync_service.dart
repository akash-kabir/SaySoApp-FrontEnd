import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../storage/storage_service.dart';
import 'api_service.dart';
import 'websocket_service.dart';

/// Syncs privacy preferences, blocklist, pinned/hidden chats, chat lists,
/// and 2FA status with `/api/users/settings` & `/api/users/2fa/*` while
/// preserving Hive as instant local offline cache.
class SettingsSyncService {
  static const maxPins = 6;
  static Set<String> pinsFrom(Object? raw) => raw is List
      ? raw
            .whereType<String>()
            .where((id) => id.isNotEmpty)
            .toSet()
            .take(maxPins)
            .toSet()
      : <String>{};
  static Set<String> get pinnedChats =>
      pinsFrom(StorageService.userPrefsBox.get('pinned_chat_ids'));
  static int _pinRevision = 0;
  static Future<void> _pinWrites = Future.value();

  static Future<void> pullFromServer() async {
    try {
      final session = StorageService.sessionVersion;
      final revision = _pinRevision;
      final res = await ApiService.get('/users/settings');
      if (session != StorageService.sessionVersion) return;
      if (res.statusCode != 200) return;

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final prefs = StorageService.userPrefsBox;

      if (data['blocked_ids'] is List) {
        await prefs.put(
          'blocked_contacts',
          (data['blocked_ids'] as List).map((e) => e.toString()).toList(),
        );
      }
      if (revision == _pinRevision &&
          session == StorageService.sessionVersion) {
        if (prefs.get('pins_pending') == true) {
          _syncPins();
        } else if (data['pinned_ids'] is List) {
          await prefs.put(
            'pinned_chat_ids',
            pinsFrom(data['pinned_ids']).toList(),
          );
        }
      }
      // This installation owns chat visibility. A late settings response must
      // never hide a conversation that has just restarted.
      if (!prefs.containsKey('hidden_chat_ids') && data['hidden_ids'] is List) {
        await prefs.put(
          'hidden_chat_ids',
          (data['hidden_ids'] as List)
              .whereType<String>()
              .where((id) => id.startsWith('group_'))
              .toList(),
        );
      }
      if (data['chat_lists'] is List &&
          (data['chat_lists'] as List).isNotEmpty) {
        await prefs.put('chat_lists', jsonEncode(data['chat_lists']));
      }
      if (data['privacy'] is Map && (data['privacy'] as Map).isNotEmpty) {
        final priv = Map<String, dynamic>.from(data['privacy'] as Map);
        // Device gates must not be disabled by a stale server response.
        final local = prefs.get('privacy_settings');
        priv.remove('chatLockEnabled');
        priv['appLockEnabled'] =
            local is Map && local['appLockEnabled'] == true;
        await prefs.put('privacy_settings', priv);
        if (priv.containsKey('readReceipts')) {
          if (priv['readReceipts'] == false) {
            WebSocketService.discardPendingReads();
          }
          await prefs.put(
            'privacy_read_receipts',
            priv['readReceipts'] != false,
          );
        }
      }
      if (data['two_factor_enabled'] is bool) {
        await prefs.put('two_step_enabled', data['two_factor_enabled']);
      }
    } catch (e) {
      debugPrint('⚠️ Settings pull skipped: $e');
    }
  }

  static Future<void> pushPartial(Map<String, dynamic> payload) async {
    try {
      await ApiService.put('/users/settings', body: payload);
    } catch (e) {
      debugPrint('⚠️ Settings push failed: $e');
    }
  }

  static Future<void> pushBlockedIds(List<String> ids) =>
      pushPartial({'blocked_ids': ids});

  static void savePins(Set<String> ids) {
    if (ids.length > maxPins) return;
    _pinRevision++;
    StorageService.userPrefsBox.putAll({
      'pinned_chat_ids': ids.toList(),
      'pins_pending': true,
    });
    _syncPins();
  }

  // A delayed settings fetch or a slower first swipe must not undo a later pin.
  static void _syncPins() {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty) return;
    final revision = _pinRevision;
    final prefs = StorageService.userPrefsBox;
    bool current() =>
        owner == StorageService.historyOwner && revision == _pinRevision;
    _pinWrites = _pinWrites
        .then((_) async {
          if (!current() || prefs.get('pins_pending') != true) return;
          final response = await ApiService.put(
            '/users/settings',
            body: {'pinned_ids': pinnedChats.toList()},
          );
          if (current() &&
              response.statusCode >= 200 &&
              response.statusCode < 300) {
            _pinRevision++;
            await prefs.delete('pins_pending');
          }
        })
        .catchError((Object _) {
          debugPrint('Pinned chats will sync on the next settings refresh.');
        });
  }

  static Set<String> get hiddenChats => Set<String>.from(
    StorageService.userPrefsBox.get('hidden_chat_ids') ?? const [],
  );

  static void setChatHidden(String id, bool hidden) {
    final ids = hiddenChats;
    if (!(hidden ? ids.add(id) : ids.remove(id))) return;
    final list = ids.toList();
    StorageService.userPrefsBox.put('hidden_chat_ids', list);
    pushHiddenIds(list);
  }

  static Future<void> pushHiddenIds(List<String> ids) =>
      pushPartial({'hidden_ids': ids});

  static Future<void> pushChatLists(List<Map<String, dynamic>> lists) =>
      pushPartial({'chat_lists': lists});

  static Future<void> pushPrivacy(Map<String, dynamic> privacy) =>
      pushPartial({'privacy': privacy});

  static Future<bool> enableTwoFactor(String pin, {String? current}) async {
    try {
      final res = await ApiService.post(
        '/users/2fa/enable',
        body: {'pin': pin, 'current_pin': ?current},
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> disableTwoFactor({required String pin}) async {
    try {
      final res = await ApiService.delete('/users/2fa', body: {'pin': pin});
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
