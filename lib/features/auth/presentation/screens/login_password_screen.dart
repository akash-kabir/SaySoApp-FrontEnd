import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../data/email_auth_service.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';
import '../widgets/password_input.dart';
import 'verification_code_screen.dart';

class LoginPasswordScreen extends StatefulWidget {
  final String flowId;
  final String email;

  const LoginPasswordScreen({
    super.key,
    required this.flowId,
    required this.email,
  });

  @override
  State<LoginPasswordScreen> createState() => _LoginPasswordScreenState();
}

class _LoginPasswordScreenState extends State<LoginPasswordScreen> {
  final _passwordController = TextEditingController();
  bool _submitting = false;
  bool _usedFlow = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _passwordController.addListener(() {
      if (mounted) {
        setState(() {
          if (_error != null) _error = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _onContinue() async {
    if (_submitting || _passwordController.text.isEmpty) return;
    FocusScope.of(context).unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      // A successful password consumes the flow even if the next factor is cancelled.
      final flow = _usedFlow ? null : widget.flowId;
      _usedFlow = true;
      final res = await EmailAuthService.loginWithPassword(
        flowId: flow,
        email: widget.email,
        password: _passwordController.text,
      );
      if (!mounted) return;
      _passwordController.clear();
      setState(() => _submitting = false);

      if (res.smsRequired) {
        context.push(
          '/verify-code',
          extra: {
            'purpose': VerificationCodePurpose.loginSms,
            'challenge': res.challenge ?? '',
            'firebaseRequired': res.firebaseRequired,
            'maskedPhone': res.maskedPhone ?? '',
            'resendAfterSeconds': res.resendAfterSeconds,
          },
        );
        return;
      }

      context.go('/home');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canContinue = _passwordController.text.isNotEmpty;

    return AuthScaffold(
      title: 'Enter your password',
      canPop: !_submitting,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF8E8E93),
                    fontSize: 15,
                  ),
                ),
              ),
              TextButton(
                onPressed: _submitting ? null : () => context.pop(),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text(
                  'Change email',
                  style: TextStyle(
                    color: Color(0xFF007AFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          PasswordInput(
            controller: _passwordController,
            hintText: 'Password',
            onSubmitted: (_) {
              if (canContinue) _onContinue();
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(
                  LucideIcons.circleAlert,
                  size: 16,
                  color: Color(0xFFFF453A),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: Color(0xFFFF453A),
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          TextButton(
            onPressed: _submitting
                ? null
                : () => context.push('/forgot-password', extra: widget.email),
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            child: const Text(
              'Forgot password?',
              style: TextStyle(
                color: Color(0xFF007AFF),
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      bottom: AuthPrimaryButton(
        label: 'Continue',
        isLoading: _submitting,
        onPressed: canContinue ? _onContinue : null,
      ),
    );
  }
}
