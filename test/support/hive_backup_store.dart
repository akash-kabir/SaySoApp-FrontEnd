import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hive/hive.dart';

import 'package:sayso_app/services/storage/history_repository.dart';
import 'package:sayso_app/services/backup/backup_models.dart';

/// Test [BackupDataStore] backed by encrypted Hive boxes,
/// [HistoryRepository], secure key storage callbacks, and disk staging.
class HiveBackupStore implements BackupDataStore {
  HiveBackupStore({
    required this.messagesBox,
    required this.contactsBox,
    required this.userPrefsBox,
    required this.mediaRootDir,
    required this.stagingRootDir,
    required this.readSecureValue,
    required this.writeSecureValue,
    this.historyRepository,
  });

  final Box<dynamic> messagesBox;
  final Box<dynamic> contactsBox;
  final Box<dynamic> userPrefsBox;
  final Directory mediaRootDir;
  final Directory stagingRootDir;
  final Future<String?> Function(String key) readSecureValue;
  final Future<void> Function(String key, String value) writeSecureValue;
  final HistoryRepository? historyRepository;

  static const Set<String> _excludedPrefKeys = {
    'access_token',
    'refresh_token',
    'device_install_id',
    'fcm_token',
    'is_logged_in',
    'session_id',
    'hive_master_key',
  };

  Directory? _activeStagingDir;
  File? _stagedMessagesFile;
  IOSink? _stagedMessagesSink;

