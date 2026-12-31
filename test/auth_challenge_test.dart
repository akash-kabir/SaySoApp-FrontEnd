import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/features/auth/data/email_auth_service.dart';
import 'package:sayso_app/features/auth/presentation/screens/verification_code_screen.dart';
import 'package:sayso_app/features/auth/presentation/widgets/verification_code_input.dart';
import 'package:sayso_app/services/api/api_service.dart';

void main() {
  tearDown(() => ApiService.onPinRequired = null);

  test('a late 401 cannot replay a request after changing accounts', () async {
    final dir = await Directory.systemTemp.createTemp('sayso_auth_session_');
    Hive.init(dir.path);
    StorageService.userPrefsBox = await Hive.openBox('prefs');
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });
    await StorageService.saveToken('user_id', 'first');
    await StorageService.saveToken('access_token', 'first-access');
    var count = 0;
    await http.runWithClient(
      () async {
        final response = await ApiService.post(
          '/users/settings',
          body: {'name': 'first'},
        );
        expect(response.statusCode, 401);
      },
      () => MockClient((req) async {
        count++;
        await StorageService.saveToken('user_id', 'second');
        await StorageService.saveToken('access_token', 'second-access');
        await StorageService.saveToken('refresh_token', 'second-refresh');
        return http.Response('{}', 401);
      }),
    );
    expect(count, 1);
    expect(StorageService.getCachedToken('access_token'), 'second-access');
  });

  for (final path in [
    '/auth/login/password',
    '/auth/login/sms/verify',
    '/auth/passkey/discoverable/finish?session_id=test',
  ]) {
    test('PIN prompt handles approval and cancellation on $path', () async {
      var calls = 0;
      ApiService.onPinRequired = (data) async {
        expect(data['challenge'], 'pin-step');
        return ++calls == 1 ? http.Response('verified', 200) : null;
      };
      await http.runWithClient(
        () async {
          final ok = await ApiService.post(path);
          expect(ok.body, 'verified');
          expect((await ApiService.post(path)).statusCode, 403);
          ApiService.onPinRequired = null;
          expect((await ApiService.post(path)).statusCode, 503);
          expect(calls, 2);
        },
        () => MockClient((req) async {
          expect(req.headers.containsKey('Authorization'), isFalse);
          return http.Response(
            '{"pin_required":true,"challenge":"pin-step"}',
            202,
          );
        }),
      );
    });
  }

  test(
    'SMS challenge stays separate from PIN and passes Firebase proof to the correct endpoint',
    () async {
      ApiService.onPinRequired = (_) async => null;
      await http.runWithClient(
        () async {
          final result = await EmailAuthService.loginWithPassword(
            email: 'person@example.com',
            password: 'test',
          );
          expect(result.smsRequired, isTrue);
          expect(result.firebaseRequired, isTrue);
          await expectLater(
            EmailAuthService.verifyLoginSms(
              challenge: result.challenge!,
              firebaseToken: 'phone-proof',
            ),
            throwsA(isA<SignInCancelled>()),
          );
        },
        () => MockClient((req) async {
          if (req.url.path.endsWith('/login/password')) {
            return http.Response(
              '{"sms_required":true,"firebase_required":true,"challenge":"sms-step"}',
              202,
            );
          }
          expect(req.url.path, '/api/auth/login/sms/verify');
          expect(jsonDecode(req.body), {
            'challenge': 'sms-step',
            'firebase_id_token': 'phone-proof',
          });
          return http.Response(
            '{"pin_required":true,"challenge":"pin-step"}',
            202,
          );
        }),
      );
    },
  );

  testWidgets(
    'Firebase prompt offers emergency code and avoids false sent message',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: VerificationCodeScreen(
            purpose: VerificationCodePurpose.loginSms,
            firebaseRequired: true,
            maskedPhone: '•••1234',
          ),
        ),
      );
      expect(find.text('Verify your phone'), findsOneWidget);
      expect(find.textContaining('•••1234'), findsOneWidget);
      expect(find.textContaining('We sent'), findsNothing);
      await tester.tap(find.text('Use an emergency recovery code'));
      await tester.pumpAndSettle();
      expect(find.text('Enter recovery code'), findsOneWidget);
      await tester.tap(find.text('Use SMS verification code instead'));
      await tester.pumpAndSettle();
      expect(find.text('Verify your phone'), findsOneWidget);
    },
  );

  testWidgets('resent password email uses the replacement reset ID', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: VerificationCodeScreen(
          purpose: VerificationCodePurpose.forgotPasswordEmail,
          resetId: 'old',
          email: 'person@example.com',
          resendAfterSeconds: 0,
        ),
      ),
    );
    String? submitted;
    await http.runWithClient(
      () async {
        final resend = tester.widget<ResendTimer>(find.byType(ResendTimer));
        expect(await resend.onResend(), 60);
        await tester.pump();
        final input = tester.widget<VerificationCodeInput>(
          find.byType(VerificationCodeInput),
        );
        input.controller.text = '123456';
        input.onCompleted!('123456');
        await tester.pumpAndSettle();
      },
      () => MockClient((req) async {
        if (req.url.path.endsWith('/password/forgot')) {
          return http.Response('{"reset_id":"new"}', 200);
        }
        submitted = jsonDecode(req.body)['reset_id'] as String;
        return http.Response('{"error":"Incorrect code"}', 401);
      }),
    );
    expect(submitted, 'new');
    expect(find.text('Incorrect code'), findsOneWidget);
  });
}
