import 'package:sayso_app/components/user_avatar.dart';
import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'about_screen.dart';
import 'backup_screen.dart';
import '../components/info_tiles.dart';
import '../shared/widgets/chat_prompts.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../components/info_header.dart';
import '../core/utils/ui_helpers.dart';
import '../services/api/api_service.dart';
import '../services/storage/storage_service.dart';
import '../shared/widgets/custom_photo_picker_sheet.dart';
import 'account_settings_screen.dart';
import 'appearance_settings_screen.dart';
import 'lists_screen.dart';
import 'privacy_settings_screen.dart';
import 'starred_messages_screen.dart';
import 'storage_screen.dart';

class AccountScreen extends StatefulWidget {
  final String? userName;
  final String? avatarUrl;

  const AccountScreen({super.key, this.userName, this.avatarUrl});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  Future<void> _handleChangeProfilePhoto(BuildContext context) async {
    final currentAvatar =
        StorageService.userPrefsBox.get('user_avatar') as String?;

    if (currentAvatar != null &&
        currentAvatar.isNotEmpty &&
        !isGeneratedAvatar(currentAvatar.trim())) {
      await showInfoSheet<void>(
        context: context,
        builder: (ctx) => ChatPreferenceSheet(
          title: 'Profile photo',
          children: [
            ListTile(
              leading: Icon(LucideIcons.image, color: ctx.colors.textPrimary),
              title: Text(
                'Choose another photo',
                style: TextStyle(color: ctx.colors.textPrimary),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSavePhoto(context);
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.trash2, color: Color(0xFFFF453A)),
              title: const Text(
                'Remove photo',
                style: TextStyle(color: Color(0xFFFF453A)),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await StorageService.userPrefsBox.delete('user_avatar');
                clearAvatarCache();
                if (mounted) setState(() {});
                try {
                  await ApiService.post(
                    '/users/profile',
                    body: {'avatar_base64': ''},
                  );
                } catch (e) {
                  debugPrint(
                    '⚠️ [AccountScreen] Remove avatar from backend failed: $e',
                  );
                }
              },
            ),
          ],
        ),
      );
    } else {
      _pickAndSavePhoto(context);
    }
  }

  Future<void> _pickAndSavePhoto(BuildContext context) async {
    final file = await CustomPhotoPickerSheet.show(
      context,
      enableCrop: true,
      cropStyle: CropStyle.circle,
    );
    if (file != null && mounted) {
      final bytes = await file.readAsBytes();
      final base64Image = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      await StorageService.userPrefsBox.put('user_avatar', base64Image);
      clearAvatarCache();
      if (mounted) setState(() {});
      try {
        await ApiService.post(
          '/users/profile',
          body: {'avatar_base64': base64Image},
        );
      } catch (e) {
        debugPrint('⚠️ [AccountScreen] Save avatar to backend failed: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: StorageService.userPrefsBox.listenable(
        keys: ['user_name', 'user_handle', 'user_avatar', 'phone_number'],
      ),
      builder: (context, Box box, _) {
        final storedName = box.get('user_name') as String?;
        final storedPhone = box.get('phone_number') as String?;
        final storedAvatar = box.get('user_avatar') as String?;

        final effectiveUserName =
            (storedName != null && storedName.trim().isNotEmpty)
            ? storedName.trim()
            : (storedPhone != null && storedPhone.trim().isNotEmpty
                  ? storedPhone.trim()
                  : (widget.userName != null &&
                            widget.userName!.trim().isNotEmpty
                        ? widget.userName!.trim()
                        : 'Profile'));

        final effectiveAvatar =
            (storedAvatar != null && storedAvatar.isNotEmpty)
            ? storedAvatar
            : (widget.avatarUrl ?? '');

        final handle = (box.get('user_handle') as String? ?? '')
            .trim()
            .replaceFirst(RegExp(r'^@'), '');
        final tiles = InfoTiles(context, rounded: true);
        Widget setting(IconData icon, String title, WidgetBuilder page) =>
            tiles.row(
              icon,
              title,
              onTap: () => Navigator.of(
                context,
              ).push(CupertinoPageRoute<void>(builder: page)),
            );

        final diameter = InfoHeader.profileDiameter(context);
        return InfoScaffold(
          onBack: Navigator.canPop(context)
              ? () => Navigator.maybePop(context)
              : null,
          body: CustomScrollView(
            physics: InfoHeader.physics,
            slivers: [
              InfoHeader(
                name: effectiveUserName,
                subtitle: handle.isEmpty ? '' : '@$handle',
                onSubtitleTap: handle.isEmpty
                    ? null
                    : () async {
                        await Clipboard.setData(
                          ClipboardData(text: '@$handle'),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Username copied')),
                          );
                        }
                      },
                avatarTag: InfoHeader.accountAvatarTag,
                avatarActionLabel: 'Change profile photo',
                onAvatarTap: (_) => _handleChangeProfilePhoto(context),
                avatar: Stack(
                  children: [
                    UserAvatar(
                      identity: StorageService.historyOwner,
                      name: effectiveUserName,
                      imageUrl: effectiveAvatar,
                      size: diameter,
                    ),
                    PositionedDirectional(
                      end: diameter * .06,
                      bottom: diameter * .06,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: context.colors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: context.colors.scaffoldBackground,
                            width: 3,
                          ),
                        ),
                        child: const SizedBox.square(
                          dimension: 44,
                          child: Icon(
                            LucideIcons.camera,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    children: [
                      tiles.section([
                        setting(
                          LucideIcons.folder,
                          'Lists',
                          (_) => const ListsScreen(),
                        ),
                        setting(
                          LucideIcons.star,
                          'Starred',
                          (_) => const StarredMessagesScreen(),
                        ),
                      ]),
                      const SizedBox(height: 20),
                      tiles.section([
                        setting(
                          LucideIcons.userRound,
                          'Account',
                          (_) => const AccountSettingsScreen(),
                        ),
                        setting(
                          LucideIcons.shieldCheck,
                          'Security',
                          (_) => const AccountSettingsScreen.security(),
                        ),
                        setting(
                          LucideIcons.lock,
                          'Privacy',
                          (_) => const PrivacySettingsScreen(),
                        ),
                        setting(
                          LucideIcons.palette,
                          'Appearance',
                          (_) => const AppearanceSettingsScreen(),
                        ),
                        setting(
                          LucideIcons.accessibility,
                          'Accessibility',
                          (_) => const AccessibilitySettingsScreen(),
                        ),
                        setting(
                          LucideIcons.hardDrive,
                          'Storage',
                          (_) => const StorageScreen(),
                        ),
                        if (defaultTargetPlatform == TargetPlatform.android)
                          setting(
                            LucideIcons.archive,
                            'Backup',
                            (_) => const BackupScreen(),
                          ),
                      ]),
                      const SizedBox(height: 24),
                      tiles.section([
                        setting(
                          LucideIcons.info,
                          'About',
                          (_) => const AboutScreen(),
                        ),
                      ]),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
