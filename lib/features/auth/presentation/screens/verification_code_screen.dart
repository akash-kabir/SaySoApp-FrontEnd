import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../data/email_auth_service.dart';
import 'phone_enrollment_screen.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';
import '../widgets/verification_code_input.dart';

enum VerificationCodePurpose {
  signupEmail,
  loginSms,
  forgotPasswordEmail,
  forgotPasswordSms,
}

class VerificationCodeScreen extends StatefulWidget {
  final VerificationCodePurpose purpose;
  final String flowId;
  final String email;
  final String challenge;
  final String resetId;
  final bool firebaseRequired;
  final String maskedPhone;
  final int resendAfterSeconds;

  const VerificationCodeScreen({
    super.key,
    required this.purpose,
    this.flowId = '',
    this.email = '',
    this.challenge = '',
    this.resetId = '',
    this.firebaseRequired = false,
    this.maskedPhone = '',
    this.resendAfterSeconds = 60,
  });

  @override
  State<VerificationCodeScreen> createState() => _VerificationCodeScreenState();
}

class _VerificationCodeScreenState extends State<VerificationCodeScreen> {
  final _codeController = TextEditingController();
  final _recoveryController = TextEditingController();
  bool _submitting = false;
  bool _resending = false;
  late String _resetId = widget.resetId;
  late bool _firebaseRequired = widget.firebaseRequired;
  bool _useRecoveryCode = false;
  String? _error;

  @override
  void dispose() {
    _codeController.dispose();
    _recoveryController.dispose();
    super.dispose();
  }

  bool get _supportsRecoveryFallback =>
      widget.purpose == VerificationCodePurpose.loginSms ||
      widget.purpose == VerificationCodePurpose.forgotPasswordSms;

  String get _title {
    switch (widget.purpose) {
      case VerificationCodePurpose.signupEmail:
      case VerificationCodePurpose.forgotPasswordEmail:
        return 'Check your email';
      case VerificationCodePurpose.loginSms:
      case VerificationCodePurpose.forgotPasswordSms:
        return _useRecoveryCode ? 'Enter recovery code' : 'Enter SMS code';
    }
  }

  String get _subtitle {
    switch (widget.purpose) {
      case VerificationCodePurpose.signupEmail:
      case VerificationCodePurpose.forgotPasswordEmail:
        return 'We sent a 6-digit code to ${widget.email}.';
      case VerificationCodePurpose.loginSms:
      case VerificationCodePurpose.forgotPasswordSms:
        return _useRecoveryCode
            ? 'Enter one of your single-use emergency recovery codes.'
            : 'We sent a 6-digit code to ${widget.maskedPhone}.';
    }
  }

