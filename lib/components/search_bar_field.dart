import 'package:flutter/material.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Reusable search input field with clear button.
class SearchBarField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;
  final String hintText;

  const SearchBarField({
    super.key,
    required this.controller,
    this.onChanged,
    this.hintText = 'Search',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: context.colors.inputBackground,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Icon(LucideIcons.search, color: context.colors.textSecondary, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              scrollPadding: EdgeInsets.zero,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.search,
              style: TextStyle(color: context.colors.textPrimary, fontSize: 15),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(color: context.colors.textSecondary, fontSize: 15),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: onChanged,
            ),
          ),
          if (controller.text.isNotEmpty)
            GestureDetector(
              onTap: () {
                controller.clear();
                if (onChanged != null) onChanged!('');
              },
              child: Icon(Icons.close, color: context.colors.textSecondary, size: 18),
            ),
        ],
      ),
    );
  }
}
