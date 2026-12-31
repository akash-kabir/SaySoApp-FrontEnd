import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../components/chat/search_match.dart';
import '../components/info_header.dart';
import '../components/user_avatar.dart';
import '../core/theme/app_colors.dart' show BuildContextColors;
import '../core/theme/app_palette.dart';
import '../features/chat/presentation/chat_inbox.dart';
import '../features/chat/presentation/providers/chat_lists_provider.dart';
import '../features/chat/presentation/providers/conversations_provider.dart';
import '../features/chat/presentation/providers/groups_provider.dart'
    show GroupsService;
import '../features/chat/presentation/widgets/inbox_preview.dart';
import '../features/chat/presentation/widgets/new_chat_picker_sheet.dart';
import '../features/chat/presentation/widgets/pinned_grid.dart';
import '../models/chat_models.dart';
import '../providers/chat_providers.dart' show appearanceSettingsProvider;
import '../services/api/settings_sync_service.dart';
import '../services/api/websocket_service.dart';
import '../services/notification/chat_alerts.dart';
import '../services/storage/storage_service.dart';
import '../shared/widgets/empty_state_text.dart';
import 'account_screen.dart';
import 'lists_screen.dart';

class ChatsScreen extends ConsumerStatefulWidget {
  final ValueChanged<String> onChatClick;
  final ValueChanged<ChatItem>? onChatInfo;

