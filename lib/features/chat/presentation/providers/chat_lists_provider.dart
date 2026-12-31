import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../services/api/settings_sync_service.dart';
import '../../../../services/storage/storage_service.dart';

class ChatList {
  final String id;
  final String name;
  final bool isDefault;
  final List<String> chatIds;

  const ChatList({
    required this.id,
    required this.name,
    this.isDefault = false,
    this.chatIds = const [],
  });

  ChatList copyWith({
    String? id,
    String? name,
    bool? isDefault,
    List<String>? chatIds,
  }) {
    return ChatList(
      id: id ?? this.id,
      name: name ?? this.name,
      isDefault: isDefault ?? this.isDefault,
      chatIds: chatIds ?? this.chatIds,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'is_default': isDefault,
        'chat_ids': chatIds,
      };

  factory ChatList.fromMap(Map<dynamic, dynamic> map) => ChatList(
        id: map['id']?.toString() ?? '',
        name: map['name']?.toString() ?? '',
        isDefault: map['is_default'] == true,
        chatIds: (map['chat_ids'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
      );
}

final chatListsProvider =
    NotifierProvider<ChatListsNotifier, List<ChatList>>(
  () => ChatListsNotifier(),
);

class ChatListsNotifier extends Notifier<List<ChatList>> {
  static const String _storageKey = 'chat_lists';

  static const ChatList _defaultUnread = ChatList(
    id: 'unread',
    name: 'Unread',
    isDefault: true,
    chatIds: [],
  );

  @override
  List<ChatList> build() {
    return _loadLists();
  }

  List<ChatList> _loadLists() {
    try {
      final raw = StorageService.userPrefsBox.get(_storageKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final parsed = decoded
            .map((e) => ChatList.fromMap(e as Map))
            .where((l) => l.id != 'unread')
            .toList();
        return [_defaultUnread, ...parsed];
      }
    } catch (_) {}
    return [_defaultUnread];
  }

  Future<void> _saveLists(List<ChatList> lists) async {
    final customOnly = lists.where((l) => !l.isDefault).toList();
    final mapped = customOnly.map((e) => e.toMap()).toList();
    await StorageService.userPrefsBox.put(
      _storageKey,
      jsonEncode(mapped),
    );
    await SettingsSyncService.pushChatLists(mapped);
  }

  Future<void> createList(String name, {List<String> initialChatIds = const []}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;

    final newList = ChatList(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: trimmed,
      isDefault: false,
      chatIds: initialChatIds.toSet().toList(),
    );

    final updated = [...state, newList];
    state = updated;
    await _saveLists(updated);
  }

  Future<void> deleteList(String id) async {
    final target = state.where((l) => l.id == id).firstOrNull;
    if (target == null || target.isDefault) return;

    final updated = state.where((l) => l.id != id).toList();
    state = updated;
    await _saveLists(updated);
  }

  Future<void> addChatsToList(String listId, List<String> chatIds) async {
    final updated = state.map((l) {
      if (l.id == listId && !l.isDefault) {
        final merged = {...l.chatIds, ...chatIds}.toList();
        return l.copyWith(chatIds: merged);
      }
      return l;
    }).toList();

    state = updated;
    await _saveLists(updated);
  }

  Future<void> removeChatFromList(String listId, String chatId) async {
    final updated = state.map((l) {
      if (l.id == listId && !l.isDefault) {
        return l.copyWith(
          chatIds: l.chatIds.where((id) => id != chatId).toList(),
        );
      }
      return l;
    }).toList();

    state = updated;
    await _saveLists(updated);
  }

  Future<void> reorderCustomLists(int oldIndex, int newIndex) async {
    final customOnly = state.where((l) => !l.isDefault).toList();
    if (oldIndex < 0 || oldIndex >= customOnly.length) return;
    if (newIndex < 0 || newIndex >= customOnly.length) return;

    final item = customOnly.removeAt(oldIndex);
    customOnly.insert(newIndex, item);

    final updated = [_defaultUnread, ...customOnly];
    state = updated;
    await _saveLists(updated);
  }
}
