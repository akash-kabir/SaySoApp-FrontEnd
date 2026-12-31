import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../services/api/api_service.dart';
import '../../../../services/storage/storage_service.dart';
import '../../data/email_auth_service.dart';
import '../../data/session_service.dart';
import '../../data/username_service.dart';

class UsernameScreen extends StatefulWidget {
  final String name;
  final String flowId;
  final String email;

  const UsernameScreen({
    super.key,
    this.name = '',
    this.flowId = '',
    this.email = '',
  });

  @override
  State<UsernameScreen> createState() => _UsernameScreenState();
}

class _UsernameScreenState extends State<UsernameScreen> {
  final _nameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _focusNode = FocusNode();
  late List<String> _suggestions;
  bool _isBackInProgress = false;
  bool _isNavigatingNext = false;
  String _username = '';

  Timer? _debounce;
  bool _checking = false;
  bool? _isAvailable;
  String? _statusMessage;
  int _checkNonce = 0;

  @override
  void initState() {
    super.initState();
    final seed = widget.name.isNotEmpty
        ? widget.name
        : (widget.email.contains('@') ? widget.email.split('@').first : '');
    _suggestions = _generateSuggestions(seed);
    _usernameController.addListener(_onUsernameChanged);
  }

  List<String> _generateSuggestions(String rawName) {
    final clean = rawName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
    final base = clean.length >= 2 ? clean : 'sayso';

    final random = Random();
    String randomSuffix(int len) {
      const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
      return List.generate(len, (_) => chars[random.nextInt(chars.length)])
          .join();
    }

    return [
      '${base}_${randomSuffix(3)}',
      '$base${randomSuffix(4)}',
      '${base}_${randomSuffix(4)}',
    ];
  }

