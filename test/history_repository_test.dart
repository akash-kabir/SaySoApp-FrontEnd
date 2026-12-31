import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart'
    show ChatMessage;
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/services/backup/backup_models.dart';
import 'package:sayso_app/services/storage/history_repository.dart';

import 'support/hive_backup_store.dart';

void main() {
  late Directory root;
  late List<int> key;
  late HistoryRepository repo;
  late Box legacy;
  String owner = 'a';
  bool fail = false;
  Future<void> open() async {
    Hive.init(root.path);
    final cipher = HiveAesCipher(key);
    legacy = await Hive.openBox('messages', encryptionCipher: cipher);
    repo = HistoryRepository(
      indexBox: await Hive.openBox('history_index', encryptionCipher: cipher),
      pagesBox: await Hive.openLazyBox(
        'history_pages',
        encryptionCipher: cipher,
      ),
      activeAccount: () => owner,
      onJournal: () {
        if (fail) throw StateError('simulated interruption');
      },
    );
    await repo.recover(owner);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('sayso_history_');
    owner = 'a';
    fail = false;
    key = Hive.generateSecureKey();
    await open();
  });
  tearDown(() async {
    await Hive.close();
    await root.delete(recursive: true);
  });
  test(
    'group receipts advance once and never rewrite peer, deleted or pending rows',
    () async {
      const group = 'group_1';
      final updates = <Row>[];
      final sub = repo.groupConfirmations(owner, group).listen(updates.add);
      addTearDown(sub.cancel);
      await repo.upsertBatch(owner, 'group', group, [
        for (final id in ['live', 'replay', 'peer', 'pending', 'deleted'])
          {
            'id': id,
            'isMe': id != 'peer',
            'pending': id == 'pending',
            'timestampMs': 100,
            'text': 'original',
            'isDeleted': id == 'deleted',
            'singleReaction': 'like',
          },
      ]);
      await repo.updateStatuses(owner, group, {
        'live',
        'peer',
        'deleted',
        'pending',
      }, 'delivered');
      await repo.updateStatuses(owner, group, {'live'}, 'delivered');
      await repo.upsertBatch(owner, 'group', group, [
        {
          'id': 'replay',
          'isMe': true,
          'status': 'delivered',
          'text': 'other',
          'timestampMs': 101,
        },
      ], insertOnly: true);
      expect(updates.map((row) => row['id']), ['live', 'replay']);
      await repo.updateStatuses(owner, group, {'live'}, 'read');
      final stored = await repo.loadLatest(owner, 'group', group);
      for (final row in stored) {
        expect(
          row['status'],
          const {'live', 'replay'}.contains(row['id']) ? 'delivered' : null,
        );
        expect(row['text'], 'original');
        expect(row['singleReaction'], 'like');
      }
    },
  );

  Row direct(int i) => ChatMessage(
    id: 'm${i.toString().padLeft(6, "0")}',
    senderId: 'peer',
    text: 'fixture',
    isMe: false,
    timestamp: DateTime.fromMillisecondsSinceEpoch(
      1700000000000 + i ~/ 3,
      isUtc: true,
    ),
  ).toMap();
  test(
    'real encrypted lists, verified migration and replay after restart',
    () async {
      await legacy.put('chat_peer', List.generate(150, direct));
      await legacy.put('chat_other', [direct(1)]);
      await legacy.put('deleted_msg_ids', ['m000099']);
      for (final id in ['group_one', 'group_two']) {
        await legacy.put('group_msgs_$id', [
          {
            'id': 'g',
            'senderId': 'peer',
            'timestampMs': 42,
            'mediaJson': '{}',
            'replyToText': 'sample',
            'singleReaction': 'emoji',
            'isVoiceNote': true,
            'voiceDuration': '0:04',
          },
        ]);
      }
      await expectLater(
        repo.migrateBox('a', legacy, recordedOwner: 'b'),
        throwsStateError,
      );
      fail = true;
      await expectLater(repo.migrateBox('a', legacy), throwsStateError);
      expect(legacy.containsKey('chat_peer'), isTrue);
      fail = false;
      await Hive.close();
      await open();
      await repo.migrateBox('a', legacy);
      await repo.migrateBox('a', legacy);
      expect(repo.count('a', 'direct', 'peer'), 149);
      expect(repo.count('a', 'direct', 'other'), 1);
      expect(
        repo.threads('a', 'group'),
        unorderedEquals(['group_one', 'group_two']),
      );
      expect(
        (await repo.find('a', 'group', 'group_one', 'g'))!['replyToText'],
        'sample',
      );
      expect(legacy.containsKey('chat_peer'), isFalse);
      expect(await repo.upsertBatch('a', 'direct', 'peer', [direct(99)]), 0);
    },
  );
  test(
    '10000 rows, bounded append, stable cursors, edit, export and reopen',
    () async {
      await repo.upsertBatch(
        'a',
        'direct',
        'peer',
        List.generate(10000, direct),
      );
      repo.pageReads = repo.pageWrites = 0;
      await repo.upsertBatch('a', 'direct', 'peer', [direct(10000)]);
      expect(repo.pageReads, lessThanOrEqualTo(2));
      expect(repo.pageWrites, lessThanOrEqualTo(2));
      await repo.patch('a', 'direct', 'peer', 'm000001', {'is_starred': true});
      await repo.flush();
      await Hive.close();
      await open();
      expect(
        ChatMessage.fromMap(
          (await repo.find('a', 'direct', 'peer', 'm000001'))!,
        ).isStarred,
        isTrue,
      );
      var page = await repo.loadLatest('a', 'direct', 'peer', limit: 41);
      final ids = <String>[];
      while (page.isNotEmpty) {
        ids.addAll(page.reversed.map((r) => r['id'] as String));
        page = await repo.loadBefore(
          'a',
          'direct',
          'peer',
          beforeTsMs: messageTime(page.first),
          beforeId: page.first['id'],
          limit: 83,
        );
      }
      expect(ids, List.generate(10001, (i) => direct(10000 - i)['id']));
      int n = 0;
      await for (final rows in repo.streamForBackup('a', batchSize: 77)) {
        expect(rows.length, lessThanOrEqualTo(77));
        n += rows.length;
      }
      expect(n, 10001);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'delivery waits for storage, replay deduplicates, session changes suppress ACK',
    () async {
      int acks = 0;
      Future<bool> send(Row m, {bool decoded = true}) => repo.persistIncoming(
        'a',
        'peer',
        m,
        decoded: decoded,
        acknowledge: () {
          acks++;
        },
      );
      fail = true;
      await expectLater(send(direct(1)), throwsStateError);
      expect(acks, 0);
      fail = false;
      await Hive.close();
      await open();
      expect(await send(direct(1)), isFalse);
      await Future.wait([send(direct(2)), send(direct(2))]);
      expect(repo.count('a', 'direct', 'peer'), 2);
      expect(acks, 3);
      await send({...direct(3), 'text': '[Encrypted message]'}, decoded: false);
      final pending = send(direct(4));
      owner = 'b';
      await expectLater(pending, throwsStateError);
      expect(acks, 3);
    },
  );
  test(
    'literal placeholders are delivered, undecoded bodies stay pending',
    () async {
      final received = <String>[];
      for (final (i, text) in [
        '[New Message]',
        '[Encrypted message]',
      ].indexed) {
        final message = {...direct(i), 'text': text};
        final id = message['id'] as String;
        void ack() => received.add(id);
        final placeholder = {
          ...message,
          'text': '[Encrypted message]',
          'encrypted_payload': 'cannot open yet',
        };
        expect(
          await repo.persistIncoming(
            'a',
            'peer',
            placeholder,
            decoded: false,
            acknowledge: ack,
          ),
          isFalse,
        );
        expect(received, isNot(contains(id)));
        if (i == 1) {
          await repo.upsertBatch('a', 'direct', 'peer', [placeholder]);
        }
        await repo.persistIncoming(
          'a',
          'peer',
          message,
          decoded: true,
          acknowledge: ack,
        );
        expect(received, contains(id));
        final stored = await repo.find('a', 'direct', 'peer', id);
        expect(stored!['text'], text);
        expect(stored['encrypted_payload'], isNull);
      }
      expect(received, hasLength(2));
    },
  );
  test(
    '101 offline messages survive restart and replay without duplicates',
    () async {
      final ids = <String>[];
      for (var pass = 0; pass < 2; pass++) {
        for (var i = 0; i < 101; i++) {
          final row = direct(i);
          final added = await repo.persistIncoming(
            'a',
            'peer',
            row,
            decoded: true,
            acknowledge: () => ids.add(row['id'] as String),
          );
          expect(added, pass == 0);
        }
        expect(repo.count('a', 'direct', 'peer'), 101);
        await Hive.close();
        await open();
      }
      expect(ids, hasLength(202));
      expect(ids.toSet(), hasLength(101));
    },
  );
  test(
    'only accepted message IDs advance and receipts cannot regress',
    () async {
      final mine = {
        ...direct(3),
        'id': 'job',
        'sender_id': 'a',
        'status': 'sending',
        'is_me': true,
      };
      final canonical = DateTime.utc(2026, 1, 1);
      await repo.upsertBatch('a', 'direct', 'peer', [mine]);
      await repo.updateStatuses('a', 'peer', {'job'}, 'read');
      expect(
        (await repo.find('a', 'direct', 'peer', 'job'))!['status'],
        'sending',
      );
      await repo.applyReceipt(
        'a',
        'direct',
        'peer',
        messageId: 'job',
        serverId: 'canonical',
        status: 'sent',
        timestamp: canonical,
      );
      await repo.updateStatuses('a', 'peer', {}, 'read');
      final stored = await repo.find('a', 'direct', 'peer', 'canonical');
      expect(stored!['status'], 'sent');
      expect(messageTime(stored), canonical.millisecondsSinceEpoch);
      await repo.updateStatuses('a', 'peer', {'canonical'}, 'read');
      await repo.updateStatuses('a', 'peer', {'canonical'}, 'delivered');
      expect(
        (await repo.find('a', 'direct', 'peer', 'job'))!['status'],
        'read',
      );
    },
  );
  test(
    'outbound aliases reconcile, remote client IDs do not collide, wipe is scoped',
    () async {
      final mine = {
        ...direct(0),
        'id': 'tmp',
        'is_me': true,
        'sender_id': 'a',
        'status': 'sending',
      };
      await repo.upsertBatch('a', 'direct', 'peer', [mine]);
      await repo.applyReceipt(
        'a',
        'direct',
        'peer',
        messageId: 'tmp',
        serverId: 'uuid',
        status: 'sent',
      );
      await repo.upsertBatch('a', 'direct', 'peer', [mine]);
      await repo.updateStatuses('a', 'peer', {'uuid'}, 'read');
      expect((await repo.find('a', 'direct', 'peer', 'tmp'))!['id'], 'uuid');
      expect(repo.count('a', 'direct', 'peer'), 1);
      await repo.upsertBatch('a', 'group', 'group_x', [
        {'id': 'local', 'isMe': true, 'timestampMs': 1},
        {'id': 'remote', 'clientId': 'local', 'isMe': false, 'timestampMs': 2},
      ]);
      await repo.applyReceipt(
        'a',
        'group',
        'group_x',
        messageId: 'local',
        serverId: 'final',
      );
      expect(repo.count('a', 'group', 'group_x'), 2);
      await repo.markDeleted('a', 'direct', 'peer', 'tmp');
      expect(repo.count('a', 'direct', 'peer'), 0);
      await repo.clearThread('a', 'group', 'group_x');
      await repo.upsertBatch('a', 'group', 'group_x', [
        {'id': 'older', 'timestampMs': 1},
      ]);
      expect(repo.count('a', 'group', 'group_x'), 0);
      owner = 'b';
      await repo.upsertBatch('b', 'direct', 'peer', [direct(3)]);
      await repo.wipe('a');
      expect(repo.count('b', 'direct', 'peer'), 1);
      owner = 'a';
      expect(repo.threads('a', 'direct'), isEmpty);
    },
  );

  test(
    'snapshot freezes page references without blocking incoming messages',
    () async {
      await repo.upsertBatch('a', 'direct', 'peer', List.generate(205, direct));
      final ids = <String>[];
      await for (final batch in repo.streamForBackup('a', batchSize: 50)) {
        if (ids.isEmpty) {
          await repo.upsertBatch('a', 'direct', 'peer', [direct(205)]);
          await repo.markDeleted('a', 'direct', 'peer', 'm000181');
          await repo.upsertBatch('a', 'direct', 'new', [direct(1)]);
        }
        ids.addAll(batch.map((m) => m['message']['id'] as String));
      }
      expect(ids, List.generate(205, (i) => direct(i)['id']));
      expect(
        (await repo.loadLatest('a', 'direct', 'peer')).last['id'],
        'm000205',
      );
      expect(await repo.find('a', 'direct', 'peer', 'm000181'), isNull);
      expect(
        repo.pagesBox.keys.where((k) => k.toString().startsWith('snapshot:')),
        isEmpty,
      );
    },
  );
  test(
    'backup adapter uses one history source and preserves tombstones after reopen',
    () async {
      await repo.upsertBatch('a', 'direct', 'peer', List.generate(150, direct));
      await legacy.put('chat_peer', List.generate(100, (i) => direct(i + 50)));
      Future<void> check(int count) async {
        final cipher = HiveAesCipher(key);
        final prefs = await Hive.openBox('prefs', encryptionCipher: cipher);
        final contacts = await Hive.openBox(
          'contacts',
          encryptionCipher: cipher,
        );
        await contacts.put('other', {'id': 'other'});
        await prefs.put('grp_key_v2:group_one', 'fixture');
        final store = HiveBackupStore(
          historyRepository: repo,
          messagesBox: legacy,
          contactsBox: contacts,
          userPrefsBox: prefs,
          mediaRootDir: Directory('${root.path}/media'),
          stagingRootDir: Directory('${root.path}/staging'),
          readSecureValue: (_) async => null,
          writeSecureValue: (_, _) async {},
        );
        final metadata = await store.readMetadataSnapshot(
          accountId: 'a',
          options: const BackupOptions(),
        );
        expect(metadata.messageCount, count);
        final exported = await store
            .readMessageBatches(accountId: 'a', batchSize: 33)
            .expand((b) => b)
            .toList();
        expect(exported.length, count);
        expect(exported.map((r) => r['message']['id']).toSet().length, count);
      }

      await check(150);
      await repo.markDeleted('a', 'direct', 'peer', 'm000100');
      await Hive.close();
      await open();
      await repo.migrateBox('a', legacy);
      await check(149);
    },
  );
  test(
    'same timestamp ties and byte splitting preserve group media and replies',
    () async {
      final rows = [
        for (var i = 0; i < 5; i++)
          GroupsService.decodeGroupRow(
            'group_x',
            {
              'id': 'g$i',
              'sender_id': 'peer',
              'created_at': '2026-01-01T00:00:00Z',
              'encrypted_payload': i == 0
                  ? '{"sayso_type":"media","media_type":"audio","duration_ms":4000}'
                  : '{"text":"hi","replyToText":"reply"}',
            },
            'a',
            {},
            {},
          ),
      ];
      await repo.upsertBatch('a', 'group', 'group_x', rows.reversed.toList());
      final loaded = await repo.loadLatest('a', 'group', 'group_x');
      expect(loaded.first['voiceDuration'], '0:04');
      expect(loaded.last['replyToText'], 'reply');
      expect(loaded.first['senderId'], 'peer');
      await repo.upsertBatch(
        'a',
        'direct',
        'peer',
        List.generate(5, (i) => {...direct(i), 'text': 'a' * 100000}),
      );
      expect(repo.pageWrites, greaterThanOrEqualTo(4));
      expect(repo.count('a', 'direct', 'peer'), 5);
      await expectLater(
        repo.upsertBatch('a', 'direct', 'peer', [
          {...direct(6), 'text': 'a' * 270000},
        ]),
        throwsStateError,
      );
      expect(repo.count('a', 'direct', 'peer'), 5);
    },
  );

  test(
    'legacy mirror only fills older pages when a surviving list overlaps',
    () async {
      await legacy.put('chat_peer', List.generate(100, (i) => direct(i + 50)));
      await repo.indexBox.put('a::direct::peer', {
        'pages': [
          {'page_id': 'one'},
        ],
      });
      await repo.pagesBox.put(
        'a::direct::peer::one',
        List.generate(100, direct),
      );
      await legacy.put('deleted_msg_ids', ['m000012']);
      await repo.migrateBox('a', legacy);
      expect(repo.count('a', 'direct', 'peer'), 149);
      expect(await repo.find('a', 'direct', 'peer', 'm000012'), isNull);
      await repo.clearThread('a', 'direct', 'peer');
      await Hive.close();
      await open();
      await repo.migrateBox('a', legacy);
      expect(repo.count('a', 'direct', 'peer'), 0);
    },
  );
  test(
    'a delayed receipt never renames an incoming row or resurrects a deleted send',
    () async {
      final pending = {
        ...direct(1),
        'id': 'tmp',
        'is_me': true,
        'sender_id': 'a',
      };
      await repo.upsertBatch('a', 'direct', 'peer', [pending, direct(2)]);
      await repo.applyReceipt(
        'a',
        'direct',
        'peer',
        messageId: 'm000002',
        serverId: 'wrong',
      );
      expect(repo.contains('a', 'direct', 'peer', 'wrong'), isFalse);
      await Future.wait([
        repo.markDeleted('a', 'direct', 'peer', 'tmp'),
        repo.applyReceipt(
          'a',
          'direct',
          'peer',
          messageId: 'tmp',
          serverId: 'final',
        ),
      ]);
      expect(
        await repo.upsertBatch('a', 'direct', 'peer', [
          {...pending, 'id': 'final'},
        ]),
        0,
      );
      expect(repo.count('a', 'direct', 'peer'), 1);
    },
  );
}
