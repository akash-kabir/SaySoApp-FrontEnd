import '../utils/ui_helpers.dart';
import '../../services/crypto/crypto_service.dart';
import '../../services/media/media_service.dart';
import '../../services/notification/notification_service.dart';
import 'package:http/http.dart' as http;
import '../../screens/login_pin_screen.dart';
import '../../components/chat/chat_page_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../screens/backup_screen.dart';
import '../../services/api/api_service.dart';
import '../../services/api/websocket_service.dart';
import '../theme/screen_theme.dart';

import '../../features/onboarding/presentation/screens/splash_screen.dart';
import '../../features/onboarding/presentation/screens/terms_privacy_screen.dart';
import '../../features/onboarding/presentation/screens/notification_permission_screen.dart';
import '../../features/auth/presentation/screens/name_input_screen.dart';
import '../../features/auth/presentation/screens/username_screen.dart';
import '../../features/auth/presentation/screens/setup_passkey_screen.dart';
import '../../features/auth/presentation/screens/email_entry_screen.dart';
import '../../features/auth/presentation/screens/create_password_screen.dart';
import '../../features/auth/presentation/screens/login_password_screen.dart';
import '../../features/auth/presentation/screens/verification_code_screen.dart';
import '../../features/auth/presentation/screens/account_protection_screen.dart';
import '../../features/auth/presentation/screens/phone_enrollment_screen.dart';
import '../../features/auth/presentation/screens/forgot_password_screen.dart';
import '../../features/auth/presentation/screens/reset_password_screen.dart';

import '../../screens/main_tabs_screen.dart';
import '../../screens/direct_chat_screen.dart';
import '../../screens/contact_info_screen.dart';
import '../../features/contacts/domain/contact_model.dart';

final initialLocationProvider = Provider<String>((ref) => '/terms');