  void _onUsernameChanged() {
    final norm = UsernameRules.normalize(_usernameController.text);
    _debounce?.cancel();

    if (!mounted) return;
    if (norm.isEmpty) {
      setState(() {
        _username = '';
        _checking = false;
        _isAvailable = null;
        _statusMessage = null;
      });
      return;
    }

    final localErr = UsernameRules.validate(norm);
    if (localErr != null) {
      setState(() {
        _username = norm;
        _checking = false;
        _isAvailable = false;
        _statusMessage = localErr;
      });
      return;
    }

    setState(() {
      _username = norm;
      _checking = true;
      _isAvailable = null;
      _statusMessage = 'Checking availability...';
    });

    final nonce = ++_checkNonce;
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final result = await UsernameService.checkAvailability(norm);
      if (!mounted || nonce != _checkNonce) return;
      setState(() {
        _checking = false;
        _isAvailable = result.available;
        _statusMessage =
            result.available ? 'Username is available' : result.reason;
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _usernameController.removeListener(_onUsernameChanged);
    _nameController.dispose();
    _usernameController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _handleBack() async {
    if (_isBackInProgress) return;
    _isBackInProgress = true;

    final keyboardVisible = MediaQuery.of(context).viewInsets.bottom > 0;
    if (keyboardVisible) {
      FocusScope.of(context).unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
      await Future.delayed(const Duration(milliseconds: 250));
    }
    if (mounted) context.pop();
  }

  Future<void> _onContinue() async {
    if (_isNavigatingNext || _checking) return;
    final norm = UsernameRules.normalize(_usernameController.text);
    final localErr = UsernameRules.validate(norm);
    if (localErr != null) {
      setState(() {
        _isAvailable = false;
        _statusMessage = localErr;
      });
      return;
    }

    _isNavigatingNext = true;
    setState(() => _checking = true);

    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');

    // AUTH-03: complete email+password signup with server-enforced unique username.
    if (widget.flowId.isNotEmpty) {
      try {
        await EmailAuthService.signupComplete(
          flowId: widget.flowId,
          username: norm,
        );
        final displayName = _nameController.text.trim();
        if (displayName.isNotEmpty) {
          try {
            await StorageService.userPrefsBox.put('user_name', displayName);
            await ApiService.post('/users/profile', body: {'name': displayName});
          } catch (_) {
            // Profile details can still be updated in Settings.
          }
        }
        if (!mounted) return;
        setState(() => _checking = false);
        context.go('/account-protection');
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _checking = false;
          _isAvailable = false;
          _statusMessage = e.toString().replaceFirst('Exception: ', '');
        });
        _isNavigatingNext = false;
      }
      return;
    }

    // Fallback: verify server availability before proceeding.
    final avail = await UsernameService.checkAvailability(norm);
    if (!mounted) return;
    if (!avail.available) {
      setState(() {
        _checking = false;
        _isAvailable = false;
        _statusMessage = avail.reason ?? 'Username is not available';
      });
      _isNavigatingNext = false;
      return;
    }

    if (!mounted) return;
    setState(() => _checking = false);
    context.push(
      '/name-input',
      extra: {
        'username': avail.normalized,
      },
    ).then((_) {
      if (mounted) _isNavigatingNext = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canContinue = _nameController.text.trim().isNotEmpty &&
        _username.isNotEmpty &&
        _isAvailable == true &&
        !_checking;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleBack();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(
                        LucideIcons.arrowLeft,
                        color: Colors.white,
                        size: 22,
                      ),
                      onPressed: _handleBack,
                    ),
                    const Spacer(),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Setup Account',
                          maxLines: 1,
                          softWrap: false,
                          style: GoogleFonts.syne(
                            fontSize: 29,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: -0.6,
                            height: 1.08,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Name',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF8E8E93),
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        controller: _nameController,
                        autofocus: false,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(35),
                        ],
                        style: const TextStyle(
                          fontSize: 22.0,
                          color: Colors.white,
                          fontWeight: FontWeight.w400,
                        ),
                        cursorColor: const Color(0xFF007AFF),
                        cursorWidth: 2.2,
                        cursorHeight: 26,
                        decoration: const InputDecoration(
                          hintText: 'Your name',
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
                      const SizedBox(height: 18),
                      const Text(
                        'Username',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF8E8E93),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const Text(
                            '@ ',
                            style: TextStyle(
                              fontSize: 24.0,
                              color: Colors.white,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                          Expanded(
                            child: TextField(
                              controller: _usernameController,
                              focusNode: _focusNode,
                              autofocus: false,
                              autocorrect: false,
                              enableSuggestions: false,
                              textInputAction: TextInputAction.done,
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[a-zA-Z0-9_]'),
                                ),
                                LengthLimitingTextInputFormatter(30),
                              ],
                              onSubmitted: (_) {
                                if (canContinue) _onContinue();
                              },
                              style: const TextStyle(
                                fontSize: 24.0,
                                color: Colors.white,
                                fontWeight: FontWeight.w400,
                              ),
                              cursorColor: const Color(0xFF007AFF),
                              cursorWidth: 2.2,
                              cursorHeight: 28,
                              decoration: const InputDecoration(
                                hintText: 'username',
                                hintStyle: TextStyle(
                                  fontSize: 24.0,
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
                          if (_checking)
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF8E8E93),
                              ),
                            )
                          else if (_isAvailable == true)
                            const Icon(
                              LucideIcons.circleCheck,
                              size: 20,
                              color: Color(0xFF30D158),
                            )
                          else if (_isAvailable == false)
                            const Icon(
                              LucideIcons.circleAlert,
                              size: 20,
                              color: Color(0xFFFF453A),
                            ),
                        ],
                      ),
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _statusMessage!,
                          style: TextStyle(
                            fontSize: 13,
                            color: _isAvailable == true
                                ? const Color(0xFF30D158)
                                : (_isAvailable == false
                                    ? const Color(0xFFFF453A)
                                    : const Color(0xFF8E8E93)),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 38,
                        child: OverflowBox(
                          maxWidth: MediaQuery.sizeOf(context).width,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const ClampingScrollPhysics(),
                            padding: const EdgeInsets.symmetric(horizontal: 24.0),
                            child: Row(
                              children: _suggestions.map((suggestion) {
                                final isCurrent = _username == suggestion;
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8.0),
                                  child: InkWell(
                                    onTap: () {
                                      _usernameController.text = suggestion;
                                      _usernameController.selection =
                                          TextSelection.fromPosition(
                                        TextPosition(offset: suggestion.length),
                                      );
                                    },
                                    borderRadius: BorderRadius.circular(24),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isCurrent
                                            ? const Color(0xFF2C2C2E)
                                            : const Color(0xFF161518),
                                        borderRadius: BorderRadius.circular(24),
                                      ),
                                      child: Text(
                                        '@$suggestion',
                                        style: const TextStyle(
                                          color: Color(0xFFE5E5EA),
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: canContinue
                                ? const Color(0xFFF5F5F7)
                                : const Color(0xFF2C2C2E),
                            foregroundColor: canContinue
                                ? Colors.black
                                : const Color(0xFF8E8E93),
                            elevation: 0,
                            shape: const StadiumBorder(),
                          ),
                          onPressed: canContinue ? _onContinue : null,
                          child: const Text(
                            'Continue',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
