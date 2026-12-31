import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme/app_colors.dart';

class InfoTiles {
  const InfoTiles(this.context, {this.rounded = false});
  final BuildContext context;
  final bool rounded;

  Widget heading(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: context.colors.textSecondary,
        ),
      ),
    ),
  );

  Widget section(List<Widget> children) {
    if (rounded) {
      return Column(
        spacing: 8,
        children: [
          for (final row in children)
            Material(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(28),
              clipBehavior: Clip.antiAlias,
              child: row,
            ),
        ],
      );
    }
    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, row) in children.indexed) ...[
            if (i > 0)
              Divider(
                height: .6,
                thickness: .6,
                indent: 50,
                color: context.colors.divider,
              ),
            row,
          ],
        ],
      ),
    );
  }

  Widget row(
    IconData icon,
    String title, {
    VoidCallback? onTap,
    String? value,
    Widget? trailing,
    Widget? avatar,
    bool destructive = false,
    bool expanded = false,
    bool? toggle,
    ValueChanged<bool>? onChanged,
  }) {
    final colors = context.colors;
    final color = destructive
        ? (context.isDarkMode
              ? const Color(0xFFFF453A)
              : const Color(0xFFC62828))
        : colors.textPrimary;
    return InkWell(
      onTap:
          onTap ??
          (onChanged != null && toggle != null
              ? () => onChanged(!toggle)
              : null),
      child: Container(
        constraints: BoxConstraints(minHeight: rounded ? 56 : 48),
        padding: EdgeInsets.symmetric(
          horizontal: rounded ? 20 : 16,
          vertical: 4,
        ),
        child: Row(
          children: [
            avatar ?? Icon(icon, color: color, size: 20),
            SizedBox(width: avatar == null ? 14 : 10),
            Expanded(
              child: Text(
                title,
                maxLines: avatar != null ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ),
            if (value != null) ...[
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .37,
                ),
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.textSecondary, fontSize: 15),
                ),
              ),
              const SizedBox(width: 8),
            ],
            if (trailing != null)
              trailing
            else if (toggle != null)
              CupertinoSwitch(
                value: toggle,
                onChanged: onChanged,
                activeTrackColor: colors.primary,
              )
            else if (!destructive && onTap != null)
              Icon(
                expanded ? LucideIcons.chevronDown : LucideIcons.chevronRight,
                size: 16,
                color: colors.textSecondary,
              ),
          ],
        ),
      ),
    );
  }
}
