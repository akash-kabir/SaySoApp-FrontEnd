import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sayso_app/providers/chat_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/features/pip/pip.dart';
import 'package:sayso_app/screens/lock_boundary.dart';
import 'package:sayso_app/screens/lock_gate_screen.dart';
import 'package:sayso_app/services/device_lock.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

void main() {
  late Box box;
  bool allowed = false;
  setUp(() async {
    allowed = false;
    final dir = await Directory.systemTemp.createTemp('sayso_lock_');
    box = await Hive.openBox('locks', path: dir.path);
    StorageService.userPrefsBox = box;
    FlutterSecureStorage.setMockInitialValues({});
    await StorageService.saveToken('access_token', 'lock-test-session');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      DeviceLock.channel,
      (call) async => call.method == 'authenticate' ? allowed : null,
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(DeviceLock.channel, null);
      await StorageService.deleteToken('access_token');
      await box.deleteFromDisk();
      await dir.delete(recursive: true);
    });
  });

  test(
    'revoked session leaves Get Started accessible without clearing the preference',
    () async {
      await box.put('privacy_settings', {'appLockEnabled': true});
      expect(DeviceLock.app, isTrue);
      await StorageService.deleteToken('access_token');
      expect(DeviceLock.app, isFalse);
      expect(box.get('privacy_settings')['appLockEnabled'], isTrue);
    },
  );

  test('app lock is local and leaves message settings intact', () async {
    await box.put('privacy_settings', {'mute:peer': true});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final settings = container.read(privacySettingsProvider.notifier);
    await settings.toggleAppLock(true);
    expect(DeviceLock.app, isTrue);
    expect(container.read(privacySettingsProvider).appLockEnabled, isTrue);
    await settings.toggleAppLock(false);
    expect(DeviceLock.app, isFalse);
    expect(box.get('privacy_settings')['mute:peer'], isTrue);
  });

  testWidgets('unlock changes only Pip’s eyes and cancellation closes them', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var verification = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: LockGateScreen(
          authenticate: () => verification.future,
          onUnlocked: () => fail('Cancelled verification unlocked the app'),
        ),
      ),
    );
    final pip = tester.widget<Pip>(find.byType(Pip)).controller!;
    final position = tester.getRect(find.byType(Pip));
    final idle = PipController(shape: 'cloud', palette: 'white', wander: false);
    addTearDown(idle.dispose);
    void checkBody() {
      expect(tester.getRect(find.byType(Pip)), position);
      idle.tick(pip.t - idle.t);
      expect(pip.snapshot.bodyPoints, idle.snapshot.bodyPoints);
      expect(pip.snapshot.gRotate, idle.snapshot.gRotate);
      expect(pip.snapshot.gTranslate, idle.snapshot.gTranslate);
    }

    Future<void> checkTransition(String expression) async {
      for (var frame = 0; frame < 16; frame++) {
        await tester.pump(const Duration(milliseconds: 32));
        checkBody();
      }
      final eyes = pipStates[expression]!.ec;
      for (var j = 0; j < eyes.length; j++) {
        expect(pip.curE[j], closeTo(eyes[j], 0.15));
      }
    }

    checkBody();
    expect(pip.curE, pipStates['sleepy']!.ec);
    await tester.tap(find.byKey(const Key('lock_gate_auth_button')));
    await checkTransition('curious');
    verification.complete(false);
    await checkTransition('sleepy');
    expect(find.text('Try again'), findsOneWidget);
    verification = Completer<bool>();
    await tester.tap(find.byKey(const Key('lock_gate_auth_button')));
    await checkTransition('curious');
    verification.completeError(StateError('Device verification unavailable'));
    await checkTransition('sleepy');
    expect(find.textContaining('Couldn’t verify'), findsOneWidget);
  });

  testWidgets('app lock covers startup, cancellation and background resume', (
    tester,
  ) async {
    await tester.runAsync(
      () => box.put('privacy_settings', {'appLockEnabled': true}),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => AppLockBoundary(child: child!),
        home: const Scaffold(body: Text('private')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('private'), findsNothing);
    final button = find.byKey(const Key('lock_gate_auth_button'));
    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('private'), findsNothing);
    allowed = true;
    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('private'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('private'), findsNothing);
  });

  test(
    'upgrades existing chat locks without resetting other privacy settings',
    () async {
      await box.put('privacy_settings', {
        'readReceipts': false,
        'appLockEnabled': false,
      });
      await box.put('locked_chats', ['a', 'group_b']);
      await StorageService.migrateAppLock();
      expect(DeviceLock.app, isTrue);
      expect(box.containsKey('locked_chats'), isFalse);
      expect(box.get('privacy_settings')['readReceipts'], isFalse);
      await box.put('privacy_settings', {'appLockEnabled': false});
      await StorageService.migrateAppLock();
      expect(DeviceLock.app, isFalse);
    },
  );

  test(
    'empty lock lists leave app lock off, legacy global lock turns it on',
    () async {
      await box.put('locked_chats', []);
      await StorageService.migrateAppLock();
      expect(DeviceLock.app, isFalse);
      await box.put('privacy_settings', {'chatLockEnabled': true});
      await StorageService.migrateAppLock();
      expect(DeviceLock.app, isTrue);
      expect(
        box.get('privacy_settings').containsKey('chatLockEnabled'),
        isFalse,
      );
    },
  );
}
