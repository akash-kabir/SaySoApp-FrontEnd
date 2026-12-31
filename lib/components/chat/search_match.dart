import 'package:flutter/material.dart';

String searchPreview(String message, String? draft, String query) {
  final term = query.trim().toLowerCase();
  if (draft != null && term.isNotEmpty && draft.toLowerCase().contains(term)) {
    return 'Draft: $draft';
  }
  return message;
}

Text searchResultText(String value, {required TextStyle style}) => Text(
  value,
  style: style,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
);

/// Replace old matches immediately, so tapping mid-transition always selects
/// the current result. A row that stays in place does not animate again.
class SearchResultEntry extends StatelessWidget {
  const SearchResultEntry({required super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 145),
      curve: Curves.easeOutCubic,
      builder: (_, t, row) => Opacity(
        opacity: .65 + .35 * t,
        child: Transform.translate(offset: Offset(0, 4 * (1 - t)), child: row),
      ),
      child: child,
    );
  }
}
