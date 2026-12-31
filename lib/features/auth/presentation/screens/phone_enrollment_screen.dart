import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/theme/screen_theme.dart';
import '../../data/email_auth_service.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';
import '../widgets/country_picker_sheet.dart';
import '../widgets/pip_passkey_loader.dart';
import '../widgets/verification_code_input.dart';

Future<String> _phoneProof(PhoneAuthCredential credential) async {
  final auth = FirebaseAuth.instance;
  final result = await auth.signInWithCredential(credential);
  try {
    final token = await result.user?.getIdToken();
    if (token == null || token.isEmpty) {
      throw Exception('Could not obtain Firebase verification token.');
    }
    return token;
  } finally {
    await auth.signOut();
  }
}

class PhoneEnrollmentScreen extends StatefulWidget {
  const PhoneEnrollmentScreen({
    super.key,
    this.maskedPhone,
    this.verifyExisting,
    this.useRecoveryCode,
  });

  final String? maskedPhone;
  final Future<void> Function(String token)? verifyExisting;
  final VoidCallback? useRecoveryCode;

  @override
  State<PhoneEnrollmentScreen> createState() => _PhoneEnrollmentScreenState();
}

class _PhoneEnrollmentScreenState extends State<PhoneEnrollmentScreen> {
  final _phoneController = TextEditingController();
  final _phoneFocusNode = FocusNode();
  CountryInfo _country = findCountryByIso('IN') ?? allCountries.first;
  bool _submitting = false;
  bool _showPipOverlay = false;
  String _pipTask = 'passkey_adding';
  String _pipMessage = 'Sending SMS code...';
  String? _error;

  @override
  void dispose() {
    _phoneController.dispose();
    _phoneFocusNode.dispose();
    super.dispose();
  }

  Future<void> _pickCountry() async {
    final picked = await showModalBottomSheet<CountryInfo>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CountryPickerSheet(
        countries: allCountries,
        selectedCountry: _country,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _country = picked);
    }
  }

  Future<void> _startEnrollment() async {
    if (_submitting) return;
    final digits = _phoneController.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7) {
      setState(() => _error = 'Enter a valid phone number.');
      return;
    }
    final e164 = '${_country.dialCode}$digits';

    _submitting = true;
    _phoneFocusNode.unfocus();
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod('TextInput.hide');
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;

    setState(() {
      _submitting = true;
      _showPipOverlay = true;
      _pipTask = 'code_sending';
      _pipMessage = 'Sending SMS code...';
      _error = null;
    });

    final proof = Completer<String?>();
    final autoCredential = ValueNotifier<PhoneAuthCredential?>(null);
    var showingCode = false;
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: e164,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) {
          if (!mounted || proof.isCompleted) return;
          if (showingCode) {
            autoCredential.value = credential;
          } else {
            proof.complete(_phoneProof(credential));
          }
        },
        verificationFailed: (error) {
          if (proof.isCompleted || showingCode) return;
          _showPhoneError(error.message ?? 'Phone verification failed.');
          proof.complete(null);
        },
        codeSent: (verificationId, resendToken) async {
          if (!mounted || proof.isCompleted || showingCode) return;
          showingCode = true;
          final token = await Navigator.of(context).push<String>(
            MaterialPageRoute(
              builder: (_) => ScreenTheme.auth(
                child: _FirebaseSmsVerifyScreen(
                  e164: e164,
                  verificationId: verificationId,
                  resendToken: resendToken,
                  autoCredentialNotifier: autoCredential,
                ),
              ),
            ),
          );
          if (!proof.isCompleted) proof.complete(token);
        },
        codeAutoRetrievalTimeout: (_) {},
      );
      final token = await proof.future;
      if (!mounted || token == null) return;
      setState(() {
        _pipTask = 'code_verifying';
        _pipMessage = 'Verifying phone...';
      });
      if (widget.verifyExisting != null) {
        await widget.verifyExisting!(token);
        return;
      }
      final enrolled = await EmailAuthService.phoneEnrollFirebase(token);
      if (!mounted) return;
      if (enrolled.recoveryCodes.isNotEmpty) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => ScreenTheme.auth(
              child: EmergencyRecoveryCodesScreen(
                codes: enrolled.recoveryCodes,
              ),
            ),
          ),
        );
      }

      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      _showPhoneError(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (!proof.isCompleted) proof.complete(null);
      autoCredential.dispose();
      if (mounted) {
        setState(() {
          _submitting = false;
          _showPipOverlay = false;
        });
      }
    }
  }

  void _showPhoneError(String message) {
    if (mounted) setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: widget.verifyExisting == null ? 'Your phone' : 'Verify your phone',
      subtitle: widget.verifyExisting != null
          ? 'Enter the number linked to your account (${widget.maskedPhone}).'
          : 'Used privately for two-step verification only. Never shown to other users or used for contact discovery.',
      canPop: !_submitting && !_showPipOverlay,
      overlay: _showPipOverlay
          ? PipPasskeyLoader(message: _pipMessage, task: _pipTask)
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: _pickCountry,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF161518),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_country.flag, style: const TextStyle(fontSize: 20)),
                      const SizedBox(width: 4),
                      const Icon(
                        LucideIcons.chevronDown,
                        color: Color(0xFF8E8E93),
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _phoneController,
                  focusNode: _phoneFocusNode,
                  readOnly: _submitting || _showPipOverlay,
                  autofocus: false,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(
                      16 - _country.dialCode.length,
                    ),
                    _PhoneSplitFormatter(),
                  ],
                  style: const TextStyle(color: Colors.white, fontSize: 26),
                  cursorColor: const Color(0xFF007AFF),
                  decoration: const InputDecoration(
                    hintText: '000 000 0000',
                    hintStyle: TextStyle(
                      color: Color(0xFF48484A),
                      fontSize: 26,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    filled: false,
                  ),
                ),
              ),
            ],
          ),
          if (widget.useRecoveryCode != null)
            TextButton(
              onPressed: _submitting ? null : widget.useRecoveryCode,
              child: const Text('Use an emergency recovery code'),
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
        label: 'Send SMS code',
        isLoading: _submitting,
        onPressed: _startEnrollment,
      ),
    );
  }
}

