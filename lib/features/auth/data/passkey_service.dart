import 'dart:convert';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';
import '../../../../services/api/api_service.dart';
import '../../../../services/storage/storage_service.dart';

class PasskeyService {
  static String friendlyError(Object error) {
    final raw = error.toString();
    final lower = raw.toLowerCase();
    if (lower.contains('cancel') ||
        lower.contains('user_canceled') ||
        lower.contains('aborted') ||
        lower.contains('domexception')) {
      return 'Passkey prompt was cancelled.';
    }
    if (lower.contains('no credentials') ||
        lower.contains('no_credentials') ||
        lower.contains('not found')) {
      return 'No Sayso passkey was found on this device. Tap "Get started" to sign in with your email and password.';
    }
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('clientexception')) {
      return 'No internet connection. Please reconnect and try again.';
    }
    if (lower.contains('expired')) {
      return 'The authentication challenge expired. Please try again.';
    }
    return raw.replaceFirst('Exception: ', '');
  }

  static bool isCancellation(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('cancel') ||
        lower.contains('user_canceled') ||
        lower.contains('aborted');
  }

  /// Register another credential without replacing the current session.
  static Future<void> registerForAuthenticatedUser() async {
    final startRes = await ApiService.post(
      '/auth/passkey/register/start',
    );
    if (startRes.statusCode != 200) {
      throw Exception(_extractError(startRes.body, 'Failed to start passkey registration.'));
    }

    final rawJson = jsonDecode(startRes.body) as Map<String, dynamic>;
    final challengeJson = jsonEncode(rawJson['publicKey'] ?? rawJson);
    final authenticator = PasskeyAuthenticator();
    final requestType = RegisterRequestType.fromJsonString(challengeJson);
    final registerResult = await authenticator.register(requestType);

    final finishRes = await ApiService.post(
      '/auth/passkey/register/finish',
      body: registerResult.toJson(),
    );
    if (finishRes.statusCode != 200) {
      throw Exception(_extractError(finishRes.body, 'Failed to finish passkey registration.'));
    }

    await StorageService.userPrefsBox.put('has_passkey', true);
  }

  static String _extractError(String body, String fallback) {
    try {
      final map = jsonDecode(body);
      if (map is Map && map['error'] != null && map['error'].toString().isNotEmpty) {
        return map['error'].toString();
      }
    } catch (_) {}
    return fallback;
  }
}
