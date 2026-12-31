import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../data/email_auth_service.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';
import '../widgets/password_input.dart';

class ResetPasswordScreen extends StatefulWidget {
  final String resetId;
  final String email;

  const ResetPasswordScreen({
    super.key,
    required this.resetId,
    required this.email,
  });

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _passwordController = TextEditingController();
  bool _submitting = false;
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

  bool get _valid =>
      _passwordController.text.isNotEmpty &&
      PasswordRules.validate(_passwordController.text) == null;

  Future<void> _confirmReset() async {
    if (_submitting || !_valid) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await EmailAuthService.forgotPasswordReset(
        resetId: widget.resetId,
        newPassword: _passwordController.text,
      );
      if (!mounted) return;
      _passwordController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password reset. Sign in with your new password.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      context.go('/email-entry', extra: widget.email);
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
    final len = _passwordController.text.runes.length;
    final policyErr = _passwordController.text.isEmpty
        ? null
        : PasswordRules.validate(_passwordController.text);

    return AuthScaffold(
      title: 'Create a new\npassword',
      subtitle:
          'Choose a new passphrase of at least ${PasswordRules.minLength} characters. Previous sessions will be signed out.',
      canPop: !_submitting,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PasswordInput(
            controller: _passwordController,
            isNewPassword: true,
            hintText: 'New passphrase',
            onSubmitted: (_) {
              if (_valid) _confirmReset();
            },
          ),
          const SizedBox(height: 12),
          Text(
            policyErr ??
                (len >= PasswordRules.minLength
                    ? 'Strong length ($len characters)'
                    : '$len / ${PasswordRules.minLength} characters'),
            style: TextStyle(
              fontSize: 13,
              color: policyErr != null
                  ? const Color(0xFFFF9F0A)
                  : (len >= PasswordRules.minLength
                      ? const Color(0xFF30D158)
                      : const Color(0xFF8E8E93)),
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
        label: 'Confirm password reset',
        isLoading: _submitting,
        onPressed: _valid ? _confirmReset : null,
      ),
    );
  }
}
