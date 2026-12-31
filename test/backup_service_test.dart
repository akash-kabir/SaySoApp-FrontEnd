import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:sayso_app/services/backup/backup_models.dart';
import 'package:sayso_app/services/backup/backup_service.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

import 'support/hive_backup_store.dart';
import 'support/test_sodium.dart';

/// In-memory + temp-dir [BackupDataStore] with rollback & failure injection.
class TestBackupDataStore implements BackupDataStore {
  TestBackupDataStore(this.rootDir);

  final Directory rootDir;
  final Map<String, Map<String, dynamic>> chats = {};
  final Map<String, Map<String, dynamic>> messages = {};
  final Map<String, dynamic> encryptionKeys = {};
  final Map<String, dynamic> groupKeyHistory = {};
  final Map<String, dynamic> chatPreferences = {};
  final List<BackupMediaEntry> mediaEntries = [];
  final Map<String, Uint8List> stagedMedia = {};
  final List<Map<String, dynamic>> stagedMessages = [];
  bool failOnApply = false;
  bool failMidExport = false;

  Directory get mediaDir => Directory('${rootDir.path}/media');

  Future<void> putMediaFile(String relPath, Uint8List bytes) async {
    final f = File('${mediaDir.path}/$relPath');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(bytes);
  }

  @override
  Future<BackupMetadataSnapshot> readMetadataSnapshot({
    required String accountId,
    required BackupOptions options,
  }) async {
    final filteredMedia = mediaEntries.where((m) {
      if (m.kind == 'photo' && !options.includePhotos) return false;
      if (m.kind == 'video' && !options.includeVideos) return false;
      if (m.kind == 'voice' && !options.includeVoiceNotes) return false;
      return true;
    }).toList();

    return BackupMetadataSnapshot(
      chats: chats.values.toList(),
      messageCount: messages.length,
      encryptionKeys: Map<String, dynamic>.from(encryptionKeys),
      groupKeyHistory: Map<String, dynamic>.from(groupKeyHistory),
      chatPreferences: Map<String, dynamic>.from(chatPreferences),
      mediaPaths: filteredMedia,
    );
  }

  @override
  Stream<List<Map<String, dynamic>>> readMessageBatches({
    required String accountId,
    required int batchSize,
  }) async* {
    final all = messages.values.toList();
    for (int i = 0; i < all.length; i += batchSize) {
      if (failMidExport && i > 0) {
        throw StateError('Simulated interrupted export');
      }
      final end = (i + batchSize < all.length) ? i + batchSize : all.length;
      yield all.sublist(i, end);
    }
  }

  @override
  Future<Uint8List?> readMediaChunk(
    String relativePath,
    int offset,
    int length,
  ) async {
    final f = File('${mediaDir.path}/$relativePath');
    if (!await f.exists()) return null;
    final total = await f.length();
    if (offset >= total) return Uint8List(0);
    final raf = await f.open();
    try {
      await raf.setPosition(offset);
      final toRead = (offset + length > total) ? (total - offset) : length;
      return await raf.read(toRead);
    } finally {
      await raf.close();
    }
  }

  @override
  Future<void> beginStaging() async {
    stagedMedia.clear();
    stagedMessages.clear();
  }

  @override
  Future<void> stageMessageBatch(List<Map<String, dynamic>> batch) async {
    stagedMessages.addAll(batch);
  }

  @override
  Future<void> stageMediaChunk(String relativePath, Uint8List bytes) async {
    final existing = stagedMedia[relativePath];
    if (existing == null) {
      stagedMedia[relativePath] = Uint8List.fromList(bytes);
    } else {
      final merged = BytesBuilder(copy: false)
        ..add(existing)
        ..add(bytes);
      stagedMedia[relativePath] = merged.takeBytes();
    }
  }

