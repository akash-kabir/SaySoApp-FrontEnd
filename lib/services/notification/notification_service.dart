import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'background_delivery.dart';
import 'chat_alerts.dart';

import '../api/api_service.dart';
import '../storage/storage_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  if (message.data['type'] != 'message' &&
      message.data['type'] != 'group_message') {
    return;
  }
  final client = http.Client();
  try {
    await BackgroundDelivery().receive(message.data, client, onPreview: ChatAlerts.preview);
  } catch (_) {
    debugPrint('Background delivery deferred to replay');
  } finally {
    client.close();
  }
}

class NotificationService {
  static const int _maxRetryAttempts = 4;
  static const Duration _resumeRetryCooldown = Duration(seconds: 10);
  static const String _anonymousSessionKey = '__authenticated__';

  static FirebaseMessaging get _fcm => FirebaseMessaging.instance;
  static final _subscriptions = <StreamSubscription<dynamic>>[];
  static Timer? _retry;
  static int _generation = 0;

  static bool _initialized = false;
  static bool _permissionDenied = false;
  static bool _tokenRefreshSubscribed = false;
  static bool _needsRetryOnResume = false;
  static bool _pendingResync = false;
  static String? _pendingTokenOverride;

  static int _syncSequence = 0;
  static int? _activeSyncId;
  static Future<void>? _initInFlight;
  static int? _initGeneration;

  static String? _activeSessionKey;
  static String? _registeredSessionKey;
  static String? _registeredToken;
  static DateTime? _lastSyncAttemptAt;

  static void Function(String peerId)? _onNotificationTap;
  static void Function(RemoteMessage message)? _onForegroundMessage;
  static WidgetsBindingObserver? _lifecycleObserver;

  @visibleForTesting
  static Future<AuthorizationStatus> Function()? debugRequestPermission;
  @visibleForTesting
  static Future<AuthorizationStatus> Function()? debugGetPermissionStatus;
  @visibleForTesting
  static Future<String?> Function()? debugGetToken;
  @visibleForTesting
  static Stream<String> Function()? debugOnTokenRefresh;
  @visibleForTesting
  static Future<int> Function(String token)? debugRegisterToken;
  @visibleForTesting
  static String? Function(String key)? debugGetCachedToken;
  @visibleForTesting
  static Future<String?> Function(String key)? debugGetStoredToken;
  @visibleForTesting
  static Future<RemoteMessage?> Function()? debugGetInitialMessage;
  @visibleForTesting
  static Future<void> Function()? debugSetForegroundOptions;

  static bool get _isSyncInFlight => _activeSyncId != null;

  static void resetOnLogout() {
    _generation++;
    _retry?.cancel();
    _retry = null;
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    _detachLifecycleObserver();

    _initialized = false;
    _permissionDenied = false;
    _tokenRefreshSubscribed = false;
    _needsRetryOnResume = false;
    _pendingResync = false;
    _pendingTokenOverride = null;
    _activeSyncId = null;
    _initInFlight = null;
    _initGeneration = null;
    _activeSessionKey = null;
    _registeredSessionKey = null;
    _registeredToken = null;
    _lastSyncAttemptAt = null;
    _onNotificationTap = null;
    _onForegroundMessage = null;
  }

  static Future<void> initialize({
    void Function(String peerId)? onNotificationTap,
    void Function(RemoteMessage message)? onForegroundMessage,
  }) async {
    final sessionKey = _getCachedSessionKey() ?? await _getActiveSessionKey();
    if (sessionKey == null) {
      resetOnLogout();
      return;
    }

    if (_initialized &&
        _activeSessionKey != null &&
        _isSameSession(_activeSessionKey!, sessionKey)) {
      _activeSessionKey = sessionKey;
      _onNotificationTap = onNotificationTap;
      _onForegroundMessage = onForegroundMessage;

      final inFlight = _initInFlight;
      if (inFlight != null) {
        await inFlight;
        return;
      }

      if (_needsRetryOnResume && !_permissionDenied && !_isSyncInFlight) {
        await _syncFCMToken(expectedGeneration: _generation);
      }
      return;
    }

    resetOnLogout();
    final generation = _generation;
    _activeSessionKey = sessionKey;
    _onNotificationTap = onNotificationTap;
    _onForegroundMessage = onForegroundMessage;
    _initialized = true;
    _initGeneration = generation;

    final initFuture = _runInitialize(generation, sessionKey);
    _initInFlight = initFuture;
    try {
      await initFuture;
    } finally {
      if (_initGeneration == generation) {
        _initInFlight = null;
        _initGeneration = null;
      }
    }
  }