final routerProvider = Provider<GoRouter>((ref) {
  final initialLocation = ref.watch(initialLocationProvider);

  Widget darkOnboarding(Widget child) => ScreenTheme.auth(child: child);

  final navigator = GlobalKey<NavigatorState>();
  bool verifying = false;
  ApiService.onPinRequired = (data) async {
    final nav = navigator.currentState;
    if (nav == null || verifying) return null;
    verifying = true;
    try {
      http.Response? authenticated;
      final challenge = data['challenge'] as String;
      final ok = await nav.push<bool>(
        MaterialPageRoute(
          builder: (_) => darkOnboarding(
            LoginPinScreen(
              canRecover: data['can_recover'] == true,
              sendCode: () async {
                final response = await ApiService.post(
                  '/auth/pin/recover',
                  body: {'challenge': challenge},
                );
                return response.statusCode == 200;
              },
              submit: (pin, code) async {
                final response = await ApiService.post(
                  '/auth/pin',
                  body: {'challenge': challenge, 'pin': pin, 'code': ?code},
                );
                if (response.statusCode != 200) return false;
                authenticated = response;
                return true;
              },
            ),
          ),
        ),
      );
      return ok == true ? authenticated : null;
    } finally {
      verifying = false;
    }
  };
  final router = GoRouter(
    navigatorKey: navigator,
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => darkOnboarding(const SplashScreen()),
      ),
      GoRoute(
        path: '/terms',
        builder: (context, state) => darkOnboarding(const TermsPrivacyScreen()),
      ),
      GoRoute(
        path: '/notifications',
        builder: (context, state) =>
            darkOnboarding(const NotificationPermissionScreen()),
      ),
      GoRoute(
        path: '/name-input',
        builder: (context, state) {
          final extra = state.extra;
          if (extra is Map<String, dynamic>) {
            return darkOnboarding(
              NameInputScreen(
                username: extra['username'] as String? ?? '',
                target: extra['target'] as String? ?? '',
              ),
            );
          }
          final target = extra as String? ?? '';
          return darkOnboarding(NameInputScreen(target: target));
        },
      ),
      GoRoute(
        path: '/email-entry',
        builder: (context, state) {
          final extra = state.extra;
          final initialEmail = extra is Map<String, dynamic>
              ? (extra['email'] as String? ?? '')
              : '';
          return darkOnboarding(EmailEntryScreen(initialEmail: initialEmail));
        },
      ),
      GoRoute(
        path: '/create-password',
        builder: (context, state) {
          final data = state.extra as Map<String, dynamic>? ?? {};
          return darkOnboarding(
            CreatePasswordScreen(
              flowId: data['flowId'] as String? ?? '',
              email: data['email'] as String? ?? '',
            ),
          );
        },
      ),
      GoRoute(
        path: '/login-password',
        builder: (context, state) {
          final data = state.extra as Map<String, dynamic>? ?? {};
          return darkOnboarding(
            LoginPasswordScreen(
              flowId: data['flowId'] as String? ?? '',
              email: data['email'] as String? ?? '',
            ),
          );
        },
      ),
      GoRoute(
        path: '/verify-code',
        builder: (context, state) {
          final data = state.extra as Map<String, dynamic>? ?? {};
          return darkOnboarding(
            VerificationCodeScreen(
              purpose:
                  (data['purpose'] as VerificationCodePurpose?) ??
                  VerificationCodePurpose.signupEmail,
              flowId: data['flowId'] as String? ?? '',
              email: data['email'] as String? ?? '',
              challenge: data['challenge'] as String? ?? '',
              firebaseRequired: data['firebaseRequired'] == true,
              resetId: data['resetId'] as String? ?? '',
              maskedPhone: data['maskedPhone'] as String? ?? '',
              resendAfterSeconds: data['resendAfterSeconds'] as int? ?? 60,
            ),
          );
        },
      ),
      GoRoute(
        path: '/username',
        builder: (context, state) {
          final data = state.extra as Map<String, dynamic>? ?? {};
          return darkOnboarding(
            UsernameScreen(
              name: data['name'] as String? ?? '',
              flowId: data['flowId'] as String? ?? '',
              email: data['email'] as String? ?? '',
            ),
          );
        },
      ),
      GoRoute(
        path: '/account-protection',
        builder: (context, state) {
          final data = state.extra as Map<String, dynamic>? ?? {};
          return darkOnboarding(
            AccountProtectionScreen(fromSettings: data['fromSettings'] == true),
          );
        },
      ),
      GoRoute(
        path: '/phone-enroll',
        builder: (context, state) =>
            darkOnboarding(const PhoneEnrollmentScreen()),
      ),
      GoRoute(
        path: '/forgot-password',
        builder: (context, state) {
          final data = state.extra as Map<String, dynamic>? ?? {};
          return darkOnboarding(
            ForgotPasswordScreen(initialEmail: data['email'] as String? ?? ''),
          );
        },
      ),
      GoRoute(
        path: '/reset-password',
        builder: (context, state) {
          final data = state.extra as Map<String, dynamic>? ?? {};
          return darkOnboarding(
            ResetPasswordScreen(
              resetId: data['resetId'] as String? ?? '',
              email: data['email'] as String? ?? '',
            ),
          );
        },
      ),
      GoRoute(
        path: '/setup-passkey',
        builder: (context, state) {
          final extra = state.extra;
          if (extra is Map<String, dynamic>) {
            return darkOnboarding(
              SetupPasskeyScreen(
                username: extra['username'] as String? ?? '',
                displayName: extra['displayName'] as String? ?? '',
                avatarBase64: extra['avatarBase64'] as String?,
              ),
            );
          }
          return darkOnboarding(const TermsPrivacyScreen());
        },
      ),
      GoRoute(
        path: '/home',
        builder: (context, state) => const RestoreGate(home: MainTabsScreen()),
      ),
      GoRoute(
        path: '/chat-room',
        pageBuilder: (context, state) {
          final extra = state.extra;
          if (extra is! SaysoContact) {
            return ChatPage(key: state.pageKey, child: const MainTabsScreen());
          }
          final phone = extra.phoneNumber ?? '';
          final name = (extra.username != null && extra.username!.isNotEmpty)
              ? extra.username!
              : (extra.name.isNotEmpty
                    ? extra.name
                    : (phone.isNotEmpty ? phone : 'Sayso User'));
          return ChatPage(
            key: state.pageKey,
            child: DirectChatScreen(
              peer: extra,
              onBack: () => context.pop(),
              contactName: name,
              avatarUrl: extra.avatarUrl,
              onProfileClick: () => context.push('/contact-info', extra: extra),
            ),
          );
        },
      ),
      GoRoute(
        path: '/contact-info',
        pageBuilder: (context, state) {
          final extra = state.extra;
          if (extra is! SaysoContact) {
            return ChatPage(key: state.pageKey, child: const MainTabsScreen());
          }
          final phone = extra.phoneNumber ?? '';
          final name = (extra.username != null && extra.username!.isNotEmpty)
              ? extra.username!
              : (extra.name.isNotEmpty
                    ? extra.name
                    : (phone.isNotEmpty ? phone : 'Sayso User'));
          return ChatPage(
            key: state.pageKey,
            child: ContactInfoScreen(
              username: extra.username,
              peerId: extra.id,
              onBack: () => context.pop(),
              contactName: name,
              phone: phone,
              avatarUrl: extra.avatarUrl,
            ),
          );
        },
      ),
    ],
  );

  ApiService.onForceLogout = () {
    WebSocketService.disconnect();
    NotificationService.resetOnLogout();
    CryptoService.clearKeyCache();
    clearAvatarCache();
    MediaService.resetSession();
    // Drop imperative screens and dialogs as well as the router's pages.
    navigator.currentState?.popUntil((route) => route.isFirst);
    router.go('/terms');
  };

  return router;
});
