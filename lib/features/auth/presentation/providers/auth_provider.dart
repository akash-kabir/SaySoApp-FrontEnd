import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

import '../../../../services/api/api_service.dart';
import '../../../../core/utils/ui_helpers.dart';
import '../../../../services/api/websocket_service.dart';
import '../../../../services/media/media_service.dart';
import '../../../../services/notification/notification_service.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../../services/crypto/crypto_service.dart';
import '../../data/passkey_service.dart';
import '../../data/session_service.dart';

class AuthState {
  final bool isLoading;
  final String? error;
  final bool isNewUser;
  final bool isAuthenticated;

  const AuthState({
    this.isLoading = false,
    this.error,
    this.isNewUser = false,
    this.isAuthenticated = false,
  });

  AuthState copyWith({
    bool? isLoading,
    String? error,
    bool? isNewUser,
    bool? isAuthenticated,
  }) {
    return AuthState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      isNewUser: isNewUser ?? this.isNewUser,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
    );
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  () => AuthNotifier(),
);

class AuthNotifier extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthState();

  Future<Map<String, dynamic>?> fetchAndSaveUserProfile() async {
    try {
      final session = StorageService.sessionVersion;
      final prefs = StorageService.userPrefsBox;
      final res = await ApiService.get('/users/me');
      if (session != StorageService.sessionVersion) return null;
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final name = data['name']?.toString().trim();
        if (name != null && name.isNotEmpty) {
          await prefs.put('user_name', name);
        }
        final username = data['username']?.toString().trim();
        if (username != null && username.isNotEmpty) {
          await prefs.put('user_handle', UsernameRules.normalize(username));
        }
        if (data['has_passkey'] is bool) {
          await prefs.put('has_passkey', data['has_passkey'] == true);
        }
        if (data['has_recovery_key'] is bool) {
          await prefs.put('has_recovery_key', data['has_recovery_key'] == true);
        }
        final email = data['email']?.toString().trim();
        if (email != null && email.isNotEmpty) {
          await prefs.put('user_email', email);
        }
        if (data['email_verified'] is bool) {
          await prefs.put('email_verified', data['email_verified'] == true);
        }
        if (data['has_password'] is bool) {
          await prefs.put('has_password', data['has_password'] == true);
        }
        if (data['phone_verified'] is bool) {
          await prefs.put('phone_verified', data['phone_verified'] == true);
        }
        final phoneMasked = data['phone_masked']?.toString().trim();
        if (phoneMasked != null && phoneMasked.isNotEmpty) {
          await prefs.put('phone_masked', phoneMasked);
        }
        if (data['sms_two_factor_enabled'] is bool) {
          await prefs.put(
            'sms_two_factor_enabled',
            data['sms_two_factor_enabled'] == true,
          );
        }
        if (data['sms_provider_configured'] is bool) {
          await prefs.put(
            'sms_provider_configured',
            data['sms_provider_configured'] == true,
          );
        }
        final avatar = data['avatar_url']?.toString();
        if (avatar != null && avatar.isNotEmpty) {
          await prefs.put('user_avatar', avatar);
        }
        final phone =
            data['phone']?.toString() ?? data['phone_number']?.toString();
        if (phone != null && phone.isNotEmpty) {
          await prefs.put('phone_number', phone);
        }
        final serverPubKey = data['identity_public_key']?.toString() ?? '';
        if (session != StorageService.sessionVersion) return null;
        await CryptoService.ensureIdentityKeyPair();
        final localPubKey = await CryptoService.getMyPublicKey();
        if (session != StorageService.sessionVersion) return null;
        if (localPubKey.isNotEmpty && localPubKey != serverPubKey) {
          await CryptoService.syncPublicKeyWithBackend(force: true);
        }
        return data;
      }
    } catch (e) {
      debugPrint('⚠️ [AuthProvider] fetchAndSaveUserProfile error: $e');
    }
    return null;
  }

  Future<void> signOut({required Function() onSignedOut}) async {
    final session = StorageService.sessionVersion;
    state = state.copyWith(isLoading: true);
    try {
      // 1. Notify backend to clear active device ID, FCM token, and presence
      try {
        await ApiService.post('/auth/logout').timeout(const Duration(seconds: 3));
      } catch (e) {
        debugPrint('⚠️ [AuthProvider] Backend logout call failed: $e');
      }
      if (session != StorageService.sessionVersion) return;

      WebSocketService.disconnect();
      CryptoService.clearKeyCache();
      NotificationService.resetOnLogout();
      clearAvatarCache();
      MediaService.resetSession();
      await StorageService.endSession();
    } catch (e) {
      debugPrint('⚠️ [AuthProvider] signOut error: $e');
    }
    if (ref.mounted) state = const AuthState();
    onSignedOut();
  }

  /// Permanently deletes user account, messages, passkeys, and conversations
  /// from Supabase PostgreSQL (hard delete) and wipes local state.
  Future<bool> deleteAccount() async {
    final session = StorageService.sessionVersion;
    state = state.copyWith(isLoading: true, error: null);
    try {
      // 1. Call backend to hard delete user and all related records from Supabase
      final res = await ApiService.delete('/users/account');
      if (session != StorageService.sessionVersion) return false;
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Account deletion failed. Please try again.');
      }

      // 2. Disconnect WebSocket
      try {
        WebSocketService.disconnect();
      } catch (_) {}

      CryptoService.clearKeyCache();
      NotificationService.resetOnLogout();
      clearAvatarCache();
      try {
        try {
          await MediaService.clearMediaCache();
        } catch (_) {
          // A missing cache folder must not prevent wiping this account.
        }
        if (session == StorageService.sessionVersion) {
          await StorageService.eraseCurrentAccount();
        }
      } finally {
        if (session == StorageService.sessionVersion) {
          await StorageService.endSession();
        }
      }

      if (ref.mounted) state = const AuthState();
      return true;
    } catch (e) {
      debugPrint('❌ [AuthProvider] Delete account error: $e');
      if (!ref.mounted) return false;
      state = state.copyWith(
        isLoading: false,
        error: "Failed to delete account: $e",
      );
      return false;
    }
  }

  Future<void> registerWithPasskey({
    required Function() onSuccess,
    Function(String error)? onFailure,
  }) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      await PasskeyService.registerForAuthenticatedUser();
      state = state.copyWith(isLoading: false, isAuthenticated: true);
      onSuccess();
    } catch (e) {
      final msg = PasskeyService.friendlyError(e);
      state = state.copyWith(isLoading: false, error: msg);
      onFailure?.call(msg);
    }
  }

  Future<void> loginWithDiscoverablePasskey(
    String deviceId, {
    required Function() onSuccess,
    Function(String error)? onFailure,
  }) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final responseStart = await ApiService.post(
        '/auth/passkey/discoverable/start',
      );
      if (responseStart.statusCode != 200) {
        throw Exception("WebAuthn failed: ${responseStart.body}");
      }

      final Map<String, dynamic> rawJson = jsonDecode(responseStart.body);
      final sessionId = rawJson['session_id'];
      final challengeJson = jsonEncode(rawJson['publicKey'] ?? rawJson);

      final authenticator = PasskeyAuthenticator();
      final requestType = AuthenticateRequestType.fromJsonString(challengeJson);
      final authenticateResult = await authenticator.authenticate(requestType);

      final responseFinish = await ApiService.post(
        '/auth/passkey/discoverable/finish?session_id=$sessionId&device_id=$deviceId',
        body: authenticateResult.toJson(),
      );

      if (responseFinish.statusCode == 200) {
        final data = jsonDecode(responseFinish.body) as Map<String, dynamic>;
        await AuthSessionService.persistSession(
          data,
          markOnboardingComplete: true,
          markHasPasskey: true,
        );
        await StorageService.userPrefsBox.delete('skip_initial_restore_gate');
        state = state.copyWith(
          isLoading: false,
          isNewUser: false,
          isAuthenticated: true,
        );
        onSuccess();
      } else {
        throw Exception(
          "Backend Login Error: ${responseFinish.statusCode} - ${responseFinish.body}",
        );
      }
    } catch (e) {
      final msg = PasskeyService.friendlyError(e);
      state = state.copyWith(
        isLoading: false,
        error: PasskeyService.isCancellation(e) ? null : msg,
      );
      onFailure?.call(msg);
    }
  }

  Future<List<Map<String, dynamic>>> fetchPasskeys() async {
    try {
      final res = await ApiService.get('/users/passkeys');
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final rawList = data['passkeys'] as List? ?? [];
        final list = rawList
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        await StorageService.userPrefsBox.put('has_passkey', list.isNotEmpty);
        if (list.isNotEmpty) {
          final prov = list.first['provider_name']?.toString() ?? 'Passkey';
          await StorageService.userPrefsBox.put('passkey_provider_name', prov);
        } else {
          await StorageService.userPrefsBox.delete('passkey_provider_name');
        }
        return list;
      }
    } catch (e) {
      debugPrint('[AuthProvider] Error fetching passkeys: $e');
    }
    final hasPasskey =
        StorageService.userPrefsBox.get('has_passkey', defaultValue: false)
            as bool;
    final cachedProvider =
        StorageService.userPrefsBox.get(
              'passkey_provider_name',
              defaultValue: 'Passkey',
            )
            as String;
    return hasPasskey
        ? [
            {'id': 'local', 'provider_name': cachedProvider, 'created_at': ''},
          ]
        : [];
  }

  Future<bool> unlinkPasskeyById(String passkeyId) async {
    try {
      final res = await ApiService.delete('/users/passkeys/$passkeyId');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
