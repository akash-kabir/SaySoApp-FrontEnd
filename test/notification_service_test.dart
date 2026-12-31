import 'dart:async';
import 'dart:ui';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/services/notification/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String?> storage;
  late StreamController<String> tokenRefreshController;
  late List<String> registeredTokens;
  late int requestPermissionCalls;
  late int getPermissionStatusCalls;
  late AuthorizationStatus permissionStatus;
  late String? currentToken;
  late Future<int> Function(String token) registerHandler;

  setUp(() {
    NotificationService.resetOnLogout();
    storage = {'access_token': 'tok-1', 'user_id': 'user-1'};
    tokenRefreshController = StreamController<String>.broadcast();
    registeredTokens = [];
    requestPermissionCalls = 0;
    getPermissionStatusCalls = 0;
    permissionStatus = AuthorizationStatus.authorized;
    currentToken = 'fcm-token-1';
    registerHandler = (token) async {
      registeredTokens.add(token);
      return 200;
    };

    NotificationService.debugGetCachedToken = (k) => storage[k];
    NotificationService.debugGetStoredToken = (k) async => storage[k];
    NotificationService.debugGetInitialMessage = () async => null;
    NotificationService.debugSetForegroundOptions = () async {};
    NotificationService.debugRequestPermission = () async {
      requestPermissionCalls++;
      return permissionStatus;
    };
    NotificationService.debugGetPermissionStatus = () async {
      getPermissionStatusCalls++;
      return permissionStatus;
    };
    NotificationService.debugGetToken = () async => currentToken;
    NotificationService.debugOnTokenRefresh = () =>
        tokenRefreshController.stream;
    NotificationService.debugRegisterToken = (token) => registerHandler(token);
  });

  tearDown(() async {
    NotificationService.resetOnLogout();
    NotificationService.debugGetCachedToken = null;
    NotificationService.debugGetStoredToken = null;
    NotificationService.debugGetInitialMessage = null;
    NotificationService.debugSetForegroundOptions = null;
    NotificationService.debugRequestPermission = null;
    NotificationService.debugGetPermissionStatus = null;
    NotificationService.debugGetToken = null;
    NotificationService.debugOnTokenRefresh = null;
    NotificationService.debugRegisterToken = null;
    await tokenRefreshController.close();
  });

  test(
    'stale notification taps cannot open a different account chat',
    () async {
      final taps = <String>[];
      for (final type in ['message', 'group_message']) {
        for (final receiver in ['previous-user', null, 'user-1']) {
          NotificationService.resetOnLogout();
          NotificationService.debugGetInitialMessage = () async =>
              RemoteMessage(
                data: {
                  'type': type,
                  'receiver_id': receiver,
                  'peer_id': 'peer',
                  if (type == 'group_message') 'group_id': 'group_x',
                },
              );
          await NotificationService.initialize(onNotificationTap: taps.add);
        }
      }
      expect(taps, ['peer', 'group_x']);
    },
  );

  test('recovers permission on resume without prompting again', () async {
    permissionStatus = AuthorizationStatus.denied;
    await NotificationService.initialize();

    expect(requestPermissionCalls, 1);
    expect(registeredTokens, isEmpty);

    // User enables notifications in Android Settings and resumes app.
    permissionStatus = AuthorizationStatus.authorized;
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await pumpEventQueue(times: 5);

    expect(requestPermissionCalls, 1);
    expect(getPermissionStatusCalls, 1);
    expect(registeredTokens, ['fcm-token-1']);
  });

  test('registers refreshed token and skips duplicate registrations', () async {
    await NotificationService.initialize();
    expect(registeredTokens, ['fcm-token-1']);

    // Duplicate initialize for same session & token should not re-POST.
    await NotificationService.initialize();
    expect(registeredTokens, ['fcm-token-1']);

    // Token refresh with new token registers once.
    tokenRefreshController.add('fcm-token-2');
    await pumpEventQueue(times: 5);
    expect(registeredTokens, ['fcm-token-1', 'fcm-token-2']);

    // Duplicate refresh with same token is ignored.
    tokenRefreshController.add('fcm-token-2');
    await pumpEventQueue(times: 5);
    expect(registeredTokens, ['fcm-token-1', 'fcm-token-2']);
  });

  test(
    'logout cancels in-flight registration and ignores stale callbacks',
    () async {
      final completer = Completer<int>();
      registerHandler = (token) => completer.future;

      final initFuture = NotificationService.initialize();
      await pumpEventQueue(times: 2);

      // Logout while registration is in flight.
      storage.clear();
      NotificationService.resetOnLogout();
      completer.complete(200);
      await initFuture;

      // Stale token refresh after logout does nothing.
      tokenRefreshController.add('fcm-token-after-logout');
      await pumpEventQueue(times: 5);
      expect(registeredTokens, isEmpty);
    },
  );

  test(
    'account switch resets previous session and registers for new user',
    () async {
      await NotificationService.initialize();
      expect(registeredTokens, ['fcm-token-1']);

      storage['access_token'] = 'tok-2';
      storage['user_id'] = 'user-2';
      await NotificationService.initialize();

      expect(registeredTokens, ['fcm-token-1', 'fcm-token-1']);
    },
  );

  test('retries failed registration after offline error', () async {
    int attempts = 0;
    registerHandler = (token) async {
      attempts++;
      if (attempts == 1) return 503;
      registeredTokens.add(token);
      return 200;
    };

    await NotificationService.initialize();
    expect(attempts, 1);
    expect(registeredTokens, isEmpty);

    await NotificationService.syncFCMToken();
    expect(attempts, 2);
    expect(registeredTokens, ['fcm-token-1']);
  });
}
