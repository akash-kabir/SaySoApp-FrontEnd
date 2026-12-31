import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../features/auth/presentation/providers/auth_provider.dart';
import '../features/auth/presentation/widgets/pip_passkey_loader.dart';
import '../services/storage/storage_service.dart';

class PasskeysScreen extends ConsumerStatefulWidget {
  const PasskeysScreen({super.key});

  @override
  ConsumerState<PasskeysScreen> createState() => _PasskeysScreenState();
}

class _PasskeysScreenState extends ConsumerState<PasskeysScreen> {
  bool _hasPasskey = false;
  bool _isCheckingPasskeys = false;
  List<Map<String, dynamic>> _passkeys = [];
  bool _isLoading = false;
  bool _showPasskeyModal = false;
  String _passkeyTask = 'passkey_adding';
  String _passkeyMessage = 'Creating passkey...';

  @override
  void initState() {
    super.initState();
    _loadState();
    _syncPasskeys();
  }

  Future<void> _syncPasskeys() async {
    setState(() => _isCheckingPasskeys = true);
    final passkeys = await ref.read(authProvider.notifier).fetchPasskeys();
    if (mounted) {
      setState(() {
        _passkeys = passkeys;
        _hasPasskey = passkeys.isNotEmpty;
        _isCheckingPasskeys = false;
      });
    }
  }

  void _loadState() {
    _hasPasskey = StorageService.userPrefsBox.get('has_passkey', defaultValue: false) as bool;
  }

  Future<void> _handleCreatePasskey() async {
    if (_isLoading || _showPasskeyModal) return;
    setState(() {
      _isLoading = true;
      _showPasskeyModal = true;
      _passkeyTask = 'passkey_adding';
      _passkeyMessage = 'Creating passkey...';
    });

    try {
      await ref.read(authProvider.notifier).registerWithPasskey(
        onSuccess: () async {
          if (!mounted) return;
          await StorageService.userPrefsBox.put('has_passkey', true);
          setState(() {
            _hasPasskey = true;
            _passkeyTask = 'passkey_added';
            _passkeyMessage = 'Passkey created!';
          });
          // Allow Pip to fully complete the passkey_added celebration and hop animation
          await Future.delayed(const Duration(milliseconds: 2600));
          if (mounted) {
            setState(() {
              _showPasskeyModal = false;
              _isLoading = false;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Passkey linked to your account!'),
                duration: Duration(seconds: 2),
              ),
            );
          }
        },
        onFailure: (error) async {
          debugPrint('[Passkey] Registration failed or cancelled: $error');
          if (!mounted) return;
          setState(() {
            _passkeyTask = 'passkey_failed';
            _passkeyMessage = 'Passkey setup cancelled';
          });
          await Future.delayed(const Duration(milliseconds: 1400));
          if (mounted) {
            setState(() {
              _showPasskeyModal = false;
              _isLoading = false;
            });
          }
        },
      );
    } catch (e) {
      debugPrint('[Passkey] Unexpected error: $e');
      if (mounted) {
        setState(() {
          _passkeyTask = 'passkey_failed';
          _passkeyMessage = 'Passkey setup failed';
        });
        await Future.delayed(const Duration(milliseconds: 1400));
        if (mounted) {
          setState(() {
            _showPasskeyModal = false;
            _isLoading = false;
          });
        }
      }
    }
  }

