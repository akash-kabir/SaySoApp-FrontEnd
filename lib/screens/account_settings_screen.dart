import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../features/auth/data/email_auth_service.dart';
import '../features/auth/data/session_service.dart';
import '../features/auth/data/username_service.dart';
import '../features/auth/presentation/providers/auth_provider.dart';
import '../services/api/settings_sync_service.dart';
import '../services/storage/storage_service.dart';
import 'passkeys_screen.dart';
import '../components/info_tiles.dart';
import '../components/settings_page.dart';

class AccountSettingsScreen extends ConsumerStatefulWidget {
  const AccountSettingsScreen({super.key}) : security = false;
  const AccountSettingsScreen.security({super.key}) : security = true;
  final bool security;

  @override
  ConsumerState<AccountSettingsScreen> createState() =>
      _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends ConsumerState<AccountSettingsScreen> {
  bool _hasPasskey = false;
  String _passkeyProvider = '';
  bool _twoStepEnabled = false;
  bool _smsTwoFactorEnabled = false;
  bool _phoneVerified = false;
  bool _hasPassword = false;
  String _email = 'Not linked';
  String _rawUsername = '';
  String _username = 'Not set';
  String _phoneNumber = 'Not set';

  @override
  void initState() {
    super.initState();
    _loadAccountState();
    _syncAccountProfile();
    if (widget.security) _syncPasskeys();
  }

  Future<void> _syncAccountProfile() async {
    await ref.read(authProvider.notifier).fetchAndSaveUserProfile();
    if (mounted) {
      setState(() {
        _loadAccountState();
      });
    }
  }

  Future<void> _syncPasskeys() async {
    final passkeys = await ref.read(authProvider.notifier).fetchPasskeys();
    if (mounted) {
      final prov =
          StorageService.userPrefsBox.get(
                'passkey_provider_name',
                defaultValue: '',
              )
              as String;
      setState(() {
        _hasPasskey = passkeys.isNotEmpty;
        _passkeyProvider = prov;
      });
    }
  }

  void _loadAccountState() {
    final storedEmail =
        StorageService.userPrefsBox.get('user_email') as String?;
    final storedPhoneMasked =
        StorageService.userPrefsBox.get('phone_masked') as String?;
    final storedPhone =
        StorageService.userPrefsBox.get('phone_number') as String?;
    final storedName = StorageService.userPrefsBox.get('user_name') as String?;

    _hasPasskey =
        StorageService.userPrefsBox.get('has_passkey', defaultValue: false)
            as bool;

    _passkeyProvider =
        StorageService.userPrefsBox.get(
              'passkey_provider_name',
              defaultValue: '',
            )
            as String;

    _twoStepEnabled =
        StorageService.userPrefsBox.get('two_step_enabled', defaultValue: false)
            as bool;

    _smsTwoFactorEnabled =
        StorageService.userPrefsBox.get(
              'sms_two_factor_enabled',
              defaultValue: false,
            )
            as bool;

    _phoneVerified =
        StorageService.userPrefsBox.get('phone_verified', defaultValue: false)
            as bool;

    _hasPassword =
        StorageService.userPrefsBox.get('has_password', defaultValue: false)
            as bool;

    _email = (storedEmail != null && storedEmail.trim().isNotEmpty)
        ? storedEmail.trim()
        : 'Not linked';

    if (storedPhoneMasked != null && storedPhoneMasked.trim().isNotEmpty) {
      _phoneNumber = storedPhoneMasked.trim();
    } else if (storedPhone != null && storedPhone.trim().isNotEmpty) {
      _phoneNumber = storedPhone.trim();
    } else {
      _phoneNumber = 'Not set';
    }

    final storedHandle =
        StorageService.userPrefsBox.get('user_handle') as String?;
    if (storedHandle != null && storedHandle.trim().isNotEmpty) {
      final norm = UsernameRules.normalize(storedHandle);
      _rawUsername = norm;
      _username = '@$norm';
    } else if (storedName != null && storedName.trim().isNotEmpty) {
      _rawUsername = storedName.trim();
      _username = 'Not set';
    } else {
      _rawUsername = '';
      _username = 'Not set';
    }
  }

  Future<void> _updateUsername(String newHandle) async {
    final res = await UsernameService.claimOrUpdate(newHandle);
    if (!mounted) return;
    if (!res.ok || res.username == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.error ?? 'Could not update username'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    setState(() {
      _rawUsername = res.username!;
      _username = '@${res.username!}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final tiles = InfoTiles(context, rounded: true);
    Future<void> protection() async {
      await context.push('/account-protection', extra: {'fromSettings': true});
      if (!mounted) return;
      await _syncAccountProfile();
      if (mounted && widget.security) await _syncPasskeys();
    }

    return SettingsPage(
      title: widget.security ? 'Security' : 'Account',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (widget.security) ...[
            tiles.section([
              tiles.row(
                LucideIcons.key,
                'Passkeys',
                value: _hasPasskey
                    ? (_passkeyProvider.isEmpty ? 'Active' : _passkeyProvider)
                    : 'Not set up',
                onTap: () => _openPasskeysScreen(context),
              ),
              tiles.row(
                LucideIcons.shieldCheck,
                'Two-step verification',
                value: _twoStepEnabled || _smsTwoFactorEnabled ? 'On' : 'Off',
                onTap: () => _showTwoStepOptions(context),
              ),
              tiles.row(
                LucideIcons.lock,
                'Account protection',
                value: _hasPasskey || _phoneVerified ? 'Configured' : 'Set up',
                onTap: protection,
              ),
            ]),
            const SettingsNote(
              'Passkeys let you sign in with your fingerprint, face or screen lock.',
            ),
          ] else ...[
            tiles.heading('Account details'),
            tiles.section([
              tiles.row(
                LucideIcons.mail,
                'Email address',
                value: _email,
                onTap: () => _showFeatureDialog(
                  context,
                  title: 'Email Address',
                  message: _email == 'Not linked'
                      ? 'No email address is currently linked to this account.'
                      : 'Your private account email is $_email. It is never shown to other users.',
                ),
              ),
              tiles.row(
                LucideIcons.atSign,
                'Username',
                value: _username,
                onTap: () => _showEditUsernameDialog(context),
              ),
              tiles.row(
                LucideIcons.key,
                'Change password',
                value: _hasPassword ? 'Set' : 'Not set',
                onTap: () => _showChangePasswordDialog(context),
              ),
              tiles.row(
                LucideIcons.phone,
                'Phone number',
                value: _phoneVerified ? _phoneNumber : 'Not set',
                onTap: protection,
              ),
            ]),
            tiles.heading('Actions'),
            tiles.section([
              tiles.row(
                LucideIcons.logOut,
                'Log out',
                onTap: () => _confirmLogout(context),
              ),
              tiles.row(
                LucideIcons.trash2,
                'Delete my account',
                destructive: true,
                onTap: () => _confirmDeleteAccount(context),
              ),
            ]),
            const SettingsNote(
              'Deleting your account will erase your message history, delete you from all groups, and permanently remove your encryption keys.',
            ),
          ],
        ],
      ),
    );
  }

  void _showChangePasswordDialog(BuildContext context) {
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    String? err;
    bool saving = false;

    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => CupertinoAlertDialog(
          title: const Text('Change Password'),
          content: Padding(
            padding: const EdgeInsets.only(top: 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Use at least 15 characters. Spaces and Unicode are supported.',
                  style: TextStyle(
                    fontSize: 13,
                    color: ctx.colors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                CupertinoTextField(
                  controller: currentCtrl,
                  obscureText: true,
                  placeholder: 'Current password',
                  style: TextStyle(color: ctx.colors.textPrimary, fontSize: 15),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: ctx.colors.border,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 8),
                CupertinoTextField(
                  controller: newCtrl,
                  obscureText: true,
                  placeholder: 'New password (15+ chars)',
                  style: TextStyle(color: ctx.colors.textPrimary, fontSize: 15),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: ctx.colors.border,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                if (err != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    err!,
                    style: const TextStyle(
                      color: Color(0xFFFF453A),
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: saving
                  ? null
                  : () async {
                      final cur = currentCtrl.text;
                      final next = newCtrl.text;
                      if (_hasPassword && cur.isEmpty) {
                        setDialogState(
                          () => err = 'Enter your current password.',
                        );
                        return;
                      }
                      final validation = PasswordRules.validate(next);
                      if (validation != null) {
                        setDialogState(() => err = validation);
                        return;
                      }
                      setDialogState(() {
                        saving = true;
                        err = null;
                      });
                      try {
                        await EmailAuthService.changePassword(
                          currentPassword: cur,
                          newPassword: next,
                        );
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() {
                          saving = false;
                          err = e.toString().replaceFirst('Exception: ', '');
                        });
                        return;
                      }
                      if (!ctx.mounted) return;
                      Navigator.of(ctx).pop();
                      if (mounted) {
                        await _syncAccountProfile();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Password updated.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        currentCtrl.dispose();
        newCtrl.dispose();
      });
    });
  }

  void _showEditUsernameDialog(BuildContext context) {
    final controller = TextEditingController(text: _rawUsername);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Edit Username'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Enter a name or handle. People can find you on Sayso with this handle.',
                style: TextStyle(fontSize: 13, color: ctx.colors.textSecondary),
              ),
              const SizedBox(height: 12),
              CupertinoTextField(
                controller: controller,
                autofocus: true,
                placeholder: 'Your name or handle',
                style: TextStyle(color: ctx.colors.textPrimary, fontSize: 15),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: ctx.colors.border,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: const Text('Save'),
            onPressed: () {
              final newName = controller.text.trim();
              if (newName.isNotEmpty) {
                Navigator.of(ctx).pop();
                _updateUsername(newName);
              }
            },
          ),
        ],
      ),
    ).whenComplete(() {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    });
  }

  Future<void> _openPasskeysScreen(BuildContext context) async {
    await Navigator.of(
      context,
    ).push<bool?>(CupertinoPageRoute(builder: (_) => const PasskeysScreen()));
    if (mounted) {
      final hasP =
          StorageService.userPrefsBox.get('has_passkey', defaultValue: false)
              as bool;
      final prov =
          StorageService.userPrefsBox.get(
                'passkey_provider_name',
                defaultValue: '',
              )
              as String;
      setState(() {
        _hasPasskey = hasP;
        _passkeyProvider = prov;
      });
    }
  }

  void _showTwoStepOptions(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: ctx.colors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 20),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color:
                      (_twoStepEnabled
                              ? const Color(0xFF34C759)
                              : const Color(0xFF007AFF))
                          .withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _twoStepEnabled
                      ? LucideIcons.shieldCheck
                      : LucideIcons.shield,
                  color: _twoStepEnabled
                      ? const Color(0xFF34C759)
                      : const Color(0xFF007AFF),
                  size: 28,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _twoStepEnabled
                    ? 'Two-Step Verification is On'
                    : 'Two-Step Verification',
                style: TextStyle(
                  color: ctx.colors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _twoStepEnabled
                    ? 'Your PIN is required for sign-in and account recovery.'
                    : 'Keep your 6-digit PIN safe. You will also need it when using your account recovery key.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ctx.colors.textSecondary,
                  fontSize: 14,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: CupertinoButton.filled(
                  borderRadius: BorderRadius.circular(12),
                  child: Text(
                    _twoStepEnabled
                        ? 'Change 6-digit PIN'
                        : 'Enable Two-Step Verification',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _showPinSetupDialog(context, isChanging: _twoStepEnabled);
                  },
                ),
              ),
              if (_twoStepEnabled) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: CupertinoButton(
                    child: const Text(
                      'Turn Off Two-Step Verification',
                      style: TextStyle(color: Color(0xFFFF453A)),
                    ),
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      final current = await _askCurrentPin();
                      if (current == null) return;
                      if (!await SettingsSyncService.disableTwoFactor(
                        pin: current,
                      )) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Could not turn off verification. Check your PIN and connection.',
                              ),
                            ),
                          );
                        }
                        return;
                      }
                      await StorageService.userPrefsBox.put(
                        'two_step_enabled',
                        false,
                      );
                      await StorageService.userPrefsBox.delete('two_step_pin');
                      if (mounted) setState(() => _twoStepEnabled = false);
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<String?> _askCurrentPin() {
    String value = '';
    return showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Enter current PIN'),
        content: CupertinoTextField(
          obscureText: true,
          autofocus: true,
          maxLength: 12,
          keyboardType: TextInputType.number,
          onChanged: (v) => value = v,
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            onPressed: () {
              if (value.isNotEmpty) Navigator.pop(ctx, value);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  void _showPinSetupDialog(BuildContext context, {required bool isChanging}) {
    final pinController = TextEditingController();
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(isChanging ? 'Change 6-Digit PIN' : 'Create 6-Digit PIN'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Enter a 6-digit numeric PIN for your account security.',
                style: TextStyle(fontSize: 13, color: ctx.colors.textSecondary),
              ),
              const SizedBox(height: 16),
              CupertinoTextField(
                controller: pinController,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                obscureText: true,
                textAlign: TextAlign.center,
                placeholder: '••••••',
                style: TextStyle(
                  color: ctx.colors.textPrimary,
                  fontSize: 22,
                  letterSpacing: 8,
                  fontWeight: FontWeight.bold,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: ctx.colors.border,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: const Text('Save PIN'),
            onPressed: () async {
              final pin = pinController.text.trim();
              if (pin.length == 6) {
                Navigator.of(ctx).pop();
                final current = isChanging ? await _askCurrentPin() : null;
                if (isChanging && current == null) return;
                final ok = await SettingsSyncService.enableTwoFactor(
                  pin,
                  current: current,
                );
                if (ok) {
                  await StorageService.userPrefsBox.put(
                    'two_step_enabled',
                    true,
                  );
                  await StorageService.userPrefsBox.delete('two_step_pin');
                  if (mounted) setState(() => _twoStepEnabled = true);
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        ok
                            ? 'Two-step verification PIN synced!'
                            : 'PIN was not saved. Check your PIN and connection.',
                      ),
                      duration: const Duration(seconds: 2),
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
    ).whenComplete(() {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => pinController.dispose(),
      );
    });
  }

  void _showFeatureDialog(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 8.0),
          child: Text(message),
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('OK'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      ),
    );
  }

  void _confirmLogout(BuildContext context) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Log Out?'),
        content: const Text(
          'Chats and downloaded media will stay on this phone for when you sign back in. Back up your chats before uninstalling SaySo or clearing app data.',
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Log Out'),
            onPressed: () async {
              Navigator.of(ctx).pop();

              showCupertinoDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (loadingCtx) =>
                    const Center(child: CupertinoActivityIndicator(radius: 16)),
              );

              await ref
                  .read(authProvider.notifier)
                  .signOut(
                    onSignedOut: () {
                      if (context.mounted) {
                        Navigator.of(context, rootNavigator: true).pop();
                        context.go('/terms');
                      }
                    },
                  );
            },
          ),
        ],
      ),
    );
  }

  void _confirmDeleteAccount(BuildContext context) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Delete Account?'),
        content: const Text(
          'This action is irreversible. All your messages, media, and keys will be permanently deleted from the database.',
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Delete Account'),
            onPressed: () async {
              Navigator.of(ctx).pop();

              showCupertinoDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (loadingCtx) =>
                    const Center(child: CupertinoActivityIndicator(radius: 16)),
              );

              final success = await ref
                  .read(authProvider.notifier)
                  .deleteAccount();

              if (context.mounted) {
                Navigator.of(context, rootNavigator: true).pop();
                if (success) {
                  context.go('/terms');
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Failed to delete account from server'),
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }
}
