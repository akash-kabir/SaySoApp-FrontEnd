import 'dart:convert';
import '../../../../services/api/api_service.dart';
import '../../../../services/storage/storage_service.dart';
import 'session_service.dart';

class EmailRules {
  static final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  static String normalize(String raw) => raw.trim().toLowerCase();

  static String? validate(String raw) {
    final norm = normalize(raw);
    if (norm.isEmpty) return 'Enter your email address';
    if (norm.length > 254 || !_emailPattern.hasMatch(norm)) {
      return 'Enter a valid email address';
    }
    return null;
  }
}

class PasswordStrength {
  final int score; // 0..5
  final bool hasMinLength;
  final bool hasLowercase;
  final bool hasUppercase;
  final bool hasNumber;
  final bool hasSpecial;

  const PasswordStrength({
    required this.score,
    required this.hasMinLength,
    required this.hasLowercase,
    required this.hasUppercase,
    required this.hasNumber,
    required this.hasSpecial,
  });

  factory PasswordStrength.evaluate(String password) {
    final hasMinLength = password.runes.length >= PasswordRules.minLength;
    final hasLowercase = RegExp(r'[a-z]').hasMatch(password);
    final hasUppercase = RegExp(r'[A-Z]').hasMatch(password);
    final hasNumber = RegExp(r'[0-9]').hasMatch(password);
    final hasSpecial = RegExp(r'[^a-zA-Z0-9\s]').hasMatch(password);
    final score = [
      hasMinLength,
      hasLowercase,
      hasUppercase,
      hasNumber,
      hasSpecial,
    ].where((e) => e).length;
    return PasswordStrength(
      score: score,
      hasMinLength: hasMinLength,
      hasLowercase: hasLowercase,
      hasUppercase: hasUppercase,
      hasNumber: hasNumber,
      hasSpecial: hasSpecial,
    );
  }
}

class PasswordRules {
  static const int minLength = 8;
  static const int maxLength = 128;

  static const Set<String> _commonWeak = {
    'password1234567',
    'password12345678',
    'password123456789',
    'passwordpassword',
    '123456789012345',
    '1234567890123456',
    'qwertyuiopasdfg',
    'qwertyuiopasdfgh',
    'correcthorsebatterystaple',
    'correct horse battery staple',
    'iloveyouiloveyou',
    'letmeinletmein1',
    'welcome12345678',
    'saysopassword123',
    'adminadminadmin',
    '000000000000000',
    '111111111111111',
    'aaaaaaaaaaaaaaa',
  };

  static String? validate(String password) {
    final len = password.runes.length;
    if (len < minLength) {
      return 'Use at least $minLength characters ($len/$minLength)';
    }
    if (len > maxLength) {
      return 'Password must be $maxLength characters or fewer';
    }
    final lower = password.trim().toLowerCase();
    if (_commonWeak.contains(lower)) {
      return 'This password is too common. Choose a more unique passphrase.';
    }
    final first = password.runes.first;
    if (password.runes.every((r) => r == first)) {
      return 'This password is too common. Choose a more unique passphrase.';
    }
    return null;
  }
}

class EmailStartResult {
  final String flowId;
  final String nextStep; // "login_password" | "create_password"

  const EmailStartResult({required this.flowId, required this.nextStep});

  bool get isExistingAccount => nextStep == 'login_password';
}

class SignInCancelled implements Exception {
  const SignInCancelled();
}

class PasswordLoginResult {
  final bool smsRequired;
  final bool firebaseRequired;
  final String? challenge;
  final String? maskedPhone;
  final int resendAfterSeconds;

  const PasswordLoginResult({
    required this.smsRequired,
    this.firebaseRequired = false,
    this.challenge,
    this.maskedPhone,
    this.resendAfterSeconds = 60,
  });
}

class ForgotVerifyResult {
  final bool smsRequired;
  final bool firebaseRequired;
  final bool readyForReset;
  final String? maskedPhone;

