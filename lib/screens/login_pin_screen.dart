import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme/app_dimensions.dart';
import '../core/theme/app_palette.dart';
import '../core/theme/app_typography.dart';
import '../core/theme/screen_theme.dart';

enum _LoginPinStep {
  entry,
  requestRecoveryCode,
  resetWithCode,
}

enum _BannerTone {
  error,
  info,
  cooldown,
}

/// Full-screen dark login PIN verification and email-code recovery flow.
///
/// Supports 4–8 digit numeric PIN entry via [submit] (`submit(pin, null)`), and
/// optional email-code PIN reset when [canRecover] is enabled via [sendCode]
/// followed by `submit(newPin, code)`.
///
/// Pops with `true` when [submit] succeeds, or `false`/`null` when cancelled.
/// Never logs secrets or performs network calls directly.
class LoginPinScreen extends StatefulWidget {
  final Future<bool> Function(String pin, String? code) submit;
  final Future<bool> Function() sendCode;
  final bool canRecover;

  const LoginPinScreen({
    super.key,
    required this.submit,
    required this.sendCode,
    required this.canRecover,
  });

  @override
  State<LoginPinScreen> createState() => _LoginPinScreenState();
}

class _LoginPinScreenState extends State<LoginPinScreen> {
  static const Color _cardSurface = Color(0xFF161618);
  static const int _minEntryPinLength = 4;
  static const int _maxEntryPinLength = 8;
  static const int _recoveryCodeLength = 6;
  static const int _newPinLength = 6;
  static const int _maxFailedAttemptsBeforeCooldown = 3;
  static const int _submitCooldownDurationSeconds = 30;
  static const int _resendCooldownDurationSeconds = 60;

  static final RegExp _entryPinPattern = RegExp(r'^\d{4,8}$');
  static final RegExp _sixDigitPattern = RegExp(r'^\d{6}$');

  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _newPinController = TextEditingController();
  final TextEditingController _confirmPinController = TextEditingController();

  _LoginPinStep _step = _LoginPinStep.entry;
  bool _isSubmitting = false;
  bool _isSendingCode = false;
  bool _isCompleted = false;

  bool _obscurePin = true;
  bool _obscureNewPin = true;
  bool _obscureConfirmPin = true;

  int _failedAttempts = 0;
  int _submitCooldownSeconds = 0;
  int _resendCooldownSeconds = 0;

  Timer? _submitCooldownTimer;
  Timer? _resendCooldownTimer;

  String? _bannerMessage;
  _BannerTone _bannerTone = _BannerTone.error;

  bool get _isBusy => _isSubmitting || _isSendingCode;
  bool get _isSubmitCoolingDown => _submitCooldownSeconds > 0;
  bool get _isResendCoolingDown => _resendCooldownSeconds > 0;

