import 'dart:math';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../pip/pip.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../auth/presentation/widgets/auth_primary_button.dart';
import '../../../auth/presentation/widgets/pip_passkey_loader.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../../shared/legal_text.dart';

class TermsPrivacyScreen extends StatefulWidget {
  const TermsPrivacyScreen({super.key});

  @override
  State<TermsPrivacyScreen> createState() => _TermsPrivacyScreenState();
}

class _TermsPrivacyScreenState extends State<TermsPrivacyScreen> {
  late final PipController _pipController;
  bool _passkeyLoading = false;
  bool _showPasskeyOverlay = false;
  String _passkeyTask = 'passkey_adding';
  String _passkeyMessage = 'Signing in with passkey...';

  @override
  void initState() {
    super.initState();
    _pipController = PipController(
      shape: 'cloud',
      palette: 'white',
      transparentEyes: true,
    );
    _pipController.setPalette('white');
    _pipController.setState('idle');
  }

  @override
  void dispose() {
    _pipController.dispose();
    super.dispose();
  }

  void _showLegalSheet(String title, String body) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                body,
                style: const TextStyle(
                  color: Color(0xFFAEAEB2),
                  fontSize: 14,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _signInWithPasskey(WidgetRef ref) async {
    if (_passkeyLoading || _showPasskeyOverlay) return;
    setState(() {
      _passkeyLoading = true;
      _showPasskeyOverlay = true;
      _passkeyTask = 'passkey_adding';
      _passkeyMessage = 'Signing in with passkey...';
    });

    final deviceId = await StorageService.getOrCreateDeviceId();
    if (!mounted || !ref.context.mounted) return;
    await ref.read(authProvider.notifier).loginWithDiscoverablePasskey(
      deviceId,
      onSuccess: () {
        if (!mounted) return;
        setState(() {
          _passkeyTask = 'passkey_added';
          _passkeyMessage = 'Welcome back!';
        });
        // Login has persisted the session. /home runs RestoreGate, and
        // MainTabsScreen already refreshes the profile on its first frame.
        context.go('/home');
      },
      onFailure: (error) async {
        if (!mounted || !context.mounted) return;
        final cancelled = error.toLowerCase().contains('cancel');
        setState(() {
          _passkeyTask = 'passkey_failed';
          _passkeyMessage = cancelled ? 'Sign-in cancelled' : 'Passkey sign-in failed';
        });
        await Future.delayed(const Duration(milliseconds: 1100));
        if (!mounted || !context.mounted) return;
        setState(() {
          _showPasskeyOverlay = false;
          _passkeyLoading = false;
        });
        if (!cancelled) {
          final lower = error.toLowerCase();
          final noPasskey = lower.contains('no credential') ||
              lower.contains('no passkey') ||
              lower.contains('not found');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                noPasskey
                    ? 'No passkey found on this device. Tap Get started to sign in with email and password.'
                    : error,
              ),
              backgroundColor: const Color(0xFF1E1E22),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    _pipController.setPalette('white');

    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28.0),
              child: Column(
                children: [
                  // 1. Proportional top breathing room
                  const Spacer(flex: 2),

                  // 2. Pip Mascot in Apple Ceramic (Responsive to screen size, 225 on 360x780 S23)
                  Builder(
                    builder: (context) {
                      final screenSize = MediaQuery.sizeOf(context);
                      final scale = (screenSize.width / 360.0)
                          .clamp(0.0, screenSize.height / 780.0);
                      final pipSize = (225.0 * scale).clamp(150.0, 280.0);
                      return Pip(
                        controller: _pipController,
                        palette: 'white',
                        size: pipSize,
                      );
                    },
                  ),

                  // 3. Elastic 3D Staggered Flip-Up Headline (Syne - snug under Pip)
                  Transform.translate(
                    offset: const Offset(0, -14),
                    child: _ElasticStaggeredFlipText(
                      style: GoogleFonts.syne(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.3,
                        height: 1.2,
                      ),
                    ),
                  ),

                  // 4. Proportional middle breathing room
                  const Spacer(flex: 3),

                  // 5. AUTH-03 Primary Actions (Get started + Sign in with passkey)
                  Consumer(
                    builder: (context, ref, _) {
                      return Column(
                        children: [
                          AuthPrimaryButton(
                            label: 'Get started',
                            onPressed: _passkeyLoading
                                ? null
                                : () => context.push('/email-entry'),
                          ),
                          const SizedBox(height: 12),
                          AuthSecondaryButton(
                            label: 'Sign in with passkey',
                            filled: true,
                            icon: LucideIcons.keyRound,
                            onPressed: _passkeyLoading
                                ? null
                                : () => _signInWithPasskey(ref),
                          ),
                        ],
                      );
                    },
                  ),

                  const SizedBox(height: 10),

              // 8. Terms & Privacy Footnote
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12.0),
                child: RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF8E8E93),
                      height: 1.35,
                    ),
                    children: [
                      const TextSpan(text: 'By continuing, you agree to our '),
                      TextSpan(
                        text: 'Terms',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                        recognizer: TapGestureRecognizer()
                          ..onTap = () => _showLegalSheet(
                                'Terms of Service',
                                termsSummary,
                              ),
                      ),
                      const TextSpan(text: ', '),
                      TextSpan(
                        text: 'Privacy Policy',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                        recognizer: TapGestureRecognizer()
                          ..onTap = () => _showLegalSheet(
                                'Privacy Policy',
                                privacySummary,
                              ),
                      ),
                      const TextSpan(text: ' and '),
                      TextSpan(
                        text: 'Cookie Use',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                        recognizer: TapGestureRecognizer()
                          ..onTap = () => _showLegalSheet(
                                'Cookie & Local Storage Use',
                                'Sayso stores encrypted session tokens and cached message history locally on your device so you stay signed in and can read chats offline.',
                              ),
                      ),
                      const TextSpan(text: '.'),
                    ],
                  ),
                ),
              ),

              // 9. Slightly reduced bottom cushion
              const Spacer(flex: 2),
            ],
          ),
        ),
      ),
          if (_showPasskeyOverlay)
            PipPasskeyLoader(
              message: _passkeyMessage,
              task: _passkeyTask,
            ),
        ],
      ),
    );
  }
}

