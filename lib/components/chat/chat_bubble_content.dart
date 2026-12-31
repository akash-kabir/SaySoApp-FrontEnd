import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/chat_providers.dart';

/// Watches the user's configured chat font size from [appearanceSettingsProvider]
/// when mounted inside a [ProviderScope], falling back to `null` otherwise.
Widget buildWithAppearanceFontSize(
  BuildContext context,
  Widget Function(BuildContext context, double? fontSize) builder,
) {
  if (context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() ==
      null) {
    return builder(context, null);
  }
  return Consumer(
    builder: (context, ref, _) {
      final fontSize = ref.watch(
        appearanceSettingsProvider.select((s) => s.fontSize),
      );
      return builder(context, fontSize);
    },
  );
}

/// Intelligent chat bubble layout that places timestamps/receipts inline
/// beside single-line text without unnecessary line breaks, or flows them
/// as trailing inline metadata for multi-line messages.
class ChatBubbleContent extends StatelessWidget {
  final String text;
  final TextStyle textStyle;
  final Widget metadata;
  final double metadataWidth;

  const ChatBubbleContent({
    super.key,
    required this.text,
    required this.textStyle,
    required this.metadata,
    this.metadataWidth = 58.0,
  });

  @override
  Widget build(BuildContext context) {
    return buildWithAppearanceFontSize(context, (context, appearanceFontSize) {
      final effectiveStyle = appearanceFontSize != null
          ? textStyle.copyWith(fontSize: appearanceFontSize)
          : textStyle;

      return LayoutBuilder(
        builder: (context, constraints) {
          final textScaler = MediaQuery.textScalerOf(context);
          final textPainter = TextPainter(
            text: TextSpan(text: text, style: effectiveStyle),
            textDirection: Directionality.of(context),
            textScaler: textScaler,
          )..layout(maxWidth: double.infinity);

          // If the text naturally fits on 1 line with the metadata beside it within bubble width
          final double textWidth = textPainter.width;
          if (textWidth + metadataWidth + 8 <= constraints.maxWidth) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  text,
                  style: effectiveStyle,
                ),
                const SizedBox(width: 8),
                Transform.translate(
                  offset: const Offset(0, 3.5),
                  child: metadata,
                ),
              ],
            );
          }

          // Otherwise multi-line text: wrap normally with metadata trailing inline at bottom
          return Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: text,
                  style: effectiveStyle,
                ),
                const WidgetSpan(
                  child: SizedBox(width: 8),
                ),
                WidgetSpan(
                  alignment: PlaceholderAlignment.bottom,
                  child: Transform.translate(
                    offset: const Offset(0, 3.5),
                    child: metadata,
                  ),
                ),
              ],
            ),
          );
        },
      );
    });
  }
}