  void _showPasskeyOptionsSheet({String? passkeyId, String? passkeyTitle}) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(passkeyTitle ?? 'Passkey Options'),
        message: const Text('Manage this passkey on your device and account.'),
        actions: [
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(ctx).pop();
              _confirmUnlinkPasskey(
                passkeyId: passkeyId,
                passkeyTitle: passkeyTitle,
              );
            },
            child: const Text('Unlink passkey'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  void _confirmUnlinkPasskey({String? passkeyId, String? passkeyTitle}) {
    if (_passkeys.length < 2 || passkeyId == null || passkeyId.isEmpty || passkeyId == 'local') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add another passkey before removing this one.')),
      );
      return;
    }
    final title = passkeyTitle != null ? 'Unlink $passkeyTitle?' : 'Unlink Passkey?';
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: const Padding(
          padding: EdgeInsets.only(top: 8.0),
          child: Text(
            'You will no longer be able to log in with this passkey until you create a new one.',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Unlink'),
            onPressed: () async {
              Navigator.of(ctx).pop();
              setState(() => _isLoading = true);

              final success = await ref.read(authProvider.notifier).unlinkPasskeyById(passkeyId);
              if (!mounted) return;
              await _syncPasskeys();

              if (mounted) {
                setState(() => _isLoading = false);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      success
                          ? 'Passkey unlinked successfully'
                          : 'Could not remove this passkey',
                    ),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Scaffold(
          backgroundColor: context.colors.scaffoldBackground,
          appBar: CupertinoNavigationBar(
            backgroundColor: context.colors.scaffoldBackground,
            border: null,
            leading: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => Navigator.of(context).pop(_hasPasskey),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.chevron_back,
                    color: CupertinoColors.activeBlue,
                    size: 24,
                  ),
                  Text(
                    'Back',
                    style: TextStyle(
                      color: CupertinoColors.activeBlue,
                      fontSize: 17,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            middle: Text(
              'Passkeys',
              style: TextStyle(
                color: context.colors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          body: SafeArea(
            top: false,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              children: [
                // Hero Header Card
                _buildHeroHeader(),
                const SizedBox(height: 24),

                // Section 1: Saved Passkeys
                _buildSectionHeader('Saved passkeys'),
                if (_hasPasskey)
                  _buildActivePasskeyCard()
                else if (_isCheckingPasskeys)
                  _buildLoadingPasskeyCard()
                else
                  _buildEmptyPasskeyCard(),
                const SizedBox(height: 20),

                // Section 2: Actions
                _buildSectionHeader('Actions'),
                _ListCard(
                  children: [
                    InkWell(
                      onTap: _isLoading ? null : _handleCreatePasskey,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 24,
                              height: 24,
                              child: Center(
                                child: Icon(
                                  LucideIcons.plus,
                                  color: Color(0xFF007AFF),
                                  size: 20,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                _hasPasskey ? 'Add another passkey' : 'Create a passkey',
                                style: const TextStyle(
                                  color: Color(0xFF007AFF),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Icon(
                              LucideIcons.chevronRight,
                              color: context.colors.textSecondary,
                              size: 16,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),

        // Full-screen Blur Modal Overlay with Pip Animation covering AppBar as well
        if (_showPasskeyModal)
          PipPasskeyLoader(
            message: _passkeyMessage,
            task: _passkeyTask,
          ),
      ],
    );
  }

  Widget _buildHeroHeader() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(
            LucideIcons.keyRound,
            color: Color(0xFF007AFF),
            size: 48,
          ),
          SizedBox(height: 16),
          Text(
            'Passwordless Sign-In',
            style: TextStyle(
              color: context.colors.textPrimary,
              fontSize: 19,
              fontWeight: FontWeight.bold,
              letterSpacing: -0.3,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Passkeys allow you to sign in to Sayso seamlessly and securely using your screen lock, fingerprint, or face recognition.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: context.colors.textSecondary,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  String _formatPasskeyDate(dynamic rawDate) {
    if (rawDate == null || rawDate.toString().isEmpty) {
      return 'Active • Passwordless Sign-In';
    }
    try {
      final dt = DateTime.parse(rawDate.toString()).toLocal();
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      return 'Added ${months[dt.month - 1]} ${dt.day}, ${dt.year}';
    } catch (_) {
      return 'Active • Passwordless Sign-In';
    }
  }

  String _getProviderName(Map<String, dynamic> item, int index) {
    final raw = item['provider_name']?.toString().trim() ?? '';
    if (raw.isNotEmpty) return raw;
    final aaguid = item['aaguid']?.toString().toLowerCase() ?? '';
    if (aaguid.startsWith('53414d53-554e-47') || aaguid == '66a0ccb3-bd6a-191f-ee06-e375c50b9846') {
      return 'Samsung Pass';
    }
    if (aaguid == 'ea9b8d66-4d01-1d21-3ce4-b6b48cb575d4' || aaguid == 'ea9b0437-4c14-4e95-8d61-d0a4f9b8897f') {
      return 'Google Password Manager';
    }
    if (aaguid == 'dd4ec289-e01d-41c9-bb89-70fa845d4bf2') {
      return 'iCloud Keychain';
    }
    if (aaguid == 'b5397666-4885-aa6b-cebf-e52262a439a2') {
      return '1Password';
    }
    if (aaguid == '41c098df-dd07-4224-8178-5778832a8ce2') {
      return 'Bitwarden';
    }
    return 'Passkey';
  }

  Widget _buildActivePasskeyCard() {
    final items = _passkeys.isNotEmpty ? _passkeys : [{'id': 'local', 'created_at': ''}];
    return _ListCard(
      children: [
        for (int i = 0; i < items.length; i++) ...[
          if (i > 0) const _CardDivider(),
          () {
            final provider = _getProviderName(items[i], i + 1);
            final title = items.length > 1 ? '$provider #${i + 1}' : provider;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: Center(
                      child: Icon(
                        LucideIcons.keyRound,
                        color: Color(0xFF007AFF),
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: context.colors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _formatPasskeyDate(items[i]['created_at']),
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(36, 36),
                    onPressed: () => _showPasskeyOptionsSheet(
                      passkeyId: items[i]['id']?.toString(),
                      passkeyTitle: title,
                    ),
                    child: Icon(
                      LucideIcons.ellipsis,
                      color: context.colors.textSecondary,
                      size: 20,
                    ),
                  ),
                ],
              ),
            );
          }(),
        ],
      ],
    );
  }

  Widget _buildLoadingPasskeyCard() {
    return _ListCard(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Center(
                  child: CupertinoActivityIndicator(radius: 10),
                ),
              ),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Checking linked passkeys...',
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Fetching from server',
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyPasskeyCard() {
    return _ListCard(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Center(
                  child: Icon(
                    LucideIcons.keyRound,
                    color: context.colors.textSecondary,
                    size: 22,
                  ),
                ),
              ),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No passkeys linked',
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Create a passkey below for fast biometric login.',
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          color: context.colors.textSecondary,
          fontSize: 13.0,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  final List<Widget> children;

  const _ListCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

class _CardDivider extends StatelessWidget {
  const _CardDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 16),
      height: 0.6,
      color: context.colors.divider,
    );
  }
}