  @override
  Future<BackupRestoreResult> commitStagedRestore({
    required String accountId,
    required Map<String, dynamic> metadata,
    required List<BackupMediaEntry> mediaEntries,
    required List<String> missingMediaPaths,
  }) async {
    final prevChats = Map<String, Map<String, dynamic>>.from(chats);
    final prevMessages = Map<String, Map<String, dynamic>>.from(messages);
    final prevKeys = Map<String, dynamic>.from(encryptionKeys);
    final prevGroupKeys = Map<String, dynamic>.from(groupKeyHistory);
    final prevPrefs = Map<String, dynamic>.from(chatPreferences);

    try {
      int restoredChats = 0;
      for (final raw in (metadata['chats'] as List<dynamic>)) {
        final chat = Map<String, dynamic>.from(raw as Map);
        final id = chat['id'] as String;
        if (!chats.containsKey(id)) restoredChats++;
        chats[id] = chat;
      }

      int restoredMessages = 0;
      int skippedDuplicates = 0;
      for (final msg in stagedMessages) {
        final id = msg['id'] as String;
        if (messages.containsKey(id)) {
          skippedDuplicates++;
        } else {
          messages[id] = msg;
          restoredMessages++;
        }
      }

      final incomingKeys = Map<String, dynamic>.from(
        metadata['encryption_keys'] as Map,
      );
      bool preservedExistingIdentity = false;
      if (encryptionKeys.containsKey('identity_public_key') &&
          incomingKeys.containsKey('identity_public_key') &&
          encryptionKeys['identity_public_key'] !=
              incomingKeys['identity_public_key']) {
        preservedExistingIdentity = true;
      } else {
        encryptionKeys.addAll(incomingKeys);
      }

      groupKeyHistory.addAll(
        Map<String, dynamic>.from(metadata['group_key_history'] as Map),
      );
      chatPreferences.addAll(
        Map<String, dynamic>.from(metadata['chat_preferences'] as Map),
      );

      if (failOnApply) {
        throw StateError('Simulated interrupted restoration');
      }

      int restoredMediaFiles = 0;
      for (final entry in mediaEntries) {
        final bytes = stagedMedia[entry.relativePath];
        if (bytes != null) {
          await putMediaFile(entry.relativePath, bytes);
          restoredMediaFiles++;
        }
      }
      await discardStaging();

      return BackupRestoreResult(
        accountId: accountId,
        restoredMessages: restoredMessages,
        skippedDuplicates: skippedDuplicates,
        restoredChats: restoredChats,
        restoredMediaFiles: restoredMediaFiles,
        missingMediaPaths: missingMediaPaths,
        preservedExistingIdentity: preservedExistingIdentity,
      );
    } catch (_) {
      chats
        ..clear()
        ..addAll(prevChats);
      messages
        ..clear()
        ..addAll(prevMessages);
      encryptionKeys
        ..clear()
        ..addAll(prevKeys);
      groupKeyHistory
        ..clear()
        ..addAll(prevGroupKeys);
      chatPreferences
        ..clear()
        ..addAll(prevPrefs);
      await discardStaging();
      rethrow;
    }
  }

  @override
  Future<void> discardStaging() async {
    stagedMedia.clear();
    stagedMessages.clear();
  }
}

