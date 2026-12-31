import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/services/backup/backup_models.dart';
import 'package:sayso_app/services/backup/backup_service.dart';
import 'package:sayso_app/services/backup/device_backup_store.dart';
import 'package:sayso_app/services/storage/history_repository.dart';
import 'package:sayso_app/services/storage/storage_service.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart' show SodiumSumo;

import 'support/test_sodium.dart';

void main() {
  late Directory root;
  late SodiumSumo sodium;
  late HiveAesCipher cipher;
  late Map<String, Map<String, String>> secrets;
  late String active;
  setUpAll(() async {
    sodium = await initializeTestSodium();
  });
  setUp(() async {
    active = 'a';
    root = await Directory.systemTemp.createTemp('sayso_device');
    cipher = HiveAesCipher(Hive.generateSecureKey());
    Hive.init(root.path);
    final pair = sodium.crypto.box.keyPair();
    secrets = {
      'src': {
        'e2ee_priv_a': base64Encode(pair.secretKey.extractBytes()),
        'e2ee_pub_a': base64Encode(pair.publicKey),
      },
    };
    pair.secretKey.dispose();
  });
  tearDown(() async {
    await Hive.close();
    await root.delete(recursive: true);
  });

  Future<DeviceBackupStore> open(String name, {void Function()? fail}) async {
    final secure = secrets[name] ??= {};
    Future<Box> box(String id) =>
        Hive.openBox('${name}_$id', encryptionCipher: cipher);
    Future<LazyBox> lazy(String id) =>
        Hive.openLazyBox('${name}_$id', encryptionCipher: cipher);
    return DeviceBackupStore(
      owner: 'a',
      history: HistoryRepository(
        indexBox: await box('index'),
        pagesBox: await lazy('body'),
        activeAccount: () => active,
      ),
      prefs: await box('prefs'),
      contacts: await box('contacts'),
      journal: await lazy('stage'),
      received: Directory('${root.path}/$name/received')
        ..createSync(recursive: true),
      legacy: Directory('${root.path}/$name/legacy')
        ..createSync(recursive: true),
      readSecret: (k) async => secure[k],
      writeSecret: (k, v) async => secure[k] = v,
      onDecision: fail,
    );
  }

  BackupService service(DeviceBackupStore store) => BackupService(
    sodium: sodium,
    store: store,
    opsLimit: sodium.crypto.pwhash.opsLimitMin,
    memLimit: sodium.crypto.pwhash.memLimitMin,
  );
  Future<void> seed(DeviceBackupStore src) async {
    for (final type in ['image', 'video', 'audio']) {
      final url = 'https://example.invalid/$type';
      final id = sha256.convert(utf8.encode(jsonEncode([url, 'key', 'nonce'])));
      final file = type == 'audio'
          ? File('${src.legacy.path}/$type.dec')
          : File('${src.received.path}/$id.media');
      await file.writeAsBytes(List.filled(13000, type.length));
      await src.history.upsertBatch('a', 'direct', 'peer', [
        {
          'text': jsonEncode({
            'sayso_type': 'media',
            'media_type': type,
            'url': url,
            'media_key': 'key',
            'nonce': 'nonce',
          }),
          'id': type,
          'timestamp': '2026-12-01T12:00:00Z',
          'sender_id': 'peer',
          'is_me': false,
        },
      ]);
    }
    await src.history.upsertBatch('a', 'group', 'group_x', [
      {'id': 'g', 'timestampMs': 100, 'text': 'sample', 'senderId': 'peer'},
    ]);
    await src.prefs.putAll({
      'grp_key_v2:group_x': base64Encode(sodium.randombytes.buf(32)),
      'grp_version_group_x': 2,
      'local_groups': [
        {'id': 'group_x', 'name': 'Test'},
      ],
      'conversations': [
        {
          'peer': {'id': 'peer'},
        },
      ],
      'blocked_ids': ['other'],
    });
    await File('${src.received.path}/unused.media').writeAsString('unrelated');
    await File('${src.received.path}/unused.part').writeAsString('partial');
  }

  test(
    'manual import recovers cleared and hidden chats without reviving sync',
    () async {
      final store = await open('src');
      await seed(store);
      final history = store.history;
      final prefs = store.prefs;
      final thread = {
        'peer': {'id': 'peer'},
        'last_message_text': 'Hello',
        'last_message_id': 'server',
      };
      await prefs.put('conversations', [thread]);
      await history.upsertBatch('a', 'direct', 'peer', [
        {
          'id': 'server',
          'clientId': 'local',
          'is_me': true,
          'text': 'Hello',
          'timestamp': '2026-12-02T12:00:00Z',
        },
      ]);
      final archive = await service(store).createBackup(
        accountId: 'a',
        password: 'fixture',
        outputPath: '${root.path}/clear.sayso',
      );
      await history.markDeleted('a', 'direct', 'peer', 'video');
      await history.clearThread('a', 'direct', 'peer');
      await prefs.put('hidden_chat_ids', ['peer', 'group_x', 'other']);
      await prefs.put('conversations', [
        {...thread, 'last_message_text': ''},
      ]);
      await history.upsertBatch('a', 'direct', 'peer', [
        {'id': 'server', 'timestampMs': 1},
      ], insertOnly: true);
      expect(history.count('a', 'direct', 'peer'), 0);
      Future<BackupRestoreResult> restore() => service(store).restoreBackup(
        archivePath: archive.archivePath,
        expectedAccountId: 'a',
        password: 'fixture',
      );
      expect((await restore()).restoredMessages, 3);
      expect(history.contains('a', 'direct', 'peer', 'local'), isTrue);
      expect(history.contains('a', 'direct', 'peer', 'video'), isFalse);
      expect(prefs.get('hidden_chat_ids'), ['other']);
      expect(prefs.get('conversations').single['last_message_text'], 'Hello');
      await history.upsertBatch('a', 'direct', 'peer', [
        {'id': 'not-backed-up', 'timestampMs': 1},
        {
          'id': 'new',
          'timestampMs': DateTime.now().millisecondsSinceEpoch + 1000,
        },
      ]);
      expect((await restore()).restoredMessages, 0);
      expect(history.contains('a', 'direct', 'peer', 'not-backed-up'), isFalse);
      expect(history.contains('a', 'direct', 'peer', 'new'), isTrue);
      expect(history.count('a', 'direct', 'peer'), 4);
    },
  );

  test('cleared chats restore after restart and keep newer previews', () async {
    final src = await open('src');
    await seed(src);
    final archive = await service(src).createBackup(
      accountId: 'a',
      password: 'fixture',
      outputPath: '${root.path}/restart.sayso',
    );
    await src.history.clearThread('a', 'direct', 'peer');
    await src.history.clearThread('a', 'group', 'group_x');
    await src.prefs.put('hidden_chat_ids', ['group_x']);
    await src.history.upsertBatch('a', 'direct', 'peer', [
      {
        'id': 'new',
        'timestampMs': DateTime.now().millisecondsSinceEpoch + 1000,
      },
    ]);
    await src.prefs.put('conversations', [
      {
        'peer': {'id': 'peer'},
        'last_message_text': 'Newer',
      },
    ]);
    await Hive.close();
    Hive.init(root.path);
    final reopened = await open('src');
    final result = await service(reopened).restoreBackup(
      archivePath: archive.archivePath,
      expectedAccountId: 'a',
      recoveryKey: archive.recoveryKey,
    );
    expect(result.restoredMessages, 4);
    await Hive.close();
    Hive.init(root.path);
    final restored = await open('src');
    expect(restored.history.count('a', 'direct', 'peer'), 4);
    expect(restored.history.count('a', 'group', 'group_x'), 1);
    expect(restored.prefs.get('hidden_chat_ids'), isEmpty);
    expect(
      restored.prefs.get('conversations').single['last_message_text'],
      'Newer',
    );
  });

  test(
    'direct and group documents restore from local files with opt-out',
    () async {
      final src = await open('src');
      final dst = await open('dst');
      for (final kind in ['direct', 'group']) {
        final url = '/api/media/files/$kind.enc';
        final hash = sha256.convert(
          utf8.encode(jsonEncode([url, 'key', 'nonce'])),
        );
        await File(
          '${src.received.path}/$hash.media',
        ).writeAsString('PDF-$kind');
        final text = jsonEncode({
          'sayso_type': 'media',
          'media_type': 'file',
          'file_name': 'sample.pdf',
          'url': url,
          'media_key': 'key',
          'nonce': 'nonce',
        });
        await src.history.upsertBatch(
          'a',
          kind,
          kind == 'direct' ? 'peer' : 'group_x',
          [
            {
              'id': kind,
              'timestampMs': 1,
              kind == 'direct' ? 'text' : 'mediaJson': text,
            },
          ],
        );
      }
      final excluded = await src.readMetadataSnapshot(
        accountId: 'a',
        options: const BackupOptions(includeDocuments: false),
      );
      expect(excluded.mediaPaths, isEmpty);
      final archive = await service(src).createBackup(
        accountId: 'a',
        password: 'fixture',
        outputPath: '${root.path}/docs.sayso',
      );
      expect(archive.mediaCount, 2);
      final result = await service(dst).restoreBackup(
        archivePath: archive.archivePath,
        expectedAccountId: 'a',
        password: 'fixture',
      );
      expect(result.restoredMediaFiles, 2);
      expect(
        dst.received.listSync().whereType<File>().map(
          (file) => file.readAsStringSync(),
        ),
        unorderedEquals(['PDF-direct', 'PDF-group']),
      );
    },
  );

  test('default backup worker exports and restores with a password', () async {
    final src = await open('src');
    await seed(src);
    final file = '${root.path}/worker.sayso';
    // Use the same worker and settings as the phone, without test limits.
    final result = await BackupService(sodium: sodium, store: src).createBackup(
      accountId: 'a',
      password: 'fixture-password',
      outputPath: file,
    );
    expect(result.messageCount, 4);
    expect(result.mediaCount, 3);
    expect(result.recoveryKey, isNotEmpty);
    final dst = await open('dst');
    final restored = await BackupService(sodium: sodium, store: dst)
        .restoreBackup(
          archivePath: file,
          expectedAccountId: 'a',
          password: 'fixture-password',
        );
    expect(restored.restoredMessages, 4);
    expect(restored.restoredMediaFiles, 3);
  });

  test(
    'all media toggle combinations use referenced files and metadata only',
    () async {
      final src = await open('src');
      await seed(src);
      for (var mask = 0; mask < 8; mask++) {
        final meta = await src.readMetadataSnapshot(
          accountId: 'a',
          options: BackupOptions(
            includePhotos: mask & 1 != 0,
            includeVideos: mask & 2 != 0,
            includeVoiceNotes: mask & 4 != 0,
          ),
        );
        expect(
          meta.mediaPaths.map((m) => m.kind),
          unorderedEquals([
            if (mask & 1 != 0) 'photo',
            if (mask & 2 != 0) 'video',
            if (mask & 4 != 0) 'voice',
          ]),
        );
        expect(meta.messageCount, 4);
        expect(meta.chatPreferences.containsKey('blocked_ids'), false);
      }
      secrets['src']!['e2ee_pub_a'] = base64Encode(sodium.randombytes.buf(32));
      await expectLater(
        src.readMetadataSnapshot(
          accountId: 'a',
          options: const BackupOptions(),
        ),
        throwsA(isA<BackupException>()),
      );
    },
  );
  test(
    'verified encrypted journal resumes after restart without overwriting newer data',
    () async {
      final src = await open('src');
      await seed(src);
      final file = '${root.path}/copy.sayso';
      final result = await service(src).createBackup(
        accountId: 'a',
        password: 'fixture',
        outputPath: file,
        options: const BackupOptions(chunkSize: 4096),
      );
      expect(result.mediaCount, 3);
      final dst = await open(
        'dst',
        fail: () => throw StateError('simulated process death'),
      );
      await dst.history.upsertBatch('a', 'direct', 'peer', [
        {'id': 'audio', 'text': 'newer', 'timestampMs': 100},
      ]);
      await dst.history.markDeleted('a', 'direct', 'peer', 'video');
      await expectLater(
        service(dst).restoreBackup(
          archivePath: file,
          expectedAccountId: 'a',
          password: 'wrong',
        ),
        throwsA(isA<BackupException>()),
      );
      expect(dst.journal.isEmpty, true);
      await expectLater(
        service(dst).restoreBackup(
          archivePath: file,
          expectedAccountId: 'a',
          recoveryKey: result.recoveryKey,
        ),
        throwsStateError,
      );
      expect(dst.journal.containsKey('decision'), true);
      expect(secrets['dst'], isEmpty);
      await Hive.close();
      Hive.init(root.path);
      final recovered = await open('dst');
      active = 'other';
      await expectLater(recovered.resume(), throwsA(isA<BackupException>()));
      active = 'a';
      final restored = await recovered.resume();
      expect(restored.restoredMessages, 2);
      expect(
        (await recovered.history.find('a', 'direct', 'peer', 'audio'))!['text'],
        'newer',
      );
      expect(recovered.history.contains('a', 'direct', 'peer', 'video'), false);
      expect(recovered.prefs.get('grp_paused_group_x'), true);
      expect(recovered.journal.isEmpty, true);
      expect(secrets['dst'], secrets['src']);
      // The local video tombstone and the newer audio row win over the archive.
      expect(recovered.received.listSync(), hasLength(1));
      expect(restored.restoredMediaFiles, 1);
      for (final f in recovered.received.listSync()) {
        expect((f as File).lengthSync(), 13000);
      }
      final replay = await service(recovered).restoreBackup(
        archivePath: file,
        expectedAccountId: 'a',
        password: 'fixture',
      );
      expect(replay.restoredMessages, 0);
    },
  );

  test(
    'large direct and group history survives archive, restart and real group key decryption',
    () async {
      final src = await open('src');
      await seed(src);
      StorageService.userPrefsBox = src.prefs;
      final encrypted = GroupsService.encryptEnvelope('group_x', 'fixture');
      expect(encrypted, isNotNull);
      final threads = [
        ('direct', 'first', 101),
        ('direct', 'second', 5000),
        ('group', 'group_x', 4900),
      ];
      for (final thread in threads) {
        await src.history.upsertBatch(
          'a',
          thread.$1,
          thread.$2,
          List.generate(
            thread.$3,
            (i) => {
              'id': 'row-${i.toString().padLeft(5, '0')}',
              'timestampMs': 1700000000000 + i,
              if (thread.$1 == 'direct') ...{
                'timestamp': DateTime.fromMillisecondsSinceEpoch(
                  1700000000000 + i,
                ).toUtc().toIso8601String(),
                'sender_id': 'a',
                'is_me': true,
              } else ...{
                'senderId': 'a',
                'isMe': true,
              },
              'text': 'example-$i',
            },
          ),
        );
      }
      final archive = await service(src).createBackup(
        accountId: 'a',
        password: 'fixture',
        outputPath: '${root.path}/large.sayso',
      );
      expect(archive.messageCount, 10005);
      final dst = await open('large');
      final result = await service(dst).restoreBackup(
        archivePath: archive.archivePath,
        expectedAccountId: 'a',
        password: 'fixture',
      );
      expect(result.restoredMessages, 10005);
      await Hive.close();
      Hive.init(root.path);
      final restored = await open('large');
      StorageService.userPrefsBox = restored.prefs;
      expect(GroupsService.decryptEnvelope('group_x', encrypted!), 'fixture');
      expect(GroupsService.encryptEnvelope('group_x', 'paused'), isNull);
      for (final thread in threads) {
        var expected = 0;
        await for (final batch in restored.history.batches(
          'a',
          thread.$1,
          thread.$2,
        )) {
          for (final row in batch) {
            if (row['id'] == 'g') continue;
            expect(row['id'], 'row-${expected.toString().padLeft(5, '0')}');
            expect(row['text'], 'example-$expected');
            expected++;
          }
        }
        expect(expected, thread.$3);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
