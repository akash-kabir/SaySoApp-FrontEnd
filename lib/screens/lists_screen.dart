import 'package:flutter/cupertino.dart';
import 'package:sayso_app/core/theme/app_colors.dart' show BuildContextColors;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../components/user_avatar.dart';
import '../components/info_tiles.dart';
import '../components/settings_page.dart';
import '../shared/widgets/chat_prompts.dart';
import '../features/chat/presentation/providers/chat_lists_provider.dart';
import '../features/chat/presentation/providers/conversations_provider.dart';

class ListsScreen extends ConsumerWidget {
  const ListsScreen({super.key});

  void _showEditListsSheet(BuildContext context, WidgetRef ref) {
    showInfoSheet<void>(
      context: context,
      builder: (ctx) {
        return Consumer(
          builder: (ctx, modalRef, _) {
            final lists = modalRef.watch(chatListsProvider);
            final customLists = lists.where((l) => !l.isDefault).toList();

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Arrange Lists',
                        style: TextStyle(
                          color: ctx.colors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text(
                          'Done',
                          style: TextStyle(
                            color: Color(0xFF007AFF),
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (customLists.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'No custom lists to arrange yet.',
                        style: TextStyle(
                          color: ctx.colors.textSecondary,
                          fontSize: 14,
                        ),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 320),
                      child: ReorderableListView.builder(
                        shrinkWrap: true,
                        itemCount: customLists.length,
                        onReorderItem: (oldIndex, newIndex) {
                          modalRef
                              .read(chatListsProvider.notifier)
                              .reorderCustomLists(oldIndex, newIndex);
                        },
                        itemBuilder: (_, index) {
                          final item = customLists[index];
                          return ListTile(
                            key: ValueKey(item.id),
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              LucideIcons.list,
                              color: ctx.colors.textSecondary,
                              size: 20,
                            ),
                            title: Text(
                              item.name,
                              style: TextStyle(
                                color: ctx.colors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            trailing: Icon(
                              LucideIcons.gripVertical,
                              color: ctx.colors.textSecondary,
                              size: 20,
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  static void showCreateListSheet(BuildContext context, WidgetRef ref) {
    var name = '';
    showInfoSheet<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => ChatPreferenceSheet(
          title: 'New list',
          children: [
            TextField(
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              onChanged: (value) => update(() => name = value.trim()),
              onSubmitted: (value) {
                if (value.trim().isNotEmpty) Navigator.pop(ctx, value.trim());
              },
              decoration: InputDecoration(
                hintText: 'List name',
                filled: true,
                fillColor: ChatPreferenceSheet.fieldColor(ctx),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SettingsNote(
              'Your list will appear as a filter in Messages.',
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                backgroundColor: ctx.colors.bubbleOutgoing,
                foregroundColor: ctx.colors.textOnPrimary,
              ),
              onPressed: name.isEmpty ? null : () => Navigator.pop(ctx, name),
              child: const Text('Add chats'),
            ),
          ],
        ),
      ),
    ).then((result) {
      if (result != null && context.mounted) {
        _showPickChatsForNewList(
          context,
          ref,
          result,
          ref.read(conversationsProvider),
          <String>{},
        );
      }
    });
  }

  static void _showPickChatsForNewList(
    BuildContext context,
    WidgetRef ref,
    String listName,
    List<Conversation> conversations,
    Set<String> selectedChatIds,
  ) {
    showInfoSheet<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.85,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(
                            'Cancel',
                            style: TextStyle(
                              color: ctx.colors.textSecondary,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        Flexible(
                          child: Text(
                            listName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ctx.colors.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            ref
                                .read(chatListsProvider.notifier)
                                .createList(
                                  listName,
                                  initialChatIds: selectedChatIds.toList(),
                                );
                            Navigator.pop(ctx);
                          },
                          child: const Text(
                            'Done',
                            style: TextStyle(
                              color: Color(0xFF007AFF),
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (conversations.isEmpty)
                      Expanded(
                        child: Center(
                          child: Text(
                            'No chats available yet.',
                            style: TextStyle(
                              color: ctx.colors.textSecondary,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: ListView.builder(
                          itemCount: conversations.length,
                          itemBuilder: (_, index) {
                            final conv = conversations[index];
                            final isSelected = selectedChatIds.contains(
                              conv.peer.id,
                            );
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: UserAvatar(
                                identity: conv.peer.id,
                                name: conv.peer.name,
                                imageUrl: conv.peer.avatarUrl,
                                size: 40,
                              ),
                              title: Text(
                                conv.peer.name,
                                style: TextStyle(
                                  color: ctx.colors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              trailing: Icon(
                                isSelected
                                    ? CupertinoIcons.check_mark_circled_solid
                                    : CupertinoIcons.circle,
                                color: isSelected
                                    ? const Color(0xFF007AFF)
                                    : ctx.colors.textSecondary,
                              ),
                              onTap: () {
                                setModalState(() {
                                  if (isSelected) {
                                    selectedChatIds.remove(conv.peer.id);
                                  } else {
                                    selectedChatIds.add(conv.peer.id);
                                  }
                                });
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(chatListsProvider);
    final conversations = ref.watch(conversationsProvider);
    final unreadCount = conversations.where((c) => c.unreadCount > 0).length;

    final tiles = InfoTiles(context, rounded: true);
    return SettingsPage(
      title: 'Lists',
      action: lists.any((list) => !list.isDefault)
          ? TextButton(
              onPressed: () => _showEditListsSheet(context, ref),
              child: const Text('Edit'),
            )
          : null,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          tiles.section([
            tiles.row(
              LucideIcons.plus,
              'New list',
              avatar: Icon(LucideIcons.plus, color: context.colors.primary),
              onTap: () => showCreateListSheet(context, ref),
            ),
          ]),
          tiles.heading('Your lists'),
          tiles.section([
            for (final list in lists)
              tiles.row(
                list.isDefault ? LucideIcons.mail : LucideIcons.folder,
                list.name,
                value: (list.isDefault ? unreadCount : list.chatIds.length)
                    .toString(),
                onTap: () => Navigator.of(context).push(
                  CupertinoPageRoute<void>(
                    builder: (_) => _ListDetailScreen(listId: list.id),
                  ),
                ),
                trailing: list.isDefault
                    ? null
                    : IconButton(
                        tooltip: 'Delete list',
                        icon: Icon(
                          LucideIcons.trash2,
                          color: context.colors.textSecondary,
                          size: 18,
                        ),
                        onPressed: () async {
                          final confirmed = await confirmChatAction(
                            context,
                            title: 'Delete list?',
                            action: 'Delete',
                            message: 'Your chats will stay in Messages.',
                            destructive: true,
                            barrierDismissible: true,
                          );
                          if (confirmed == true && context.mounted) {
                            await ref
                                .read(chatListsProvider.notifier)
                                .deleteList(list.id);
                          }
                        },
                      ),
              ),
          ]),
        ],
      ),
    );
  }
}

class _ListDetailScreen extends ConsumerWidget {
  final String listId;

  const _ListDetailScreen({required this.listId});

  void _showAddChatsSheet(
    BuildContext context,
    WidgetRef ref,
    ChatList chatList,
  ) {
    final conversations = ref.read(conversationsProvider);
    final available = conversations
        .where((c) => !chatList.chatIds.contains(c.peer.id))
        .toList();
    final selected = <String>{};

    showInfoSheet<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Add Chats',
                        style: TextStyle(
                          color: ctx.colors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextButton(
                        onPressed: selected.isEmpty
                            ? null
                            : () {
                                ref
                                    .read(chatListsProvider.notifier)
                                    .addChatsToList(listId, selected.toList());
                                Navigator.pop(ctx);
                              },
                        child: Text(
                          'Add (${selected.length})',
                          style: TextStyle(
                            color: selected.isEmpty
                                ? ctx.colors.textSecondary
                                : const Color(0xFF007AFF),
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (available.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'All your chats are already in this list.',
                        style: TextStyle(
                          color: ctx.colors.textSecondary,
                          fontSize: 14,
                        ),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: available.length,
                        itemBuilder: (_, index) {
                          final conv = available[index];
                          final isSelected = selected.contains(conv.peer.id);
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              conv.peer.name,
                              style: TextStyle(
                                color: ctx.colors.textPrimary,
                                fontSize: 15,
                              ),
                            ),
                            trailing: Icon(
                              isSelected
                                  ? CupertinoIcons.check_mark_circled_solid
                                  : CupertinoIcons.circle,
                              color: isSelected
                                  ? const Color(0xFF007AFF)
                                  : ctx.colors.textSecondary,
                            ),
                            onTap: () {
                              setModalState(() {
                                if (isSelected) {
                                  selected.remove(conv.peer.id);
                                } else {
                                  selected.add(conv.peer.id);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(chatListsProvider);
    final chatList = lists.where((l) => l.id == listId).firstOrNull;
    if (chatList == null) {
      return Scaffold(backgroundColor: context.colors.scaffoldBackground);
    }

    final conversations = ref.watch(conversationsProvider);
    final filteredConversations = chatList.isDefault
        ? conversations.where((c) => c.unreadCount > 0).toList()
        : conversations
              .where((c) => chatList.chatIds.contains(c.peer.id))
              .toList();

    return SettingsPage(
      title: chatList.name,
      action: chatList.isDefault
          ? null
          : IconButton(
              tooltip: 'Add chats',
              onPressed: () => _showAddChatsSheet(context, ref, chatList),
              icon: Icon(CupertinoIcons.add, color: context.colors.primary),
            ),
      child: filteredConversations.isEmpty
          ? Center(
              child: Text(
                chatList.isDefault
                    ? 'No unread chats'
                    : 'No chats in this list yet.\nTap + to add chats.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontSize: 15,
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: filteredConversations.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, index) {
                final conv = filteredConversations[index];
                return Material(
                  color: context.colors.surface,
                  borderRadius: BorderRadius.circular(28),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    onTap: () => context.push('/chat-room', extra: conv.peer),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    leading: UserAvatar(
                      identity: conv.peer.id,
                      name: conv.peer.name,
                      imageUrl: conv.peer.avatarUrl,
                      size: 44,
                    ),
                    title: Text(
                      conv.peer.name,
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      conv.lastMessageText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    trailing: chatList.isDefault
                        ? null
                        : IconButton(
                            icon: Icon(
                              LucideIcons.x,
                              color: context.colors.textSecondary,
                              size: 18,
                            ),
                            onPressed: () {
                              ref
                                  .read(chatListsProvider.notifier)
                                  .removeChatFromList(listId, conv.peer.id);
                            },
                          ),
                  ),
                );
              },
            ),
    );
  }
}
