import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pinput/pinput.dart';

/// Reusable 6-digit OLED OTP input powered by Pinput for native SMS/email autofill & paste.
class VerificationCodeInput extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onCompleted;

  const VerificationCodeInput({
    super.key,
    required this.controller,
    this.focusNode,
    this.onChanged,
    this.onCompleted,
  });

  @override
  Widget build(BuildContext context) {
    final defaultTheme = PinTheme(
      width: 48,
      height: 58,
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 22,
        fontWeight: FontWeight.w600,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF161518),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF2C2C2E)),
      ),
    );

    final focusedTheme = defaultTheme.copyWith(
      decoration: BoxDecoration(
        color: const Color(0xFF161518),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF007AFF), width: 1.6),
      ),
    );

    final submittedTheme = defaultTheme.copyWith(
      decoration: BoxDecoration(
        color: const Color(0xFF161518),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white30),
      ),
    );

    return Pinput(
      length: 6,
      controller: controller,
      focusNode: focusNode,
      autofocus: false,
      keyboardType: TextInputType.number,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(6),
      ],
      defaultPinTheme: defaultTheme,
      focusedPinTheme: focusedTheme,
      submittedPinTheme: submittedTheme,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      onChanged: onChanged,
      onCompleted: onCompleted,
    );
  }
}

/// Reusable resend countdown control enforcing server resend cooldowns.
class ResendTimer extends StatefulWidget {
  final int initialSeconds;
  final Future<int?> Function() onResend;

  const ResendTimer({
    super.key,
    this.initialSeconds = 60,
    required this.onResend,
  });

  @override
  State<ResendTimer> createState() => _ResendTimerState();
}

class _ResendTimerState extends State<ResendTimer> {
  late int _remaining;
  Timer? _timer;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _startCountdown(widget.initialSeconds);
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    _remaining = seconds;
    if (_remaining <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_remaining <= 1) {
        t.cancel();
        setState(() => _remaining = 0);
      } else {
        setState(() => _remaining--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _handleResend() async {
    if (_remaining > 0 || _sending) return;
    setState(() => _sending = true);
    try {
      final nextCooldown = await widget.onResend();
      if (mounted) {
        _startCountdown(nextCooldown ?? 60);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCoolingDown = _remaining > 0;
    return SizedBox(
      height: 36,
      child: Align(
        alignment: Alignment.centerLeft,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: (isCoolingDown || _sending) ? null : _handleResend,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              isCoolingDown
                  ? 'Resend code in ${_remaining}s'
                  : (_sending ? 'Sending...' : 'Resend code'),
              style: TextStyle(
                color: isCoolingDown
                    ? const Color(0xFF8E8E93)
                    : const Color(0xFF007AFF),
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
