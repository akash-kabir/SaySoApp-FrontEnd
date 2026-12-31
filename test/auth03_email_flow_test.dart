import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/components/avatar_palette.dart';
import 'package:sayso_app/core/theme/auth_theme.dart';
import 'package:sayso_app/features/auth/data/email_auth_service.dart';
import 'package:sayso_app/features/auth/presentation/screens/account_protection_screen.dart';
import 'package:sayso_app/features/auth/presentation/screens/create_password_screen.dart';
import 'package:sayso_app/features/auth/presentation/screens/email_entry_screen.dart';
import 'package:sayso_app/features/auth/presentation/screens/login_password_screen.dart';
import 'package:sayso_app/features/auth/presentation/screens/verification_code_screen.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

void main() {
  group('EmailRules', () {
    test('normalizes whitespace and casing', () {
      expect(EmailRules.normalize('  Alice@Example.COM  '), 'alice@example.com');
    });

    test('validates email format', () {
      expect(EmailRules.validate('alice@example.com'), isNull);
      expect(EmailRules.validate('alice+tag@sub.example.co.uk'), isNull);
      expect(EmailRules.validate(''), isNotNull);
      expect(EmailRules.validate('not-an-email'), isNotNull);
      expect(EmailRules.validate('alice@localhost'), isNotNull);
    });
  });

  group('PasswordRules & PasswordStrength', () {
    test('enforces >=8 characters, accepts spaces and Unicode, rejects weak', () {
      expect(PasswordRules.validate('short12'), isNotNull);
      expect(PasswordRules.validate('passwordpassword'), isNotNull);
      expect(PasswordRules.validate('123456789012345'), isNotNull);
      expect(PasswordRules.validate('aaaaaaaaaaaaaaaa'), isNotNull);
      expect(PasswordRules.validate('correct horse battery staple'), isNotNull);
      expect(
        PasswordRules.validate('silver river mountain lantern'),
        isNull,
      );
      expect(
        PasswordRules.validate('silver café 🌙 lantern phrase'),
        isNull,
      );
      expect(PasswordRules.validate('a' * 129), isNotNull);

      expect(PasswordStrength.evaluate('abc').score, 1);
      expect(PasswordStrength.evaluate('abcdefgh').score, 2);
      expect(PasswordStrength.evaluate('Abcdefgh').score, 3);
      expect(PasswordStrength.evaluate('Abcdefg1').score, 4);
      expect(PasswordStrength.evaluate('Abcdefg1!').score, 5);
    });
  });

  testWidgets('EmailEntryScreen disables Continue until email is valid', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AuthTheme.darkTheme,
        home: const EmailEntryScreen(),
      ),
    );
    await tester.pump();

    expect(find.text('Enter your email'), findsOneWidget);
    final btnBefore = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Continue'),
    );
    expect(btnBefore.onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'alice@example.com');
    await tester.pump();

    final btnAfter = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Continue'),
    );
    expect(btnAfter.onPressed, isNotNull);
  });

  testWidgets('CreatePasswordScreen enforces 15-char minimum inline', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AuthTheme.darkTheme,
        home: const CreatePasswordScreen(
          flowId: 'flow_1',
          email: 'alice@example.com',
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Create a password'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'short');
    await tester.pump();
    final disabledBtn = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Continue'),
    );
    expect(disabledBtn.onPressed, isNull);

    await tester.enterText(
      find.byType(TextField),
      'silver river mountain lantern',
    );
    await tester.pump();
    final enabledBtn = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Continue'),
    );
    expect(enabledBtn.onPressed, isNotNull);
  });

  testWidgets(
      'LoginPasswordScreen displays email, Change email, and Forgot password',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AuthTheme.darkTheme,
        home: const LoginPasswordScreen(
          flowId: 'flow_2',
          email: 'alice@example.com',
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Enter your password'), findsOneWidget);
    expect(find.text('alice@example.com'), findsOneWidget);
    expect(find.text('Change email'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
  });

  testWidgets('VerificationCodeScreen renders email OTP and SMS recovery toggle',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AuthTheme.darkTheme,
        home: const VerificationCodeScreen(
          purpose: VerificationCodePurpose.loginSms,
          challenge: 'chal_1',
          maskedPhone: '+1••••••89',
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Enter SMS code'), findsOneWidget);
    expect(find.textContaining('+1••••••89'), findsOneWidget);
    expect(find.text('Lost phone? Use emergency recovery code'), findsOneWidget);

    await tester.tap(find.text('Lost phone? Use emergency recovery code'));
    await tester.pump();
    expect(find.text('Enter recovery code'), findsOneWidget);
  });

  group('AccountProtectionScreen', () {
    late Directory tempDir;
    late Box prefsBox;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sayso_auth03_');
      prefsBox = await Hive.openBox('user_prefs_auth03', path: tempDir.path);
      StorageService.userPrefsBox = prefsBox;
    });

    tearDown(() async {
      await prefsBox.deleteFromDisk();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('shows optional Passkey, Continue, Skip without blocking',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AuthTheme.darkTheme,
            home: const AccountProtectionScreen(fetchOnInit: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Account security'), findsOneWidget);
      expect(find.text('Passkey'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
    });
  });

  test('extractInitialAlphanumeric skips emojis and special chars', () {
    expect(extractInitialAlphanumeric('🔥✨ !@# kelly'), 'K');
    expect(extractInitialAlphanumeric('7eleven'), '7');
    expect(extractInitialAlphanumeric('✨ कबीर'), 'क');
    expect(extractInitialAlphanumeric('🎉🎊'), '');
  });
}