  static Future<void> _runInitialize(int generation, String sessionKey) async {
    _attachLifecycleObserver(generation);
    _watchSessionLogout(generation);
    _attachMessageListeners(generation);

    // Handle launch notification tap independently so failures never block token sync.
    try {
      final initial = debugGetInitialMessage != null
          ? await debugGetInitialMessage!()
          : await _fcm.getInitialMessage();
      if (initial != null) {
        _handleNotificationOpen(initial, generation);
      }
    } catch (_) {
      debugPrint('Initial push message unavailable');
    }
    if (!await _isSessionValid(generation, sessionKey)) return;

    bool denied = false;
    try {
      final status = debugRequestPermission != null
          ? await debugRequestPermission!()
          : (await _fcm.requestPermission()).authorizationStatus;
      denied = status == AuthorizationStatus.denied;
    } catch (_) {
      debugPrint('Push permission check unavailable');
    }
    if (!await _isSessionValid(generation, sessionKey)) return;

    _permissionDenied = denied;
    if (denied) {
      _needsRetryOnResume = false;
      _retry?.cancel();
      _retry = null;
      return;
    }

    // Configure foreground presentation independently so failures never block token sync.
    try {
      if (debugSetForegroundOptions != null) {
        await debugSetForegroundOptions!();
      } else {
        await _fcm.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
    } catch (_) {
      debugPrint('Foreground push presentation options unavailable');
    }
    if (!await _isSessionValid(generation, sessionKey)) return;

    _ensureTokenRefreshListener(generation);
    await _syncFCMToken(expectedGeneration: generation);
  }

  static Future<void> syncFCMToken([int attempt = 0]) {
    return _syncFCMToken(attempt: attempt);
  }

  static Future<void> _syncFCMToken({
    int attempt = 0,
    String? tokenOverride,
    int? expectedGeneration,
  }) async {
    final generation = expectedGeneration ?? _generation;
    if (generation != _generation || _permissionDenied) return;

    final sessionKey = _getCachedSessionKey() ?? await _getActiveSessionKey();
    if (generation != _generation) return;
    if (sessionKey == null) {
      resetOnLogout();
      return;
    }
    if (_activeSessionKey != null &&
        !_isSameSession(_activeSessionKey!, sessionKey)) {
      resetOnLogout();
      return;
    }
    if (_activeSessionKey != null) {
      _activeSessionKey = sessionKey;
    }

    if (tokenOverride != null &&
        tokenOverride.isNotEmpty &&
        _isAlreadyRegistered(sessionKey, tokenOverride) &&
        !_needsRetryOnResume) {
      _retry?.cancel();
      _retry = null;
      return;
    }

    if (_isSyncInFlight) {
      if (tokenOverride != null &&
          tokenOverride.isNotEmpty &&
          !_isAlreadyRegistered(sessionKey, tokenOverride)) {
        _pendingResync = true;
        _pendingTokenOverride = tokenOverride;
      }
      return;
    }

    final syncId = ++_syncSequence;
    _activeSyncId = syncId;
    _lastSyncAttemptAt = DateTime.now();
    _retry?.cancel();
    _retry = null;

    bool shouldRetry = false;
    try {
      if (_initialized && !_tokenRefreshSubscribed) {
        _ensureTokenRefreshListener(generation);
      }

      final token = (tokenOverride != null && tokenOverride.isNotEmpty)
          ? tokenOverride
          : (debugGetToken != null
                ? await debugGetToken!()
                : await _fcm.getToken());

      if (!await _isSessionValid(generation, sessionKey)) return;

      if (token == null || token.isEmpty) {
        shouldRetry = true;
      } else if (_isAlreadyRegistered(sessionKey, token)) {
        _needsRetryOnResume = false;
      } else {
        final statusCode = debugRegisterToken != null
            ? await debugRegisterToken!(token)
            : (await ApiService.post(
                '/users/fcm-token',
                body: {'fcm_token': token},
              )).statusCode;

        if (!await _isSessionValid(generation, sessionKey)) return;

        if (statusCode >= 200 && statusCode < 300) {
          _registeredToken = token;
          _registeredSessionKey = sessionKey;
          _needsRetryOnResume = false;
        } else if (statusCode == 401 || statusCode == 403) {
          _registeredToken = null;
          _registeredSessionKey = null;
          _needsRetryOnResume = false;
          _pendingResync = false;
          _pendingTokenOverride = null;
          if (_getCachedSessionKey() == null) {
            resetOnLogout();
          }
          return;
        } else {
          shouldRetry = true;
        }
      }
    } catch (_) {
      debugPrint('Push registration unavailable');
      if (await _isSessionValid(generation, sessionKey)) {
        shouldRetry = true;
      }
    } finally {
      if (_activeSyncId == syncId) {
        _activeSyncId = null;
      }
    }

    if (_pendingResync) {
      final nextToken = _pendingTokenOverride;
      _pendingResync = false;
      _pendingTokenOverride = null;
      if (await _isSessionValid(generation, sessionKey)) {
        await _syncFCMToken(
          tokenOverride: nextToken,
          expectedGeneration: generation,
        );
        return;
      }
    }

    if (shouldRetry && await _isSessionValid(generation, sessionKey)) {
      _needsRetryOnResume = true;
      if (attempt < _maxRetryAttempts) {
        _retry?.cancel();
        _retry = Timer(Duration(seconds: 5 << attempt), () {
          if (generation == _generation) {
            unawaited(
              _syncFCMToken(
                attempt: attempt + 1,
                expectedGeneration: generation,
              ),
            );
          }
        });
      }
    }
  }

  static void _attachMessageListeners(int generation) {
    try {
      _subscriptions.add(
        FirebaseMessaging.onMessageOpenedApp.listen(
          (m) => _handleNotificationOpen(m, generation),
          onError: (_) {},
        ),
      );
      _subscriptions.add(
        FirebaseMessaging.onMessage.listen(
          (m) => _handleForegroundMessage(m, generation),
          onError: (_) {},
        ),
      );
    } catch (_) {
      debugPrint('Push message listeners unavailable');
    }
  }

  static void _ensureTokenRefreshListener(int generation) {
    if (_tokenRefreshSubscribed || generation != _generation) return;
    try {
      final stream = debugOnTokenRefresh != null
          ? debugOnTokenRefresh!()
          : _fcm.onTokenRefresh;
      _subscriptions.add(
        stream.listen(
          (token) {
            if (generation == _generation) {
              unawaited(
                _syncFCMToken(
                  tokenOverride: token,
                  expectedGeneration: generation,
                ),
              );
            }
          },
          onError: (_) {
            if (generation == _generation) {
              _needsRetryOnResume = true;
            }
          },
        ),
      );
      _tokenRefreshSubscribed = true;
    } catch (_) {
      debugPrint('Push token refresh listener unavailable');
    }
  }

  static void _watchSessionLogout(int generation) {
    try {
      _subscriptions.add(
        StorageService.userPrefsBox.watch(key: 'is_logged_in').listen((event) {
          if (generation == _generation && event.value != true) {
            resetOnLogout();
          }
        }, onError: (_) {}),
      );
    } catch (_) {
      // Hive box may be unavailable in isolated test environments.
    }
  }

  static void _attachLifecycleObserver(int generation) {
    _detachLifecycleObserver();
    try {
      final observer = _NotificationLifecycleObserver(generation);
      WidgetsBinding.instance.addObserver(observer);
      _lifecycleObserver = observer;
    } catch (_) {
      // WidgetsBinding may be unavailable in pure Dart environments.
    }
  }

  static void _detachLifecycleObserver() {
    final observer = _lifecycleObserver;
    _lifecycleObserver = null;
    if (observer != null) {
      try {
        WidgetsBinding.instance.removeObserver(observer);
      } catch (_) {}
    }
  }

  static void _onAppResumed(int generation) {
    if (generation != _generation) return;
    if (_permissionDenied) {
      unawaited(_recheckPermissionOnResume(generation));
      return;
    }
    if (!_needsRetryOnResume || _isSyncInFlight) return;
    if (!_hasCachedSession(_activeSessionKey)) {
      resetOnLogout();
      return;
    }
    final lastAttempt = _lastSyncAttemptAt;
    if (lastAttempt != null &&
        DateTime.now().difference(lastAttempt) < _resumeRetryCooldown) {
      return;
    }
    unawaited(_syncFCMToken(expectedGeneration: generation));
  }

  static Future<void> _recheckPermissionOnResume(int generation) async {
    if (generation != _generation || !_permissionDenied) return;
    final sessionKey = _activeSessionKey;
    if (sessionKey == null || !await _isSessionValid(generation, sessionKey)) {
      return;
    }
    try {
      final status = debugGetPermissionStatus != null
          ? await debugGetPermissionStatus!()
          : (await _fcm.getNotificationSettings()).authorizationStatus;
      if (generation != _generation) return;
      if (status == AuthorizationStatus.denied) return;

      _permissionDenied = false;
      try {
        if (debugSetForegroundOptions != null) {
          await debugSetForegroundOptions!();
        } else {
          await _fcm.setForegroundNotificationPresentationOptions(
            alert: true,
            badge: true,
            sound: true,
          );
        }
      } catch (_) {
        debugPrint('Foreground push presentation options unavailable');
      }
      if (!await _isSessionValid(generation, sessionKey)) return;
      _ensureTokenRefreshListener(generation);
      await _syncFCMToken(expectedGeneration: generation);
    } catch (_) {
      debugPrint('Push permission recheck unavailable');
    }
  }

  static bool _forActiveAccount(RemoteMessage message) {
    final data = message.data;
    if (data['type'] != 'message' && data['type'] != 'group_message') {
      return true;
    }
    final owner = (debugGetCachedToken ?? StorageService.getCachedToken)('user_id');
    return owner != null && owner.isNotEmpty && data['receiver_id'] == owner;
  }

  static void _handleNotificationOpen(RemoteMessage message, int generation) {
    if (generation != _generation) return;
    if (!_hasCachedSession(_activeSessionKey)) {
      resetOnLogout();
      return;
    }
    if (!_forActiveAccount(message)) return;
    final id =
        (message.data['group_id'] ??
                message.data['peer_id'] ??
                message.data['sender_id'])
            ?.toString();
    if (id != null && id.isNotEmpty) {
      _onNotificationTap?.call(id);
    }
  }

  static void _handleForegroundMessage(RemoteMessage message, int generation) {
    if (generation != _generation) return;
    if (!_hasCachedSession(_activeSessionKey)) {
      resetOnLogout();
      return;
    }
    if (_forActiveAccount(message)) _onForegroundMessage?.call(message);
  }

  static String? _getCachedSessionKey() {
    final getCached = debugGetCachedToken ?? StorageService.getCachedToken;
    final accessToken = getCached('access_token');
    if (accessToken == null || accessToken.isEmpty) return null;
    final userId = getCached('user_id');
    return (userId != null && userId.isNotEmpty)
        ? 'u:$userId'
        : _anonymousSessionKey;
  }

  static Future<String?> _getActiveSessionKey() async {
    final cached = _getCachedSessionKey();
    if (cached != null) return cached;
    try {
      final getStored = debugGetStoredToken ?? StorageService.getToken;
      final accessToken = await getStored('access_token');
      if (accessToken == null || accessToken.isEmpty) return null;
      final userId = await getStored('user_id');
      return (userId != null && userId.isNotEmpty)
          ? 'u:$userId'
          : _anonymousSessionKey;
    } catch (_) {
      return null;
    }
  }

  static bool _isSameSession(String expected, String current) =>
      expected == current || expected == _anonymousSessionKey;

  static bool _hasCachedSession(String? expectedSessionKey) {
    final currentKey = _getCachedSessionKey();
    if (currentKey == null) return false;
    if (expectedSessionKey != null &&
        !_isSameSession(expectedSessionKey, currentKey)) {
      return false;
    }
    return true;
  }

  static bool _isAlreadyRegistered(String sessionKey, String token) {
    return _registeredToken == token &&
        _registeredSessionKey != null &&
        _isSameSession(_registeredSessionKey!, sessionKey);
  }

  static Future<bool> _isSessionValid(int generation, String sessionKey) async {
    if (generation != _generation) return false;
    final currentKey = _getCachedSessionKey() ?? await _getActiveSessionKey();
    if (generation != _generation) return false;
    if (currentKey == null || !_isSameSession(sessionKey, currentKey)) {
      resetOnLogout();
      return false;
    }
    return true;
  }
}

class _NotificationLifecycleObserver with WidgetsBindingObserver {
  _NotificationLifecycleObserver(this._generation);

  final int _generation;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      NotificationService._onAppResumed(_generation);
    }
  }
}
