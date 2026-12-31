import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/theme/screen_theme.dart';
import '../features/auth/presentation/widgets/auth_primary_button.dart';
import '../features/pip/pip.dart';

class LockGateScreen extends StatefulWidget {
  const LockGateScreen({
    super.key,
    required this.authenticate,
    required this.onUnlocked,
  });

  final Future<bool> Function() authenticate;
  final VoidCallback onUnlocked;

  @override
  State<LockGateScreen> createState() => _LockGateScreenState();
}

enum _LockStatus {
  locked('Use your device screen lock to continue.', 'Unlock'),
  pending('Waiting for verification…', 'Verifying…'),
  cancelled('SaySo is still locked. Try again when you’re ready.', 'Try again'),
  failed('Couldn’t verify your identity. Please try again.', 'Try again');

  const _LockStatus(this.message, this.button);
  final String message;
  final String button;
}

class _LockGateScreenState extends State<LockGateScreen> {
  final _pip = PipController(
    shape: 'cloud',
    palette: 'white',
    eyeState: 'sleepy',
    follow: false,
    wander: false,
    blink: false,
  );
  _LockStatus _status = _LockStatus.locked;

  @override
  void dispose() {
    _pip.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_status == _LockStatus.pending) return;
    setState(() => _status = _LockStatus.pending);
    _pip.eyeState = 'curious';
    bool success;
    var result = _LockStatus.cancelled;
    try {
      success = await widget.authenticate();
    } catch (_) {
      success = false;
      result = _LockStatus.failed;
    }
    if (!mounted) return;
    if (success) {
      widget.onUnlocked();
      return;
    }
    _pip.eyeState = 'sleepy';
    setState(() => _status = result);
  }

  @override
  Widget build(BuildContext context) {
    return ScreenTheme.auth(
      child: PopScope(
        canPop: false,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            minimum: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeSemantics(
                                child: RepaintBoundary(
                                  child: Pip(
                                    controller: _pip,
                                    palette: 'white',
                                    size: 172,
                                  ),
                                ),
                              ),
                              const Text(
                                'SaySo is locked',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 27,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.6,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Semantics(
                                liveRegion: true,
                                // Reserve the tallest wrapped message at the current text scale.
                                child: IndexedStack(
                                  index: _status.index,
                                  alignment: Alignment.topCenter,
                                  children: [
                                    for (final status in _LockStatus.values)
                                      Text(
                                        status.message,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          height: 1.35,
                                          color: Color(0xFFAEAEB2),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 48),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    AuthPrimaryButton(
                      key: const Key('lock_gate_auth_button'),
                      label: _status.button,
                      icon: CupertinoIcons.lock_open,
                      onPressed: _status == _LockStatus.pending
                          ? null
                          : _unlock,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
