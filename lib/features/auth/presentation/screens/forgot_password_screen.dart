import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../data/email_auth_service.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';
import 'verification_code_screen.dart';

class ForgotPasswordScreen extends StatefulWidget {
  final String initialEmail;

  const ForgotPasswordScreen({super.key, this.initialEmail = ''});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final TextEditingController _emailController;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail);
    _emailController.addListener(() {
      if (mounted) {
        setState(() {
          if (_error != null) _error = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _sendResetCode() async {
    if (_submitting) return;
    final norm = EmailRules.normalize(_emailController.text);
    final err = EmailRules.validate(norm);
    if (err != null) {
      setState(() => _error = err);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final res = await EmailAuthService.forgotPasswordStart(norm);
      if (!mounted) return;
      setState(() => _submitting = false);
      context.push(
        '/verify-code',
        extra: {
          'purpose': VerificationCodePurpose.forgotPasswordEmail,
          'resetId': res.resetId,
          'email': norm,
          'resendAfterSeconds': res.resendAfterSeconds,
        },
      );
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
    final valid = EmailRules.validate(_emailController.text) == null;
    return AuthScaffold(
      title: 'Reset your\npassword',
      subtitle:
          'We will send a 6-digit verification code to your email address. Resetting your password does not replace your encrypted chat backup password.',
      canPop: !_submitting,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _emailController,
            autofocus: false,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontSize: 22, color: Colors.white),
            cursorColor: const Color(0xFF007AFF),
            decoration: const InputDecoration(
              hintText: 'you@example.com',
              hintStyle: TextStyle(fontSize: 22, color: Color(0xFF48484A)),
              border: InputBorder.none,
              filled: false,
              contentPadding: EdgeInsets.zero,
            ),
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
        ],
      ),
      bottom: AuthPrimaryButton(
        label: 'Send reset code',
        isLoading: _submitting,
        onPressed: valid ? _sendResetCode : null,
      ),
    );
  }
}
