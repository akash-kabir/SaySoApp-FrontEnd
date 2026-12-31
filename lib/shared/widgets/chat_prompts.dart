import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;

/// Custom galleries supply their own rounded surface and draggable handle.
Future<T?> showChatSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool gallery = false,
  bool showHandle = true,
  Color? backgroundColor,
  bool scrollControlled = true,
  BoxConstraints? constraints,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: scrollControlled,
  constraints: constraints,
  useSafeArea: !gallery,
  showDragHandle: !gallery && showHandle,
  backgroundColor: gallery
      ? Colors.transparent
      : backgroundColor ?? context.colors.surface,
  barrierColor: Colors.black.withValues(alpha: .54),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  clipBehavior: gallery ? Clip.none : Clip.antiAlias,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Duration(milliseconds: 240),
          reverseDuration: Duration(milliseconds: 180),
        ),
  builder: builder,
);

Future<T?> showInfoSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool scrollControlled = true,
}) => showChatSheet<T>(
  context: context,
  builder: builder,
  scrollControlled: scrollControlled,
  showHandle: false,
  backgroundColor: context.isDarkMode
      ? const Color(0xFF1B1B1E)
      : context.colors.surface,
);

class ChatPreferenceSheet extends StatelessWidget {
  static Color fieldColor(BuildContext context) => context.isDarkMode
      ? const Color(0xFF101012)
      : context.colors.scaffoldBackground;

  const ChatPreferenceSheet({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Keep one continuous bottom inset as the keyboard replaces the nav bar.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return SafeArea(
      top: false,
      bottom: false,
      child: AnimatedPadding(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: keyboard > bottom ? keyboard : bottom),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 46),
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: IconButton(
                      tooltip: 'Cancel',
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(
                        CupertinoIcons.xmark_circle_fill,
                        size: 27,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool?> confirmChatAction(
  BuildContext context, {
  required String title,
  required String action,
  String? message,
  bool destructive = false,
  bool barrierDismissible = false,
}) => showCupertinoDialog<bool>(
  context: context,
  barrierDismissible: barrierDismissible,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  builder: (dialog) => CupertinoAlertDialog(
    title: Text(title),
    content: message == null ? null : Text(message),
    actions: [
      CupertinoDialogAction(
        isDefaultAction: destructive,
        onPressed: () => Navigator.pop(dialog, false),
        child: const Text('Cancel'),
      ),
      CupertinoDialogAction(
        isDefaultAction: !destructive,
        isDestructiveAction: destructive,
        onPressed: () => Navigator.pop(dialog, true),
        child: Text(action),
      ),
    ],
  ),
);
