import 'dart:convert';
import 'package:http/http.dart' as http;
import '../storage/storage_service.dart';

/// ApiService wraps HTTP calls and implements the Token Refresh Interceptor automatically.
class ApiService {
  static const String baseUrl = String.fromEnvironment(
    'SAYSO_API_URL',
    defaultValue: 'https://saysoapp-backend.onrender.com/api',
  );

  static Future<http.Response> get(String endpoint) async =>
      _request('GET', endpoint);

  static Future<http.Response> post(
    String endpoint, {
    Map<String, dynamic>? body,
  }) async => _request('POST', endpoint, body: body);

  static Future<http.Response> put(
    String endpoint, {
    Map<String, dynamic>? body,
  }) async => _request('PUT', endpoint, body: body);

  static Future<http.Response> delete(
    String endpoint, {
    Map<String, dynamic>? body,
  }) async => _request('DELETE', endpoint, body: body);

  static Future<http.Response> _request(
    String method,
    String endpoint, {
    Map<String, dynamic>? body,
  }) async {
    // Public sign-in and recovery failures must never refresh a previous account.
    final publicAuth =
        endpoint.startsWith('/auth/') &&
        !endpoint.startsWith('/auth/passkey/register/') &&
        !endpoint.startsWith('/auth/phone/enroll/') &&
        endpoint != '/auth/password/change' &&
        endpoint != '/auth/logout';
    final session = StorageService.sessionVersion;
    String? accessToken = publicAuth
        ? null
        : await StorageService.getToken('access_token');

    var req = http.Request(method, Uri.parse('$baseUrl$endpoint'));
    if (accessToken != null) {
      req.headers['Authorization'] = 'Bearer $accessToken';
    }
    req.headers['Content-Type'] = 'application/json';
    if (body != null) {
      req.body = jsonEncode(body);
    }

    // Add a 30-second timeout so it doesn't load infinitely if backend is unreachable
    var streamedResponse = await req.send().timeout(
      const Duration(seconds: 30),
    );
    var response = await http.Response.fromStream(streamedResponse);

    // --- 401 INTERCEPTOR (REFRESH TOKEN LOGIC) ---
    if (response.statusCode == 401 &&
        accessToken != null &&
        StorageService.sessionVersion == session) {
      final refreshed = await _refreshToken();

      if (refreshed && StorageService.sessionVersion == session) {
        // Retry original request with new token
        accessToken = StorageService.getCachedToken('access_token');
        if (accessToken == null) return response;
        req = http.Request(method, Uri.parse('$baseUrl$endpoint'));
        req.headers['Authorization'] = 'Bearer $accessToken';
        req.headers['Content-Type'] = 'application/json';
        if (body != null) req.body = jsonEncode(body);

        streamedResponse = await req.send().timeout(
          const Duration(seconds: 30),
        );
        response = await http.Response.fromStream(streamedResponse);
      }
    }

    const loginEndpoints = {
      '/auth/login/password',
      '/auth/login/sms/verify',
      '/auth/passkey/discoverable/finish',
    };
    if (response.statusCode == 202 &&
        loginEndpoints.contains(endpoint.split('?').first)) {
      final challenge = jsonDecode(response.body);
      if (challenge is Map<String, dynamic> &&
          challenge['pin_required'] == true) {
        final token = challenge['challenge'];
        if (token is! String || token.isEmpty || onPinRequired == null) {
          return http.Response(
            '{"error":"Could not open PIN verification. Please sign in again."}',
            503,
          );
        }
        return await onPinRequired!(challenge) ??
            http.Response(
              '{"error":"Sign-in cancelled. Please try again."}',
              403,
            );
      }
    }
    return response;
  }

  static Future<http.Response?> Function(Map<String, dynamic>)? onPinRequired;

  static void Function()? onForceLogout;
  static Future<bool>? _refreshFuture;

  static Future<bool> refreshTokens() async => _refreshToken();

  static Future<bool> _refreshToken() {
    return _refreshFuture ??= _doRefreshToken().whenComplete(() {
      _refreshFuture = null;
    });
  }

  static Future<bool> _doRefreshToken() async {
    final session = StorageService.sessionVersion;
    final refreshToken = await StorageService.getToken('refresh_token');
    if (refreshToken == null || session != StorageService.sessionVersion) {
      return false;
    }

    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/auth/refresh'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': refreshToken}),
          )
          .timeout(const Duration(seconds: 30));

      if (session != StorageService.sessionVersion ||
          StorageService.getCachedToken('refresh_token') != refreshToken) {
        return false;
      }
      if (response.statusCode == 401) {
        try {
          onForceLogout?.call();
        } finally {
          await StorageService.endSession();
        }
        return false;
      }
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final access = data['access_token'];
        final refresh = data['refresh_token'];
        if (access is! String ||
            access.isEmpty ||
            refresh is! String ||
            refresh.isEmpty ||
            data['user_id'] != await StorageService.getToken('user_id') ||
            session != StorageService.sessionVersion) {
          return false;
        }
        await StorageService.saveToken('refresh_token', refresh);
        if (session != StorageService.sessionVersion) return false;
        await StorageService.saveToken('access_token', access);
        return session == StorageService.sessionVersion;
      }
    } catch (_) {}
    return false;
  }
}
