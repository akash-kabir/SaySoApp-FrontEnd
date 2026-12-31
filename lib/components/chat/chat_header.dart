import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../features/chat/presentation/providers/conversations_provider.dart';
import '../../services/api/websocket_service.dart';
import '../../services/storage/storage_service.dart';
import '../user_avatar.dart';

class ChatHeader extends StatelessWidget {
  const ChatHeader({
    super.key,
    required this.name,
    required this.avatarUrl,
    required this.onBack,
    required this.onProfile,
    required this.chatId,
    this.isGroup = false,
    required this.presence,
    required this.online,
    this.selectedCount = 0,
  });

  final String name, avatarUrl, presence;
  final VoidCallback onBack;
  final VoidCallback? onProfile;
  final String? chatId;
  final bool isGroup;
  final int selectedCount;
  final bool online;

  static const _avatarSize = 46.0;
  static const _nameSize = 12.0;

  static double height(BuildContext context) =>
      MediaQuery.paddingOf(context).top +
      _avatarSize +
      14 +
      (MediaQuery.textScalerOf(context).scale(_nameSize) * 1.25).ceil();

  @override
  Widget build(BuildContext context) {
    final id = chatId;
    if (id == null || id.isEmpty || selectedCount > 0) {
      return _bar(context, 0);
    }
    return ValueListenableBuilder(
      valueListenable: StorageService.userPrefsBox.listenable(
        keys: [
          'local_groups',
          'hidden_chat_ids',
          'blocked_contacts',
          if (!isGroup) StorageService.nicknameKey,
        ],
      ),
      builder: (context, box, _) {
        final excluded = <String>{
          id,
          ...List<String>.from(box.get('hidden_chat_ids') ?? const []),
        };
        final blocked = Set<String>.from(
          box.get('blocked_contacts') ?? const [],
        );
        final groups = box.get('local_groups');
        final groupIds = <String>{
          if (groups is List)
            for (final g in groups.whereType<Map>())
              if (((g['unreadCount'] as num?) ?? 0) > 0)
                g['id']?.toString() ?? '',
        }..removeAll({...excluded, ''});
        return Consumer(
          builder: (context, ref, _) {
            final count = ref.watch(
              conversationsProvider.select(
                (chats) => chats
                    .where(
                      (chat) =>
                          chat.unreadCount > 0 &&
                          !excluded.contains(chat.peer.id) &&
                          !blocked.contains(chat.peer.id) &&
                          !blocked.contains(chat.peer.name),
                    )
                    .map((chat) => chat.peer.id)
                    .toSet()
                    .union(groupIds)
                    .length,
              ),
            );
            return _bar(context, count);
          },
        );
      },
    );
  }

  Widget _bar(BuildContext context, int unreadChats) {
    final displayName = isGroup
        ? name
        : StorageService.nickname(chatId) ?? name;
    final colors = context.colors;
    final selecting = selectedCount > 0;
    final avatar = UserAvatar(
      imageUrl: avatarUrl,
      identity: chatId,
      name: displayName,
      size: _avatarSize,
      isOnline: online,
    );
    final blue = context.isDarkMode ? const Color(0xFF409CFF) : colors.primary;
    final label = selecting ? 'Cancel selection' : 'Back to chats';
    final backIcon = Icon(
      selecting ? CupertinoIcons.xmark : CupertinoIcons.back,
      color: blue,
      size: selecting ? 21 : 25,
    );
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          height: height(context),
          decoration: BoxDecoration(
            color: colors.scaffoldBackground.withValues(alpha: .76),
            border: Border(bottom: BorderSide(color: colors.divider, width: 0)),
          ),
          child: SafeArea(
            bottom: false,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 74),
                  child: selecting
                      ? Center(
                          child: Text(
                            '$selectedCount message${selectedCount == 1 ? '' : 's'} selected',
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      : Semantics(
                          button: onProfile != null,
                          label: displayName,
                          value: presence,
                          hint: onProfile == null
                              ? null
                              : isGroup
                              ? 'Open group details'
                              : 'Open contact details',
                          child: Tooltip(
                            message: presence,
                            excludeFromSemantics: true,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: onProfile,
                              child: ExcludeSemantics(
                                child: Column(
                                  children: [
                                    const SizedBox(height: 4),
                                    if (chatId == null ||
                                        MediaQuery.disableAnimationsOf(context))
                                      avatar
                                    else
                                      Hero(
                                        tag: 'inbox-avatar-$chatId',
                                        transitionOnUserGestures: true,
                                        child: avatar,
                                      ),
                                    const SizedBox(height: 3),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: colors.textPrimary,
                                              fontSize: _nameSize,
                                              height: 1.25,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        if (onProfile != null) ...[
                                          const SizedBox(width: 2),
                                          Icon(
                                            CupertinoIcons.chevron_forward,
                                            size: 10,
                                            color: colors.textSecondary,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                PositionedDirectional(
                  end: 6,
                  top: 3,
                  child: ValueListenableBuilder(
                    valueListenable: WebSocketService.connection,
                    builder: (_, state, _) => ChatConnectionCue(state),
                  ),
                ),
                PositionedDirectional(
                  start: 4,
                  top: 3,
                  child: Semantics(
                    button: true,
                    label: selecting || unreadChats == 0
                        ? label
                        : '$label, $unreadChats unread ${unreadChats == 1 ? 'chat' : 'chats'}',
                    child: GestureDetector(
                      onTap: onBack,
                      behavior: HitTestBehavior.opaque,
                      child: ExcludeSemantics(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (!selecting &&
                                  chatId?.isNotEmpty == true &&
                                  !MediaQuery.disableAnimationsOf(context))
                                Hero(
                                  tag: 'contact-back-$chatId',
                                  transitionOnUserGestures: true,
                                  child: backIcon,
                                )
                              else
                                backIcon,
                              if (!selecting && unreadChats > 0)
                                Container(
                                  constraints: const BoxConstraints(
                                    minWidth: 19,
                                    minHeight: 19,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.bubbleOutgoing,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    unreadChats > 99 ? '99+' : '$unreadChats',
                                    textScaler: TextScaler.noScaling,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      height: 1,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ChatConnectionCue extends StatelessWidget {
  const ChatConnectionCue(this.state, {super.key});
  final ChatConnection state;

  @override
  Widget build(BuildContext context) {
    if (state == ChatConnection.normal) return const SizedBox.shrink();
    final offline = state == ChatConnection.offline;
    final color = context.colors.textSecondary;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      key: ValueKey(state),
      tween: Tween(begin: 0, end: 1),
      // Keep brief network handovers out of the header.
      duration: reduced
          ? Duration.zero
          : Duration(milliseconds: offline ? 160 : 850),
      curve: offline
          ? Curves.easeOut
          : const Interval(.8, 1, curve: Curves.easeOut),
      builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
      child: Semantics(
        liveRegion: true,
        child: SizedBox(
          width: 66,
          height: 48,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  offline ? Icons.cloud_off_outlined : Icons.sync_rounded,
                  size: 18,
                  color: color,
                ),
                const SizedBox(height: 3),
                Text(
                  offline ? 'Offline' : 'Reconnecting…',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: color,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
