import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../services/storage/storage_service.dart';
import '../../shared/widgets/chat_prompts.dart';
import '../../shared/widgets/custom_photo_picker_sheet.dart';

enum ChatBackground {
  system('Default', null),
  custom('Custom photo', null),
  sky('Sky', Color(0xFF3196FF)),
  mint('Mint', Color(0xFF19AD86)),
  lilac('Lilac', Color(0xFF9978F0)),
  rose('Rose', Color(0xFFE65E86)),
  sand('Sand', Color(0xFFE2A339));

  const ChatBackground(this.label, this.tint);
  final String label;
  final Color? tint;

  Color color(BuildContext context) {
    final base = context.colors.scaffoldBackground;
    if (tint == null) return base;
    return Color.alphaBlend(
      tint!.withValues(alpha: context.isDarkMode ? .16 : .11),
      base,
    );
  }

  static String key(String? peer) => peer == null
      ? 'default_background:${StorageService.historyOwner}'
      : 'background:${StorageService.historyOwner}:$peer';

  static Object? _saved(String? peer) {
    final prefs = StorageService.userPrefsBox;
    return prefs.get(key(peer)) ?? (peer == null ? null : prefs.get(key(null)));
  }

  static ChatBackground current(String? peer) {
    final saved = _saved(peer);
    if (saved is Uint8List && saved.isNotEmpty) return custom;
    return values
            .where((item) => item != custom && item.name == saved)
            .firstOrNull ??
        system;
  }

  static Widget layer(String? peer, {Widget? child}) => ValueListenableBuilder(
    valueListenable: StorageService.userPrefsBox.listenable(
      keys: [if (peer != null) key(peer), key(null)],
    ),
    child: child,
    builder: (context, prefs, content) {
      final saved = _saved(peer);
      return ColoredBox(
        color: current(peer).color(context),
        child: saved is Uint8List && saved.isNotEmpty
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    saved,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                  ColoredBox(
                    color: context.colors.scaffoldBackground.withValues(
                      alpha: context.isDarkMode ? .38 : .24,
                    ),
                  ),
                  ?content,
                ],
              )
            : content,
      );
    },
  );

  static Future<void> choose(BuildContext context, String? peer) async {
    final storageKey = key(peer);
    final selected = current(peer);
    final inherit = Object();
    final choice = await showInfoSheet<Object>(
      context: context,
      builder: (context) {
        final colors = context.colors;
        final saved = _saved(peer);
        final presets = values.where((item) => item != custom).toList();
        return ChatPreferenceSheet(
          title: 'Background',
          children: [
            Material(
              color: ChatPreferenceSheet.fieldColor(context),
              borderRadius: BorderRadius.circular(22),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                leading: saved is Uint8List
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(
                          saved,
                          width: 42,
                          height: 42,
                          cacheWidth: 128,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.photo_outlined),
                        ),
                      )
                    : Icon(
                        Icons.add_photo_alternate_outlined,
                        color: colors.primary,
                        size: 26,
                      ),
                title: Text(
                  custom.label,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  selected == custom
                      ? 'Choose a different photo'
                      : 'Choose from your gallery',
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                ),
                trailing: Icon(
                  selected == custom
                      ? Icons.check_circle_rounded
                      : Icons.chevron_right_rounded,
                  color: selected == custom
                      ? colors.primary
                      : colors.textSecondary,
                ),
                onTap: () => Navigator.pop(context, custom),
              ),
            ),
            const SizedBox(height: 20),
            LayoutBuilder(
              builder: (context, constraints) {
                final count =
                    constraints.maxWidth < 265 ||
                        MediaQuery.textScalerOf(context).scale(14) > 21
                    ? 2
                    : 3;
                final width = (constraints.maxWidth - 12 * (count - 1)) / count;
                return Wrap(
                  spacing: 12,
                  runSpacing: 14,
                  children: [
                    for (final preset in presets)
                      SizedBox(
                        width: width,
                        child: _BackgroundSwatch(preset, selected == preset),
                      ),
                  ],
                );
              },
            ),
            if (peer != null &&
                StorageService.userPrefsBox.containsKey(storageKey))
              TextButton(
                onPressed: () => Navigator.pop(context, inherit),
                child: const Text('Use app background'),
              )
            else
              const SizedBox(height: 18),
            Text(
              peer == null
                  ? 'Applies to chats without a custom background.'
                  : 'Only you see this background.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          ],
        );
      },
    );
    if (choice == null || !context.mounted || storageKey != key(peer)) return;
    try {
      if (choice == custom) {
        final file = await CustomPhotoPickerSheet.show(
          context,
          wallpaper: true,
          title: 'Choose background',
        );
        if (file == null || !context.mounted || storageKey != key(peer)) return;
        final bytes = await file.readAsBytes();
        if (!context.mounted || storageKey != key(peer)) return;
        if (bytes.isEmpty) throw const FormatException();
        // Use the encrypted per-account preference store. A preset replaces
        // the photo in the same slot, without touching the original image.
        await StorageService.userPrefsBox.put(storageKey, bytes);
      } else if (choice == inherit) {
        await StorageService.userPrefsBox.delete(storageKey);
      } else if (choice is ChatBackground) {
        await StorageService.userPrefsBox.put(storageKey, choice.name);
      }
    } catch (_) {
      if (context.mounted && storageKey == key(peer)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not set background. Try again.')),
        );
      }
    }
  }
}

class _BackgroundSwatch extends StatelessWidget {
  const _BackgroundSwatch(this.preset, this.selected);
  final ChatBackground preset;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget bubble(bool outgoing, double factor) => Align(
      alignment: outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: factor,
        child: Container(
          height: 11,
          decoration: BoxDecoration(
            color: outgoing ? colors.bubbleOutgoing : colors.bubbleIncoming,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider, width: .5),
          ),
        ),
      ),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => Navigator.pop(context, preset),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: preset.color(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: selected ? colors.primary : colors.divider,
                  width: 2,
                ),
              ),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.topRight,
                    child: SizedBox.square(
                      dimension: 17,
                      child: selected
                          ? Icon(
                              Icons.check_circle,
                              size: 17,
                              color: colors.primary,
                            )
                          : null,
                    ),
                  ),
                  bubble(false, .6),
                  const SizedBox(height: 5),
                  bubble(true, .74),
                  const SizedBox(height: 5),
                  bubble(false, .42),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              preset.label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? colors.primary : colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