class _FirebaseSmsVerifyScreen extends StatefulWidget {
  final String e164;
  final String verificationId;
  final int? resendToken;
  final ValueNotifier<PhoneAuthCredential?> autoCredentialNotifier;

  const _FirebaseSmsVerifyScreen({
    required this.e164,
    required this.verificationId,
    this.resendToken,
    required this.autoCredentialNotifier,
  });

  @override
  State<_FirebaseSmsVerifyScreen> createState() =>
      _FirebaseSmsVerifyScreenState();
}

class _FirebaseSmsVerifyScreenState extends State<_FirebaseSmsVerifyScreen> {
  final _codeController = TextEditingController();
  late String _verificationId;
  int? _resendToken;
  bool _verifying = false;
  String _pipTask = 'passkey_adding';
  String _pipMessage = 'Verifying code...';
  String? _error;

  @override
  void initState() {
    super.initState();
    _verificationId = widget.verificationId;
    _resendToken = widget.resendToken;
    widget.autoCredentialNotifier.addListener(_onAutoCredential);
    if (widget.autoCredentialNotifier.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onAutoCredential());
    }
  }

  Future<int?> _resendSmsCode() async {
    final completer = Completer<int?>();
    await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: widget.e164,
      timeout: const Duration(seconds: 60),
      forceResendingToken: _resendToken,
      verificationCompleted: (credential) {
        if (!mounted) return;
        widget.autoCredentialNotifier.value = credential;
        if (!completer.isCompleted) completer.complete(60);
      },
      verificationFailed: (e) {
        if (mounted) {
          setState(
            () => _error = e.message ?? 'Could not resend verification code.',
          );
        }
        if (!completer.isCompleted) completer.complete(null);
      },
      codeSent: (newVerificationId, newResendToken) {
        if (mounted) {
          setState(() {
            _verificationId = newVerificationId;
            _resendToken = newResendToken;
            _error = null;
          });
        }
        if (!completer.isCompleted) completer.complete(60);
      },
      codeAutoRetrievalTimeout: (_) {},
    );
    return completer.future;
  }

  void _onAutoCredential() {
    final cred = widget.autoCredentialNotifier.value;
    if (cred == null || _verifying || !mounted) return;
    final sms = cred.smsCode;
    if (sms != null && sms.isNotEmpty) {
      _codeController.text = sms;
    }
    _verifyWithCredential(cred);
  }

  @override
  void dispose() {
    widget.autoCredentialNotifier.removeListener(_onAutoCredential);
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_verifying) return;
    final code = _codeController.text.trim();
    if (code.length < 6) {
      setState(() => _error = 'Enter the 6-digit SMS code.');
      return;
    }
    final credential = PhoneAuthProvider.credential(
      verificationId: _verificationId,
      smsCode: code,
    );
    await _verifyWithCredential(credential);
  }

  Future<void> _verifyWithCredential(PhoneAuthCredential credential) async {
    if (_verifying) return;
    _verifying = true;
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod('TextInput.hide');
    if (!mounted) return;

    setState(() {
      _verifying = true;
      _pipTask = 'code_verifying';
      _pipMessage = 'Verifying code...';
      _error = null;
    });

    try {
      final token = await _phoneProof(credential);
      if (mounted) Navigator.of(context).pop(token);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Enter SMS code',
      subtitle: 'We sent a 6-digit code to ${widget.e164}.',
      canPop: !_verifying,
      overlay: _verifying
          ? PipPasskeyLoader(message: _pipMessage, task: _pipTask)
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AutofillGroup(
            child: VerificationCodeInput(
              controller: _codeController,
              onCompleted: (_) => _verify(),
            ),
          ),
          const SizedBox(height: 16),
          ResendTimer(initialSeconds: 60, onResend: _resendSmsCode),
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
        isLoading: _verifying,
        onPressed: _verify,
      ),
    );
  }
}