  const ForgotVerifyResult({
    required this.smsRequired,
    this.firebaseRequired = false,
    required this.readyForReset,
    this.maskedPhone,
  });
}

class EmailAuthService {
  static String _extractError(String body, String fallback) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map &&
          decoded['error'] != null &&
          decoded['error'].toString().isNotEmpty) {
        return decoded['error'].toString();
      }
    } catch (_) {}
    return fallback;
  }

  static Future<EmailStartResult> startEmailAuth(String rawEmail) async {
    final norm = EmailRules.normalize(rawEmail);
    final res = await ApiService.post(
      '/auth/email/start',
      body: {'email': norm},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not continue right now.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return EmailStartResult(
      flowId: data['flow_id']?.toString() ?? '',
      nextStep: data['next_step']?.toString() ?? 'create_password',
    );
  }

  static Future<int> signupSetPassword({
    required String flowId,
    required String password,
  }) async {
    final res = await ApiService.post(
      '/auth/signup/password',
      body: {'flow_id': flowId, 'password': password},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not set password.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['resend_after_seconds'] as num?)?.toInt() ?? 60;
  }

  static Future<int> signupResendEmailOtp(String flowId) async {
    final res = await ApiService.post(
      '/auth/signup/email/send',
      body: {'flow_id': flowId},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not resend code.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['resend_after_seconds'] as num?)?.toInt() ?? 60;
  }

  static Future<void> signupVerifyEmailOtp({
    required String flowId,
    required String code,
  }) async {
    final res = await ApiService.post(
      '/auth/signup/email/verify',
      body: {'flow_id': flowId, 'code': code.trim()},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Incorrect verification code.'));
    }
  }

  static Future<Map<String, dynamic>> signupComplete({
    required String flowId,
    required String username,
  }) async {
    final res = await ApiService.post(
      '/auth/signup/complete',
      body: {'flow_id': flowId, 'username': UsernameRules.normalize(username)},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not create account.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    await AuthSessionService.persistSession(
      data,
      markOnboardingComplete: false,
    );
    // Brand-new account skips initial RestoreGate.
    await StorageService.userPrefsBox.put('skip_initial_restore_gate', true);
    return data;
  }

  static Future<PasswordLoginResult> loginWithPassword({
    String? flowId,
    required String email,
    required String password,
  }) async {
    final body = <String, dynamic>{
      'email': EmailRules.normalize(email),
      'password': password,
    };
    if (flowId != null && flowId.isNotEmpty) {
      body['flow_id'] = flowId;
    }
    final res = await ApiService.post('/auth/login/password', body: body);
    if (res.statusCode == 202) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['sms_required'] != true ||
          (data['challenge'] as String?)?.isNotEmpty != true) {
        throw const FormatException('Invalid sign-in challenge.');
      }
      return PasswordLoginResult(
        smsRequired: true,
        firebaseRequired: data['firebase_required'] == true,
        challenge: data['challenge']?.toString(),
        maskedPhone: data['masked_phone']?.toString(),
        resendAfterSeconds:
            (data['resend_after_seconds'] as num?)?.toInt() ?? 60,
      );
    }
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Incorrect email or password.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    await AuthSessionService.persistSession(data, markOnboardingComplete: true);
    await StorageService.userPrefsBox.delete('skip_initial_restore_gate');
    return const PasswordLoginResult(smsRequired: false);
  }

  static Future<void> verifyLoginSms({
    required String challenge,
    String? code,
    String? recoveryCode,
    String? firebaseToken,
  }) async {
    final body = <String, dynamic>{
      'firebase_id_token': ?firebaseToken,
      'challenge': challenge,
    };
    if (code != null && code.isNotEmpty) body['code'] = code.trim();
    if (recoveryCode != null && recoveryCode.isNotEmpty) {
      body['recovery_code'] = recoveryCode.trim();
    }
    final res = await ApiService.post('/auth/login/sms/verify', body: body);
    if (res.statusCode == 403) {
      throw const SignInCancelled();
    }
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Verification failed.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    await AuthSessionService.persistSession(data, markOnboardingComplete: true);
    await StorageService.userPrefsBox.delete('skip_initial_restore_gate');
  }

  static Future<int> resendLoginSms(String challenge) async {
    final res = await ApiService.post(
      '/auth/login/sms/resend',
      body: {'challenge': challenge},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not resend SMS code.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['resend_after_seconds'] as num?)?.toInt() ?? 60;
  }

  static Future<({String resetId, int resendAfterSeconds})> forgotPasswordStart(
    String email,
  ) async {
    final res = await ApiService.post(
      '/auth/password/forgot',
      body: {'email': EmailRules.normalize(email)},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not send reset code.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final id = data['reset_id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Missing password reset ID.');
    }
    return (
      resetId: id,
      resendAfterSeconds: (data['resend_after_seconds'] as num?)?.toInt() ?? 60,
    );
  }

  static Future<ForgotVerifyResult> forgotPasswordVerify({
    required String resetId,
    String? code,
    String? smsCode,
    bool resendSms = false,
    String? recoveryCode,
    String? firebaseToken,
  }) async {
    final body = <String, dynamic>{
      'firebase_id_token': ?firebaseToken,
      'reset_id': resetId,
    };
    if (code != null && code.isNotEmpty) body['code'] = code.trim();
    if (resendSms) body['resend_sms'] = true;
    if (smsCode != null && smsCode.isNotEmpty) {
      body['sms_code'] = smsCode.trim();
    }
    if (recoveryCode != null && recoveryCode.isNotEmpty) {
      body['recovery_code'] = recoveryCode.trim();
    }
    final res = await ApiService.post('/auth/password/verify', body: body);
    if (res.statusCode == 202) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['sms_required'] != true) {
        throw const FormatException('Invalid verification challenge.');
      }
      return ForgotVerifyResult(
        smsRequired: true,
        firebaseRequired: data['firebase_required'] == true,
        readyForReset: false,
        maskedPhone: data['masked_phone']?.toString(),
      );
    }
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Incorrect verification code.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (data['ready_for_reset'] != true) {
      throw Exception('Finish verification before resetting your password.');
    }
    return ForgotVerifyResult(
      smsRequired: false,
      readyForReset: data['ready_for_reset'] == true,
    );
  }

  static Future<void> forgotPasswordReset({
    required String resetId,
    required String newPassword,
  }) async {
    final res = await ApiService.post(
      '/auth/password/reset',
      body: {'reset_id': resetId, 'new_password': newPassword},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not reset password.'));
    }
  }

  static Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final res = await ApiService.post(
      '/auth/password/change',
      body: {'current_password': currentPassword, 'new_password': newPassword},
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Could not change password.'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    await AuthSessionService.persistSession(data);
  }

  static Future<({String maskedPhone, List<String> recoveryCodes})>
  phoneEnrollFirebase(String firebaseIdToken) async {
    final res = await ApiService.post(
      '/auth/phone/enroll/firebase',
      body: {'firebase_id_token': firebaseIdToken},
    );
    if (res.statusCode != 200) {
      throw Exception(
        _extractError(res.body, 'Firebase phone verification failed.'),
      );
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final rawCodes = data['recovery_codes'] as List? ?? const [];
    final masked = data['phone_masked']?.toString() ?? '';
    await StorageService.userPrefsBox.put('phone_verified', true);
    await StorageService.userPrefsBox.put('sms_two_factor_enabled', true);
    if (masked.isNotEmpty) {
      await StorageService.userPrefsBox.put('phone_masked', masked);
    }
    return (
      maskedPhone: masked,
      recoveryCodes: rawCodes.map((e) => e.toString()).toList(),
    );
  }
}
