import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/theme_provider.dart';
import '../providers/chat_providers.dart';
import '../components/chat/chat_background.dart';
import '../services/storage/storage_service.dart';
import '../components/info_tiles.dart';
import '../components/settings_page.dart';

class AppearanceSettingsScreen extends ConsumerWidget {
  const AppearanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = InfoTiles(context, rounded: true);
    final appearance = ref.watch(appearanceSettingsProvider);
    final mode = ref.watch(themeModeProvider);
    Future<void> choose(ThemeMode value) async {
      try {
        await ref.read(themeModeProvider.notifier).setTheme(value);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not save appearance. Try again.'),
            ),
          );
        }
      }
    }

    return SettingsPage(
      title: 'Appearance',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          tiles.heading('Theme'),
          tiles.section([
            for (final (value, icon, title) in [
              (ThemeMode.system, LucideIcons.smartphone, 'Match System'),
              (ThemeMode.light, LucideIcons.sun, 'Light Mode'),
              (ThemeMode.dark, LucideIcons.moon, 'Dark Mode'),
            ])
              _option(
                context,
                tiles,
                icon,
                title,
                mode == value,
                () => choose(value),
              ),
          ]),
          tiles.heading('Background'),
          _Preview(appearance.fontSize),
          const SizedBox(height: 8),
          ValueListenableBuilder(
            valueListenable: StorageService.userPrefsBox.listenable(
              keys: [ChatBackground.key(null)],
            ),
            builder: (context, _, _) => tiles.section([
              tiles.row(
                LucideIcons.image,
                'Chat background',
                value: ChatBackground.current(null).label,
                onTap: () => ChatBackground.choose(context, null),
              ),
            ]),
          ),
          const SettingsNote(
            'Individual chat backgrounds stay as you set them.',
          ),
        ],
      ),
    );
  }
}

Widget _option(
  BuildContext context,
  InfoTiles tiles,
  IconData icon,
  String title,
  bool selected,
  VoidCallback onTap,
) => Semantics(
  selected: selected,
  child: tiles.row(
    icon,
    title,
    onTap: onTap,
    trailing: selected
        ? Icon(
            CupertinoIcons.check_mark,
            size: 21,
            color: context.colors.primary,
          )
        : const SizedBox.shrink(),
  ),
);

class AccessibilitySettingsScreen extends ConsumerWidget {
  const AccessibilitySettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = InfoTiles(context, rounded: true);
    final appearance = ref.watch(appearanceSettingsProvider);
    final notifier = ref.read(appearanceSettingsProvider.notifier);
    final size = appearance.fontSize;
    return SettingsPage(
      title: 'Accessibility',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          tiles.heading('Chat text size'),
          _Preview(size),
          const SizedBox(height: 8),
          tiles.section([
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
              child: Column(
                children: [
                  Text(
                    size <= 14
                        ? 'Small'
                        : size >= 17
                        ? 'Large'
                        : 'Default',
                    style: TextStyle(color: context.colors.textPrimary),
                  ),
                  Row(
                    children: [
                      const Text('A', style: TextStyle(fontSize: 13)),
                      Expanded(
                        child: CupertinoSlider(
                          value: size.clamp(13.5, 17.5),
                          min: 13.5,
                          max: 17.5,
                          divisions: 2,
                          activeColor: context.colors.primary,
                          onChanged: notifier.setFontSize,
                        ),
                      ),
                      const Text(
                        'A',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ]),
          tiles.heading('Pinned chats'),
          tiles.section([
            _option(
              context,
              tiles,
              CupertinoIcons.list_bullet,
              'List',
              !appearance.pinGrid,
              () => notifier.setPinGrid(false),
            ),
            _option(
              context,
              tiles,
              CupertinoIcons.square_grid_3x2_fill,
              'Grid',
              appearance.pinGrid,
              () => notifier.setPinGrid(true),
            ),
          ]),
        ],
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview(this.fontSize);
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget bubble(String text, String time, bool mine) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: colors.bubble(mine),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              text,
              style: TextStyle(
                color: colors.bubbleText(mine),
                fontSize: fontSize,
              ),
            ),
            Text(
              time,
              style: TextStyle(
                color: mine ? Colors.white : colors.textSecondary,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: colors.divider),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: Stack(
          children: [
            Positioned.fill(child: ChatBackground.layer(null)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  bubble('Coffee tomorrow?', '10:42 PM', false),
                  const SizedBox(height: 8),
                  bubble('See you at 10!', '10:43 PM', true),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
