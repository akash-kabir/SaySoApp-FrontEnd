import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/core/theme/auth_theme.dart';
import 'package:sayso_app/features/pip/pip.dart';
import 'package:sayso_app/screens/lock_gate_screen.dart';

void main() {
  void setCompactViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('Pip waits for a single verification and only success unlocks', (
    tester,
  ) async {
    setCompactViewport(tester);
    final pending = Completer<bool>();
    var calls = 0;
    var unlocked = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: LockGateScreen(
          authenticate: () async {
            calls++;
            if (calls == 1) return pending.future;
            if (calls == 2) throw StateError('native error');
            return true;
          },
          onUnlocked: () => unlocked++,
        ),
      ),
    );
    expect(find.byType(Pip), findsOneWidget);
    final button = find.byKey(const Key('lock_gate_auth_button'));
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Verifying…'), findsOneWidget);
    await tester.tap(button);
    expect(calls, 1);
    pending.complete(false);
    await tester.pump();
    expect(unlocked, 0);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    expect(unlocked, 0);
    expect(find.textContaining('Couldn’t verify'), findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    expect(unlocked, 1);
  });

  testWidgets('blocks back navigation bypass via PopScope', (tester) async {
    setCompactViewport(tester);

    var unlockedCalls = 0;
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AuthTheme.darkTheme,
        home: const Scaffold(body: Text('Underlying Screen')),
      ),
    );

    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => LockGateScreen(
          authenticate: () async => false,
          onUnlocked: () => unlockedCalls++,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('SaySo is locked'), findsOneWidget);

    // maybePop reports whether the request was handled, including a veto.
    final handled = await navigatorKey.currentState!.maybePop();
    await tester.pump(const Duration(milliseconds: 400));

    expect(handled, isTrue);
    expect(navigatorKey.currentState!.canPop(), isTrue);
    expect(unlockedCalls, 0);
    expect(find.text('SaySo is locked'), findsOneWidget);
    expect(find.text('Underlying Screen'), findsNothing);
  });
}
