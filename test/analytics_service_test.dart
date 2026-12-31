import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'package:sayso_app/services/analytics/analytics_service.dart';

class FakeSdk extends Fake implements Posthog {
  String id = 'anonymous';
  int resets = 0;
  bool ignoreReset = false;
  bool failReset = false;
  bool optedOut = false;
  Completer<void>? blocked;
  final calls = <String>[];
  final events = <({String id, String name, Map<String, Object> data})>[];
  final tags = <String, Object>{};
  @override
  PostHogConfig? config;

  @override
  Future<void> setup(PostHogConfig config) async => this.config = config;
  @override
  Future<void> register(String key, Object value) async => tags[key] = value;
  @override
  Future<String> getDistinctId() async => id;
  @override
  Future<void> reset() async {
    calls.add('reset');
    if (failReset) throw StateError('reset failed');
    await blocked?.future;
    if (ignoreReset) return;
    id = 'anon_${++resets}';
    tags.clear();
  }

  @override
  Future<void> identify({
    required String userId,
    Map<String, Object>? userProperties,
    Map<String, Object>? userPropertiesSetOnce,
  }) async {
    calls.add('identify');
    id = userId;
  }

  @override
  Future<void> capture({
    required String eventName,
    Map<String, Object>? properties,
    Map<String, Object>? userProperties,
    Map<String, Object>? userPropertiesSetOnce,
  }) async {
    events.add((id: id, name: eventName, data: properties!));
  }

  @override
  Future<void> optIn() async => optedOut = false;
  @override
  Future<void> optOut() async => optedOut = true;
  @override
  Future<void> flush() async {}
}

void main() {
  late FakeSdk sdk;
  late AnalyticsSession session;
  AnalyticsSession create() => AnalyticsSession(
    sdk,
    packageInfo: () async => PackageInfo(
      appName: 'SaySo',
      packageName: 'com.kiazzen.sayso',
      version: '1.0.1',
      buildNumber: '9',
    ),
  );
  setUp(() {
    sdk = FakeSdk();
    session = create()..foreground(true);
  });

  test(
    'anonymous opens and background notification work never count as DAU',
    () async {
      session.track('', UsageEvent.loginCompleted);
      session.foreground(false);
      session.identify('a');
      session.track('a', UsageEvent.loginCompleted);
      await session.idle;
      expect(sdk.config, isNull);
      expect(sdk.events, isEmpty);
    },
  );

  test(
    'EU ingestion, consistent tags, no content or raw account ids',
    () async {
      session.identify('private-account');
      session.track('private-account', UsageEvent.loginCompleted);
      await session.idle;
      expect(sdk.config!.host, 'https://eu.i.posthog.com');
      expect(sdk.config!.sessionReplay, isFalse);
      expect(sdk.config!.captureApplicationLifecycleEvents, isFalse);
      expect(sdk.config!.capturePushNotificationOpened, isFalse);
      expect(sdk.events.first.name, 'app_opened');
      expect(sdk.events.last.data, {
        'app_name': 'sayso',
        'app_version': '1.0.1',
        'build_number': '9',
        'app_release': '1.0.1+9',
      });
      expect(sdk.events.toString(), isNot(contains('private-account')));
      expect(sdk.tags, sdk.events.first.data);
    },
  );

  test(
    'token refresh and duplicate resumes never start extra sessions',
    () async {
      session
        ..identify('a')
        ..identify('a')
        ..foreground(true)
        ..foreground(false)
        ..foreground(false)
        ..foreground(true);
      await session.idle;
      expect(sdk.events.map((e) => e.name), [
        'app_opened',
        'app_backgrounded',
        'app_opened',
      ]);
      expect(sdk.calls.where((e) => e == 'identify'), hasLength(1));
    },
  );

  test(
    'switch without logout and stale SDK on cold start stay separate',
    () async {
      session.identify('a');
      await session.idle;
      final first = sdk.id;
      session.identify('b');
      await session.idle;
      final second = sdk.id;
      expect(first, isNot(second));
      session = create()
        ..identify('a')
        ..foreground(true);
      await session.idle;
      expect(sdk.id, first);
      expect(sdk.calls, [
        'reset',
        'identify',
        'reset',
        'identify',
        'reset',
        'identify',
      ]);
    },
  );

  test('a racing login waits for logout and drops late callbacks', () async {
    session.identify('a');
    await session.idle;
    final first = sdk.id;
    sdk.blocked = Completer<void>();
    session.track('a', UsageEvent.signupCompleted);
    final logout = session.reset();
    session.identify('b');
    session.track('a', UsageEvent.loginCompleted);
    session.track('b', UsageEvent.loginCompleted);
    await Future<void>.delayed(Duration.zero);
    expect(sdk.id, first);
    sdk.blocked!.complete();
    await logout;
    await session.idle;
    expect(sdk.events.map((e) => e.name), [
      'app_opened',
      'app_opened',
      'login_completed',
    ]);
    expect(sdk.events.last.id, isNot(first));
    expect(sdk.events.last.data['app_name'], 'sayso');
  });

  for (final silent in [true, false]) {
    test('failed reset prevents identity merge (silent=$silent)', () async {
      session.identify('a');
      await session.idle;
      sdk.ignoreReset = silent;
      sdk.failReset = !silent;
      await session.reset();
      session.identify('b');
      session.track('b', UsageEvent.loginCompleted);
      await session.idle;
      expect(sdk.events, hasLength(1));
      expect(sdk.calls.where((c) => c == 'identify'), hasLength(1));
    });
  }

  test('opting out stops capture and re-enabling restores app tags', () async {
    session.identify('a');
    await session.idle;
    await session.reset(optOut: true);
    session.track('a', UsageEvent.loginCompleted);
    await session.idle;
    expect(sdk.optedOut, isTrue);
    expect(sdk.events, hasLength(1));
    session.identify('b');
    await session.idle;
    expect(sdk.optedOut, isFalse);
    expect(sdk.tags['app_name'], 'sayso');
  });
}
