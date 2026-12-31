import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart'
    show ChatMessage;
import 'package:sayso_app/services/backup/backup_service.dart';
import 'package:sayso_app/services/storage/history_repository.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

import 'support/hive_backup_store.dart';
import 'support/test_sodium.dart';

void main() {
  late SodiumSumo sodium;
  late Directory tempDir;

  setUpAll(() async {
    sodium = await loadTestSodium();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sayso_cp1_');
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'legacy chat lists migrate and round-trip through paged readers on two clean installs',
    () async {
      final srcDir = Directory('${tempDir.path}/src')..createSync();
      Hive.init(srcDir.path);

      final cipher = HiveAesCipher(Hive.generateSecureKey());
      final srcMsgs = await Hive.openBox(
        'cp1_src_msgs',
        encryptionCipher: cipher,
      );
      final srcContacts = await Hive.openBox(
        'cp1_src_contacts',
        encryptionCipher: cipher,
      );
      final srcPrefs = await Hive.openBox(
        'cp1_src_prefs',
        encryptionCipher: cipher,
      );
      Future<HistoryRepository> openRepo(
        String name,
        HiveAesCipher key,
      ) async => HistoryRepository(
        indexBox: await Hive.openBox('${name}_history', encryptionCipher: key),
        pagesBox: await Hive.openLazyBox(
          '${name}_pages',
          encryptionCipher: key,
        ),
      );
      final source = await openRepo('src', cipher);
      final createdAt = DateTime.utc(2026, 1, 1);
      Map<String, dynamic> direct(String id, int i) => ChatMessage(
        id: id,
        senderId: 'u1',
        isMe: true,
        text: 'sample',
        timestamp: createdAt.add(Duration(seconds: i)),
      ).toMap();
      final srcSecure = <String, String>{
        'e2ee_priv_u1': 'priv-b64',
        'e2ee_pub_u1': 'pub-b64',
      };

      // Real production format: lists under chat_<peerId> and group_msgs_<groupId>.
      await srcMsgs.put('chat_peer1', [
        direct('d1', 1),
        {...direct('d2', 2), 'is_deleted': true},
        direct('removed', 3),
      ]);
      await srcMsgs.put('deleted_msg_ids', ['removed']);
      await srcMsgs.put('chat_peer2', [direct('client_1', 4)]);
      await srcMsgs.put('group_msgs_grp1', [
        {
          'id': 'g1',
          'senderId': 'u1',
          'text': 'group hi',
          'isMe': true,
          'timestampMs': 1700000004000,
        },
      ]);
      await srcMsgs.put('group_msgs_grp2', [
        {
          'id': 'g2',
          'senderId': 'u2',
          'text': 'group 2',
          'isMe': false,
          'timestampMs': 1700000005000,
        },
      ]);
      await srcContacts.put('peer_no_chat', {
        'id': 'peer_no_chat',
        'username': 'bob',
      });
      await srcPrefs.put('grp_key_grp1', 'epoch1-key');
      await srcPrefs.put('grp_key_v2:grp1', 'epoch2-key');

      await source.migrateBox('u1', srcMsgs, recordedOwner: 'u1');
      await source.applyReceipt(
        'u1',
        'direct',
        'peer2',
        messageId: 'client_1',
        serverId: 'srv_1',
        status: 'sent',
      );
      final srcStore = HiveBackupStore(
        historyRepository: source,
        messagesBox: srcMsgs,
        contactsBox: srcContacts,
        userPrefsBox: srcPrefs,
        mediaRootDir: Directory('${srcDir.path}/media')..createSync(),
        stagingRootDir: Directory('${srcDir.path}/staging')..createSync(),
        readSecureValue: (k) async => srcSecure[k],
        writeSecureValue: (k, v) async => srcSecure[k] = v,
      );

      final srcService = BackupService(
        sodium: sodium,
        store: srcStore,
        opsLimit: sodium.crypto.pwhash.opsLimitMin,
        memLimit: sodium.crypto.pwhash.memLimitMin,
      );

      final archivePath = '${tempDir.path}/cp1.sayso';
      final created = await srcService.createBackup(
        accountId: 'u1',
        password: 'pw',
        outputPath: archivePath,
      );

      expect(created.messageCount, 5);
      for (final name in ['password', 'recovery']) {
        final targetCipher = HiveAesCipher(Hive.generateSecureKey());
        final repo = await openRepo(name, targetCipher);
        final secure = <String, String>{};
        final target = HiveBackupStore(
          historyRepository: repo,
          messagesBox: await Hive.openBox(
            '${name}_messages',
            encryptionCipher: targetCipher,
          ),
          contactsBox: await Hive.openBox(
            '${name}_contacts',
            encryptionCipher: targetCipher,
          ),
          userPrefsBox: await Hive.openBox(
            '${name}_prefs',
            encryptionCipher: targetCipher,
          ),
          mediaRootDir: Directory('${tempDir.path}/$name/media')
            ..createSync(recursive: true),
          stagingRootDir: Directory('${tempDir.path}/$name/staging')
            ..createSync(recursive: true),
          readSecureValue: (k) async => secure[k],
          writeSecureValue: (k, v) async => secure[k] = v,
        );
        final restore = BackupService(
          sodium: sodium,
          store: target,
          opsLimit: sodium.crypto.pwhash.opsLimitMin,
          memLimit: sodium.crypto.pwhash.memLimitMin,
        );
        await restore.restoreBackup(
          archivePath: archivePath,
          expectedAccountId: 'u1',
          password: name == 'password' ? 'pw' : null,
          recoveryKey: name == 'recovery' ? created.recoveryKey : null,
        );
        await repo.indexBox.close();
        await repo.pagesBox.close();
        final reopened = await openRepo(name, targetCipher);
        final first = (await reopened.loadLatest(
          'u1',
          'direct',
          'peer1',
        )).map(ChatMessage.fromMap).toList();
        expect(first.map((m) => m.id), ['d1', 'd2']);
        expect(first.last.isDeleted, isTrue);
        expect(
          first.first.timestamp.toUtc(),
          createdAt.add(const Duration(seconds: 1)),
        );
        expect(
          (await reopened.find('u1', 'direct', 'peer2', 'client_1'))!['id'],
          'srv_1',
        );
        expect(reopened.count('u1', 'direct', 'peer2'), 1);
        expect(
          (await reopened.loadLatest('u1', 'group', 'grp1')).single['id'],
          'g1',
        );
        expect(
          (await reopened.loadLatest('u1', 'group', 'grp2')).single['senderId'],
          'u2',
        );
        expect(target.userPrefsBox.get('grp_key_v2:grp1'), 'epoch2-key');
        expect(target.contactsBox.containsKey('peer_no_chat'), isTrue);
        expect(reopened.count('u1', 'direct', 'peer_no_chat'), 0);
        expect(target.messagesBox.isEmpty, isTrue);
      }

      await srcMsgs.close();
      await srcContacts.close();
      await srcPrefs.close();
    },
  );
}
