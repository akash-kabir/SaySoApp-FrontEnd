import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../data/email_auth_service.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';
import '../widgets/password_input.dart';
import '../widgets/pip_passkey_loader.dart';
import 'verification_code_screen.dart';

class CreatePasswordScreen extends StatefulWidget {
  final String flowId;
  final String email;

  const CreatePasswordScreen({
    super.key,
    required this.flowId,
    required this.email,
  });

  @override
  State<CreatePasswordScreen> createState() => _CreatePasswordScreenState();
}

class _CreatePasswordScreenState extends State<CreatePasswordScreen> {
  final _passwordController = TextEditingController();
  bool _submitting = false;
  bool _showPipOverlay = false;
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

  bool get _canContinue =>
      _passwordController.text.isNotEmpty &&
      PasswordRules.validate(_passwordController.text) == null;

  Future<void> _onContinue() async {
    if (_submitting) return;
    final pw = _passwordController.text;
    final err = PasswordRules.validate(pw);
    if (err != null) {
      setState(() => _error = err);
      return;
    }

    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod('TextInput.hide');
    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    setState(() {
      _submitting = true;
      _showPipOverlay = true;
      _error = null;
    });

    try {
      final cooldown = await EmailAuthService.signupSetPassword(
        flowId: widget.flowId,
        password: pw,
      );
      if (!mounted) return;
      // Clear controller text from memory before navigating.
      _passwordController.clear();

      await context.push(
        '/verify-code',
        extra: {
          'purpose': VerificationCodePurpose.signupEmail,
          'flowId': widget.flowId,
          'email': widget.email,
          'resendAfterSeconds': cooldown,
        },
      );
      if (mounted) {
        setState(() {
          _submitting = false;
          _showPipOverlay = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _showPipOverlay = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pw = _passwordController.text;
    final strength = PasswordStrength.evaluate(pw);

    Color strengthColor;
    if (pw.isEmpty) {
      strengthColor = const Color(0xFF2C2C2E);
    } else if (strength.score <= 2) {
      strengthColor = const Color(0xFFFF453A); // Red
    } else if (strength.score == 3) {
      strengthColor = const Color(0xFFFF9F0A); // Orange
    } else if (strength.score == 4) {
      strengthColor = const Color(0xFFFFD60A); // Yellow
    } else {
      strengthColor = const Color(0xFF30D158); // Green
    }

    return AuthScaffold(
      title: 'Create a password',
      subtitle: 'Use at least 8 characters with uppercase, lowercase, a number, and a symbol.',
      canPop: !_submitting && !_showPipOverlay,
      overlay: _showPipOverlay
          ? const PipPasskeyLoader(
              message: 'Sending code...',
              task: 'code_sending',
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PasswordInput(
            controller: _passwordController,
            isNewPassword: true,
            hintText: 'Enter password',
            onSubmitted: (_) {
              if (_canContinue) _onContinue();
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(5, (i) {
              final active = pw.isNotEmpty && i < strength.score;
              return Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  height: 4,
                  margin: EdgeInsets.only(right: i < 4 ? 6 : 0),
                  decoration: BoxDecoration(
                    color: active ? strengthColor : const Color(0xFF2C2C2E),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              );
            }),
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
        label: 'Continue',
        isLoading: _submitting,
        onPressed: _canContinue ? _onContinue : null,
      ),
    );
  }
}