  @override
  void didUpdateWidget(covariant LoginPinScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.canRecover && _step != _LoginPinStep.entry) {
      _clearRecoveryFields();
      _step = _LoginPinStep.entry;
      _bannerMessage = null;
    }
  }

  @override
  void dispose() {
    _submitCooldownTimer?.cancel();
    _resendCooldownTimer?.cancel();
    _clearAllSecretFields();
    _pinController.dispose();
    _codeController.dispose();
    _newPinController.dispose();
    _confirmPinController.dispose();
    super.dispose();
  }

  void _clearAllSecretFields() {
    _pinController.clear();
    _clearRecoveryFields();
  }

  void _clearRecoveryFields() {
    _codeController.clear();
    _newPinController.clear();
    _confirmPinController.clear();
  }

  void _setBanner(String? message, {_BannerTone tone = _BannerTone.error}) {
    _bannerMessage = message;
    _bannerTone = tone;
  }

  void _startSubmitCooldown() {
    _submitCooldownTimer?.cancel();
    _submitCooldownSeconds = _submitCooldownDurationSeconds;
    _submitCooldownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          if (_submitCooldownSeconds <= 1) {
            _submitCooldownSeconds = 0;
            timer.cancel();
            if (_bannerTone == _BannerTone.cooldown) {
              _bannerMessage = null;
            }
          } else {
            _submitCooldownSeconds--;
          }
        });
      },
    );
  }

  void _startResendCooldown() {
    _resendCooldownTimer?.cancel();
    _resendCooldownSeconds = _resendCooldownDurationSeconds;
    _resendCooldownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          if (_resendCooldownSeconds <= 1) {
            _resendCooldownSeconds = 0;
            timer.cancel();
          } else {
            _resendCooldownSeconds--;
          }
        });
      },
    );
  }

  void _handleCancel() {
    if (_isBusy || _isCompleted) return;
    _clearAllSecretFields();
    Navigator.of(context).pop(false);
  }

  void _openRecoveryFlow() {
    if (!widget.canRecover || _isBusy || _isCompleted) return;
    setState(() {
      _pinController.clear();
      _clearRecoveryFields();
      _step = _LoginPinStep.requestRecoveryCode;
      if (!_isSubmitCoolingDown) {
        _bannerMessage = null;
      }
    });
  }

  void _returnToPinEntry() {
    if (_isBusy || _isCompleted) return;
    setState(() {
      _clearRecoveryFields();
      _step = _LoginPinStep.entry;
      if (!_isSubmitCoolingDown) {
        _bannerMessage = null;
      }
    });
  }

  void _recordFailedSubmission(String fallbackMessage) {
    _failedAttempts++;
    if (_failedAttempts >= _maxFailedAttemptsBeforeCooldown) {
      _failedAttempts = 0;
      _startSubmitCooldown();
      _setBanner(
        'Too many failed attempts. Please wait before trying again.',
        tone: _BannerTone.cooldown,
      );
    } else {
      _setBanner(fallbackMessage, tone: _BannerTone.error);
    }
  }

  Future<void> _handlePinSubmit() async {
    if (_isBusy || _isCompleted || _isSubmitCoolingDown) return;

    final pin = _pinController.text.trim();
    if (!_entryPinPattern.hasMatch(pin)) {
      setState(() {
        _setBanner(
          'Enter a $_minEntryPinLength to $_maxEntryPinLength digit numeric PIN.',
          tone: _BannerTone.error,
        );
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _bannerMessage = null;
    });

    try {
      final ok = await widget.submit(pin, null);
      if (!mounted) return;

      if (ok) {
        _submitCooldownTimer?.cancel();
        _resendCooldownTimer?.cancel();
        _clearAllSecretFields();
        setState(() {
          _isSubmitting = false;
          _isCompleted = true;
        });
        Navigator.of(context).pop(true);
      } else {
        _pinController.clear();
        setState(() {
          _isSubmitting = false;
          _recordFailedSubmission('Incorrect PIN. Please try again.');
        });
      }
    } catch (_) {
      if (!mounted) return;
      _pinController.clear();
      setState(() {
        _isSubmitting = false;
        _recordFailedSubmission('Verification failed. Please try again.');
      });
    }
  }

  Future<void> _handleSendCode({required bool isResend}) async {
    if (!widget.canRecover ||
        _isBusy ||
        _isCompleted ||
        _isResendCoolingDown) {
      return;
    }

    setState(() {
      _isSendingCode = true;
      if (!_isSubmitCoolingDown) {
        _bannerMessage = null;
      }
    });

    try {
      final sent = await widget.sendCode();
      if (!mounted) return;

      if (sent) {
        setState(() {
          _isSendingCode = false;
          _step = _LoginPinStep.resetWithCode;
          _startResendCooldown();
          _setBanner(
            isResend
                ? 'A new 6-digit recovery code was sent to your email.'
                : 'A 6-digit recovery code was sent to your email.',
            tone: _BannerTone.info,
          );
        });
      } else {
        setState(() {
          _isSendingCode = false;
          _setBanner(
            'Could not send recovery code. Please try again.',
            tone: _BannerTone.error,
          );
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSendingCode = false;
        _setBanner(
          'Unable to send recovery code right now. Please try again.',
          tone: _BannerTone.error,
        );
      });
    }
  }

  Future<void> _handleRecoverySubmit() async {
    if (!widget.canRecover ||
        _isBusy ||
        _isCompleted ||
        _isSubmitCoolingDown) {
      return;
    }

    final code = _codeController.text.trim();
    final newPin = _newPinController.text.trim();
    final confirmPin = _confirmPinController.text.trim();

    if (!_sixDigitPattern.hasMatch(code)) {
      setState(() {
        _setBanner(
          'Enter the $_recoveryCodeLength-digit email recovery code.',
          tone: _BannerTone.error,
        );
      });
      return;
    }

    if (!_sixDigitPattern.hasMatch(newPin)) {
      setState(() {
        _setBanner(
          'New PIN must be exactly $_newPinLength numeric digits.',
          tone: _BannerTone.error,
        );
      });
      return;
    }

    if (confirmPin != newPin) {
      setState(() {
        _setBanner(
          'PIN confirmation does not match.',
          tone: _BannerTone.error,
        );
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _bannerMessage = null;
    });

    try {
      final ok = await widget.submit(newPin, code);
      if (!mounted) return;

      if (ok) {
        _submitCooldownTimer?.cancel();
        _resendCooldownTimer?.cancel();
        _clearAllSecretFields();
        setState(() {
          _isSubmitting = false;
          _isCompleted = true;
        });
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _isSubmitting = false;
          _recordFailedSubmission(
            'Invalid recovery code or PIN reset failed. Please try again.',
          );
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _recordFailedSubmission(
          'Unable to reset PIN right now. Please try again.',
        );
      });
    }
  }

  String get _badgeLabel {
    switch (_step) {
      case _LoginPinStep.entry:
        return 'Two-Step Verification';
      case _LoginPinStep.requestRecoveryCode:
      case _LoginPinStep.resetWithCode:
        return 'PIN Recovery';
    }
  }

  String get _title {
    switch (_step) {
      case _LoginPinStep.entry:
        return 'Enter Login PIN';
      case _LoginPinStep.requestRecoveryCode:
        return 'Forgot PIN';
      case _LoginPinStep.resetWithCode:
        return 'Reset Your PIN';
    }
  }

  String get _subtitle {
    switch (_step) {
      case _LoginPinStep.entry:
        return 'Enter your 4 to 8 digit PIN to complete sign-in.';
      case _LoginPinStep.requestRecoveryCode:
        return 'Request a 6-digit verification code to your recovery email to set a new 6-digit PIN.';
      case _LoginPinStep.resetWithCode:
        return 'Enter the 6-digit email code and choose a new 6-digit PIN.';
    }
  }

  String? get _effectiveBannerMessage {
    if (_isSubmitCoolingDown) {
      return 'Too many failed attempts. Try again in ${_submitCooldownSeconds}s.';
    }
    return _bannerMessage;
  }

  _BannerTone get _effectiveBannerTone {
    if (_isSubmitCoolingDown) {
      return _BannerTone.cooldown;
    }
    return _bannerTone;
  }

  Color get _emblemAccentColor {
    if (_isSubmitCoolingDown ||
        (_bannerMessage != null && _bannerTone == _BannerTone.error)) {
      return AppPalette.error;
    }
    if (_bannerMessage != null && _bannerTone == _BannerTone.info) {
      return AppPalette.success;
    }
    return AppPalette.primary;
  }

  IconData get _emblemIcon {
    switch (_step) {
      case _LoginPinStep.entry:
        return LucideIcons.lock;
      case _LoginPinStep.requestRecoveryCode:
        return LucideIcons.mail;
      case _LoginPinStep.resetWithCode:
        return LucideIcons.keyRound;
    }
  }

  InputDecoration _fieldDecoration({
    required String label,
    required String hint,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: AppTypography.bodySmall.copyWith(
        color: AppPalette.textSecondary,
      ),
      floatingLabelStyle: AppTypography.bodySmall.copyWith(
        color: AppPalette.primaryLight,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: AppTypography.bodyMedium.copyWith(
        color: AppPalette.textTertiary,
      ),
      filled: true,
      fillColor: AppPalette.surfaceSecondary,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.spaceLg,
        vertical: AppDimensions.spaceMd + 2,
      ),
      border: OutlineInputBorder(
        borderRadius: AppDimensions.borderRadiusMedium,
        borderSide: const BorderSide(color: AppPalette.borderSubtle, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppDimensions.borderRadiusMedium,
        borderSide: const BorderSide(color: AppPalette.borderSubtle, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppDimensions.borderRadiusMedium,
        borderSide: const BorderSide(color: AppPalette.primary, width: 1.5),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: AppDimensions.borderRadiusMedium,
        borderSide: const BorderSide(color: AppPalette.borderSubtle, width: 1),
      ),
      suffixIcon: suffixIcon,
    );
  }

  ButtonStyle get _primaryButtonStyle {
    return ElevatedButton.styleFrom(
      backgroundColor: AppPalette.primary,
      foregroundColor: Colors.white,
      disabledBackgroundColor: AppPalette.surfaceTertiary,
      disabledForegroundColor: AppPalette.textSecondary,
      elevation: 0,
      padding: const EdgeInsets.symmetric(horizontal: AppDimensions.spaceLg),
      shape: RoundedRectangleBorder(
        borderRadius: AppDimensions.borderRadiusButton,
      ),
      textStyle: AppTypography.button.copyWith(fontSize: 15.5),
    );
  }

  Widget _buildPrimaryButton({
    required Key key,
    required String label,
    required bool isLoading,
    required VoidCallback? onPressed,
    IconData? icon,
  }) {
    return SizedBox(
      width: double.infinity,
      height: AppDimensions.buttonHeight,
      child: ElevatedButton(
        key: key,
        onPressed: onPressed,
        style: _primaryButtonStyle,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoading)
              const CupertinoActivityIndicator(
                radius: 9,
                color: AppPalette.textPrimary,
              )
            else if (icon != null)
              Icon(icon, size: AppDimensions.iconSizeSmall),
            if (isLoading || icon != null)
              const SizedBox(width: AppDimensions.spaceSm),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntryForm() {
    final submitLabel = _isSubmitting
        ? 'Verifying...'
        : _isSubmitCoolingDown
            ? 'Try again in ${_submitCooldownSeconds}s'
            : 'Continue';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('login_pin_input'),
          controller: _pinController,
          enabled: !_isBusy && !_isCompleted,
          keyboardType: TextInputType.number,
          obscureText: _obscurePin,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const <String>[],
          textInputAction: TextInputAction.done,
          cursorColor: AppPalette.primary,
          style: AppTypography.bodyLarge.copyWith(
            color: AppPalette.textPrimary,
            letterSpacing: _obscurePin ? 4.0 : 2.0,
          ),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(_maxEntryPinLength),
          ],
          onSubmitted: (_) => _handlePinSubmit(),
          decoration: _fieldDecoration(
            label: 'PIN',
            hint: 'Enter 4–8 digit PIN',
            suffixIcon: IconButton(
              key: const Key('login_pin_toggle_visibility'),
              tooltip: _obscurePin ? 'Show PIN' : 'Hide PIN',
              onPressed: _isBusy
                  ? null
                  : () => setState(() => _obscurePin = !_obscurePin),
              icon: Icon(
                _obscurePin
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
                color: AppPalette.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppDimensions.spaceLg),
        _buildPrimaryButton(
          key: const Key('login_pin_submit_button'),
          label: submitLabel,
          isLoading: _isSubmitting,
          icon: _isSubmitCoolingDown ? Icons.schedule : LucideIcons.keyRound,
          onPressed: (_isBusy || _isCompleted || _isSubmitCoolingDown)
              ? null
              : _handlePinSubmit,
        ),
        if (widget.canRecover) ...[
          const SizedBox(height: AppDimensions.spaceSm),
          TextButton(
            key: const Key('login_pin_forgot_button'),
            onPressed: (_isBusy || _isCompleted) ? null : _openRecoveryFlow,
            style: TextButton.styleFrom(
              foregroundColor: AppPalette.primaryLight,
              disabledForegroundColor: AppPalette.textDisabled,
            ),
            child: const Text('Forgot PIN?'),
          ),
        ],
      ],
    );
  }

  Widget _buildRequestRecoveryForm() {
    final sendLabel = _isSendingCode
        ? 'Sending code...'
        : _isResendCoolingDown
            ? 'Wait ${_resendCooldownSeconds}s'
            : 'Send recovery code';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPrimaryButton(
          key: const Key('login_pin_send_code_button'),
          label: sendLabel,
          isLoading: _isSendingCode,
          icon: _isResendCoolingDown ? Icons.schedule : LucideIcons.mail,
          onPressed: (_isBusy || _isCompleted || _isResendCoolingDown)
              ? null
              : () => _handleSendCode(isResend: false),
        ),
        const SizedBox(height: AppDimensions.spaceSm),
        TextButton(
          key: const Key('login_pin_back_to_entry_button'),
          onPressed: (_isBusy || _isCompleted) ? null : _returnToPinEntry,
          style: TextButton.styleFrom(
            foregroundColor: AppPalette.textSecondary,
            disabledForegroundColor: AppPalette.textDisabled,
          ),
          child: const Text('Back to PIN'),
        ),
      ],
    );
  }

  Widget _buildResetWithCodeForm() {
    final submitLabel = _isSubmitting
        ? 'Resetting PIN...'
        : _isSubmitCoolingDown
            ? 'Try again in ${_submitCooldownSeconds}s'
            : 'Reset PIN & Continue';

    final resendLabel = _isSendingCode
        ? 'Sending code...'
        : _isResendCoolingDown
            ? 'Resend code in ${_resendCooldownSeconds}s'
            : 'Resend code';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('login_pin_code_input'),
          controller: _codeController,
          enabled: !_isBusy && !_isCompleted,
          keyboardType: TextInputType.number,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const <String>[],
          textInputAction: TextInputAction.next,
          cursorColor: AppPalette.primary,
          style: AppTypography.bodyLarge.copyWith(
            color: AppPalette.textPrimary,
            letterSpacing: 3.0,
          ),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(_recoveryCodeLength),
          ],
          decoration: _fieldDecoration(
            label: '6-digit email code',
            hint: '000000',
          ),
        ),
        const SizedBox(height: AppDimensions.spaceMd),
        TextField(
          key: const Key('login_pin_new_pin_input'),
          controller: _newPinController,
          enabled: !_isBusy && !_isCompleted,
          keyboardType: TextInputType.number,
          obscureText: _obscureNewPin,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const <String>[],
          textInputAction: TextInputAction.next,
          cursorColor: AppPalette.primary,
          style: AppTypography.bodyLarge.copyWith(
            color: AppPalette.textPrimary,
            letterSpacing: _obscureNewPin ? 4.0 : 2.0,
          ),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(_newPinLength),
          ],
          decoration: _fieldDecoration(
            label: 'New 6-digit PIN',
            hint: 'Enter 6-digit PIN',
            suffixIcon: IconButton(
              key: const Key('login_pin_toggle_new_pin_visibility'),
              tooltip: _obscureNewPin ? 'Show new PIN' : 'Hide new PIN',
              onPressed: _isBusy
                  ? null
                  : () => setState(() => _obscureNewPin = !_obscureNewPin),
              icon: Icon(
                _obscureNewPin
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
                color: AppPalette.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppDimensions.spaceMd),
        TextField(
          key: const Key('login_pin_confirm_pin_input'),
          controller: _confirmPinController,
          enabled: !_isBusy && !_isCompleted,
          keyboardType: TextInputType.number,
          obscureText: _obscureConfirmPin,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const <String>[],
          textInputAction: TextInputAction.done,
          cursorColor: AppPalette.primary,
          style: AppTypography.bodyLarge.copyWith(
            color: AppPalette.textPrimary,
            letterSpacing: _obscureConfirmPin ? 4.0 : 2.0,
          ),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(_newPinLength),
          ],
          onSubmitted: (_) => _handleRecoverySubmit(),
          decoration: _fieldDecoration(
            label: 'Confirm new 6-digit PIN',
            hint: 'Re-enter 6-digit PIN',
            suffixIcon: IconButton(
              key: const Key('login_pin_toggle_confirm_pin_visibility'),
              tooltip:
                  _obscureConfirmPin ? 'Show confirm PIN' : 'Hide confirm PIN',
              onPressed: _isBusy
                  ? null
                  : () => setState(
                        () => _obscureConfirmPin = !_obscureConfirmPin,
                      ),
              icon: Icon(
                _obscureConfirmPin
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
                color: AppPalette.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppDimensions.spaceLg),
        _buildPrimaryButton(
          key: const Key('login_pin_reset_submit_button'),
          label: submitLabel,
          isLoading: _isSubmitting,
          icon: _isSubmitCoolingDown ? Icons.schedule : LucideIcons.keyRound,
          onPressed: (_isBusy || _isCompleted || _isSubmitCoolingDown)
              ? null
              : _handleRecoverySubmit,
        ),
        const SizedBox(height: AppDimensions.spaceSm),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            TextButton(
              key: const Key('login_pin_back_to_entry_button'),
              onPressed: (_isBusy || _isCompleted) ? null : _returnToPinEntry,
              style: TextButton.styleFrom(
                foregroundColor: AppPalette.textSecondary,
                disabledForegroundColor: AppPalette.textDisabled,
              ),
              child: const Text('Back to PIN'),
            ),
            TextButton(
              key: const Key('login_pin_resend_code_button'),
              onPressed: (_isBusy || _isCompleted || _isResendCoolingDown)
                  ? null
                  : () => _handleSendCode(isResend: true),
              style: TextButton.styleFrom(
                foregroundColor: AppPalette.primaryLight,
                disabledForegroundColor: AppPalette.textDisabled,
              ),
              child: Text(resendLabel),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bannerMessage = _effectiveBannerMessage;
    final bannerTone = _effectiveBannerTone;

    return PopScope(
      canPop: !_isBusy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _clearAllSecretFields();
        }
      },
      child: ScreenTheme.auth(
        child: Scaffold(
          backgroundColor: AppPalette.background,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimensions.space2xl,
                    vertical: AppDimensions.spaceLg,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (constraints.maxHeight -
                              (AppDimensions.spaceLg * 2))
                          .clamp(0.0, double.infinity),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            if (_step != _LoginPinStep.entry)
                              IconButton(
                                key: const Key('login_pin_back_button'),
                                tooltip: 'Back to PIN',
                                onPressed: _isBusy ? null : _returnToPinEntry,
                                icon: const Icon(
                                  LucideIcons.arrowLeft,
                                  color: AppPalette.textPrimary,
                                  size: 20,
                                ),
                              )
                            else
                              const SizedBox(width: 48, height: 48),
                            TextButton(
                              key: const Key('login_pin_cancel_button'),
                              onPressed:
                                  (_isBusy || _isCompleted) ? null : _handleCancel,
                              style: TextButton.styleFrom(
                                foregroundColor: AppPalette.textSecondary,
                                disabledForegroundColor: AppPalette.textDisabled,
                              ),
                              child: const Text('Cancel'),
                            ),
                          ],
                        ),
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 400),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _ModeBadge(label: _badgeLabel),
                                const SizedBox(height: AppDimensions.spaceXl),
                                _PinEmblem(
                                  icon: _emblemIcon,
                                  accentColor: _emblemAccentColor,
                                ),
                                const SizedBox(height: AppDimensions.spaceXl),
                                Text(
                                  _title,
                                  textAlign: TextAlign.center,
                                  style: AppTypography.titleMedium,
                                ),
                                const SizedBox(height: AppDimensions.spaceSm),
                                Text(
                                  _subtitle,
                                  textAlign: TextAlign.center,
                                  style: AppTypography.bodyMedium,
                                ),
                                const SizedBox(height: AppDimensions.spaceXl),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(
                                    AppDimensions.spaceXl,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _cardSurface,
                                    borderRadius:
                                        AppDimensions.borderRadiusCard,
                                    border: Border.all(
                                      color: AppPalette.borderSubtle,
                                      width: 1,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (bannerMessage != null) ...[
                                        _StatusBanner(
                                          message: bannerMessage,
                                          tone: bannerTone,
                                        ),
                                        const SizedBox(
                                          height: AppDimensions.spaceLg,
                                        ),
                                      ],
                                      if (_step == _LoginPinStep.entry)
                                        _buildEntryForm()
                                      else if (_step ==
                                          _LoginPinStep.requestRecoveryCode)
                                        _buildRequestRecoveryForm()
                                      else
                                        _buildResetWithCodeForm(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: AppDimensions.spaceLg),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeBadge extends StatelessWidget {
  final String label;

  const _ModeBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.spaceMd,
        vertical: AppDimensions.spaceXs + 2,
      ),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.circular(AppDimensions.radiusCircular),
        border: Border.all(
          color: AppPalette.borderSubtle,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            LucideIcons.shieldCheck,
            size: 14,
            color: AppPalette.primary,
          ),
          const SizedBox(width: AppDimensions.spaceXs + 2),
          Text(
            label,
            style: AppTypography.caption.copyWith(
              color: AppPalette.textHighContrast,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _PinEmblem extends StatelessWidget {
  final IconData icon;
  final Color accentColor;

  const _PinEmblem({
    required this.icon,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppPalette.surface,
        border: Border.all(
          color: accentColor.withValues(alpha: 0.35),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: accentColor.withValues(alpha: 0.14),
            blurRadius: 24,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Center(
        child: Icon(
          icon,
          size: 30,
          color: accentColor,
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final String message;
  final _BannerTone tone;

  const _StatusBanner({
    required this.message,
    required this.tone,
  });

  @override
  Widget build(BuildContext context) {
    final Color tint;
    final IconData icon;
    switch (tone) {
      case _BannerTone.info:
        tint = AppPalette.success;
        icon = Icons.check_circle_outline;
      case _BannerTone.cooldown:
        tint = AppPalette.warning;
        icon = Icons.schedule;
      case _BannerTone.error:
        tint = AppPalette.error;
        icon = LucideIcons.xCircle;
    }

    return Container(
      key: const Key('login_pin_status_banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.spaceMd,
        vertical: AppDimensions.spaceMd,
      ),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: AppDimensions.borderRadiusMedium,
        border: Border.all(
          color: tint.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 18,
            color: tint,
          ),
          const SizedBox(width: AppDimensions.spaceSm + 2),
          Expanded(
            child: Text(
              message,
              style: AppTypography.bodySmall.copyWith(
                color: AppPalette.textHighContrast,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