class EmergencyRecoveryCodesScreen extends StatefulWidget {
  final List<String> codes;

  const EmergencyRecoveryCodesScreen({super.key, required this.codes});

  @override
  State<EmergencyRecoveryCodesScreen> createState() =>
      _EmergencyRecoveryCodesScreenState();
}

class _EmergencyRecoveryCodesScreenState
    extends State<EmergencyRecoveryCodesScreen> {
  bool _confirmed = false;
  bool _copied = false;
  bool _downloaded = false;

  String get _formattedCodes =>
      'Sayso Emergency Recovery Codes (single-use)\n\n${widget.codes.join('\n')}\n';

  Future<void> _copyAll() async {
    await Clipboard.setData(ClipboardData(text: widget.codes.join('\n')));
    if (!mounted) return;
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _downloadCodes() async {
    try {
      final bytes = Uint8List.fromList(utf8.encode(_formattedCodes));
      final savedPath = await FilePicker.saveFile(
        dialogTitle: 'Save recovery codes',
        fileName: 'sayso-recovery-codes.txt',
        bytes: bytes,
      );
      if (savedPath != null && mounted) {
        setState(() => _downloaded = true);
        Future.delayed(const Duration(seconds: 3), () {
          if (mounted) setState(() => _downloaded = false);
        });
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save file. Try copying the codes instead.'),
          backgroundColor: Color(0xFF1C1C1E),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Recovery codes',
      subtitle:
          'Save these single-use codes somewhere safe. Each code lets you sign in if you lose access to your phone.',
      showBack: false,
      canPop: false,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int i = 0; i < widget.codes.length; i++) ...[
              SizedBox(
                width: double.infinity,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    widget.codes[i],
                    maxLines: 1,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      color: Colors.white,
                      fontSize: 14,
                      letterSpacing: 0.35,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              if (i < widget.codes.length - 1) const SizedBox(height: 14),
            ],
            const SizedBox(height: 18),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _copyAll,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _copied ? LucideIcons.check : LucideIcons.copy,
                      size: 16,
                      color: _copied
                          ? const Color(0xFF30D158)
                          : const Color(0xFF007AFF),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _copied ? 'Copied' : 'Copy all',
                      style: TextStyle(
                        color: _copied
                            ? const Color(0xFF30D158)
                            : const Color(0xFF007AFF),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _confirmed = !_confirmed),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    _confirmed ? LucideIcons.circleCheck : LucideIcons.circle,
                    size: 20,
                    color: _confirmed
                        ? const Color(0xFF30D158)
                        : const Color(0xFF8E8E93),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'I have saved my recovery codes',
                      style: TextStyle(
                        color: Color(0xFFE5E5EA),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AuthSecondaryButton(
            label: _downloaded ? 'Saved' : 'Download codes',
            filled: true,
            icon: _downloaded ? LucideIcons.check : LucideIcons.download,
            onPressed: _downloadCodes,
          ),
          const SizedBox(height: 12),
          AuthPrimaryButton(
            label: 'Continue',
            onPressed: _confirmed ? () => Navigator.of(context).pop() : null,
          ),
        ],
      ),
    );
  }
}

class _PhoneSplitFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final buf = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i == 3 || i == 6) buf.write(' ');
      buf.write(digits[i]);
    }
    final formatted = buf.toString();
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