void main() {
  late SodiumSumo sodium;
  late Directory tempDir;
  late TestBackupDataStore sourceStore;
  late TestBackupDataStore targetStore;
  late BackupService sourceService;
  late BackupService targetService;

  setUpAll(() async {
    sodium = await loadTestSodium();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sayso_backup_test_');
    sourceStore = TestBackupDataStore(Directory('${tempDir.path}/src'));
    targetStore = TestBackupDataStore(Directory('${tempDir.path}/dst'));
    sourceService = BackupService(
      sodium: sodium,
      store: sourceStore,
      opsLimit: sodium.crypto.pwhash.opsLimitMin,
      memLimit: sodium.crypto.pwhash.memLimitMin,
    );
    targetService = BackupService(
      sodium: sodium,
      store: targetStore,
      opsLimit: sodium.crypto.pwhash.opsLimitMin,
      memLimit: sodium.crypto.pwhash.memLimitMin,
    );

    sourceStore.chats['chat-1'] = {'id': 'chat-1', 'type': 'direct'};
    sourceStore.chats['group-1'] = {'id': 'group-1', 'type': 'group'};
    sourceStore.messages['m-1'] = {
      'id': 'm-1',
      'chat_id': 'chat-1',
      'text': 'hello',
      'ts': 1700000001,
      'reactions': ['👍'],
    };
    sourceStore.messages['m-2'] = {
      'id': 'm-2',
      'chat_id': 'group-1',
      'text': 'group msg',
      'reply_to': 'm-1',
      'ts': 1700000002,
    };
    sourceStore.encryptionKeys['identity_public_key'] = 'id-pub-1';
    sourceStore.groupKeyHistory['group-1'] = ['gk-v1', 'gk-v2'];
    sourceStore.chatPreferences['mute_chat-1'] = false;

    final photoBytes = Uint8List.fromList(List.generate(1024, (i) => i % 251));
    await sourceStore.putMediaFile('photos/p1.jpg', photoBytes);
    sourceStore.mediaEntries.add(
      const BackupMediaEntry(
        id: 'p1',
        relativePath: 'photos/p1.jpg',
        kind: 'photo',
        sizeBytes: 1024,
      ),
    );
    sourceStore.mediaEntries.add(
      const BackupMediaEntry(
        id: 'v-missing',
        relativePath: 'videos/missing.mp4',
        kind: 'video',
        sizeBytes: 2048,
      ),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('1. password-based restoration on fresh install', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    final created = await sourceService.createBackup(
      accountId: 'user-1',
      password: 'correct-horse-battery-staple',
      outputPath: archivePath,
    );
    expect(created.missingMediaPaths, ['videos/missing.mp4']);

    final restored = await targetService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-1',
      password: 'correct-horse-battery-staple',
    );
    expect(restored.restoredChats, 2);
    expect(restored.restoredMessages, 2);
    expect(restored.restoredMediaFiles, 1);
    expect(restored.missingMediaPaths, ['videos/missing.mp4']);
    expect(restored.preservedExistingIdentity, isFalse);
    expect(targetStore.encryptionKeys['identity_public_key'], 'id-pub-1');
    expect(targetStore.groupKeyHistory['group-1'], ['gk-v1', 'gk-v2']);
  });

  test('2. recovery-key restoration', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    final created = await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
    );

    final restored = await targetService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-1',
      recoveryKey: created.recoveryKey,
    );
    expect(restored.restoredMessages, 2);
    expect(targetStore.messages['m-2']?['reply_to'], 'm-1');
  });

  test('3. wrong password and wrong recovery key are rejected', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'right-password',
      outputPath: archivePath,
    );

    await expectLater(
      targetService.restoreBackup(
        archivePath: archivePath,
        expectedAccountId: 'user-1',
        password: 'wrong-password',
      ),
      throwsA(isA<BackupException>()),
    );
    await expectLater(
      targetService.restoreBackup(
        archivePath: archivePath,
        expectedAccountId: 'user-1',
        recoveryKey: 'invalid-key',
      ),
      throwsA(isA<BackupException>()),
    );
    expect(targetStore.messages, isEmpty);
  });

  test('4. corrupted and truncated archives are rejected', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
    );

    final bytes = await File(archivePath).readAsBytes();
    final truncatedPath = '${tempDir.path}/truncated.sayso';
    await File(truncatedPath).writeAsBytes(bytes.sublist(0, bytes.length - 10));

    await expectLater(
      targetService.restoreBackup(
        archivePath: truncatedPath,
        expectedAccountId: 'user-1',
        password: 'pw',
      ),
      throwsA(isA<BackupException>()),
    );

    final tampered = Uint8List.fromList(bytes);
    tampered[tampered.length - 5] ^= 0xFF;
    final tamperedPath = '${tempDir.path}/tampered.sayso';
    await File(tamperedPath).writeAsBytes(tampered);

    await expectLater(
      targetService.restoreBackup(
        archivePath: tamperedPath,
        expectedAccountId: 'user-1',
        password: 'pw',
      ),
      throwsA(isA<BackupException>()),
    );
    expect(targetStore.messages, isEmpty);
  });

  test('5. cross-account restoration is rejected', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
    );

    await expectLater(
      targetService.restoreBackup(
        archivePath: archivePath,
        expectedAccountId: 'user-2',
        password: 'pw',
      ),
      throwsA(
        isA<BackupException>().having((e) => e.code, 'code', 'account_mismatch'),
      ),
    );
  });

  test('6. duplicate restoration skips existing messages', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
    );

    await targetService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-1',
      password: 'pw',
    );
    final second = await targetService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-1',
      password: 'pw',
    );
    expect(second.restoredMessages, 0);
    expect(second.skippedDuplicates, 2);
  });

  test('7. interrupted restoration rolls back existing data', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
    );

    targetStore.messages['existing'] = {'id': 'existing', 'text': 'keep-me'};
    targetStore.failOnApply = true;

    await expectLater(
      targetService.restoreBackup(
        archivePath: archivePath,
        expectedAccountId: 'user-1',
        password: 'pw',
      ),
      throwsStateError,
    );

    expect(targetStore.messages.keys, ['existing']);
    expect(targetStore.chats, isEmpty);
  });

  test('8. large media archive streams across multiple chunks', () async {
    final largeBytes = Uint8List.fromList(
      List.generate(600 * 1024, (i) => i % 256),
    );
    await sourceStore.putMediaFile('videos/large.mp4', largeBytes);
    sourceStore.mediaEntries.add(
      BackupMediaEntry(
        id: 'large',
        relativePath: 'videos/large.mp4',
        kind: 'video',
        sizeBytes: largeBytes.length,
      ),
    );

    final archivePath = '${tempDir.path}/large.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
      options: const BackupOptions(chunkSize: 64 * 1024),
    );

    final restored = await targetService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-1',
      password: 'pw',
    );
    expect(restored.restoredMediaFiles, 2);
    final restoredBytes = await File(
      '${targetStore.mediaDir.path}/videos/large.mp4',
    ).readAsBytes();
    expect(restoredBytes, largeBytes);
  });

  test('9. does not silently overwrite existing encryption identity', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
    );

    targetStore.encryptionKeys['identity_public_key'] = 'existing-device-id';
    final restored = await targetService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-1',
      password: 'pw',
    );

    expect(restored.preservedExistingIdentity, isTrue);
    expect(
      targetStore.encryptionKeys['identity_public_key'],
      'existing-device-id',
    );
  });

  test('10. interrupted export preserves previous valid backup', () async {
    final archivePath = '${tempDir.path}/backup.sayso';
    await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
    );
    final originalBytes = await File(archivePath).readAsBytes();

    for (int i = 0; i < 10; i++) {
      sourceStore.messages['extra-$i'] = {'id': 'extra-$i', 'text': 'msg'};
    }
    sourceStore.failMidExport = true;

    await expectLater(
      sourceService.createBackup(
        accountId: 'user-1',
        password: 'pw',
        outputPath: archivePath,
        options: const BackupOptions(messageBatchSize: 2),
      ),
      throwsStateError,
    );

    expect(await File(archivePath).readAsBytes(), originalBytes);
  });

  test('11. partial media during export is rejected', () async {
    sourceStore.mediaEntries.add(
      const BackupMediaEntry(
        id: 'short',
        relativePath: 'photos/p1.jpg',
        kind: 'photo',
        sizeBytes: 99999, // larger than actual 1024-byte file
      ),
    );

    await expectLater(
      sourceService.createBackup(
        accountId: 'user-1',
        password: 'pw',
        outputPath: '${tempDir.path}/short.sayso',
      ),
      throwsA(
        isA<BackupException>().having((e) => e.code, 'code', 'incomplete_media'),
      ),
    );
  });

  test('12. large chat history streams across multiple batches', () async {
    for (int i = 0; i < 120; i++) {
      sourceStore.messages['batch-$i'] = {'id': 'batch-$i', 'text': 'msg $i'};
    }

    final archivePath = '${tempDir.path}/batches.sayso';
    final created = await sourceService.createBackup(
      accountId: 'user-1',
      password: 'pw',
      outputPath: archivePath,
      options: const BackupOptions(messageBatchSize: 25),
    );
    expect(created.messageCount, 122);

    final restored = await targetService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-1',
      password: 'pw',
    );
    expect(restored.restoredMessages, 122);
  });

  test('13. isolated real HiveBackupStore export and restore', () async {
    final hiveSrcDir = Directory('${tempDir.path}/hive_src')..createSync();
    final hiveDstDir = Directory('${tempDir.path}/hive_dst')..createSync();
    Hive.init(hiveSrcDir.path);

    final srcMsgs = await Hive.openBox('src_messages');
    final srcContacts = await Hive.openBox('src_contacts');
    final srcPrefs = await Hive.openBox('src_prefs');
    final srcSecure = <String, String>{'identity_public_key': 'hive-id-1'};

    await srcContacts.put('chat-1', {'id': 'chat-1', 'name': 'Alice'});
    await srcMsgs.put('hm-1', {'chat_id': 'chat-1', 'text': 'hi hive'});
    await srcPrefs.put('access_token', 'secret-jwt-must-exclude');
    await srcPrefs.put('mute_chat-1', true);

    final srcMedia = Directory('${hiveSrcDir.path}/media')..createSync();
    await File('${srcMedia.path}/pic.jpg').writeAsBytes([1, 2, 3, 4]);

    final hiveSrcStore = HiveBackupStore(
      messagesBox: srcMsgs,
      contactsBox: srcContacts,
      userPrefsBox: srcPrefs,
      mediaRootDir: srcMedia,
      stagingRootDir: Directory('${hiveSrcDir.path}/staging')..createSync(),
      readSecureValue: (k) async => srcSecure[k],
      writeSecureValue: (k, v) async => srcSecure[k] = v,
    );

    final hiveSrcService = BackupService(
      sodium: sodium,
      store: hiveSrcStore,
      opsLimit: sodium.crypto.pwhash.opsLimitMin,
      memLimit: sodium.crypto.pwhash.memLimitMin,
    );

    final archivePath = '${tempDir.path}/hive.sayso';
    await hiveSrcService.createBackup(
      accountId: 'user-hive',
      password: 'pw',
      outputPath: archivePath,
    );

    final dstMsgs = await Hive.openBox('dst_messages');
    final dstContacts = await Hive.openBox('dst_contacts');
    final dstPrefs = await Hive.openBox('dst_prefs');
    final dstSecure = <String, String>{};
    final dstMedia = Directory('${hiveDstDir.path}/media')..createSync();

    final hiveDstStore = HiveBackupStore(
      messagesBox: dstMsgs,
      contactsBox: dstContacts,
      userPrefsBox: dstPrefs,
      mediaRootDir: dstMedia,
      stagingRootDir: Directory('${hiveDstDir.path}/staging')..createSync(),
      readSecureValue: (k) async => dstSecure[k],
      writeSecureValue: (k, v) async => dstSecure[k] = v,
    );

    final hiveDstService = BackupService(
      sodium: sodium,
      store: hiveDstStore,
      opsLimit: sodium.crypto.pwhash.opsLimitMin,
      memLimit: sodium.crypto.pwhash.memLimitMin,
    );

    final restored = await hiveDstService.restoreBackup(
      archivePath: archivePath,
      expectedAccountId: 'user-hive',
      password: 'pw',
    );

    expect(restored.restoredMessages, 1);
    expect(restored.restoredChats, 1);
    expect(restored.restoredMediaFiles, 1);
    expect(dstPrefs.get('access_token'), isNull);
    expect(dstPrefs.get('mute_chat-1'), isTrue);
    expect(dstSecure['identity_public_key'], 'hive-id-1');

    await srcMsgs.close();
    await srcContacts.close();
    await srcPrefs.close();
    await dstMsgs.close();
    await dstContacts.close();
    await dstPrefs.close();
  });
}