  @override
  Future<BackupMetadataSnapshot> readMetadataSnapshot({
    required String accountId,
    required BackupOptions options,
  }) async {
    final chats = <Map<String, dynamic>>[];
    for (final key in contactsBox.keys) {
      final val = contactsBox.get(key);
      if (val is Map) {
        chats.add({'key': key.toString(), ...Map<String, dynamic>.from(val)});
      }
    }

    final encryptionKeys = <String, dynamic>{};
    for (final k in [
      'e2ee_priv_$accountId',
      'e2ee_pub_$accountId',
      'identity_public_key',
    ]) {
      final v = await readSecureValue(k);
      if (v != null && v.isNotEmpty) {
        encryptionKeys[k] = v;
      }
    }

    final groupKeyHistory = <String, dynamic>{};
    for (final key in userPrefsBox.keys) {
      final k = key.toString();
      if (k.startsWith('grp_key_') ||
          k.startsWith('grp_version_') ||
          k.startsWith('grp_paused_') ||
          k == 'local_groups' ||
          k == 'group_key_history') {
        groupKeyHistory[k] = userPrefsBox.get(key);
      }
    }

    final chatPreferences = <String, dynamic>{};
    for (final key in userPrefsBox.keys) {
      final k = key.toString();
      if (_excludedPrefKeys.contains(k)) continue;
      if (k.startsWith('chat_') ||
          k.startsWith('mute_') ||
          k.startsWith('theme_') ||
          k == 'appearance_font_size' ||
          k == 'conversations') {
        chatPreferences[k] = userPrefsBox.get(key);
      }
    }

    int msgCount = 0;
    final repo = historyRepository;
    if (repo != null) {
      await repo.flush();
      for (final kind in ['direct', 'group']) {
        for (final thread in repo.threads(accountId, kind)) {
          msgCount += repo.count(accountId, kind, thread);
        }
      }
    } else {
      for (final key in messagesBox.keys) {
        final val = messagesBox.get(key);
        if (val is List) {
          msgCount += val.whereType<Map>().length;
        } else if (val is Map) {
          msgCount++;
        }
      }
    }
    final mediaPaths = <BackupMediaEntry>[];
    if (await mediaRootDir.exists()) {
      await for (final entity in mediaRootDir.list(recursive: true)) {
        if (entity is! File) continue;
        final rel = entity.path
            .substring(mediaRootDir.path.length + 1)
            .replaceAll(r'\', '/');
        if (rel.endsWith('.part')) continue;
        final kind = _inferKind(rel);
        if (kind == 'photo' && !options.includePhotos) continue;
        if (kind == 'video' && !options.includeVideos) continue;
        if (kind == 'voice' && !options.includeVoiceNotes) continue;
        mediaPaths.add(
          BackupMediaEntry(
            id: rel,
            relativePath: rel,
            kind: kind,
            sizeBytes: await entity.length(),
          ),
        );
      }
    }

    return BackupMetadataSnapshot(
      chats: chats,
      messageCount: msgCount,
      encryptionKeys: encryptionKeys,
      groupKeyHistory: groupKeyHistory,
      chatPreferences: chatPreferences,
      mediaPaths: mediaPaths,
    );
  }

  @override
  Stream<List<Map<String, dynamic>>> readMessageBatches({
    required String accountId,
    required int batchSize,
  }) async* {
    if (historyRepository != null) {
      yield* historyRepository!.streamForBackup(
        accountId,
        batchSize: batchSize,
      );
      return;
    }

    var batch = <Map<String, dynamic>>[];
    for (final key in messagesBox.keys) {
      final k = key.toString();
      final val = messagesBox.get(key);
      if (val is List) {
        final isGroup = k.startsWith('group_msgs_');
        final kind = isGroup ? 'group' : 'direct';
        final threadId = isGroup
            ? k.substring('group_msgs_'.length)
            : (k.startsWith('chat_') ? k.substring('chat_'.length) : k);
        for (final item in val) {
          if (item is! Map) continue;
          batch.add({
            'kind': kind,
            'thread_id': threadId,
            'message': Map<String, dynamic>.from(item),
          });
          if (batch.length >= batchSize) {
            yield batch;
            batch = <Map<String, dynamic>>[];
          }
        }
      } else if (val is Map) {
        batch.add({
          'kind': 'direct',
          'thread_id': k,
          'message': {'id': k, ...Map<String, dynamic>.from(val)},
        });
        if (batch.length >= batchSize) {
          yield batch;
          batch = <Map<String, dynamic>>[];
        }
      }
    }
    if (batch.isNotEmpty) {
      yield batch;
    }
  }

  @override
  Future<Uint8List?> readMediaChunk(
    String relativePath,
    int offset,
    int length,
  ) async {
    final file = File('${mediaRootDir.path}/$relativePath');
    if (!await file.exists()) return null;
    final total = await file.length();
    if (offset >= total) return Uint8List(0);
    final raf = await file.open();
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
    await discardStaging();
    _activeStagingDir = await stagingRootDir.createTemp('sayso_restore_');
    _stagedMessagesFile = File('${_activeStagingDir!.path}/messages.jsonl');
    _stagedMessagesSink = _stagedMessagesFile!.openWrite();
  }

  @override
  Future<void> stageMessageBatch(List<Map<String, dynamic>> batch) async {
    final sink = _stagedMessagesSink;
    if (sink == null) {
      throw BackupException('staging_not_started', 'Staging not initialized.');
    }
    for (final item in batch) {
      sink.writeln(jsonEncode(item));
    }
  }

  @override
  Future<void> stageMediaChunk(String relativePath, Uint8List bytes) async {
    final dir = _activeStagingDir;
    if (dir == null) {
      throw BackupException('staging_not_started', 'Staging not initialized.');
    }
    final stagedFile = File('${dir.path}/media/$relativePath');
    await stagedFile.parent.create(recursive: true);
    final raf = await stagedFile.open(mode: FileMode.append);
    try {
      await raf.writeFrom(bytes);
    } finally {
      await raf.close();
    }
  }

  @override
  Future<BackupRestoreResult> commitStagedRestore({
    required String accountId,
    required Map<String, dynamic> metadata,
    required List<BackupMediaEntry> mediaEntries,
    required List<String> missingMediaPaths,
  }) async {
    await _stagedMessagesSink?.flush();
    await _stagedMessagesSink?.close();
    _stagedMessagesSink = null;

    final prevContacts = <dynamic, dynamic>{
      for (final k in contactsBox.keys) k: contactsBox.get(k),
    };
    final prevMessages = <dynamic, dynamic>{
      for (final k in messagesBox.keys) k: messagesBox.get(k),
    };
    final prevPrefs = <dynamic, dynamic>{
      for (final k in userPrefsBox.keys) k: userPrefsBox.get(k),
    };

    try {
      int restoredChats = 0;
      for (final raw in (metadata['chats'] as List<dynamic>)) {
        final chat = Map<String, dynamic>.from(raw as Map);
        final key = chat['key']?.toString() ?? chat['id']?.toString();
        if (key == null || key.isEmpty) continue;
        if (!contactsBox.containsKey(key)) restoredChats++;
        await contactsBox.put(key, chat);
      }

      int restoredMessages = 0;
      int skippedDuplicates = 0;
      final msgFile = _stagedMessagesFile;
      if (msgFile != null && await msgFile.exists()) {
        final lines = msgFile
            .openRead()
            .transform(utf8.decoder)
            .transform(const LineSplitter());
        await for (final line in lines) {
          if (line.trim().isEmpty) continue;
          final record = jsonDecode(line) as Map<String, dynamic>;
          final kind = record['kind']?.toString() ?? 'direct';
          final threadId = record['thread_id']?.toString() ?? '';
          final msg = Map<String, dynamic>.from(record['message'] as Map);
          final msgId = msg['id']?.toString() ?? '';
          if (threadId.isEmpty || msgId.isEmpty) continue;

          if (historyRepository != null) {
            final inserted = await historyRepository!.upsertBatch(
              accountId,
              kind,
              threadId,
              [msg],
              insertOnly: true,
            );
            if (inserted > 0) {
              restoredMessages++;
            } else {
              skippedDuplicates++;
            }
            continue;
          }

          final hiveKey = kind == 'group'
              ? 'group_msgs_$threadId'
              : 'chat_$threadId';
          final existingRaw = messagesBox.get(hiveKey);
          final list = (existingRaw is List)
              ? existingRaw
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList()
              : <Map<String, dynamic>>[];
          final existsInList = list.any((m) => m['id']?.toString() == msgId);
          if (!existsInList) {
            list.add(msg);
            await messagesBox.put(hiveKey, list);
            restoredMessages++;
          } else {
            skippedDuplicates++;
          }
        }
      }

      final incomingKeys = Map<String, dynamic>.from(
        metadata['encryption_keys'] as Map,
      );
      bool preservedExistingIdentity = false;
      final privKeyName = 'e2ee_priv_$accountId';
      final pubKeyName = 'e2ee_pub_$accountId';
      final existingPub =
          await readSecureValue(pubKeyName) ??
          await readSecureValue('identity_public_key');
      final incomingPub =
          incomingKeys[pubKeyName]?.toString() ??
          incomingKeys['identity_public_key']?.toString();

      if (existingPub != null &&
          existingPub.isNotEmpty &&
          incomingPub != null &&
          existingPub != incomingPub) {
        preservedExistingIdentity = true;
      } else {
        for (final entry in incomingKeys.entries) {
          if ((entry.key == privKeyName ||
                  entry.key == pubKeyName ||
                  entry.key == 'identity_public_key') &&
              entry.value is String &&
              (entry.value as String).isNotEmpty) {
            await writeSecureValue(entry.key, entry.value as String);
          }
        }
      }

      final incomingGroupKeys = metadata['group_key_history'];
      if (incomingGroupKeys is Map) {
        for (final entry in incomingGroupKeys.entries) {
          final k = entry.key.toString();
          if (!userPrefsBox.containsKey(k)) {
            await userPrefsBox.put(k, entry.value);
          }
        }
      }

      final incomingPrefs = metadata['chat_preferences'];
      if (incomingPrefs is Map) {
        for (final entry in incomingPrefs.entries) {
          final k = entry.key.toString();
          if (_excludedPrefKeys.contains(k)) continue;
          await userPrefsBox.put(k, entry.value);
        }
      }

      int restoredMediaFiles = 0;
      final stagingDir = _activeStagingDir;
      if (stagingDir != null) {
        for (final entry in mediaEntries) {
          final stagedFile = File(
            '${stagingDir.path}/media/${entry.relativePath}',
          );
          if (await stagedFile.exists()) {
            final destFile = File('${mediaRootDir.path}/${entry.relativePath}');
            await destFile.parent.create(recursive: true);
            await stagedFile.copy(destFile.path);
            restoredMediaFiles++;
          }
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
      await contactsBox.clear();
      await contactsBox.putAll(prevContacts);
      await messagesBox.clear();
      await messagesBox.putAll(prevMessages);
      await userPrefsBox.clear();
      await userPrefsBox.putAll(prevPrefs);
      await discardStaging();
      rethrow;
    }
  }

  @override
  Future<void> discardStaging() async {
    await _stagedMessagesSink?.close();
    _stagedMessagesSink = null;
    _stagedMessagesFile = null;
    final dir = _activeStagingDir;
    _activeStagingDir = null;
    if (dir != null && await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  static String _inferKind(String relPath) {
    final lower = relPath.toLowerCase();
    if (lower.endsWith('.mp4') || lower.endsWith('.mov')) return 'video';
    if (lower.endsWith('.m4a') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.opus')) {
      return 'voice';
    }
    return 'photo';
  }
}
