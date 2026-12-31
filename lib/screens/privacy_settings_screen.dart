import '../services/device_lock.dart';
import '../services/analytics/analytics_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../providers/chat_providers.dart';
import '../services/api/settings_sync_service.dart';
import '../services/storage/storage_service.dart';

import 'package:hive_flutter/hive_flutter.dart';
import '../components/info_tiles.dart';
import '../components/user_avatar.dart';
import '../components/settings_page.dart';

class PrivacySettingsScreen extends ConsumerWidget {
  const PrivacySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(privacySettingsProvider);
    final notifier = ref.read(privacySettingsProvider.notifier);
    final tiles = InfoTiles(context, rounded: true);
    return SettingsPage(
      title: 'Privacy',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
        children: [
          tiles.heading('Chats'),
          tiles.section([
            _BlockedList(
              builder: (ids) => tiles.row(
                LucideIcons.ban,
                'Blocked chats',
                value: ids.length.toString(),
                onTap: () => Navigator.push(
                  context,
                  CupertinoPageRoute<void>(
                    builder: (_) => const BlockedChatsScreen(),
                  ),
                ),
              ),
            ),
            tiles.row(
              LucideIcons.checkCheck,
              'Read receipts',
              toggle: state.readReceipts,
              onChanged: notifier.toggleReadReceipts,
            ),
            tiles.row(
              LucideIcons.lock,
              'App lock',
              toggle: state.appLockEnabled,
              onChanged: (enabled) async {
                if (!await DeviceLock.confirmChange(context) ||
                    !context.mounted) {
                  return;
                }
                try {
                  await notifier.toggleAppLock(enabled);
                } catch (_) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not save App lock. Try again.'),
                    ),
                  );
                }
              },
            ),
          ]),
          const SettingsNote(
            'Read receipts are always sent in groups. App lock uses your device screen lock when you open SaySo or return to it.',
          ),
          if (AnalyticsService.supported) ...[
            tiles.heading('Analytics'),
            tiles.section([
              ValueListenableBuilder<bool>(
                valueListenable: AnalyticsService.enabled,
                builder: (context, enabled, _) => tiles.row(
                  LucideIcons.chartNoAxesColumn,
                  'Share usage analytics',
                  toggle: enabled,
                  onChanged: (value) async {
                    try {
                      await AnalyticsService.setEnabled(value);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Could not save analytics preference.',
                            ),
                          ),
                        );
                      }
                    }
                  },
                ),
              ),
            ]),
            const SettingsNote(
              'Share app activity, approximate country and device information with PostHog. Messages and contacts stay private. Applies to all accounts on this device.',
            ),
          ],
        ],
      ),
    );
  }
}

class _BlockedList extends StatelessWidget {
  const _BlockedList({required this.builder});
  final Widget Function(List<String>) builder;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: StorageService.userPrefsBox.listenable(
      keys: ['blocked_contacts'],
    ),
    builder: (_, box, _) => builder(
      (box.get('blocked_contacts') as List? ?? const [])
          .whereType<String>()
          .toSet()
          .toList(),
    ),
  );
}

class BlockedChatsScreen extends StatelessWidget {
  const BlockedChatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tiles = InfoTiles(context, rounded: true);
    return SettingsPage(
      title: 'Blocked chats',
      child: _BlockedList(
        builder: (ids) {
          if (ids.isEmpty) {
            return Center(
              child: Text(
                'No blocked chats',
                style: TextStyle(color: context.colors.textSecondary),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: ids.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final id = ids[index];
              final raw = StorageService.contactsBox.get(id);
              final contact = raw is Map ? raw : const {};
              final name =
                  StorageService.nickname(id) ??
                  contact['name']?.toString() ??
                  contact['username']?.toString() ??
                  id;
              return tiles.section([
                tiles.row(
                  LucideIcons.user,
                  name,
                  avatar: UserAvatar(
                    identity: id,
                    name: name,
                    imageUrl: contact['avatar_url']?.toString() ?? '',
                    size: 38,
                  ),
                  trailing: TextButton(
                    onPressed: () async {
                      final prefs = StorageService.userPrefsBox;
                      final owner = StorageService.historyOwner;
                      final remaining = List<String>.from(
                        prefs.get('blocked_contacts') ?? const [],
                      )..removeWhere((value) => value == id);
                      await prefs.put('blocked_contacts', remaining);
                      if (owner != StorageService.historyOwner) return;
                      await SettingsSyncService.pushBlockedIds(remaining);
                    },
                    child: const Text('Unblock'),
                  ),
                ),
              ]);
            },
          );
        },
      ),
    );
  }
}
