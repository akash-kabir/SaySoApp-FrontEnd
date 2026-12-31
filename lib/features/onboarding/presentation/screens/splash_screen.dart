import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../services/storage/storage_service.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _checkAuthSession();
  }

  Future<void> _checkAuthSession() async {
    // Check if we have our custom JWT (via Passkey or backend auth)
    final (accessToken, refreshToken) = await (
      StorageService.getToken('access_token'),
      StorageService.getToken('refresh_token'),
    ).wait;

    final isLoggedIn = accessToken?.isNotEmpty == true &&
        refreshToken?.isNotEmpty == true;

    if (!mounted) return;

    if (isLoggedIn) {
      final bool isOnboardingCompleted = StorageService.userPrefsBox.get(
        'onboarding_completed',
        defaultValue: false,
      );
      if (isOnboardingCompleted) {
        context.go('/home');
      } else {
        context.go('/notifications');
      }
    } else {
      context.go('/terms');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.chat_bubble_outline,
              size: 80,
              color: Color(0xFF007AFF),
            ),
            const SizedBox(height: 24),
            Text(
              'Sayso',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            const SizedBox(height: 24),
            const CircularProgressIndicator(color: Color(0xFF007AFF)),
          ],
        ),
      ),
    );
  }
}
