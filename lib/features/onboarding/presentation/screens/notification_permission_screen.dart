import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../auth/presentation/widgets/auth_primary_button.dart';
import '../../../pip/pip.dart';

class NotificationPermissionScreen extends StatefulWidget {
  const NotificationPermissionScreen({super.key});

  @override
  State<NotificationPermissionScreen> createState() =>
      _NotificationPermissionScreenState();
}

class _NotificationPermissionScreenState
    extends State<NotificationPermissionScreen> {
  bool _isRequesting = false;
  late final PipController _pipController;

  @override
  void initState() {
    super.initState();
    _pipController = PipController(
      shape: 'cloud',
      palette: 'white',
      transparentEyes: true,
    );
    _pipController.setPalette('white');

    // Play the notification animation until the bell lands and he winks, then freeze!
    _pipController.setTask('notification');
    Future.delayed(const Duration(milliseconds: 2000), () {
      if (mounted) {
        _pipController.freezeTask =
            true; // Freezes exactly on the red bell and wink
      }
    });
  }

  @override
  void dispose() {
    _pipController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final linkColor = const Color(0xFF007AFF);

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 64),

              // Pip animating the notification bell!
              Pip(controller: _pipController, palette: 'white', size: 200),

              Transform.translate(
                offset: const Offset(0, -14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Text(
                    'Allow notifications so you don\'t miss messages',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      letterSpacing: -0.5,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Subtitle
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12.0),
                child: RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: const TextStyle(
                      fontSize: 15,
                      color: Color(0xFF8E8E93),
                      height: 1.4,
                    ),
                    children: [
                      const TextSpan(
                        text:
                            'Know right away when you have new messages. ',
                      ),
                      TextSpan(
                        text: 'Learn more',
                        style: TextStyle(
                          color: linkColor,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const Spacer(),

              // Continue Button -> DIRECT SYSTEM PROMPT
              AuthPrimaryButton(
                label: 'Continue',
                isLoading: _isRequesting,
                onPressed: _isRequesting
                    ? null
                    : () async {
                        setState(() {
                          _isRequesting = true;
                        });
                        try {
                          await Permission.notification.request();
                        } catch (e) {
                          debugPrint('Permission error: $e');
                        }
                        if (context.mounted) {
                          await StorageService.userPrefsBox.put(
                            'onboarding_completed',
                            true,
                          );
                          if (!context.mounted) return;
                          setState(() {
                            _isRequesting = false;
                          });
                          context.go('/home');
                        }
                      },
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _isRequesting
                    ? null
                    : () async {
                        await StorageService.userPrefsBox.put(
                          'onboarding_completed',
                          true,
                        );
                        if (context.mounted) {
                          context.go('/home');
                        }
                      },
                child: const Text(
                  'Not now',
                  style: TextStyle(
                    color: Color(0xFF8E8E93),
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