  Future<void> _submit({String? firebaseToken}) async {
    if (_submitting || _resending) return;
    final code = _codeController.text.trim();
    final rec = _recoveryController.text.trim();

    if (_useRecoveryCode) {
      if (rec.length < 16) {
        setState(() => _error = 'Enter your full emergency recovery code.');
        return;
      }
    } else if (firebaseToken == null && code.length != 6) {
      setState(() => _error = 'Enter all 6 digits.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      switch (widget.purpose) {
        case VerificationCodePurpose.signupEmail:
          await EmailAuthService.signupVerifyEmailOtp(
            flowId: widget.flowId,
            code: code,
          );
          if (!mounted) return;
          context.push(
            '/username',
            extra: {'flowId': widget.flowId, 'email': widget.email},
          );
          break;

        case VerificationCodePurpose.loginSms:
          await EmailAuthService.verifyLoginSms(
            challenge: widget.challenge,
            code: _useRecoveryCode ? null : code,
            recoveryCode: _useRecoveryCode ? rec : null,
            firebaseToken: firebaseToken,
          );
          if (!mounted) return;
          context.go('/home');
          break;

        case VerificationCodePurpose.forgotPasswordEmail:
          final res = await EmailAuthService.forgotPasswordVerify(
            resetId: _resetId,
            code: code,
          );
          if (!mounted) return;
          if (res.smsRequired) {
            context.pushReplacement(
              '/verify-code',
              extra: {
                'purpose': VerificationCodePurpose.forgotPasswordSms,
                'resetId': _resetId,
                'email': widget.email,
                'maskedPhone': res.maskedPhone ?? '',
                'firebaseRequired': res.firebaseRequired,
                'resendAfterSeconds': 60,
              },
            );
            return;
          }
          context.pushReplacement(
            '/reset-password',
            extra: {'resetId': _resetId, 'email': widget.email},
          );
          break;

        case VerificationCodePurpose.forgotPasswordSms:
          final verified = await EmailAuthService.forgotPasswordVerify(
            resetId: _resetId,
            smsCode: _useRecoveryCode ? null : code,
            recoveryCode: _useRecoveryCode ? rec : null,
            firebaseToken: firebaseToken,
          );
          if (!mounted) return;
          if (!verified.readyForReset) {
            throw Exception('Verify your phone to continue.');
          }
          context.pushReplacement(
            '/reset-password',
            extra: {'resetId': _resetId, 'email': widget.email},
          );
          break;
      }
    } on SignInCancelled {
      if (mounted) context.pop();
    } catch (e) {
      if (!mounted) return;
      if (firebaseToken != null) {
        setState(() => _submitting = false);
        rethrow;
      }
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<int?> _handleResend() async {
    if (_submitting || _resending) return 0;
    setState(() {
      _error = null;
      _resending = true;
    });
    try {
      switch (widget.purpose) {
        case VerificationCodePurpose.signupEmail:
          return await EmailAuthService.signupResendEmailOtp(widget.flowId);
        case VerificationCodePurpose.loginSms:
          return await EmailAuthService.resendLoginSms(widget.challenge);
        case VerificationCodePurpose.forgotPasswordEmail:
          final res = await EmailAuthService.forgotPasswordStart(widget.email);
          _resetId = res.resetId;
          return res.resendAfterSeconds;
        case VerificationCodePurpose.forgotPasswordSms:
          final res = await EmailAuthService.forgotPasswordVerify(
            resetId: _resetId,
            resendSms: true,
          );
          if (!res.smsRequired) {
            throw Exception('Please restart password reset.');
          }
          _firebaseRequired = res.firebaseRequired;
          return 60;
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
      return 0;
    } finally {
      if (mounted) {
        _codeController.clear();
        setState(() => _resending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_supportsRecoveryFallback && _firebaseRequired && !_useRecoveryCode) {
      return PhoneEnrollmentScreen(
        maskedPhone: widget.maskedPhone,
        verifyExisting: (token) => _submit(firebaseToken: token),
        useRecoveryCode: () => setState(() {
          _useRecoveryCode = true;
          _error = null;
        }),
      );
    }
    return AuthScaffold(
      title: _title,
      subtitle: _subtitle,
      canPop: !_submitting,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_useRecoveryCode) ...[
            VerificationCodeInput(
              controller: _codeController,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onCompleted: (_) => _submit(),
            ),
            const SizedBox(height: 18),
            ResendTimer(
              initialSeconds: widget.resendAfterSeconds,
              onResend: _handleResend,
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF161518),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF2C2C2E)),
              ),
              child: TextField(
                controller: _recoveryController,
                autofocus: false,
                textCapitalization: TextCapitalization.characters,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: Colors.white,
                  fontSize: 15,
                ),
                cursorColor: const Color(0xFF007AFF),
                decoration: const InputDecoration(
                  hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX',
                  hintStyle: TextStyle(color: Color(0xFF48484A), fontSize: 13),
                  border: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
          ],
          if (_supportsRecoveryFallback) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _submitting || _resending
                  ? null
                  : () => setState(() {
                      _useRecoveryCode = !_useRecoveryCode;
                      _error = null;
                    }),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              child: Text(
                _useRecoveryCode
                    ? 'Use SMS verification code instead'
                    : 'Lost phone? Use emergency recovery code',
                style: const TextStyle(
                  color: Color(0xFF8E8E93),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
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
        label: 'Verify',
        isLoading: _submitting,
        onPressed: _resending ? null : _submit,
      ),
    );
  }
}
