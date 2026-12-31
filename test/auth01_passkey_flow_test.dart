import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/core/theme/auth_theme.dart';
import 'package:sayso_app/features/auth/data/passkey_service.dart';
import 'package:sayso_app/features/auth/data/session_service.dart';
import 'package:sayso_app/features/auth/presentation/providers/auth_provider.dart';
import 'package:sayso_app/features/auth/presentation/screens/phone_enrollment_screen.dart';
import 'package:sayso_app/features/auth/presentation/widgets/auth_primary_button.dart';
import 'package:sayso_app/features/onboarding/presentation/screens/terms_privacy_screen.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

class _DevicePrefs extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      key == 'device_install_id' ? 'phone' : defaultValue;
}

class _PasskeyLogin extends AuthNotifier {
  late Function() succeed;
  int profiles = 0;

  @override
  Future<void> loginWithDiscoverablePasskey(
    String deviceId, {
    required Function() onSuccess,
    Function(String error)? onFailure,
  }) async {
    expect(deviceId, 'phone');
    succeed = onSuccess;
  }

  @override
  Future<Map<String, dynamic>?> fetchAndSaveUserProfile() async {
    profiles++;
    return null;
  }
}

void main() {
  test('incomplete auth responses cannot initialize a session', () async {
    for (final missing in ['user_id', 'access_token', 'refresh_token']) {
      final data = {'user_id': 'id', 'access_token': 'a', 'refresh_token': 'b'}
        ..remove(missing);
      await expectLater(
        AuthSessionService.persistSession(data),
        throwsFormatException,
      );
    }
  });

  group('UsernameRules', () {
    test('normalizes leading @, whitespace, and uppercase', () {
      expect(UsernameRules.normalize('  @Kelly_01  '), 'kelly_01');
      expect(UsernameRules.normalize('Alice'), 'alice');
    });

    test('validates length, allowed chars, and letter requirement', () {
      expect(UsernameRules.validate('kelly_01'), isNull);
      expect(UsernameRules.validate('ab'), isNotNull);
      expect(UsernameRules.validate('a' * 31), isNotNull);
      expect(UsernameRules.validate('123456'), isNotNull);
      expect(UsernameRules.validate('bad-name'), isNotNull);
      expect(UsernameRules.validate('bad.name'), isNotNull);
    });
  });

  group('PasskeyService error mapping', () {
    test('detects cancellations and maps friendly messages', () {
      expect(PasskeyService.isCancellation(Exception('USER_CANCELED')), isTrue);
      expect(
        PasskeyService.friendlyError(Exception('No credentials available')),
        contains('Get started'),
      );
      expect(
        PasskeyService.friendlyError(Exception('SocketException: host lookup')),
        contains('internet connection'),
      );
    });
  });

  testWidgets(
      'TermsPrivacyScreen shows AUTH-03 Get started and Sign in with passkey only',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AuthTheme.darkTheme,
          home: const TermsPrivacyScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('Sign in with passkey'), findsOneWidget);
    expect(find.text('Create account'), findsNothing);
    expect(find.text('Recover account'), findsNothing);
    expect(find.text('Legacy sign-in'), findsNothing);
    expect(find.textContaining('Google'), findsNothing);
    expect(find.text('Continue with Phone'), findsNothing);
    expect(find.textContaining('Apple'), findsNothing);
  });

  testWidgets('verified passkey reaches the restore route without waiting for a profile', (tester) async {
    StorageService.userPrefsBox = _DevicePrefs();
    final login = _PasskeyLogin();
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, _) => const TermsPrivacyScreen()),
      GoRoute(path: '/home', builder: (_, _) => const Text('Restore gate')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(() => login)],
        child: MaterialApp.router(routerConfig: router, theme: AuthTheme.darkTheme),
      ),
    );
    await tester.tap(find.text('Sign in with passkey'));
    await tester.pump();
    expect(find.text('Restore gate'), findsNothing);
    login.succeed();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Restore gate'), findsOneWidget);
    expect(login.profiles, 0);
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('phone enrollment shows all codes and requires confirmation', (
    tester,
  ) async {
    const codes = ['ABCD-EFGH-JKMN-PQRS', 'TVWX-YZ23-4567-89AB'];
    await tester.pumpWidget(
      MaterialApp(
        theme: AuthTheme.darkTheme,
        home: const EmergencyRecoveryCodesScreen(codes: codes),
      ),
    );
    for (final code in codes) {
      expect(find.text(code), findsOneWidget);
    }
    final button = find.byType(AuthPrimaryButton);
    expect(tester.widget<AuthPrimaryButton>(button).onPressed, isNull);
    final confirmation = find.text('I have saved my recovery codes');
    await tester.ensureVisible(confirmation);
    await tester.tap(confirmation);
    await tester.pump();
    expect(tester.widget<AuthPrimaryButton>(button).onPressed, isNotNull);
  });
}
