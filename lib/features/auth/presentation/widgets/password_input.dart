import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Reusable OLED borderless password input preserving Sayso' exact input styling,
/// iOS blue cursor, visibility toggle, and password manager autofill support.
class PasswordInput extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final bool autofocus;
  final bool isNewPassword;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  const PasswordInput({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText = 'Password',
    this.autofocus = false,
    this.isNewPassword = false,
    this.onSubmitted,
    this.onChanged,
  });

  @override
  State<PasswordInput> createState() => _PasswordInputState();
}

class _PasswordInputState extends State<PasswordInput> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: TextField(
            controller: widget.controller,
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            autofillHints: widget.isNewPassword
                ? const [AutofillHints.newPassword]
                : const [AutofillHints.password],
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            style: const TextStyle(
              fontSize: 22.0,
              color: Colors.white,
              fontWeight: FontWeight.w400,
            ),
            cursorColor: const Color(0xFF007AFF),
            cursorWidth: 2.2,
            cursorHeight: 26,
            decoration: InputDecoration(
              hintText: widget.hintText,
              hintStyle: const TextStyle(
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
        ),
        IconButton(
          onPressed: () => setState(() => _obscure = !_obscure),
          icon: Icon(
            _obscure ? LucideIcons.eye : LucideIcons.eyeOff,
            color: const Color(0xFF8E8E93),
            size: 20,
          ),
        ),
      ],
    );
  }
}