  const ChatsScreen({super.key, required this.onChatClick, this.onChatInfo});

  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen> {
  final ScrollController _scrollController = ScrollController();

  final _filtersVisible = ValueNotifier(false);
  String? _activeFilter; // 'unread' | 'groups' | null
  double _pointerDownX = 0.0;
  double _pointerDownY = 0.0;
  bool _pointerDownAtTop = false;
  String? _gestureAxis; // 'vertical' | 'horizontal' | null
  Timer? _filterCollapseTimer;

  @override
  void dispose() {
    _filterCollapseTimer?.cancel();
    _filtersVisible.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _revealFilterRow() {
    _filterCollapseTimer?.cancel();
    if (!_filtersVisible.value) {
      HapticFeedback.selectionClick();
      _filtersVisible.value = true;
    }
    _scheduleAutoCollapse();
  }

  void _scheduleAutoCollapse() {
    _filterCollapseTimer?.cancel();
    if (_activeFilter != null) return;
    _filterCollapseTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && _activeFilter == null && _filtersVisible.value) {
        _filtersVisible.value = false;
      }
    });
  }

  void _collapseFilterRow() {
    _filterCollapseTimer?.cancel();
    if (_filtersVisible.value) {
      _filtersVisible.value = false;
    }
  }

  void _toggleFilter(String key) {
    HapticFeedback.selectionClick();
    setState(() {
      _activeFilter = _activeFilter == key ? null : key;
    });
    if (_activeFilter == null) {
      _scheduleAutoCollapse();
    } else {
      _filterCollapseTimer?.cancel();
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointerDownX = event.position.dx;
    _pointerDownY = event.position.dy;
    _pointerDownAtTop =
        !_scrollController.hasClients || _scrollController.offset <= 2.0;
    _gestureAxis = null;
  }

  void _onPointerMove(PointerMoveEvent event) {
    final dx = event.position.dx - _pointerDownX;
    final dy = event.position.dy - _pointerDownY;

    // Only a vertical pull reveals filters. Dismissible handles horizontal swipes.
    if (_gestureAxis == null && (dx.abs() > 8.0 || dy.abs() > 8.0)) {
      if (dx.abs() >= dy.abs()) {
        _gestureAxis = 'horizontal';
      } else {
        _gestureAxis = 'vertical';
      }
    }

    if (_gestureAxis == 'horizontal') return;

    if (_pointerDownAtTop && dy > 28.0 && !_filtersVisible.value) {
      _pointerDownAtTop = false;
      _revealFilterRow();
    } else if (dy < -20.0 && _filtersVisible.value && _activeFilter == null) {
      _pointerDownAtTop = false;
      _collapseFilterRow();
    }
  }

  void _onPointerEnd(PointerEvent _) {
    _pointerDownAtTop = false;
    _gestureAxis = null;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0.0;
      if (delta > 3.0 && _filtersVisible.value && _activeFilter == null) {
        _collapseFilterRow();
      }
    }
    return false;
  }

  Widget _buildFilterChip({
    required String label,
    required String filterKey,
    int? count,
  }) {
    final isActive = _activeFilter == filterKey;
    return GestureDetector(
      onTap: () => _toggleFilter(filterKey),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: isActive
              ? AppPalette.primaryDark
              : context.colors.inputBackground,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              count != null && count > 0 ? '$label ($count)' : label,
              style: TextStyle(
                color: isActive ? Colors.white : context.colors.textPrimary,
                fontSize: 13.5,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openFullSearch(List<ChatItem> chats) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: reduced
            ? Duration.zero
            : const Duration(milliseconds: 255),
        reverseTransitionDuration: reduced
            ? Duration.zero
            : const Duration(milliseconds: 195),
        pageBuilder: (_, _, _) => _MessagesSearchScreen(
          chats: chats,
          onPreview: _preview,
          onSelectChat: (id) {
            Navigator.of(context).pop();
            widget.onChatClick(id);
          },
        ),
        transitionsBuilder: (_, animation, _, child) {
          if (reduced) return child;
          final curved = animation.drive(
            CurveTween(curve: Curves.easeOutCubic),
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.04),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  String _formatTime(DateTime dt, {required bool use24Hour}) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inDays == 0 && now.day == dt.day) {
      final minute = dt.minute.toString().padLeft(2, '0');
      if (use24Hour) {
        return '${dt.hour.toString().padLeft(2, '0')}:$minute';
      }
      final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final period = dt.hour >= 12 ? 'PM' : 'AM';
      return '$hour12:$minute $period';
    }
    if (diff.inDays == 1 || (now.day - dt.day == 1 && diff.inDays == 0)) {
      return 'Yesterday';
    }
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  void _togglePin(String id) {
    final pins = SettingsSyncService.pinnedChats;
    final pinning = !pins.remove(id);
    if (pinning) {
      // Hidden or no longer available chats should not consume the six slots.
      pins.retainAll(_availableIds);
      if (pins.length >= SettingsSyncService.maxPins) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('You can pin up to 6 chats. Unpin one first.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        return;
      }
      pins.add(id);
    }
    HapticFeedback.mediumImpact();
    SettingsSyncService.savePins(pins);
    if (pinning &&
        _scrollController.hasClients &&
        _scrollController.offset > 0) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _scrollController.jumpTo(0);
      } else {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 290),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  Set<String> _availableIds = {};

  Future<void> _preview(ChatItem chat) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final owner = StorageService.historyOwner;
    final version = StorageService.sessionVersion;
    HapticFeedback.selectionClick();
    final choice = await showInboxPreview(context, chat);
    if (!mounted ||
        version != StorageService.sessionVersion ||
        owner != StorageService.historyOwner ||
        choice == null) {
      return;
    }
    switch (choice) {
      case PreviewAction.pin:
        if (chat.isPinned ==
            SettingsSyncService.pinnedChats.contains(chat.id)) {
          _togglePin(chat.id);
        }
      case PreviewAction.info:
        widget.onChatInfo?.call(chat);
      case PreviewAction.read:
        try {
          await _markRead(owner, chat);
        } catch (_) {
          if (!mounted || owner != StorageService.historyOwner) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not mark this chat as read. Try again.'),
            ),
          );
        }
    }
  }

  Future<void> _markRead(String owner, ChatItem chat) async {
    if (owner.isEmpty || chat.unreadCount == 0) return;
    if (chat.isGroup) {
      String? latest() =>
          (StorageService.userPrefsBox.get('local_groups') as List?)
              ?.whereType<Map>()
              .where((g) => g['id'] == chat.id)
              .firstOrNull?['lastMessageId']
              ?.toString();
      final id = chat.lastMessageId;
      if (id == null ||
          id.isEmpty ||
          !await GroupsService.markGroupRead(chat.id, owner, id)) {
        throw StateError('Group read not confirmed');
      }
      if (!mounted || StorageService.historyOwner != owner || latest() != id) {
        return;
      }
    } else {
      Conversation? current() => ref
          .read(conversationsProvider)
          .where((c) => c.peer.id == chat.id)
          .firstOrNull;
      final before = current();
      if (before == null || before.unreadCount == 0) return;
      if (before.lastMessageId != chat.lastMessageId ||
          before.unreadCount != chat.unreadCount) {
        throw StateError('Newer messages arrived');
      }
      final rows = await StorageService.historyRepository.loadLatest(
        owner,
        'direct',
        chat.id,
        limit: before.unreadCount + 40,
      );
      if (!mounted || StorageService.historyOwner != owner) return;
      final after = current();
      if (after == null ||
          before.lastMessageId != after.lastMessageId ||
          before.lastMessageTime != after.lastMessageTime ||
          before.unreadCount != after.unreadCount) {
        return;
      }
      if (chat.lastMessageId != null &&
          rows.lastOrNull?['id'] != chat.lastMessageId) {
        throw StateError('Waiting for latest message');
      }
      final ids = rows.reversed
          .where(
            (m) =>
                m['sender_id'] == chat.id &&
                m['is_me'] != true &&
                m['is_deleted'] != true &&
                m['status'] != 'deleted' &&
                m['text'] != '[deleted]',
          )
          .map((m) => m['id'])
          .whereType<String>()
          .take(before.unreadCount)
          .toList();
      if (ids.isEmpty) throw StateError('Waiting for local history');
      WebSocketService.sendReadAck(chat.id, ids);
      ref.read(conversationsProvider.notifier).markAsRead(chat.id);
    }
    await ChatAlerts.clear(owner, chat.id);
  }

  void _deleteChat(String id, String name) {
    HapticFeedback.mediumImpact();
    SettingsSyncService.setChatHidden(id, true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Chat with $name deleted'),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Undo',
          textColor: AppPalette.primaryDark,
          onPressed: () {
            if (mounted) SettingsSyncService.setChatHidden(id, false);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final grid = ref.watch(appearanceSettingsProvider.select((s) => s.pinGrid));
    return ValueListenableBuilder(
      valueListenable: StorageService.userPrefsBox.listenable(
        keys: [
          'local_groups',
          'blocked_contacts',
          'hidden_chat_ids',
          'pinned_chat_ids',
          StorageService.nicknameKey,
        ],
      ),
      builder: (context, _, _) {
        final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
        final inbox = buildChatInbox(
          conversations: ref.watch(conversationsProvider),
          rawGroups: StorageService.userPrefsBox.get('local_groups'),
          lists: ref.watch(chatListsProvider),
          activeFilter: _activeFilter,
          pinnedIds: SettingsSyncService.pinnedChats,
          hiddenIds: SettingsSyncService.hiddenChats,
          blockedIds: Set<String>.from(
            StorageService.userPrefsBox.get('blocked_contacts') ?? const [],
          ),
          nickname: StorageService.nickname,
          formatTime: (dt) => _formatTime(dt, use24Hour: use24Hour),
        );

        _availableIds = {for (final chat in inbox.allChats) chat.id};
        final topInset = MediaQuery.viewPaddingOf(context).top;
        final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

        return Scaffold(
          backgroundColor: context.colors.scaffoldBackground,
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              // The header participates in layout, including every frame of the filter animation.
              Column(
                children: [
                  _header(topInset, inbox.customLists, inbox.unreadChatCount),
                  _chatList(inbox.filteredChats, bottomInset, grid),
                ],
              ),
              // Floating search and compose controls.
              Positioned(
                left: 14,
                right: 14,
                bottom: bottomInset + 14,
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _openFullSearch(inbox.allChats),
                        child: Hero(
                          tag: 'messages_search_bar',
                          child: Material(
                            color: Colors.transparent,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(24),
                              child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: 20,
                                  sigmaY: 20,
                                ),
                                child: Container(
                                  height: 46,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  decoration: BoxDecoration(
                                    color: context.colors.inputBackground
                                        .withValues(alpha: 0.94),
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        CupertinoIcons.search,
                                        color: context.colors.textSecondary,
                                        size: 18,
                                      ),
                                      SizedBox(width: 8),
                                      Text(
                                        'Search',
                                        style: TextStyle(
                                          color: context.colors.textSecondary,
                                          fontSize: 15.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ClipOval(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: GestureDetector(
                          onTap: () => NewChatPickerSheet.show(context),
                          child: Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: context.colors.inputBackground.withValues(
                                alpha: 0.94,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              LucideIcons.squarePen,
                              color: context.colors.textPrimary,
                              size: 19,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _header(
    double topInset,
    List<ChatList> customLists,
    int unreadChatCount,
  ) {
    return ValueListenableBuilder<bool>(
      valueListenable: _filtersVisible,
      builder: (context, visible, _) => Container(
        padding: EdgeInsets.fromLTRB(16, topInset + 12, 16, 10),
        color: context.colors.scaffoldBackground,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    'Messages',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      height: 1.1,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AccountScreen()),
                    );
                  },
                  child: ValueListenableBuilder(
                    valueListenable: StorageService.userPrefsBox.listenable(
                      keys: const ['user_avatar', 'user_name', 'user_handle'],
                    ),
                    builder: (context, Box box, _) {
                      final avatar = box.get('user_avatar') as String?;
                      final name = (box.get('user_name') as String? ?? '')
                          .trim();
                      final handle = (box.get('user_handle') as String? ?? '')
                          .trim();
                      return HeroMode(
                        enabled: !MediaQuery.disableAnimationsOf(context),
                        child: Hero(
                          tag: InfoHeader.accountAvatarTag,
                          transitionOnUserGestures: true,
                          child: UserAvatar(
                            imageUrl: avatar ?? '',
                            identity: StorageService.historyOwner,
                            name: name.isNotEmpty ? name : handle,
                            size: 32,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topLeft,
              child: !visible
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const ClampingScrollPhysics(),
                        child: Row(
                          children: [
                            GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                _filterCollapseTimer?.cancel();
                                ListsScreen.showCreateListSheet(context, ref);
                              },
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: context.colors.inputBackground,
                                  shape: BoxShape.circle,
                                ),
                                child: const Center(
                                  child: Icon(
                                    CupertinoIcons.plus,
                                    color: AppPalette.primaryDark,
                                    size: 18,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _buildFilterChip(
                              label: 'Unread',
                              filterKey: 'unread',
                              count: unreadChatCount,
                            ),
                            const SizedBox(width: 8),
                            _buildFilterChip(
                              label: 'Groups',
                              filterKey: 'groups',
                            ),
                            for (final list in customLists) ...[
                              const SizedBox(width: 8),
                              _buildFilterChip(
                                label: list.name,
                                filterKey: list.id,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chatList(List<ChatItem> chats, double bottomInset, bool grid) {
    final pins = grid
        ? chats.takeWhile((c) => c.isPinned).toList()
        : const <ChatItem>[];
    final filteredChats = pins.isEmpty
        ? chats
        : chats.skip(pins.length).toList();
    final indexById = {
      for (var i = 0; i < filteredChats.length; i++) filteredChats[i].id: i,
    };

    return Expanded(
      child: RepaintBoundary(
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerEnd,
          onPointerCancel: _onPointerEnd,
          child: NotificationListener<ScrollNotification>(
            onNotification: _handleScrollNotification,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(overscroll: false),
              child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(
                    child: PinnedGrid(
                      chats: pins,
                      onOpen: widget.onChatClick,
                      onPreview: _preview,
                    ),
                  ),
                  if (chats.isEmpty)
                    _emptyInbox(bottomInset)
                  else
                    SliverPadding(
                      padding: EdgeInsets.only(bottom: bottomInset + 84),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final chat = filteredChats[index];
                            final tile = _ChatTile(
                              chat: chat,
                              showDivider: index < filteredChats.length - 1,
                              onTap: () => widget.onChatClick(chat.id),
                              onPreview: () => _preview(chat),
                              onTogglePin: () => _togglePin(chat.id),
                              onDelete: () => _deleteChat(chat.id, chat.name),
                            );
                            // SliverChildBuilderDelegate keeps the row keyed by
                            // identity. Animate just its change in list position.
                            return TweenAnimationBuilder<double>(
                              key: ValueKey('tile_${chat.id}'),
                              tween: Tween(
                                begin: index.toDouble(),
                                end: index.toDouble(),
                              ),
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              builder: (_, position, child) =>
                                  FractionalTranslation(
                                    translation: Offset(
                                      0,
                                      (position - index).clamp(-1.0, 1.0),
                                    ),
                                    child: child,
                                  ),
                              child: tile,
                            );
                          },
                          childCount: filteredChats.length,
                          findChildIndexCallback: (Key key) {
                            if (key is ValueKey<String> &&
                                key.value.startsWith('tile_')) {
                              final id = key.value.substring(5);
                              return indexById[id];
                            }
                            return null;
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyInbox(double bottomInset) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset + 60),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                switch (_activeFilter) {
                  'unread' => 'No unread messages',
                  'groups' => 'No group chats',
                  null => 'No messages yet',
                  _ => 'No chats in this list',
                },
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (_activeFilter != null) ...[
                const SizedBox(height: 14),
                GestureDetector(
                  onTap: () {
                    setState(() => _activeFilter = null);
                    _scheduleAutoCollapse();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: context.colors.inputBackground,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Text(
                      'Show all chats',
                      style: TextStyle(
                        color: AppPalette.primaryDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Widget _badgeTransition(Widget child, Animation<double> animation) =>
    ScaleTransition(
      scale: animation,
      child: FadeTransition(opacity: animation, child: child),
    );

class _ChatTile extends ConsumerWidget {
  final ChatItem chat;
  final bool showDivider;
  final VoidCallback onTap;
  final VoidCallback onPreview;
  final VoidCallback onTogglePin;
  final VoidCallback onDelete;

  const _ChatTile({
    required this.chat,
    this.showDivider = true,
    required this.onTap,
    required this.onPreview,
    required this.onTogglePin,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = chat.unreadCount > 0;
    final typing = ref.watch(
      typingUsersProvider.select((users) => users[chat.id] == true),
    );
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    final avatar = UserAvatar(
      imageUrl: chat.avatarUrl,
      identity: chat.id,
      name: chat.name,
      size: 56,
      isOnline: false,
    );
    return Dismissible(
      key: ValueKey('dismiss_${chat.id}'),
      movementDuration: duration == Duration.zero
          ? Duration.zero
          : const Duration(milliseconds: 180),
      direction: DismissDirection.horizontal,
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.32,
        DismissDirection.endToStart: 0.55,
      },
      onUpdate: (details) {
        if (details.reached && !details.previousReached) {
          HapticFeedback.selectionClick();
        }
      },
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        color: const Color(0xFF0A84FF),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              chat.isPinned
                  ? CupertinoIcons.pin_slash_fill
                  : CupertinoIcons.pin_fill,
              color: Colors.white,
              size: 22,
            ),
            const SizedBox(width: 8),
            Text(
              chat.isPinned ? 'Unpin' : 'Pin',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: const Color(0xFFFF453A),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Delete',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            SizedBox(width: 8),
            Icon(CupertinoIcons.trash_fill, color: Colors.white, size: 22),
          ],
        ),
      ),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          // Swipe right: Pin / Unpin
          onTogglePin();
          return false;
        } else if (direction == DismissDirection.endToStart) {
          // Swipe left: Delete
          onDelete();
          return true;
        }
        return false;
      },
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onPreview,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6.0, 11.0, 16.0, 11.0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Left iMessage blue unread dot slot
                    SizedBox(
                      width: 14,
                      height: 56.0,
                      child: AnimatedSwitcher(
                        duration: duration,
                        switchInCurve: Curves.easeOutCubic,
                        transitionBuilder: _badgeTransition,
                        child: unread
                            ? Center(
                                child: Semantics(
                                  label: chat.unreadCount == 1
                                      ? '1 unread message'
                                      : '${chat.unreadCount} unread messages',
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(
                                      color: AppPalette.primaryDark,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                              )
                            : null,
                      ),
                    ),
                    if (MediaQuery.disableAnimationsOf(context))
                      avatar
                    else
                      Hero(
                        tag: 'inbox-avatar-${chat.id}',
                        transitionOnUserGestures: true,
                        child: avatar,
                      ),
                    const SizedBox(width: 12),

                    // Top row (Name + Time + Chevron) & Subtitle
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Text(
                                  chat.name,
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                    fontSize: 16.5,
                                    height: 1.2,
                                    fontWeight: unread
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              AnimatedSwitcher(
                                duration: duration,
                                transitionBuilder: _badgeTransition,
                                child: chat.isPinned
                                    ? Padding(
                                        padding: const EdgeInsets.only(
                                          right: 4,
                                        ),
                                        child: Icon(
                                          LucideIcons.pin,
                                          color: context.colors.textSecondary,
                                          size: 13,
                                        ),
                                      )
                                    : null,
                              ),
                              Text(
                                chat.time,
                                style: TextStyle(
                                  color: unread
                                      ? AppPalette.primaryDark
                                      : context.colors.textSecondary,
                                  fontSize: 13,
                                  fontWeight: unread
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 3),
                              Icon(
                                CupertinoIcons.chevron_right,
                                color: context.colors.textTertiary,
                                size: 13,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          if (chat.draft != null && chat.draft!.isNotEmpty) ...[
                            Row(
                              children: [
                                const Text(
                                  'Draft: ',
                                  style: TextStyle(
                                    color: Color(0xFFFF453A),
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    chat.draft!,
                                    style: TextStyle(
                                      color: context.colors.textSecondary,
                                      fontSize: 14.5,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ] else ...[
                            AnimatedSwitcher(
                              duration: duration,
                              layoutBuilder: (current, previous) => Stack(
                                alignment: AlignmentDirectional.centerStart,
                                children: [...previous, ?current],
                              ),
                              child: Text(
                                typing ? 'Typing…' : chat.message,
                                key: ValueKey(typing),
                                style: TextStyle(
                                  color: typing
                                      ? AppPalette.primaryDark
                                      : unread
                                      ? context.colors.textPrimary.withValues(
                                          alpha: 0.8,
                                        )
                                      : context.colors.textSecondary,
                                  fontSize: 15,
                                  height: 1.3,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (showDivider)
                Padding(
                  padding: const EdgeInsets.only(left: 88, right: 16),
                  child: Container(
                    height: 0.5,
                    color: context.colors.textPrimary.withValues(alpha: 0.08),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessagesSearchScreen extends StatefulWidget {
  final List<ChatItem> chats;
  final ValueChanged<String> onSelectChat;
  final ValueChanged<ChatItem> onPreview;

  const _MessagesSearchScreen({
    required this.chats,
    required this.onSelectChat,
    required this.onPreview,
  });

  @override
  State<_MessagesSearchScreen> createState() => _MessagesSearchScreenState();
}

class _MessagesSearchScreenState extends State<_MessagesSearchScreen> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = searchChats(widget.chats, query: _controller.text);

    return Scaffold(
      backgroundColor: context.colors.scaffoldBackground,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Hero(
                      tag: 'messages_search_bar',
                      child: Material(
                        color: Colors.transparent,
                        child: Container(
                          height: 46,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: context.colors.inputBackground,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.search,
                                color: context.colors.textSecondary,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _controller,
                                  autofocus: true,
                                  onChanged: (_) => setState(() {}),
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                    fontSize: 15.5,
                                  ),
                                  cursorColor: AppPalette.primaryDark,
                                  decoration: InputDecoration(
                                    hintText: 'Search',
                                    hintStyle: TextStyle(
                                      color: context.colors.textSecondary,
                                      fontSize: 15.5,
                                    ),
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                              if (_controller.text.isNotEmpty)
                                GestureDetector(
                                  onTap: () {
                                    _controller.clear();
                                    setState(() {});
                                  },
                                  child: Icon(
                                    CupertinoIcons.xmark_circle_fill,
                                    color: context.colors.textSecondary,
                                    size: 18,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: context.colors.inputBackground,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close_rounded,
                        color: Color(0xFFFF453A),
                        size: 22,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: results.isEmpty
                  ? const EmptyStateText('No matching chats')
                  : ListView.builder(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: results.length,
                      itemBuilder: (context, index) {
                        final chat = results[index];
                        final row = InkWell(
                          onTap: () => widget.onSelectChat(chat.id),
                          onLongPress: () => widget.onPreview(
                            chat.copyWith(
                              isPinned: SettingsSyncService.pinnedChats
                                  .contains(chat.id),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  10,
                                  16,
                                  10,
                                ),
                                child: Row(
                                  children: [
                                    UserAvatar(
                                      imageUrl: chat.avatarUrl,
                                      identity: chat.id,
                                      name: chat.name,
                                      size: 48.0,
                                      isOnline: false,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: searchResultText(
                                                  chat.name,
                                                  style: TextStyle(
                                                    color: context
                                                        .colors
                                                        .textPrimary,
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                chat.time,
                                                style: TextStyle(
                                                  color: context
                                                      .colors
                                                      .textSecondary,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          searchResultText(
                                            searchPreview(
                                              chat.message,
                                              chat.draft,
                                              _controller.text,
                                            ),
                                            style: TextStyle(
                                              color:
                                                  context.colors.textSecondary,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (index < results.length - 1)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 76,
                                    right: 16,
                                  ),
                                  child: Container(
                                    height: 0.5,
                                    color: context.colors.textPrimary
                                        .withValues(alpha: 0.08),
                                  ),
                                ),
                            ],
                          ),
                        );
                        return SearchResultEntry(
                          key: ValueKey(chat.id),
                          child: row,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
