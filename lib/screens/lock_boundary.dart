import 'package:flutter/material.dart';
import '../services/device_lock.dart';
import 'lock_gate_screen.dart';

/// Keep the router and any open dialogs behind the app-wide gate.
class AppLockBoundary extends StatefulWidget {
  const AppLockBoundary({super.key, required this.child});
  final Widget child;

  @override
  State<AppLockBoundary> createState() => _AppLockBoundaryState();
}

class _AppLockBoundaryState extends State<AppLockBoundary>
    with WidgetsBindingObserver {
  final _prefs = DeviceLock.changes;
  bool _locked = DeviceLock.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prefs.addListener(_settingsChanged);
    DeviceLock.protectWindow();
  }

  void _settingsChanged() {
    DeviceLock.protectWindow();
    // Enabling the lock already required authentication in Privacy.
    if (_locked && !DeviceLock.app) setState(() => _locked = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) DeviceLock.protectWindow();
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        DeviceLock.app &&
        !_locked) {
      setState(() => _locked = true);
    }
  }

  @override
  void dispose() {
    _prefs.removeListener(_settingsChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeFocus(
        excluding: _locked,
        child: Offstage(offstage: _locked, child: widget.child),
      ),
      if (_locked)
        LockGateScreen(
          authenticate: DeviceLock.authenticate,
          onUnlocked: () => setState(() => _locked = false),
        ),
    ],
  );
}