class _ElasticStaggeredFlipText extends StatefulWidget {
  final TextStyle style;

  const _ElasticStaggeredFlipText({
    required this.style,
  });

  @override
  State<_ElasticStaggeredFlipText> createState() => _ElasticStaggeredFlipTextState();
}

class _ElasticStaggeredFlipTextState extends State<_ElasticStaggeredFlipText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static const List<String> _line1 = ['Talk', 'freely,'];
  static const List<String> _line2 = ['stay', 'private'];
  static const Duration _duration = Duration(milliseconds: 1400);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _duration,
    );

    // Plays entrance flip once, then stays frozen
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildWord(String word, int index) {
    final start = (index * 0.12).clamp(0.0, 0.6);
    final end = (start + 0.42).clamp(0.0, 1.0);

    final animation = CurvedAnimation(
      parent: _controller,
      curve: Interval(start, end, curve: Curves.easeOutBack),
    );

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final val = animation.value;
        final slideY = (1.0 - val) * 26.0;
        final rotateAngle = (1.0 - val) * (pi / 2.5);
        final opacity = val.clamp(0.0, 1.0);

        return Transform(
          alignment: Alignment.bottomCenter,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.002)
            ..setTranslationRaw(0.0, slideY, 0.0)
            ..rotateX(rotateAngle),
          child: Opacity(
            opacity: opacity,
            child: Text(
              word,
              style: widget.style,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildWord(_line1[0], 0),
            const SizedBox(width: 8),
            _buildWord(_line1[1], 1),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildWord(_line2[0], 2),
            const SizedBox(width: 8),
            _buildWord(_line2[1], 3),
          ],
        ),
      ],
    );
  }
}
