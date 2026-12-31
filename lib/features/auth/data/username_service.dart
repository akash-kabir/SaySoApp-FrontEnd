import 'dart:convert';
import '../../../../services/api/api_service.dart';
import '../../../../services/storage/storage_service.dart';
import 'session_service.dart';

class UsernameAvailabilityResult {
  final bool available;
  final String normalized;
  final String? reason;

  const UsernameAvailabilityResult({
    required this.available,
    required this.normalized,
    this.reason,
  });
}

class UsernameService {
  static Future<UsernameAvailabilityResult> checkAvailability(
    String rawUsername,
  ) async {
    final norm = UsernameRules.normalize(rawUsername);
    final localError = UsernameRules.validate(norm);
    if (localError != null) {
      return UsernameAvailabilityResult(
        available: false,
        normalized: norm,
        reason: localError,
      );
    }

    try {
      final encoded = Uri.encodeQueryComponent(norm);
      final res = await ApiService.get('/auth/username/available?username=$encoded');
      if (res.statusCode == 429) {
        return UsernameAvailabilityResult(
          available: false,
          normalized: norm,
          reason: 'Too many checks. Wait a moment and try again.',
        );
      }
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return UsernameAvailabilityResult(
          available: data['available'] == true,
          normalized: data['normalized']?.toString() ?? norm,
          reason: data['reason']?.toString(),
        );
      }
      return UsernameAvailabilityResult(
        available: false,
        normalized: norm,
        reason: 'Could not verify username right now.',
      );
    } catch (_) {
      return UsernameAvailabilityResult(
        available: false,
        normalized: norm,
        reason: 'Unable to reach server. Check your connection.',
      );
    }
  }

  static Future<({bool ok, String? username, String? error})> claimOrUpdate(
    String rawUsername,
  ) async {
    final norm = UsernameRules.normalize(rawUsername);
    final localError = UsernameRules.validate(norm);
    if (localError != null) {
      return (ok: false, username: null, error: localError);
    }

    try {
      final res = await ApiService.put(
        '/users/username',
        body: {'username': norm},
      );
      final body = res.body.isNotEmpty
          ? jsonDecode(res.body) as Map<String, dynamic>
          : <String, dynamic>{};
      if (res.statusCode == 200) {
        final confirmed = body['username']?.toString() ?? norm;
        await StorageService.userPrefsBox.put('user_handle', confirmed);
        return (ok: true, username: confirmed, error: null);
      }
      return (
        ok: false,
        username: null,
        error: body['error']?.toString() ?? 'Could not save username.',
      );
    } catch (_) {
      return (
        ok: false,
        username: null,
        error: 'Network error while saving username.',
      );
    }
  }
}
