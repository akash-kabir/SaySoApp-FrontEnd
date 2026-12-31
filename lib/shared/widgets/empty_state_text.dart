import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

class EmptyStateText extends StatelessWidget {
  const EmptyStateText(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: context.colors.textSecondary,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
  );
}
