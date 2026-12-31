import 'package:flutter/material.dart';

import '../../../../components/user_avatar.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_palette.dart';
import '../../../../models/chat_models.dart';
import '../../../../services/api/settings_sync_service.dart';

class PinnedGrid extends StatelessWidget {
  const PinnedGrid({
    super.key,
    required this.chats,
    required this.onOpen,
    required this.onPreview,
  });
  final List<ChatItem> chats;
  final ValueChanged<String> onOpen;
  final ValueChanged<ChatItem> onPreview;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240);
    return AnimatedSize(
      duration: duration,
      alignment: Alignment.topCenter,
      curve: Curves.easeOutCubic,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final width = (bounds.maxWidth - 24).clamp(0.0, 420.0);
          final size = (width / 3 - 22).clamp(42.0, 86.0);
          return Center(
            child: SizedBox(
              width: width,
              child: Column(
                children: [
                  for (
                    var start = 0;
                    start < SettingsSyncService.maxPins;
                    start += 3
                  )
                    Row(
                      children: [
                        for (var i = start; i < start + 3; i++)
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: duration,
                              layoutBuilder: _pinLayout,
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                    opacity: animation,
                                    child: ScaleTransition(
                                      scale: Tween(
                                        begin: .75,
                                        end: 1.0,
                                      ).animate(animation),
                                      child: child,
                                    ),
                                  ),
                              child: i >= chats.length
                                  ? const SizedBox.shrink()
                                  : _cell(context, chats[i], size),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // Reordering briefly renders the same pin in two cells. Only its new
  // position can receive taps or take part in a route transition.
  static Widget _pinLayout(Widget? current, List<Widget> outgoing) =>
      AnimatedSwitcher.defaultLayoutBuilder(current, [
        for (final old in outgoing)
          HeroMode(
            key: old.key,
            enabled: false,
            child: IgnorePointer(child: ExcludeSemantics(child: old)),
          ),
      ]);

  Widget _cell(BuildContext context, ChatItem chat, double size) {
    final unread = chat.unreadCount > 0;
    final avatar = UserAvatar(
      identity: chat.id,
      name: chat.name,
      imageUrl: chat.avatarUrl,
      size: size,
    );
    return Semantics(
      key: ValueKey('pin_${chat.id}'),
      button: true,
      label: unread ? 'Pinned, ${chat.unreadCount} unread' : 'Pinned',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onOpen(chat.id),
        onLongPress: () => onPreview(chat),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(3, 8, 3, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  if (MediaQuery.disableAnimationsOf(context))
                    avatar
                  else
                    Hero(
                      tag: 'inbox-avatar-${chat.id}',
                      transitionOnUserGestures: true,
                      flightShuttleBuilder: avatarFlight,
                      child: avatar,
                    ),
                  if (unread)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppPalette.primaryDark,
                          border: Border.all(
                            width: 2.5,
                            color: context.colors.scaffoldBackground,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                chat.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                  color: unread
                      ? context.colors.textPrimary
                      : context.colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
