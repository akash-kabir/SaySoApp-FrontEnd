import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../data/passkey_service.dart';
import '../widgets/pip_passkey_loader.dart';

class SetupPasskeyScreen extends ConsumerStatefulWidget {
  final String username;
  final String displayName;
  final String? avatarBase64;

  const SetupPasskeyScreen({
    super.key,
    this.username = '',
    this.displayName = '',
    this.avatarBase64,
  });

  @override
  ConsumerState<SetupPasskeyScreen> createState() => _SetupPasskeyScreenState();
}

class _SetupPasskeyScreenState extends ConsumerState<SetupPasskeyScreen> {
  bool _isLoading = false;
  bool _showPasskeyModal = false;
  String _passkeyTask = 'passkey_adding';
  String _passkeyMessage = 'Creating passkey...';
  String? _errorText;

  Future<void> _createPasskey() async {
    if (_isLoading || _showPasskeyModal || widget.username.isEmpty) return;
    setState(() {
      _isLoading = true;
      _showPasskeyModal = true;
      _passkeyTask = 'passkey_adding';
      _passkeyMessage = 'Creating passkey...';
      _errorText = null;
    });

      try {
        await PasskeyService.registerForAuthenticatedUser();
        if (!mounted) return;
        setState(() {
          _passkeyTask = 'passkey_added';
          _passkeyMessage = 'Passkey created!';
        });
        await Future.delayed(const Duration(milliseconds: 1400));
        if (!mounted) return;
        context.go('/notifications');
      } catch (e) {
        if (!mounted) return;
        final cancelled = PasskeyService.isCancellation(e);
        setState(() {
          _passkeyTask = 'passkey_failed';
          _passkeyMessage =
              cancelled ? 'Passkey setup cancelled' : 'Passkey setup failed';
        });
        await Future.delayed(const Duration(milliseconds: 1200));
        if (mounted) {
          setState(() {
            _showPasskeyModal = false;
            _isLoading = false;
            _errorText = cancelled ? null : PasskeyService.friendlyError(e);
          });
        }
      }
  }

  Widget _buildFeatureItem({
    required IconData icon,
    required String text,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: Colors.white),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w400,
              color: Color(0xFFE5E5EA),
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_showPasskeyModal && !_isLoading,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 8.0,
                    ),
                    child: IconButton(
                      icon: const Icon(
                        LucideIcons.arrowLeft,
                        color: Colors.white,
                        size: 22,
                      ),
                      onPressed: _isLoading ? null : () => context.pop(),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 12),
                          Text(
                            'Create your\npasskey',
                            style: GoogleFonts.syne(
                              fontSize: 32,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              letterSpacing: -0.6,
                              height: 1.1,
                            ),
                          ),
                          const SizedBox(height: 36),
                          _buildFeatureItem(
                            icon: LucideIcons.scanFace,
                            text:
                                'Sign in with your face, fingerprint, or screen lock.',
                          ),
                          const SizedBox(height: 24),
                          _buildFeatureItem(
                            icon: LucideIcons.lock,
                            text:
                                'No phone number, email, or password required.',
                          ),
                          const SizedBox(height: 24),
                          _buildFeatureItem(
                            icon: LucideIcons.shieldCheck,
                            text:
                                'Syncs securely across your devices via your passkey manager.',
                          ),
                          if (_errorText != null) ...[
                            const SizedBox(height: 24),
                            Text(
                              _errorText!,
                              style: const TextStyle(
                                color: Color(0xFFFF453A),
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                          const Spacer(),
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFF5F5F7),
                                foregroundColor: Colors.black,
                                elevation: 0,
                                shape: const StadiumBorder(),
                              ),
                              onPressed: _isLoading ? null : _createPasskey,
                              child: const Text(
                                'Create a passkey',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_showPasskeyModal)
              PipPasskeyLoader(
                message: _passkeyMessage,
                task: _passkeyTask,
              ),
          ],
        ),
      ),
    );
  }
}
