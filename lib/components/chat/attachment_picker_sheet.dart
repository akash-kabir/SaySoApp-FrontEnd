import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../shared/widgets/custom_photo_picker_sheet.dart';
import '../../shared/widgets/chat_prompts.dart';

// Camera captures come back as files directly from the custom gallery.
enum AttachmentType { gallery, document }

/// Shared expandable attachment sheet reusing [CustomPhotoPickerSheet]
/// with an anchored bottom tab bar (Gallery, Document).
class AttachmentPickerSheet extends StatelessWidget {
  final ValueChanged<AttachmentType> onSelected;

  const AttachmentPickerSheet({
    super.key,
    required this.onSelected,
  });

  static Future<dynamic> show(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return showChatSheet<dynamic>(
      context: context,
      gallery: true,
      constraints: BoxConstraints(maxWidth: size.width, maxHeight: size.height),
      builder: (ctx) => AttachmentPickerSheet(
        onSelected: (type) => Navigator.of(ctx).pop(type),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final tabs = [
      const _TabItem(
        type: AttachmentType.gallery,
        label: 'Gallery',
        icon: LucideIcons.image,
        isActive: true,
      ),
      const _TabItem(
        type: AttachmentType.document,
        label: 'File',
        icon: LucideIcons.fileText,
      ),
    ];

    return CustomPhotoPickerSheet(
      enableCrop: false,
      allowMultiSelect: true,
      title: 'All Media',
      bottomActionsBar: Padding(
        padding: EdgeInsets.fromLTRB(14, 0, 14, 10 + bottomInset),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(30),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              height: 60,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: context.colors.inputBackground.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: context.colors.divider, width: 0.6),
              ),
              child: Row(
                children: tabs.map((tab) {
                  return Expanded(
                    child: GestureDetector(
                      onTap: () {
                        if (tab.type != AttachmentType.gallery) {
                          onSelected(tab.type);
                        }
                      },
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        height: 52,
                        decoration: BoxDecoration(
                          color: tab.isActive
                              ? context.colors.textPrimary.withValues(
                                  alpha: 0.12,
                                )
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(26),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              tab.icon,
                              color: tab.isActive
                                  ? context.colors.textPrimary
                                  : context.colors.textSecondary,
                              size: 20,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tab.label,
                              style: TextStyle(
                                color: tab.isActive
                                    ? context.colors.textPrimary
                                    : context.colors.textSecondary,
                                fontSize: 10.5,
                                fontWeight: tab.isActive
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                height: 1.0,
                              ),
                              maxLines: 1,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem {
  final AttachmentType type;
  final String label;
  final IconData icon;
  final bool isActive;

  const _TabItem({
    required this.type,
    required this.label,
    required this.icon,
    this.isActive = false,
  });
}
