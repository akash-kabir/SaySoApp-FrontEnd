import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/services/storage/message_outbox.dart';
import 'package:sayso_app/services/storage/history_repository.dart';

void main() {
  late Directory directory;
  late List<int> key;
  late MessageOutbox outbox;
  late HistoryRepository history;
  late Box jobs;
  late String owner;
  late bool connected;
  late DateTime now;
  late int encryptions;
  late List<(String, String, String, String)> sent;
  Completer<void>? encryption;

  Future<void> open() async {
    Hive.init(directory.path);
    final cipher = HiveAesCipher(key);
    jobs = await Hive.openBox('message_outbox', encryptionCipher: cipher);
    history = HistoryRepository(
      indexBox: await Hive.openBox('index', encryptionCipher: cipher),
      pagesBox: await Hive.openLazyBox('pages', encryptionCipher: cipher),
      activeAccount: () => owner,
    );
    await history.recover(owner);
    outbox = MessageOutbox(
      jobs: jobs,
      history: history,
      owner: () => owner,
      connected: () => connected,
      now: () => now,
      encrypt: (wire, peerKey) async {
        encryptions++;
        await encryption?.future;
        return 'sealed-$encryptions:$peerKey:$wire';
      },
      send: (account, peer, payload, id, recipientKey, mediaId) {
        expect(mediaId, jobs.get(id)['media_id']);
        expect(recipientKey, peer.startsWith('group_') ? isNull : 'key-$peer');
        expect(jobs.get(id)['payload'], payload);
        expect(
          history.contains(
            account,
            peer.startsWith('group_') ? 'group' : 'direct',
            peer,
            id,
          ),
          isTrue,
        );
        sent.add((account, peer, payload, id));
        return true;
      },
    );
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sayso_outbox_');
    key = Hive.generateSecureKey();
    owner = 'alice';
    connected = false;
    now = DateTime.utc(2026, 12, 18);
    encryptions = 0;
    encryption = null;
    sent = [];
    await open();
  });

  tearDown(() async {
    outbox.dispose();
    await Hive.close();
    await directory.delete(recursive: true);
  });

  Future<void> queue(String id, {String peer = 'bob', String? mediaId}) =>
      outbox.enqueue(
        mediaId: mediaId,
        account: owner,
        peer: peer,
        row: {
          'id': id,
          'sender_id': owner,
          'timestamp': DateTime.now().toIso8601String(),
          'is_me': true,
          'text': 'hello',
          'status': 'sending',
        },
        wireText:
            '{"sayso_type":"reply","text":"hello","reply_to":{"text":"hi"}}',
        publicKey: 'key-$peer',
      );

  test(
    'direct and group uploads retain their object IDs across restart',
    () async {
      await queue('first', mediaId: 'file1');
      await outbox.enqueueGroup(
        account: owner,
        peer: 'group_example',
        row: {
          'id': 'second',
          'senderId': owner,
          'isMe': true,
          'pending': true,
          'timestampMs': 1000,
          'text': 'media',
        },
        payload: 'sealed',
        mediaId: 'file2',
      );
      outbox.dispose();
      await Hive.close();
      await open();
      expect(jobs.get('first')['media_id'], 'file1');
      expect(jobs.get('second')['media_id'], 'file2');
      connected = true;
      await outbox.flush();
      expect(sent.map((s) => s.$4), unorderedEquals(['first', 'second']));
    },
  );

  for (final replayFirst in [true, false]) {
    test(
      'group confirmation commits once with replayFirst=$replayFirst',
      () async {
        const group = 'group_example';
        final observed = <Row>[];
        final accepted = history
            .groupConfirmations(owner, group)
            .listen(observed.add);
        final other = history
            .groupConfirmations(owner, 'group_other')
            .listen((_) => fail('wrong group'));
        addTearDown(accepted.cancel);
        addTearDown(other.cancel);
        final pending = {
          'id': 'local',
          'senderId': owner,
          'isMe': true,
          'pending': true,
          'timestampMs': 1000,
          'text': 'offline',
          'replyToId': 'parent',
        };
        await outbox.enqueueGroup(
          account: owner,
          peer: group,
          row: pending,
          payload: 'sealed',
        );
        final replay = {
          ...pending,
          'id': 'remote',
          'clientId': 'local',
          'timestampMs': 2000,
        }..remove('pending');
        Future<void> ack() => history.applyReceipt(
          owner,
          'group',
          group,
          messageId: 'local',
          serverId: 'remote',
          status: 'sent',
          timestamp: DateTime.fromMillisecondsSinceEpoch(2000),
        );
        if (!replayFirst) await ack();
        await history.upsertBatch(owner, 'group', group, [
          replay,
        ], insertOnly: true);
        expect(observed.single['id'], 'remote');
        expect(observed.single['timestampMs'], 2000);
        expect(observed.single['pending'], false);
        connected = true;
        await outbox.flush();
        expect(sent, isEmpty);
        expect(jobs.isEmpty, isTrue);
        await ack();
        expect(observed, hasLength(1));
        final stored = await history.find(owner, 'group', group, 'local');
        expect(stored?['id'], 'remote');
        expect(stored?['replyToId'], 'parent');
        expect(history.count(owner, 'group', group), 1);
      },
    );
  }

  test(
    'offline group sends retry the same envelope and stop after rejection',
    () async {
      const group = 'group_example';
      for (var i = 0; i < 101; i++) {
        await outbox.enqueueGroup(
          account: owner,
          peer: group,
          row: {
            'id': 'g$i',
            'senderId': owner,
            'isMe': true,
            'pending': true,
            'text': 'note',
            'timestampMs': 1000 + i,
          },
          payload: 'sealed-$i',
        );
      }
      outbox.dispose();
      await Hive.close();
      await open();
      connected = true;
      await outbox.flush();
      expect(sent.map((e) => e.$4).toSet(), hasLength(101));
      expect(encryptions, 0);
      await outbox.reject(owner, group, 'g0');
      expect(
        (await history.find(owner, 'group', group, 'g0'))?['status'],
        'failed',
      );
      await history.applyReceipt(
        owner,
        'group',
        group,
        messageId: 'g1',
        serverId: 'server',
        status: 'sent',
      );
      await outbox.remove(owner, group, 'g1');
      sent.clear();
      await outbox.flush();
      expect(sent, hasLength(99));
      expect(
        sent.every(
          (e) => e.$2 == group && e.$3 == 'sealed-${e.$4.substring(1)}',
        ),
        isTrue,
      );
    },
  );

  test(
    '101 jobs survive restart and replay exactly the same reply bytes',
    () async {
      for (var i = 0; i <= 100; i++) {
        await queue('client-$i', peer: i.isEven ? 'bob' : 'carol');
      }
      expect(sent, isEmpty);
      outbox.dispose();
      await Hive.close();
      await open();
      connected = true;
      await outbox.flush();
      expect(sent, hasLength(101));
      expect(sent.map((entry) => entry.$4).toSet(), hasLength(101));
      expect(sent.first.$3, contains('"reply_to"'));
      final first = sent.toList();
      await outbox.flush();
      expect(sent.skip(101), first);
      expect(encryptions, 101);
      expect(history.count(owner, 'direct', 'bob'), 51);
      expect(history.count(owner, 'direct', 'carol'), 50);
    },
  );

  test('slow ACKs limit retries without stranding a stalled batch', () async {
    for (var i = 0; i < 5; i++) {
      await queue('job-$i');
    }
    connected = true;
    await outbox.flush();
    final original = sent.toList();
    await outbox.remove(owner, 'bob', original.first.$4);
    sent.clear();
    now = now.add(const Duration(seconds: 5));
    await outbox.flush(reconnect: false);
    expect(sent, isEmpty);
    now = now.add(const Duration(seconds: 1));
    await outbox.flush(reconnect: false);
    expect(sent, [original[1]]);
    now = now.add(const Duration(seconds: 6));
    await outbox.flush(reconnect: false);
    expect(sent, original.skip(1));
    sent.clear();
    await outbox.flush();
    expect(sent, original.skip(1));
    expect(encryptions, 5);
  });

  test('terminal rejection and lost ACK cleanup survive reconnect', () async {
    await queue('first');
    await queue('second');
    connected = true;
    await outbox.flush();
    await outbox.reject(owner, 'bob', 'first');
    await history.applyReceipt(
      owner,
      'direct',
      'bob',
      messageId: 'second',
      serverId: 'accepted',
      status: 'sent',
    );
    // Simulate a kill after applying the ACK but before dropping the job.
    await outbox.flush();
    expect(jobs.isEmpty, isTrue);
    expect(sent, hasLength(2));
    expect(
      (await history.find(owner, 'direct', 'bob', 'first'))?['status'],
      'failed',
    );
    expect(
      (await history.find(owner, 'direct', 'bob', 'accepted'))?['text'],
      'hello',
    );
  });

  test(
    'a switched session cannot redirect or acknowledge another send',
    () async {
      encryption = Completer<void>();
      connected = true;
      final sending = queue('id');
      while (encryptions == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      owner = 'mallory';
      encryption!.complete();
      await sending;
      await outbox.flush();
      await outbox.remove('mallory', 'bob', 'id');
      expect(sent, isEmpty);
      expect(jobs.isNotEmpty, isTrue);
      owner = 'alice';
      await expectLater(queue('id', peer: 'carol'), throwsStateError);
      await outbox.flush();
      expect(sent.single.$2, 'bob');
      await outbox.remove(owner, 'bob', 'id');
      expect(jobs.isEmpty, isTrue);
    },
  );

  test(
    'clearing a thread cancels pending sends without reviving its rows',
    () async {
      await queue(MessageOutbox.newId());
      await history.clearThread(owner, 'direct', 'bob');
      connected = true;
      await outbox.flush();
      expect(jobs.isEmpty, isTrue);
      expect(sent, isEmpty);
      expect(history.count(owner, 'direct', 'bob'), 0);
    },
  );
}
