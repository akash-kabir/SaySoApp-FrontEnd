import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/core/theme/auth_theme.dart';
import 'package:sayso_app/screens/login_pin_screen.dart';

void main() {
  void setCompactViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<Future<bool?>> pushLoginPinScreen(
    WidgetTester tester, {
    required Future<bool> Function(String pin, String? code) submit,
    required Future<bool> Function() sendCode,
    required bool canRecover,
    GlobalKey<NavigatorState>? navigatorKey,
  }) async {
    final navKey = navigatorKey ?? GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        theme: AuthTheme.darkTheme,
        home: const Scaffold(body: Text('Root Screen')),
      ),
    );

    final resultFuture = navKey.currentState!.push<bool?>(
      MaterialPageRoute<bool?>(
        builder: (_) => LoginPinScreen(
          submit: submit,
          sendCode: sendCode,
          canRecover: canRecover,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return resultFuture;
  }

  testWidgets(
    'validates 4-8 numeric PIN, ignores duplicate submits, and pops true on success',
    (tester) async {
      setCompactViewport(tester);

      final completer = Completer<bool>();
      final calls = <(String, String?)>[];

      final resultFuture = await pushLoginPinScreen(
        tester,
        canRecover: false,
        submit: (pin, code) {
          calls.add((pin, code));
          return completer.future;
        },
        sendCode: () async => true,
      );

      // Forgot PIN must be hidden when canRecover is false.
      expect(find.byKey(const Key('login_pin_forgot_button')), findsNothing);

      // Too short (< 4 digits) must not call submit.
      await tester.enterText(find.byKey(const Key('login_pin_input')), '123');
      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pump();

      expect(calls, isEmpty);
      expect(find.text('Enter a 4 to 8 digit numeric PIN.'), findsOneWidget);

      // Non-digits are stripped and input is capped at 8 digits.
      await tester.enterText(
        find.byKey(const Key('login_pin_input')),
        '12ab34567890',
      );
      await tester.pump();
      final textField = tester.widget<TextField>(
        find.byKey(const Key('login_pin_input')),
      );
      expect(textField.controller!.text, '12345678');

      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pump();

      expect(calls, [('12345678', null)]);
      expect(find.text('Verifying...'), findsOneWidget);
      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);

      // Duplicate tap while pending must be ignored.
      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pump();
      expect(calls.length, 1);

      completer.complete(true);
      await tester.pumpAndSettle();

      expect(await resultFuture, isTrue);
      expect(find.text('Root Screen'), findsOneWidget);
    },
  );

  testWidgets('cancel button returns false and system back returns null', (
    tester,
  ) async {
    setCompactViewport(tester);

    var submitCalls = 0;
    final cancelResult = await pushLoginPinScreen(
      tester,
      canRecover: true,
      submit: (_, _) async {
        submitCalls++;
        return true;
      },
      sendCode: () async => true,
    );

    await tester.tap(find.byKey(const Key('login_pin_cancel_button')));
    await tester.pumpAndSettle();

    expect(await cancelResult, isFalse);
    expect(submitCalls, 0);

    final navKey = GlobalKey<NavigatorState>();
    final backResult = await pushLoginPinScreen(
      tester,
      navigatorKey: navKey,
      canRecover: false,
      submit: (_, _) async => true,
      sendCode: () async => true,
    );

    await navKey.currentState!.maybePop();
    await tester.pumpAndSettle();

    expect(await backResult, isNull);
  });

  testWidgets(
    'handles submit failures, exceptions without leaking secrets, and enforces cooldown',
    (tester) async {
      setCompactViewport(tester);

      var attempt = 0;
      final resultFuture = await pushLoginPinScreen(
        tester,
        canRecover: false,
        submit: (pin, code) async {
          attempt++;
          if (attempt == 1) return false;
          if (attempt == 2) throw StateError('secret-backend-detail-$pin');
          if (attempt == 3) return false;
          return pin == '4321' && code == null;
        },
        sendCode: () async => false,
      );

      // Failure 1 (false)
      await tester.enterText(find.byKey(const Key('login_pin_input')), '1111');
      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect PIN. Please try again.'), findsOneWidget);
      expect(find.textContaining('1111'), findsNothing);

      // Failure 2 (thrown exception must not leak message or PIN)
      await tester.enterText(find.byKey(const Key('login_pin_input')), '2222');
      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pumpAndSettle();
      expect(find.text('Verification failed. Please try again.'), findsOneWidget);
      expect(find.textContaining('secret-backend-detail'), findsNothing);
      expect(find.textContaining('2222'), findsNothing);

      // Failure 3 triggers 30s cooldown
      await tester.enterText(find.byKey(const Key('login_pin_input')), '3333');
      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pump();

      expect(attempt, 3);
      expect(
        find.text('Too many failed attempts. Try again in 30s.'),
        findsOneWidget,
      );
      expect(find.text('Try again in 30s'), findsOneWidget);

      // Tapping during cooldown must not invoke submit
      await tester.enterText(find.byKey(const Key('login_pin_input')), '4321');
      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pump(const Duration(seconds: 5));
      expect(attempt, 3);
      expect(
        find.text('Too many failed attempts. Try again in 25s.'),
        findsOneWidget,
      );

      // Advance past remaining cooldown
      await tester.pump(const Duration(seconds: 25));
      expect(find.text('Continue'), findsOneWidget);

      await tester.tap(find.byKey(const Key('login_pin_submit_button')));
      await tester.pumpAndSettle();

      expect(attempt, 4);
      expect(await resultFuture, isTrue);
    },
  );

  testWidgets(
    'supports Forgot PIN recovery with sendCode failure, resend cooldown, validation, and submit(newPin, code)',
    (tester) async {
      setCompactViewport(tester);

      var sendCalls = 0;
      final submitCalls = <(String, String?)>[];

      final resultFuture = await pushLoginPinScreen(
        tester,
        canRecover: true,
        sendCode: () async {
          sendCalls++;
          if (sendCalls == 1) return false;
          if (sendCalls == 2) throw Exception('smtp-token-leak');
          return true;
        },
        submit: (pin, code) async {
          submitCalls.add((pin, code));
          return submitCalls.length > 1;
        },
      );

      // Open Forgot PIN flow
      await tester.tap(find.byKey(const Key('login_pin_forgot_button')));
      await tester.pumpAndSettle();
      expect(find.text('Forgot PIN'), findsOneWidget);

      // sendCode returns false
      await tester.tap(find.byKey(const Key('login_pin_send_code_button')));
      await tester.pumpAndSettle();
      expect(sendCalls, 1);
      expect(
        find.text('Could not send recovery code. Please try again.'),
        findsOneWidget,
      );

      // sendCode throws exception (must not leak exception text)
      await tester.tap(find.byKey(const Key('login_pin_send_code_button')));
      await tester.pumpAndSettle();
      expect(sendCalls, 2);
      expect(
        find.text('Unable to send recovery code right now. Please try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('smtp-token-leak'), findsNothing);

      // sendCode succeeds -> moves to reset step with 60s resend cooldown
      await tester.tap(find.byKey(const Key('login_pin_send_code_button')));
      await tester.pump();
      expect(sendCalls, 3);
      expect(find.text('Reset Your PIN'), findsOneWidget);
      expect(find.text('Resend code in 60s'), findsOneWidget);

      // Tapping resend during cooldown does nothing
      await tester.ensureVisible(
        find.byKey(const Key('login_pin_resend_code_button')),
      );
      await tester.ensureVisible(find.byKey(const Key('login_pin_resend_code_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('login_pin_resend_code_button')));
      await tester.pump(const Duration(seconds: 10));
      expect(sendCalls, 3);
      expect(find.text('Resend code in 50s'), findsOneWidget);

      // Finish resend cooldown and verify resend works
      await tester.pump(const Duration(seconds: 50));
      expect(find.text('Resend code'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('login_pin_resend_code_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('login_pin_resend_code_button')));
      await tester.pump();
      expect(sendCalls, 4);
      expect(find.text('Resend code in 60s'), findsOneWidget);

      // Validate 6-digit code requirement
      await tester.enterText(
        find.byKey(const Key('login_pin_code_input')),
        '12345',
      );
      await tester.enterText(
        find.byKey(const Key('login_pin_new_pin_input')),
        '654321',
      );
      await tester.enterText(
        find.byKey(const Key('login_pin_confirm_pin_input')),
        '654321',
      );
      await tester.ensureVisible(
        find.byKey(const Key('login_pin_reset_submit_button')),
      );
      await tester.tap(find.byKey(const Key('login_pin_reset_submit_button')));
      await tester.pump();
      expect(submitCalls, isEmpty);
      expect(
        find.text('Enter the 6-digit email recovery code.'),
        findsOneWidget,
      );

      // Validate 6-digit new PIN requirement
      await tester.enterText(
        find.byKey(const Key('login_pin_code_input')),
        '987654',
      );
      await tester.enterText(
        find.byKey(const Key('login_pin_new_pin_input')),
        '1234',
      );
      await tester.enterText(
        find.byKey(const Key('login_pin_confirm_pin_input')),
        '1234',
      );
      await tester.tap(find.byKey(const Key('login_pin_reset_submit_button')));
      await tester.pump();
      expect(submitCalls, isEmpty);
      expect(
        find.text('New PIN must be exactly 6 numeric digits.'),
        findsOneWidget,
      );

      // Validate confirmation mismatch
      await tester.enterText(
        find.byKey(const Key('login_pin_new_pin_input')),
        '654321',
      );
      await tester.enterText(
        find.byKey(const Key('login_pin_confirm_pin_input')),
        '654320',
      );
      await tester.tap(find.byKey(const Key('login_pin_reset_submit_button')));
      await tester.pump();
      expect(submitCalls, isEmpty);
      expect(find.text('PIN confirmation does not match.'), findsOneWidget);

      // Valid recovery submit fails first, then succeeds on retry
      await tester.enterText(
        find.byKey(const Key('login_pin_confirm_pin_input')),
        '654321',
      );
      await tester.tap(find.byKey(const Key('login_pin_reset_submit_button')));
      await tester.pump();

      expect(submitCalls, [('654321', '987654')]);
      expect(
        find.text('Invalid recovery code or PIN reset failed. Please try again.'),
        findsOneWidget,
      );

      // Retry succeeds and pops with true (cancelling active resend timer cleanly)
      await tester.tap(find.byKey(const Key('login_pin_reset_submit_button')));
      await tester.pumpAndSettle();

      expect(submitCalls, [('654321', '987654'), ('654321', '987654')]);
      expect(await resultFuture, isTrue);
      expect(find.text('Root Screen'), findsOneWidget);
    },
  );
}
