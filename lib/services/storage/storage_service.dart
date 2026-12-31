import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// StorageService manages all local persistence.
/// - Uses FlutterSecureStorage for JWT tokens and the Hive encryption key.
/// - Uses Hive (AES-256 encrypted) for messages, contacts, and large blobs.
/// - In-memory cache avoids Android Keystore latency on repeat reads.
import 'history_repository.dart';
import '../notification/background_delivery.dart';
import '../notification/chat_alerts.dart';
import '../media/pending_media.dart';
import '../analytics/analytics_service.dart';

class StorageService {
  static Future<void> migrateAppLock() async {
    final previous = userPrefsBox.get('privacy_settings');
    final chats = userPrefsBox.get('locked_chats');
    final hasLocks = chats is List && chats.isNotEmpty;
    if (hasLocks ||
        (previous is Map && previous.containsKey('chatLockEnabled'))) {
      final settings = previous is Map
          ? Map<String, dynamic>.from(previous)
          : <String, dynamic>{};
      if (settings.remove('chatLockEnabled') == true || hasLocks) {
        settings['appLockEnabled'] = true;
      }
      // Persist the replacement gate before discarding the old selection.
      await userPrefsBox.put('privacy_settings', settings);
    }
    if (chats != null) await userPrefsBox.delete('locked_chats');
  }

  static const _secureStorage = FlutterSecureStorage();
  static const _hiveKeyName = 'hive_encryption_key';

  static final Map<String, String> _memoryCache = {};
  static int _sessionVersion = 0;
  static int get sessionVersion => _sessionVersion;

  static late Box userPrefsBox;
  static late Box messagesBox;
  static late Box contactsBox;
  static late Box messageOutboxBox;
  static late Box pendingReadsBox;
  static late Box historyIndexBox;
  static late LazyBox historyPagesBox;
  static LazyBox<dynamic>? restoreJournal;
  static HistoryRepository? _historyRepository;

  static HistoryRepository get historyRepository => _historyRepository ??=
      HistoryRepository(indexBox: historyIndexBox, pagesBox: historyPagesBox);

