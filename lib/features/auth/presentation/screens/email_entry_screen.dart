import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../data/email_auth_service.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';

class EmailEntryScreen extends StatefulWidget {
  final String initialEmail;

  const EmailEntryScreen({super.key, this.initialEmail = ''});

  @override
  State<EmailEntryScreen> createState() => _EmailEntryScreenState();
}

class _EmailEntryScreenState extends State<EmailEntryScreen> {
  late final TextEditingController _emailController;
  final _focusNode = FocusNode();
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail);
    _emailController.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) {
      setState(() {
        if (_error != null) _error = null;
      });
    }
  }

  @override
  void dispose() {
    _emailController.removeListener(_onChanged);
    _emailController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  bool get _isValid => EmailRules.validate(_emailController.text) == null;

  Future<void> _onContinue() async {
    if (_submitting) return;
    final norm = EmailRules.normalize(_emailController.text);
    final err = EmailRules.validate(norm);
    if (err != null) {
      setState(() => _error = err);
      return;
    }

    FocusScope.of(context).unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final result = await EmailAuthService.startEmailAuth(norm);
      if (!mounted) return;
      setState(() => _submitting = false);

      if (result.isExistingAccount) {
        context.push(
          '/login-password',
          extra: {'flowId': result.flowId, 'email': norm},
        );
      } else {
        context.push(
          '/create-password',
          extra: {'flowId': result.flowId, 'email': norm},
        );
      }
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
    return AuthScaffold(
      title: 'Enter your email',
      canPop: !_submitting,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _emailController,
            focusNode: _focusNode,
            autofocus: false,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (_isValid) _onContinue();
            },
            style: const TextStyle(
              fontSize: 22.0,
              color: Colors.white,
              fontWeight: FontWeight.w400,
            ),
            cursorColor: const Color(0xFF007AFF),
            cursorWidth: 2.2,
            cursorHeight: 26,
            decoration: const InputDecoration(
              hintText: 'you@example.com',
              hintStyle: TextStyle(
                fontSize: 22.0,
                color: Color(0xFF48484A),
                fontWeight: FontWeight.w400,
              ),
              filled: false,
              fillColor: Colors.transparent,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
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
        label: 'Continue',
        isLoading: _submitting,
        onPressed: _isValid ? _onContinue : null,
      ),
    );
  }
}
