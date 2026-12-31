import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../services/storage/storage_service.dart';
import '../../data/passkey_service.dart';
import '../providers/auth_provider.dart';
import '../widgets/auth_primary_button.dart';
import '../widgets/auth_scaffold.dart';
import '../widgets/pip_passkey_loader.dart';

class AccountProtectionScreen extends ConsumerStatefulWidget {
  final bool fromSettings;
  final bool fetchOnInit;

  const AccountProtectionScreen({
    super.key,
    this.fromSettings = false,
    this.fetchOnInit = true,
  });

  @override
  ConsumerState<AccountProtectionScreen> createState() =>
      _AccountProtectionScreenState();
}

class _AccountProtectionScreenState
    extends ConsumerState<AccountProtectionScreen> {
  bool _phoneVerified = false;
  String _maskedPhone = '';
  bool _passkeyAdded = false;
  String _passkeyProvider = '';
  bool _loadingStatus = true;

  bool _showPasskeyOverlay = false;
  String _passkeyTask = 'passkey_adding';
  String _passkeyMessage = 'Adding passkey...';
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.fetchOnInit) {
      _refreshSecurityStatus();
    } else {
      _loadingStatus = false;
    }
  }

  Future<void> _refreshSecurityStatus() async {
    final results = await Future.wait([
      ref.read(authProvider.notifier).fetchAndSaveUserProfile(),
      ref.read(authProvider.notifier).fetchPasskeys(),
    ]);
    if (!mounted) return;
    final profile = results[0] as Map<String, dynamic>?;
    final passkeys = results[1] as List<Map<String, dynamic>>;
    final prov = (passkeys.isNotEmpty
            ? passkeys.first['provider_name']?.toString()
            : null) ??
        (StorageService.userPrefsBox.get(
          'passkey_provider_name',
          defaultValue: '',
        ) as String);
    setState(() {
      _loadingStatus = false;
      _phoneVerified = profile?['phone_verified'] == true;
      _maskedPhone = profile?['phone_masked']?.toString() ?? '';
      _passkeyAdded = passkeys.isNotEmpty ||
          profile?['has_passkey'] == true ||
          (StorageService.userPrefsBox.get('has_passkey', defaultValue: false)
              as bool);
      _passkeyProvider = prov;
    });
  }

  Future<void> _enrollPasskey() async {
    if (_showPasskeyOverlay) return;
    setState(() {
      _error = null;
      _showPasskeyOverlay = true;
      _passkeyTask = 'passkey_adding';
      _passkeyMessage = 'Creating passkey...';
    });

    try {
      await PasskeyService.registerForAuthenticatedUser();
      if (!mounted) return;
      setState(() {
        _passkeyTask = 'passkey_added';
        _passkeyMessage = 'Passkey added!';
      });
      // Fetch passkeys in parallel with the PIP celebration so provider name is ready immediately.
      await Future.wait([
        ref.read(authProvider.notifier).fetchPasskeys(),
        Future.delayed(const Duration(milliseconds: 1400)),
      ]);
      if (!mounted) return;
      final prov = StorageService.userPrefsBox.get(
        'passkey_provider_name',
        defaultValue: '',
      ) as String;
      setState(() {
        _showPasskeyOverlay = false;
        _passkeyAdded = true;
        _passkeyProvider = prov;
      });
      await _refreshSecurityStatus();
    } catch (e) {
      if (!mounted) return;
      final cancelled = PasskeyService.isCancellation(e);
      setState(() {
        _passkeyTask = 'passkey_failed';
        _passkeyMessage =
            cancelled ? 'Passkey setup cancelled' : 'Passkey setup failed';
      });
      await Future.delayed(const Duration(milliseconds: 1100));
      if (!mounted) return;
      setState(() {
        _showPasskeyOverlay = false;
        if (!cancelled) _error = PasskeyService.friendlyError(e);
      });
    }
  }

  Future<void> _enrollPhone() async {
    setState(() => _error = null);
    final result = await context.push<bool>('/phone-enroll');
    if (result == true && mounted) {
      setState(() {
        _phoneVerified = StorageService.userPrefsBox.get(
          'phone_verified',
          defaultValue: true,
        ) as bool;
        _maskedPhone = StorageService.userPrefsBox.get(
          'phone_masked',
          defaultValue: '',
        ) as String;
      });
      await _refreshSecurityStatus();
    }
  }

  Future<void> _finish() async {
    if (widget.fromSettings) {
      Navigator.of(context).maybePop();
    } else {
      await StorageService.userPrefsBox.put('onboarding_completed', true);
      if (mounted) context.go('/home');
    }
  }

  Widget _buildOptionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required String? statusLabel,
    required bool verified,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Icon(
              icon,
              color: verified ? const Color(0xFF30D158) : Colors.white,
              size: 22,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Color(0xFF8E8E93),
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
            if (statusLabel != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: verified
                      ? const Color(0xFF30D158).withValues(alpha: 0.16)
                      : const Color(0xFF2C2C2E),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    color: verified
                        ? const Color(0xFF30D158)
                        : const Color(0xFFAEAEB2),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            else
              const Icon(
                LucideIcons.chevronRight,
                color: Color(0xFF8E8E93),
                size: 18,
              ),
          ],
        ),
      ),
    );
  }

  @override
  void reassemble() {
    super.reassemble();
    if (widget.fetchOnInit) {
      _refreshSecurityStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Account security',
      subtitle: 'Add an extra layer of security. You can also do this later.',
      showBack: widget.fromSettings,
      canPop: widget.fromSettings && !_showPasskeyOverlay,
      overlay: _showPasskeyOverlay
          ? PipPasskeyLoader(message: _passkeyMessage, task: _passkeyTask)
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildOptionTile(
            icon: LucideIcons.smartphone,
            title: 'Phone number',
            subtitle: _phoneVerified && _maskedPhone.isNotEmpty
                ? _maskedPhone
                : 'Enable two-step verification',
            statusLabel: _phoneVerified ? 'Verified' : null,
            verified: _phoneVerified,
            onTap: _loadingStatus || _phoneVerified ? null : _enrollPhone,
          ),
          const SizedBox(height: 12),
          _buildOptionTile(
            icon: LucideIcons.keyRound,
            title: 'Passkey',
            subtitle: _passkeyAdded && _passkeyProvider.isNotEmpty
                ? _passkeyProvider
                : 'Sign in with your biometrics',
            statusLabel: _passkeyAdded ? 'Added' : null,
            verified: _passkeyAdded,
            onTap: _loadingStatus || _passkeyAdded ? null : _enrollPasskey,
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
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
        label: widget.fromSettings ? 'Done' : 'Continue',
        onPressed: _finish,
      ),
    );
  }
}