  // The account on an existing install keeps its original encrypted boxes.
  // Other users and the signed-out UI each get a separate namespace.
  static HiveAesCipher? _cipher;
  static String? _legacyOwner;
  static String? _openedFor;
  static final signedOut = ValueNotifier<int>(0);
  static final accountChanges = ValueNotifier<String>('');
  static Future<void> _notificationOwner(String owner) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const MethodChannel(
        'com.kiazzen.sayso/device',
      ).invokeMethod<void>('setNotificationOwner', owner);
    } on MissingPluginException {
      // Unit tests run without an Android activity.
    } on PlatformException {
      // A notification service failure must never prevent local sign-out.
      debugPrint('Could not update Android notification session');
    }
  }

  static String get accountSuffix => _suffix(historyOwner);
  static Future<void> syncNotificationPrivacy() {
    final settings = userPrefsBox.get('privacy_settings');
    return ChatAlerts.privacy(historyOwner, settings is Map && settings['appLockEnabled'] == true);
  }
  static String _suffix(String owner) {
    if (_cipher == null || owner == _legacyOwner && owner.isNotEmpty) return '';
    if (owner.isEmpty) return '_guest';
    return '_${sha256.convert(utf8.encode(owner))}';
  }

  static Future<void> _openAccount(String owner) async {
    final cipher = _cipher;
    if (cipher == null || _openedFor == owner) return;
    final suffix = _suffix(owner);
    final boxes = await Future.wait<dynamic>([
      Hive.openBox('user_prefs$suffix', encryptionCipher: cipher),
      Hive.openBox('messages$suffix', encryptionCipher: cipher),
      Hive.openBox('contacts$suffix', encryptionCipher: cipher),
      Hive.openLazyBox('sayso_restore$suffix', encryptionCipher: cipher),
    ]);
    userPrefsBox = boxes[0] as Box;
    messagesBox = boxes[1] as Box;
    contactsBox = boxes[2] as Box;
    restoreJournal = boxes[3] as LazyBox;
    _openedFor = owner;
    await migrateAppLock();
  }

  static Future<void> init() async {
    await Hive.initFlutter();
    final cipher = _cipher = HiveAesCipher(await _getOrGenerateHiveKey());
    final results = await Future.wait([
      _secureStorage.read(key: 'user_id'),
      _secureStorage.read(key: 'access_token'),
      _secureStorage.read(key: 'legacy_box_owner'),
    ]);
    final previous = results[0] ?? '';
    _legacyOwner = results[2] ?? previous;
    if (results[2] == null) {
      await _secureStorage.write(key: 'legacy_box_owner', value: _legacyOwner);
    }
    final owner = (results[1] ?? '').isEmpty ? '' : previous;
    await _notificationOwner(owner);
    final boxes = await Future.wait<dynamic>([
      Hive.openBox('history_index', encryptionCipher: cipher),
      Hive.openLazyBox('history_pages', encryptionCipher: cipher),
      Hive.openBox('message_outbox', encryptionCipher: cipher),
      Hive.openBox('pending_reads', encryptionCipher: cipher),
      _openAccount(owner),
    ]);
    historyIndexBox = boxes[0] as Box;
    historyPagesBox = boxes[1] as LazyBox;
    messageOutboxBox = boxes[2] as Box;
    pendingReadsBox = boxes[3] as Box;
    _historyRepository = HistoryRepository(
      indexBox: historyIndexBox,
      pagesBox: historyPagesBox,
      activeAccount: () => _memoryCache['user_id'],
    );
    if (owner.isNotEmpty) {
      _memoryCache['user_id'] = owner;
      _memoryCache['access_token'] = results[1]!;
      await syncNotificationPrivacy();
      await _recoverHistory(owner);
      accountChanges.value = owner;
    }
  }

  static Future<void> _recoverHistory(String owner) async {
    await historyRepository.recover(owner);
    await historyRepository.migrateBox(
      owner,
      messagesBox,
      recordedOwner: userPrefsBox.get('user_id')?.toString(),
    );
  }

  static String get historyOwner => _memoryCache['user_id'] ?? '';

  // Local display labels only. Never replace peer identity in synced contacts.
  static String get nicknameKey => 'nicknames:$historyOwner';

  static String? nickname(String? peer) {
    if (historyOwner.isEmpty || peer == null || peer.isEmpty) return null;
    return (userPrefsBox.get(nicknameKey) as Map?)?[peer] as String?;
  }

  static Future<void> setNickname(String peer, String value) {
    if (historyOwner.isEmpty || peer.isEmpty) {
      throw StateError('Missing account or contact');
    }
    final names = Map<String, String>.from(
      userPrefsBox.get(nicknameKey) ?? const {},
    );
    if (value.trim().isEmpty) {
      names.remove(peer);
    } else {
      names[peer] = value.trim();
    }
    return userPrefsBox.put(nicknameKey, names);
  }

  // Only permanent account deletion may wipe the device copy.
  static Future<void> eraseCurrentAccount() async {
    final owner = historyOwner;
    if (owner.isEmpty) throw StateError('No account selected');
    // Permanent account deletion only. Ordinary logout retains the identity.
    Object? cleanupError;
    try {
      await Future.wait([
        deleteToken('e2ee_priv_$owner'),
        deleteToken('e2ee_pub_$owner'),
        PendingMedia.eraseAccount(owner, historyRepository),
      ]);
    } catch (error) {
      // Still erase local history if a file or the keystore is unavailable.
      cleanupError = error;
    }
    if (historyOwner != owner) throw StateError('Account changed');
    await messageOutboxBox.deleteAll(
      messageOutboxBox.keys.where((key) {
        final job = messageOutboxBox.get(key);
        return job is Map && job['owner'] == owner;
      }).toList(),
    );
    await pendingReadsBox.deleteAll(
      pendingReadsBox.keys
          .where((key) => key.toString().startsWith('$owner:'))
          .toList(),
    );
    await historyRepository.wipe(owner);
    await BackgroundDelivery().clear(owner);
    await restoreJournal?.clear();
    await messagesBox.clear();
    await contactsBox.clear();
    await userPrefsBox.clear();
    if (cleanupError != null) throw cleanupError;
  }

  static Future<void> endSession() async {
    _sessionVersion++;
    _memoryCache.clear();
    await Future.wait([
      AnalyticsService.reset(),
      _notificationOwner(''),
      for (final key in [
        'access_token',
        'refresh_token',
        'user_id',
        'fcm_token_uploaded',
      ])
        _secureStorage.delete(key: key),
      userPrefsBox.put('is_logged_in', false),
    ]);
    await _openAccount('');
    accountChanges.value = '';
    signedOut.value++;
  }

  static Future<List<int>> _getOrGenerateHiveKey() async {
    final containsEncryptionKey = await _secureStorage.containsKey(
      key: _hiveKeyName,
    );
    if (!containsEncryptionKey) {
      final key = Hive.generateSecureKey();
      await _secureStorage.write(
        key: _hiveKeyName,
        value: base64UrlEncode(key),
      );
    }
    final encodedKey = await _secureStorage.read(key: _hiveKeyName);
    return base64Url.decode(encodedKey!);
  }

  // --- Secure Token Management with In-Memory Caching ---

  static Future<void> saveToken(String key, String value) async {
    if (key == 'user_id') {
      _sessionVersion++;
      if (historyOwner.isNotEmpty && historyOwner != value) {
        await AnalyticsService.reset();
      }
      if (_cipher != null && historyOwner != value) {
        _memoryCache.clear();
        await _openAccount(value);
        _memoryCache[key] = value;
        await _recoverHistory(value);
      }
    }
    _memoryCache[key] = value;
    if (key == 'access_token') {
      if (accountChanges.value != historyOwner) {
        await _notificationOwner(historyOwner);
        await syncNotificationPrivacy();
      }
      await userPrefsBox.put('is_logged_in', true);
      accountChanges.value = historyOwner;
    }
    await _secureStorage.write(key: key, value: value);
    if (key == 'access_token' && value.isNotEmpty && _memoryCache[key] == value) {
      AnalyticsService.identify(historyOwner);
    }
  }

  static Future<String?> getToken(String key) async {
    if (_memoryCache.containsKey(key)) {
      return _memoryCache[key];
    }
    final version = _sessionVersion;
    final value = await _secureStorage.read(key: key);
    if (_sessionVersion != version) return null;
    if (value != null) {
      if (key == 'user_id' && _cipher != null && value != _openedFor) {
        return null;
      }
      _memoryCache[key] = value;
    }
    return value;
  }

  static String? getCachedToken(String key) {
    return _memoryCache[key];
  }

  static Future<String> getOrCreateDeviceId() async {
    final existing = userPrefsBox.get('device_install_id')?.toString();
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = 'flutter_dev_${DateTime.now().microsecondsSinceEpoch}';
    await userPrefsBox.put('device_install_id', generated);
    return generated;
  }

  static Future<void> deleteToken(String key) async {
    if (key == 'access_token' || key == 'user_id') {
      _sessionVersion++;
      await AnalyticsService.reset();
    }
    _memoryCache.remove(key);
    if (key == 'access_token') {
      userPrefsBox.put('is_logged_in', false);
    }
    await _secureStorage.delete(key: key);
  }

  /// Instant 0ms route determination directly from RAM/Hive (Zero Keystore IPC)
  static String determineInitialRoute() {
    try {
      final bool isLoggedIn = userPrefsBox.get(
        'is_logged_in',
        defaultValue: false,
      );
      if (isLoggedIn &&
          historyOwner.isNotEmpty &&
          (_memoryCache['access_token']?.isNotEmpty ?? false)) {
        final bool isOnboardingCompleted = userPrefsBox.get(
          'onboarding_completed',
          defaultValue: false,
        );
        final String? userName = userPrefsBox.get('user_name');
        final bool hasName = userName != null && userName.trim().isNotEmpty;

        if (isOnboardingCompleted && hasName) {
          return '/home';
        } else {
          return '/notifications';
        }
      }
    } catch (_) {}
    return '/terms';
  }
}
