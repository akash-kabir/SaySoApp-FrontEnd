import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/components/chat/group_timeline_row.dart';
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/models/chat_models.dart';
import 'package:sayso_app/models/group_confirmation.dart';
import 'package:sayso_app/models/reply_index.dart';
import 'package:sayso_app/screens/group_chat_screen.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

void main() {
  const pending = ChatMessage(
    id: 'user_1',
    text: 'hello',
    isMe: true,
    status: MessageReceiptStatus.sending,
  );

  testWidgets('group burst shows the latest ACK, delivery and actual reader', (
    tester,
  ) async {
    final rows = <String, GroupTimelineRow>{
      for (var i = 1; i <= 9; i++)
        'local$i': GroupTimelineRow.outgoing(
          pending.copyWith(id: 'local$i', text: '$i'),
          DateTime(2026),
        ),
    };
    final receipts = GroupReceipts('group_test', 'me');
    var timelineBuilds = 0;
    Future<void> render() {
      receipts.latestOutgoing = rows.values.last.row.id;
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (_) {
                timelineBuilds++;
                return GroupMessageStatus(
                  entry: rows.values.last,
                  receipts: receipts,
                  names: const {'reader': 'Sayso'},
                  avatars: const {},
                );
              },
            ),
          ),
        ),
      );
    }

    await render();
    expect(find.text('Sending…'), findsOneWidget);
    for (var i = 1; i <= 9; i++) {
      confirmOutgoingGroupMessage(rows, 'local$i', 'server$i');
    }
    await render();
    expect(find.text('Sent'), findsOneWidget);
    final buildsAfterAck = timelineBuilds;
    final delivered = {
      'type': 'status_update',
      'peer_id': 'group_test',
      'status': 'delivered',
      'message_ids': [for (var i = 1; i <= 9; i++) 'server$i'],
    };
    expect(
      receipts.apply({...delivered, 'peer_id': 'group_wrong'}, rows),
      isFalse,
    );
    expect(receipts.apply(delivered, rows), isTrue);
    expect(
      rows.values.every((r) => r.row.status == MessageReceiptStatus.delivered),
      isTrue,
    );
    await tester.pump();
    expect(find.text('Delivered'), findsOneWidget);
    const read = {
      'type': 'group_read',
      'group_id': 'group_test',
      'message_id': 'server9',
      'reader_id': 'reader',
    };
    expect(receipts.apply({...read, 'reader_id': 'me'}, rows), isFalse);
    expect(receipts.apply({...read, 'group_id': 'group_wrong'}, rows), isFalse);
    receipts.apply({...read, 'message_id': 'server8'}, rows);
    await tester.pump();
    expect(find.text('Delivered'), findsOneWidget);
    expect(receipts.apply(read, rows), isTrue);
    expect(receipts.apply(read, rows), isFalse);
    expect(receipts.apply(delivered, rows), isFalse);
    await tester.pump();
    expect(timelineBuilds, buildsAfterAck);
    expect(find.bySemanticsLabel('Seen by Sayso'), findsOneWidget);
    expect(find.text('S'), findsOneWidget);
    expect(find.text('Delivered'), findsNothing);
    final reopened = GroupReceipts('group_test', 'me');
    expect(
      reopened.restore({
        'id': 'group_test',
        'last_message': {'id': 'server9', 'sender_id': 'me'},
        'last_readers': ['reader', 'reader', 'me'],
      }),
      isTrue,
    );
    expect(reopened.readers('server9'), {'reader'});
    expect(reopened.readers('server8'), isEmpty);
  });

  testWidgets(
    'reopening a delivered group message shows cached readers on frame one',
    (tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('sayso_readers_'),
      );
      Future<Box> open() => Hive.openBox('readers', path: dir!.path);
      final cache = (await tester.runAsync(open))!;
      const group = 'group_test';
      const owner = 'me';
      await tester.runAsync(() async {
        final first = GroupReceipts(group, owner, cache: cache);
        first.restore({
          'id': group,
          'last_message': {'id': 'post', 'sender_id': owner},
          'last_readers': ['alice', owner],
        });
        first.apply({
          'type': 'group_read',
          'group_id': group,
          'message_id': 'post',
          'reader_id': 'bob',
        }, const {});
        first.dispose();
        await cache.close();
      });
      final reopened = (await tester.runAsync(open))!;
      addTearDown(() async {
        await reopened.deleteFromDisk();
        await dir!.delete(recursive: true);
      });
      final receipts = GroupReceipts(group, owner, cache: reopened);
      expect(receipts.readers('post'), {'alice', 'bob'});
      expect(receipts.readers('next'), isEmpty);
      expect(
        GroupReceipts(group, 'other', cache: reopened).readers('post'),
        isEmpty,
      );
      expect(
        GroupReceipts('group_other', owner, cache: reopened).readers('post'),
        isEmpty,
      );
      final entry = groupTimelineRow('post', {
        'isMe': true,
        'status': 'delivered',
      }, live: false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GroupMessageStatus(
              entry: entry,
              receipts: receipts,
              names: const {'alice': 'Alice', 'bob': 'Bob'},
              avatars: const {},
            ),
          ),
        ),
      );
      expect(find.text('Delivered'), findsNothing);
      expect(find.bySemanticsLabel('Seen by Alice'), findsOneWidget);
      expect(find.bySemanticsLabel('Seen by Bob'), findsOneWidget);
      receipts.restore({
        'id': group,
        'last_message': {'id': 'post', 'sender_id': owner},
        'last_readers': ['alice'],
      });
      await tester.pump();
      expect(find.bySemanticsLabel('Seen by Bob'), findsOneWidget);
      expect(find.text('Delivered'), findsNothing);
    },
  );

  test('readers stay bounded while retaining visible and pre-ACK reads', () {
    final receipts = GroupReceipts('group_test', 'me')
      ..latestOutgoing = 'shown';
    final rows = <String, GroupTimelineRow>{
      for (var i = 0; i < 1000; i++)
        'post$i': groupTimelineRow('post$i', {'isMe': true}, live: false),
    };
    void read(String id) {
      receipts.apply({
        'type': 'group_read',
        'group_id': 'group_test',
        'message_id': id,
        'reader_id': 'peer',
      }, rows);
    }

    read('shown');
    for (final id in rows.keys) {
      read(id);
    }
    expect(receipts.readers('post0'), isEmpty);
    expect(receipts.readers('shown'), {'peer'});
    rows['draft'] = GroupTimelineRow.outgoing(
      pending.copyWith(id: 'draft'),
      DateTime(2026),
    );
    read('confirmed');
    confirmOutgoingGroupMessage(rows, 'draft', 'confirmed');
    expect(receipts.readers(rows.values.last.row.id), {'peer'});
    receipts.dispose();
  });

  test('a rejected send keeps its text and reply and stops pending', () {
    final entry = groupTimelineRow('user_1', {
      'isMe': true,
      'pending': true,
      'text': 'hello',
      'replyToText': 'hi',
    }, live: false);
    expect(entry.fail(), isTrue);
    final row = entry.takeChanges('owner')!;
    expect(row['status'], 'failed');
    expect(row['pending'], isFalse);
    expect(row['text'], 'hello');
    expect(row['replyToText'], 'hi');
    expect(entry.fail(), isFalse);
    expect(
      groupTimelineRow('peer', {
        'isMe': false,
        'pending': true,
      }, live: false).fail(),
      isFalse,
    );
    expect(
      groupTimelineRow('sent', {
        'isMe': true,
        'pending': false,
      }, live: false).fail(),
      isFalse,
    );
  });

  test('an open group shows Sent before history catches up', () {
    const ack = {
      'type': 'message_sent',
      'receiver_id': 'group_chat',
      'client_id': 'user_1',
      'id': 'remote',
      'status': 'sent',
      'created_at': '2026-12-30T07:00:00Z',
    };
    final entry = GroupTimelineRow.outgoing(pending, DateTime(2026));
    final rows = {'user_1': entry};
    entry.takeChanges('owner');
    ChatMessage? receive(Map<String, dynamic> event) {
      final saved = groupSocketConfirmation('group_chat', event);
      if (saved == null) return null;
      return confirmOutgoingGroupMessage(
        rows,
        saved['clientId'],
        saved['id'],
        saved: saved,
      );
    }

    for (final event in [
      {...ack, 'type': 'group_send_rejected'},
      {...ack, 'receiver_id': 'group_other'},
      {...ack, 'client_id': 'unknown'},
      {...ack, 'id': ''},
    ]) {
      expect(receive(event), isNull);
      expect(entry.row.status, MessageReceiptStatus.sending);
    }
    expect(receive(ack), same(pending));
    expect(entry.row.status, MessageReceiptStatus.sent);
    expect(entry.row.clientId, pending.id);
    expect(entry.time.toUtc(), DateTime.utc(2026, 12, 30, 7));
    expect(entry.takeChanges('owner'), isNull);
    expect(receive(ack), isNull);
    expect(confirmOutgoingGroupMessage(rows, 'user_1', 'remote'), isNull);
    expect(rows.keys, ['remote']);
    expect(entry.row.status, MessageReceiptStatus.sent);
    expect(groupTimelineIds(rows).add(pending.id), isFalse);
    rows['incoming'] = groupTimelineRow('incoming', {
      'isMe': false,
      'clientId': 'another-local-id',
    }, live: true);
    expect(groupTimelineIds(rows).add('another-local-id'), isTrue);
  });

  test('a repeated ACK replaces the temporary ID only once', () {
    final time = DateTime(2026);
    final entry = GroupTimelineRow.outgoing(pending, time);
    expect(entry.takeChanges('owner')!['pending'], isTrue);
    final messages = {
      'user_1': entry,
      'reply': groupTimelineRow('reply', {'replyToId': 'user_1'}, live: false),
    };
    expect(confirmOutgoingGroupMessage(messages, 'user_1', 'uuid'), pending);
    expect(confirmOutgoingGroupMessage(messages, 'user_1', 'uuid'), isNull);
    expect(messages.keys, ['uuid', 'reply']);
    expect(messages['uuid'], same(entry));
    expect(entry.time, time);
    expect(entry.row.id, 'uuid');
    expect(entry.row.status, MessageReceiptStatus.sent);
    expect(entry.row.text, 'hello');
    final replies = ReplyIndex([for (final m in messages.values) m.row]);
    expect(replies.parentOf(messages['reply']!.row), same(entry.row));
    // Projecting a committed receipt must not write history again.
    expect(entry.takeChanges('owner'), isNull);
    entry.react('like');
    final saved = entry.takeChanges('owner')!;
    expect(saved['id'], 'uuid');
    expect(saved['clientId'], 'user_1');
    expect(saved['pending'], isFalse);
    expect(saved['status'], 'sent');
  });

  test('history already present wins over a pending copy', () {
    final server = groupTimelineRow('uuid', {
      'isMe': true,
      'clientId': 'user_1',
      'singleReaction': 'like',
      'timestampMs': 1234,
    }, live: false);
    final messages = {
      'uuid': server,
      'user_1': GroupTimelineRow.outgoing(pending, DateTime(2026)),
    };
    confirmOutgoingGroupMessage(messages, 'user_1', 'uuid');
    expect(messages.values.single, same(server));
    expect(server.row.singleReaction, 'like');
    expect(server.time.millisecondsSinceEpoch, 1234);
  });

  test('another sender cannot be reconciled as my outgoing message', () {
    final messages = {
      'user_1': groupTimelineRow('user_1', {'isMe': false}, live: false),
    };
    expect(confirmOutgoingGroupMessage(messages, 'user_1', 'uuid'), isNull);
    expect(messages.values.single.row.id, 'user_1');
  });

  test('missing, malformed and short keys never return plaintext', () async {
    final dir = await Directory.systemTemp.createTemp('sayso_keys_');
    final box = await Hive.openBox('group_test', path: dir.path);
    StorageService.userPrefsBox = box;
    addTearDown(() async {
      await box.deleteFromDisk();
      await dir.delete(recursive: true);
    });
    for (final key in [null, '!', 'YQ==']) {
      await box.put('grp_key_test', key);
      expect(GroupsService.encryptEnvelope('test', 'private'), isNull);
    }
  });
}
