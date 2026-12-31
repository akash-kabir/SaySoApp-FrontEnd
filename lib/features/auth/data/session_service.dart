import '../../../../services/crypto/crypto_service.dart';
import '../../../../services/analytics/analytics_service.dart';
import '../../../../services/storage/storage_service.dart';

/// Shared username normalization and client-side validation mirroring the Go backend.
class UsernameRules {
  static final RegExp _allowed = RegExp(r'^[a-z0-9_]{3,30}$');
  static final RegExp _hasLetter = RegExp(r'[a-z]');

  static String normalize(String raw) {
    var s = raw.trim();
    if (s.startsWith('@')) {
      s = s.substring(1);
    }
    return s.trim().toLowerCase();
  }

  static String? validate(String raw) {
    final norm = normalize(raw);
    if (norm.length < 3) return 'Username must be at least 3 characters';
    if (norm.length > 30) return 'Username must be at most 30 characters';
    if (!_allowed.hasMatch(norm)) {
      return 'Only lowercase letters, numbers, and underscores are allowed';
    }
    if (!_hasLetter.hasMatch(norm)) {
      return 'Username must include at least one letter';
    }
    return null;
  }
}

/// Centralizes authenticated session persistence so token storage, profile cache,
/// and E2EE identity initialization live in one place.
class AuthSessionService {
  static Future<void> persistSession(
    Map<String, dynamic> data, {
    bool? markOnboardingComplete,
    bool markHasPasskey = false,
  }) async {
    final accessToken = data['access_token']?.toString();
    final refreshToken = data['refresh_token']?.toString();
    final userId = data['user_id']?.toString() ?? data['id']?.toString();
    if (accessToken == null || accessToken.isEmpty ||
        refreshToken == null || refreshToken.isEmpty ||
        userId == null || userId.isEmpty) {
      throw const FormatException('Incomplete Sayso session');
    }
    await StorageService.saveToken('user_id', userId);
    await StorageService.saveToken('refresh_token', refreshToken);
    await StorageService.saveToken('access_token', accessToken);

    final prefs = StorageService.userPrefsBox;
    final name = data['name']?.toString().trim();
    if (name != null && name.isNotEmpty) {
      await prefs.put('user_name', name);
    }
    final username = data['username']?.toString().trim();
    if (username != null && username.isNotEmpty) {
      await prefs.put('user_handle', UsernameRules.normalize(username));
    }
    final avatarUrl = data['avatar_url']?.toString();
    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      await prefs.put('user_avatar', avatarUrl);
    }

    if (markHasPasskey) {
      await prefs.put('has_passkey', true);
    }
    if (markOnboardingComplete != null) {
      await prefs.put('onboarding_completed', markOnboardingComplete);
    }
    await prefs.put('is_logged_in', true);

    await CryptoService.ensureIdentityKeyPair();
    AnalyticsService.track(
      userId,
      markOnboardingComplete == false
          ? UsageEvent.signupCompleted
          : UsageEvent.loginCompleted,
    );
    // Fire-and-forget public key sync so login navigation stays snappy.
    CryptoService.syncPublicKeyWithBackend(force: true);
  }
}
