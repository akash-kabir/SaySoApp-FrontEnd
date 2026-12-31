import '../../../models/chat_models.dart';
import 'providers/chat_lists_provider.dart';
import 'providers/conversations_provider.dart';

/// Search and the unread badge use all visible chats, regardless of the active chip.
({
  List<ChatItem> allChats,
  List<ChatItem> filteredChats,
  List<ChatList> customLists,
  int unreadChatCount,
})
buildChatInbox({
  required List<Conversation> conversations,
  required Object? rawGroups,
  required List<ChatList> lists,
  required String? activeFilter,
  required Set<String> pinnedIds,
  required Set<String> hiddenIds,
  required Set<String> blockedIds,
  required String? Function(String id) nickname,
  required String Function(DateTime time) formatTime,
}) {
  final allChats = <ChatItem>[];
  final membershipOnly = <String>{};
  final activity = <String, DateTime>{};
  for (final conv in conversations) {
    final peer = conv.peer;
    final id = peer.id;
    if (hiddenIds.contains(id) ||
        blockedIds.contains(id) ||
        blockedIds.contains(peer.name) ||
        activity.containsKey(id)) {
      continue;
    }
    activity[id] = conv.lastMessageTime;
    final displayName = peer.name.isNotEmpty
        ? peer.name
        : (peer.phoneNumber ?? 'Sayso User');
    allChats.add(
      ChatItem(
        id: id,
        lastMessageId: conv.lastMessageId,
        name: nickname(id) ?? displayName,
        message: formatMessagePreview(
          conv.lastMessageText,
          isMe: conv.isLastMessageMe,
        ),
        time: formatTime(conv.lastMessageTime),
        unreadCount: conv.unreadCount,
        isPinned: pinnedIds.contains(id),
        avatarUrl: peer.avatarUrl,
        hasCheckmark: conv.isLastMessageMe,
        isCheckmarkRead: conv.isLastMessageRead,
      ),
    );
  }

  if (rawGroups is List) {
    for (final item in rawGroups) {
      if (item is Map) {
        final g = Map<String, dynamic>.from(item);
        final gid = g['id']?.toString() ?? '';
        if (gid.isEmpty ||
            hiddenIds.contains(gid) ||
            activity.containsKey(gid)) {
          continue;
        }
        // Recovered memberships are searchable and available in Groups.
        if (g['membershipOnly'] == true) membershipOnly.add(gid);
        final groupName = g['name']?.toString() ?? 'Group';
        final dt =
            DateTime.tryParse(g['lastMessageTime']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        activity[gid] = dt;
        allChats.add(
          ChatItem(
            id: gid,
            lastMessageId: g['lastMessageId']?.toString(),
            name: groupName,
            message: formatMessagePreview(
              g['lastMessageText']?.toString() ?? '',
            ),
            time: formatTime(dt),
            unreadCount: membershipOnly.contains(gid)
                ? 0
                : (g['unreadCount'] as num?)?.toInt() ?? 0,
            isPinned: pinnedIds.contains(gid),
            avatarUrl: g['avatarUrl']?.toString() ?? '',
            isGroup: true,
          ),
        );
      }
    }
  }

  final pinOrder = pinnedIds.toList();
  allChats.sort((a, b) {
    if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
    if (a.isPinned) return pinOrder.indexOf(a.id).compareTo(pinOrder.indexOf(b.id));
    final order = activity[b.id]!.compareTo(activity[a.id]!);
    return order != 0 ? order : a.id.compareTo(b.id);
  });

  final customLists = lists.where((list) => !list.isDefault).toList();
  return (
    allChats: allChats,
    filteredChats: activeFilter == null && membershipOnly.isNotEmpty
        ? allChats.where((item) => item.isPinned || !membershipOnly.contains(item.id)).toList()
        : _filterChats(allChats, customLists, activeFilter),
    customLists: customLists,
    unreadChatCount: allChats.where((chat) => chat.unreadCount > 0).length,
  );
}

List<ChatItem> _filterChats(
  List<ChatItem> chats,
  List<ChatList> customLists,
  String? filter,
) {
  if (filter == null) return chats;
  if (filter == 'unread') {
    return chats.where((chat) => chat.unreadCount > 0).toList();
  }
  if (filter == 'groups') return chats.where((chat) => chat.isGroup).toList();
  final list = customLists.where((list) => list.id == filter).firstOrNull;
  if (list == null) return chats;
  final included = list.chatIds.toSet();
  return chats.where((chat) => included.contains(chat.id)).toList();
}

List<ChatItem> searchChats(List<ChatItem> chats, {required String query}) {
  final term = query.trim().toLowerCase();
  if (term.isEmpty) return chats;
  return chats.where((chat) {
    if (chat.name.toLowerCase().contains(term)) return true;
    return chat.message.toLowerCase().contains(term) ||
        (chat.draft?.toLowerCase().contains(term) ?? false);
  }).toList();
}
