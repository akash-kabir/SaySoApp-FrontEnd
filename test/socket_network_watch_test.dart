import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/services/api/websocket_service.dart';

void main() {
  const wifi = [ConnectivityResult.wifi];
  const mobile = [ConnectivityResult.mobile];
  const offline = [ConnectivityResult.none];
  const settle = Duration(milliseconds: 300);

  late StreamController<List<ConnectivityResult>> routes;
  late SocketNetworkWatch watch;
  late int retries;

  void startWatching({void Function(bool)? onAvailability}) {
    retries = 0;
    routes = StreamController(sync: true);
    watch = SocketNetworkWatch(
      routes.stream,
      () => retries++,
      onAvailability: onAvailability,
    );
    addTearDown(() {
      watch.dispose();
      unawaited(routes.close());
    });
  }

  testWidgets('offline startup retries once as soon as Wi-Fi settles', (
    tester,
  ) async {
    final availability = <bool>[];
    startWatching(onAvailability: availability.add);
    routes.add(offline);
    expect(availability, [false]);
    await tester.pump(const Duration(seconds: 10));
    expect(retries, 0);
    routes.add(wifi);
    routes.add(wifi);
    expect(availability, [false, true]);
    expect(retries, 0);
    await tester.pump(settle);
    expect(retries, 1);
  });

  testWidgets(
    'same route restoration and mobile handover trigger one retry each',
    (tester) async {
      startWatching();
      routes.add(wifi);
      routes.add(wifi);
      await tester.pump(settle);
      expect(retries, 0);
      routes.add(offline);
      routes.add(wifi);
      await tester.pump(settle);
      expect(retries, 1);
      routes.add(mobile);
      await tester.pump(const Duration(milliseconds: 100));
      routes.add(offline);
      await tester.pump(settle);
      expect(retries, 1);
      routes.add(wifi);
      routes.add(mobile);
      await tester.pump(settle);
      expect(retries, 2);
    },
  );

  testWidgets('sign-out cancels both the pending retry and future events', (
    tester,
  ) async {
    startWatching();
    routes.add(wifi);
    routes.add(mobile);
    watch.dispose();
    expect(routes.hasListener, isFalse);
    routes.add(wifi);
    await tester.pump(settle);
    expect(retries, 0);
  });
}
