import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/features/chat/presentation/chat_inbox.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_lists_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/models/chat_models.dart';

Conversation _direct(String id, int day, {int unread = 0}) => Conversation(
  peer: SaysoContact(
    id: id,
    name: 'Person $id',
    phoneHash: '',
    avatarUrl: '',
    identityPublicKey: '',
  ),
  lastMessageText: 'Hello $id',
  lastMessageTime: DateTime.utc(2026, 1, day),
  unreadCount: unread,
  isLastMessageMe: true,
  isLastMessageRead: true,
);

Iterable<String> _ids(List<ChatItem> chats) => chats.map((chat) => chat.id);

void main() {
  inbox([String? filter, bool recovered = false]) => buildChatInbox(
    conversations: [
      _direct('b', 3),
      _direct('a', 3, unread: 5),
      _direct('a', 5),
      _direct('pin', 1),
      _direct('hidden', 4, unread: 1),
      _direct('blocked', 4),
      _direct('blockedByName', 4),
    ],
    rawGroups: [
      if (recovered) {'id': 'quiet', 'membershipOnly': true, 'unreadCount': 2},
      {'id': 'a'},
      {'id': 'hiddenGroup'},
      {'id': 'older', 'lastMessageTime': 'invalid'},
      {
        'id': 'room',
        'name': 'Team',
        'unreadCount': 3,
        'lastMessageText': 'Private',
        'lastMessageTime': '2026-01-04T00:00:00Z',
      },
      {'id': 'room'},
    ],
    lists: const [
      ChatList(id: 'unread', name: 'Unread', isDefault: true),
      ChatList(id: 'work', name: 'Work', chatIds: ['b', 'room', 'hidden']),
      ChatList(id: 'empty', name: 'Empty'),
    ],
    activeFilter: filter,
    pinnedIds: {'pin'},
    hiddenIds: {'hidden', 'hiddenGroup'},
    blockedIds: {'blocked', 'Person blockedByName'},
    nickname: (id) => id == 'a' ? 'Alex' : null,
    formatTime: (time) => time.toIso8601String(),
  );

  test('reinstall keeps groups accessible without inventing conversations', () {
    final result = inbox(null, true);
    expect(_ids(result.allChats), contains('quiet'));
    expect(_ids(result.filteredChats), isNot(contains('quiet')));
    expect(_ids(inbox('groups', true).filteredChats), contains('quiet'));
    expect(_ids(inbox('unread', true).filteredChats), isNot(contains('quiet')));
  });

  test('visible chats are unique and ordered by pin, recency, then ID', () {
    final result = inbox();
    expect(_ids(result.allChats), ['pin', 'room', 'a', 'b', 'older']);
    expect(result.filteredChats, result.allChats);
    expect(
      result.allChats.last.time,
      DateTime.fromMillisecondsSinceEpoch(0).toIso8601String(),
    );
    expect(result.allChats[2].isGroup, isFalse);
    expect(result.allChats[2].unreadCount, 5);
  });

  test('chips preserve inbox order and count unread chats across lists', () {
    final work = inbox('work');
    expect(work.customLists.map((list) => list.id), ['work', 'empty']);
    expect(work.unreadChatCount, 2);
    expect(_ids(work.filteredChats), ['room', 'b']);
    expect(_ids(inbox('unread').filteredChats), ['room', 'a']);
    expect(_ids(inbox('groups').filteredChats), ['room', 'older']);
    expect(inbox('empty').filteredChats, isEmpty);
    final missing = inbox('removed');
    expect(missing.filteredChats, missing.allChats);
  });

  test('nicknames, previews and receipts are available inside the app', () {
    final chats = inbox('groups').allChats;
    final alex = searchChats(chats, query: '  ALEX ').single;
    expect(alex.id, 'a');
    expect(alex.hasCheckmark, isTrue);
    expect(alex.isCheckmarkRead, isTrue);
    expect(searchChats(chats, query: 'private').single.id, 'room');
  });

  test('search matches messages and drafts', () {
    const open = ChatItem(
      id: 'open',
      name: 'Sam',
      message: 'Dinner',
      draft: 'Tomorrow',
      time: '',
      avatarUrl: '',
    );
    final chats = [open, open.copyWith(id: 'other', name: 'Kay')];
    Iterable<String> matches(String query) =>
        _ids(searchChats(chats, query: query));
    expect(matches('  '), ['open', 'other']);
    expect(matches('kay'), ['other']);
    expect(matches('inne'), ['open', 'other']);
    expect(matches(' TOM '), ['open', 'other']);
    expect(matches('nothing'), isEmpty);
  });
}
