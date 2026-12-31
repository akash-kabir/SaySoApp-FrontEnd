import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:posthog_flutter/posthog_flutter.dart';

import 'project_token.dart';

// Only fixed events and categorical properties can cross this boundary.
enum UsageEvent {
  loginCompleted('login_completed'),
  signupCompleted('signup_completed');

  const UsageEvent(this.label);
  final String label;
}

abstract final class AnalyticsService {
  static const _storage = FlutterSecureStorage();
  static const _optOut = 'sayso_analytics_opt_out';
  static final enabled = ValueNotifier(false);
  static AnalyticsSession? _session;
  static String _owner = '';
  static bool get supported =>
      kReleaseMode &&
      projectToken.isNotEmpty &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static void start(String owner) {
    if (!supported || _session != null) return;
    _owner = owner;
    final session = _session = AnalyticsSession(Posthog());
    AppLifecycleListener(
      onResume: () => session.foreground(true),
      onHide: () => session.foreground(false),
      onDetach: () => session.foreground(false),
    );
    session.foreground(
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
    unawaited(_loadPreference());
  }

  static Future<void> _loadPreference() async {
    try {
      enabled.value = await _storage.read(key: _optOut) != 'true';
      if (enabled.value) identify(_owner);
    } catch (_) {
      // Stay disabled when storage cannot confirm the preference.
    }
  }

  static Future<void> setEnabled(bool value) async {
    if (value == enabled.value) return;
    await _storage.write(key: _optOut, value: (!value).toString());
    enabled.value = value;
    if (value) {
      identify(_owner);
    } else {
      await _session?.reset(optOut: true);
    }
  }

  static void identify(String owner) {
    _owner = owner;
    if (enabled.value) _session?.identify(owner);
  }

  static Future<void> reset() async {
    _owner = '';
    // Never hold up local sign-out on a stalled native SDK. New identities
    // still wait behind the actual reset on the session queue.
    await _session?.reset().timeout(
      const Duration(seconds: 1),
      onTimeout: () {},
    );
  }

  static void track(String owner, UsageEvent event) {
    if (enabled.value) _session?.track(owner, event);
  }
}

/// Only signed-in foreground activity counts. Native SDK state persists
/// across process restarts, so check it before identifying another account.
class AnalyticsSession {
  AnalyticsSession(this._sdk, {this.packageInfo = PackageInfo.fromPlatform});
  final Posthog _sdk;
  final Future<PackageInfo> Function() packageInfo;
  Future<void> _tail = Future.value();
  String _owner = '';
  String? _bound;
  bool _visible = false;
  bool _ready = false;
  int _generation = 0;
  late final Map<String, Object> _tags;

  @visibleForTesting
  Future<void> get idle => _tail;

  Future<void> _queue(Future<void> Function() action) {
    return _tail = _tail.then((_) => action()).catchError((Object _) {
      // Analytics failures must never impact authentication or message sends.
      _bound = null;
    });
  }

  Future<void> _setup() async {
    if (_ready) return;
    final info = await packageInfo();
    final config = PostHogConfig(projectToken)
      ..host = 'https://eu.i.posthog.com'
      ..captureApplicationLifecycleEvents = false
      ..capturePushNotificationSubscriptions = false
      ..capturePushNotificationOpened = false
      ..preloadFeatureFlags = false
      ..sendFeatureFlagEvent = false
      ..surveys = false
      ..sessionReplay = false
      ..flushAt = 5
      ..flushInterval = const Duration(seconds: 10);
    config.rageClickConfig.enabled = false;
    await _sdk.setup(config);
    _tags = {
      'app_name': 'sayso',
      'app_version': info.version,
      'build_number': info.buildNumber,
      'app_release': '${info.version}+${info.buildNumber}',
    };
    _ready = true;
  }

  void identify(String owner) {
    if (owner.isEmpty || owner == _owner) return;
    _generation++;
    _owner = owner;
    if (_visible) _open();
  }

  void foreground(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (_owner.isEmpty) return;
    if (visible) {
      _open();
    } else {
      _capture('app_backgrounded', flush: true);
    }
  }

  void _open() {
    final generation = _generation;
    final owner = _owner;
    _queue(() async {
      if (generation != _generation) return;
      await _setup();
      if (generation != _generation) return;
      if (_bound != owner) {
        _bound = null;
        final id = 'sayso_${sha256.convert(utf8.encode('sayso:$owner'))}';
        final current = await _sdk.getDistinctId();
        if (current.isEmpty) return;
        if (current != id) {
          await _sdk.reset();
          final fresh = await _sdk.getDistinctId();
          if (fresh.isEmpty || fresh == current || fresh.startsWith('sayso_')) {
            return;
          }
        }
        if (generation != _generation) return;
        await _sdk.optIn();
        for (final tag in _tags.entries) {
          await _sdk.register(tag.key, tag.value);
        }
        if (current != id) {
          await _sdk.identify(
            userId: id,
            userProperties: {'app_name': 'sayso'},
          );
        }
        if (await _sdk.getDistinctId() != id) return;
        _bound = owner;
      }
      if (generation == _generation) {
        await _sdk.capture(eventName: 'app_opened', properties: _tags);
      }
    });
  }

  Future<void> reset({bool optOut = false}) {
    _generation++;
    _owner = '';
    return _queue(() async {
      _bound = null;
      if (!_ready) return;
      if (optOut) await _sdk.optOut();
      await _sdk.reset();
    });
  }

  void track(String owner, UsageEvent event) {
    if (!_visible || owner.isEmpty || owner != _owner) return;
    _capture(event.label);
  }

  void _capture(String event, {bool flush = false}) {
    final generation = _generation;
    _queue(() async {
      if (generation != _generation || _bound != _owner) return;
      await _sdk.capture(eventName: event, properties: {..._tags});
      if (flush) await _sdk.flush();
    });
  }
}
