import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:hive/hive.dart';

import '../crypto/crypto_service.dart';
import '../media/media_service.dart';
import '../storage/storage_service.dart';
import '../storage/history_repository.dart';
import 'backup_models.dart';

typedef _Map = Map<String, dynamic>;
String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
_Map _map(dynamic value) => Map<String, dynamic>.from(value as Map);

/// Only the active account's message references select files. Paths in a
/// portable archive are opaque media hashes, never device paths.
class DeviceBackupStore implements BackupDataStore {
  DeviceBackupStore({
    required this.owner,
    required this.history,
    required this.journal,
    required this.prefs,
    required this.contacts,
    required this.received,
    required this.legacy,
    required this.readSecret,
    required this.writeSecret,
    this.onDecision,
  });
  final String owner;
  final HistoryRepository history;
  final LazyBox journal;
  final Box prefs, contacts;
  final Directory received, legacy;
  final Future<String?> Function(String) readSecret;
  final Future<void> Function(String, String) writeSecret;
  final void Function()? onDecision;
  static bool _restoring = false;
  final _files = <String, File>{};
  final _references = <String, String>{};
  final _chunks = <String, int>{};
  int _page = 0;
  bool _decided = false;
  String get _private => 'e2ee_priv_$owner';
  String get _public => 'e2ee_pub_$owner';

  static Future<DeviceBackupStore> open() async {
    final account = StorageService.historyOwner;
    if (account.isEmpty) throw BackupException('session', 'Sign in first.');
    return DeviceBackupStore(
      owner: account,
      history: StorageService.historyRepository,
      journal: StorageService.restoreJournal!,
      prefs: StorageService.userPrefsBox,
      contacts: StorageService.contactsBox,
      received: Directory(
        '${(await MediaService.downloadCache).path}/${_hash(account)}',
      ),
      legacy: await MediaService.mediaCacheDir,
      readSecret: StorageService.getToken,
      writeSecret: StorageService.saveToken,
    );
  }

  static Future<void> recoverAtStartup() async {
    final box = StorageService.restoreJournal;
    if (box == null || box.isEmpty) return;
    if (!box.containsKey('decision')) {
      await box.clear();
      return;
    }
    final store = await open();
    await store.resume();
  }

  void _check([String? account]) {
    if (!history.current(owner) ||
        owner.isEmpty ||
        account != null && account != owner) {
      throw BackupException('session', 'The signed-in Sayso account changed.');
    }
  }

  static (String, String, String)? _media(Map row) {
    if (row['is_deleted'] == true || row['isDeleted'] == true) return null;
    final text = row['mediaJson'] ?? row['audioJson'] ?? row['text'];
    if (text is! String || !text.startsWith('{')) return null;
    try {
      final payload = jsonDecode(text);
      if (payload is! Map || payload['sayso_type'] != 'media') return null;
      final url = payload['url'];
      if (url is! String ||
          (!url.startsWith('https://') && !url.startsWith('/api/'))) {
        return null;
      }
      final kind = switch (payload['media_type']) {
        'image' => 'photo',
        'video' => 'video',
        'audio' => 'voice',
        'file'
            when RegExp(
              r'\.(mp4|mov|mkv|webm|m4v)$',
              caseSensitive: false,
            ).hasMatch((payload['file_name'] ?? '').toString()) =>
          'video',
        'file' => 'document',
        _ => null,
      };
      if (kind == null) return null;
      final id = _hash(
        jsonEncode([url, payload['media_key'] ?? '', payload['nonce'] ?? '']),
      );
      return ('$id.media', kind, url.split('/').last);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<BackupMetadataSnapshot> readMetadataSnapshot({
    required String accountId,
    required BackupOptions options,
  }) async {
    _check(accountId);
    _files.clear();
    final media = <String, BackupMediaEntry>{};
    final peers = <String>{}, groups = <String>{};
    int count = 0;
    await for (final batch in history.streamForBackup(owner)) {
      for (final record in batch) {
        count++;
        (record['kind'] == 'direct' ? peers : groups).add(record['thread_id']);
        final ref = _media(record['message']);
        if (ref == null || media.containsKey(ref.$1)) continue;
        if (ref.$2 == 'photo' && !options.includePhotos ||
            ref.$2 == 'voice' && !options.includeVoiceNotes ||
            ref.$2 == 'video' && !options.includeVideos ||
            ref.$2 == 'document' && !options.includeDocuments) {
          continue;
        }
        var file = File('${received.path}/${ref.$1}');
        if (!await file.exists() &&
            RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(ref.$3)) {
          file = File('${legacy.path}/${ref.$3}.dec');
        }
        final present =
            await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.file;
        if (present) _files[ref.$1] = file;
        media[ref.$1] = BackupMediaEntry(
          id: ref.$1,
          relativePath: ref.$1,
          kind: ref.$2,
          sizeBytes: present ? await file.length() : 0,
        );
      }
    }
    _check();
    final privateKey = await readSecret(_private),
        publicKey = await readSecret(_public);
    if (privateKey == null ||
        publicKey == null ||
        !await CryptoService.validBackupIdentity(privateKey, publicKey)) {
      throw BackupException('identity', 'Unlock your account and try again.');
    }
    final keys = <_Map>[];
    for (final id in peers) {
      final contact = contacts.get(id);
      if (contact is Map) keys.add({..._map(contact), 'key': id});
    }
    final groupData = <_Map>[];
    for (final g
        in (prefs.get('local_groups') as List? ?? []).whereType<Map>()) {
      if (groups.contains(g['id'])) groupData.add(_map(g));
    }
    final groupKeys = <String, dynamic>{'local_groups': groupData};
    for (final name in prefs.keys.whereType<String>()) {
      final group = _groupOf(name);
      if (group != null && groups.contains(group)) {
        groupKeys[name] = prefs.get(name);
      }
    }
    final conversations = (prefs.get('conversations') as List? ?? [])
        .whereType<Map>()
        .where((c) => peers.contains(c['peer']?['id']))
        .toList();
    _check();
    return BackupMetadataSnapshot(
      chats: keys,
      messageCount: count,
      encryptionKeys: {_private: privateKey, _public: publicKey},
      groupKeyHistory: groupKeys,
      chatPreferences: {'conversations': conversations},
      mediaPaths: media.values.toList(),
    );
  }

  static String? _groupOf(String key) => RegExp(
    r'^grp_(?:key_|key_v[1-9][0-9]*:|version_|paused_)(group_[a-zA-Z0-9_-]+)$',
  ).firstMatch(key)?.group(1);

  @override
  Stream<List<Map<String, dynamic>>> readMessageBatches({
    required String accountId,
    required int batchSize,
  }) {
    _check(accountId);
    return history.streamForBackup(owner, batchSize: batchSize.clamp(1, 50));
  }

  @override
  Future<Uint8List?> readMediaChunk(
    String relativePath,
    int offset,
    int length,
  ) async {
    _check();
    final file = _files[relativePath];
    if (file == null) return null;
    final input = await file.open();
    try {
      await input.setPosition(offset);
      return await input.read(length);
    } finally {
      await input.close();
    }
  }

  @override
  Future<void> beginStaging() async {
    _check();
    if (_restoring || journal.containsKey('decision')) {
      throw BackupException(
        'busy',
        'A restore is already in progress. Restart Sayso to resume.',
      );
    }
    _restoring = true;
    try {
      _page = 0;
      _references.clear();
      _chunks.clear();
      _decided = false;
      await journal.clear();
      await journal.put('preparing', owner);
    } catch (_) {
      _restoring = false;
      rethrow;
    }
  }

  @override
  Future<void> stageMessageBatch(List<Map<String, dynamic>> batch) async {
    _check();
    for (final record in batch) {
      final row = _map(record['message']);
      final id = row['id'], thread = record['thread_id'], kind = record['kind'];
      if (!['direct', 'group'].contains(kind) ||
          thread is! String ||
          thread.isEmpty ||
          id is! String ||
          id.isEmpty ||
          messageTime(row) <= 0 ||
          utf8.encode(jsonEncode(row)).length + 3 > history.maxBytesPerPage) {
        throw BackupException('message', 'Invalid chat record.');
      }
      final ref = _media(row);
      if (ref != null) _references[ref.$1] = ref.$2;
    }
    await journal.put('p:${_page++}', batch);
  }

  @override
  Future<void> stageMediaChunk(String relativePath, Uint8List bytes) async {
    _check();
    if (!_references.containsKey(relativePath)) {
      throw BackupException('media', 'Unreferenced media.');
    }
    final next = _chunks[relativePath] ?? 0;
    await journal.put('f:$relativePath:$next', bytes);
    _chunks[relativePath] = next + 1;
  }

  Future<void> _validate(_Map meta, List<BackupMediaEntry> entries) async {
    final identity = _map(meta['encryption_keys']);
    if (identity[_private] is! String ||
        identity[_public] is! String ||
        !await CryptoService.validBackupIdentity(
          identity[_private],
          identity[_public],
        )) {
      throw BackupException('identity', 'The backup identity is invalid.');
    }
    for (final entry in entries) {
      if (_references[entry.relativePath] != entry.kind ||
          entry.id != entry.relativePath) {
        throw BackupException(
          'media',
          'The media list does not match the chats.',
        );
      }
    }
    for (final chat in (meta['chats'] as List)) {
      if (chat is! Map ||
          chat['key'] is! String ||
          (chat['key'] as String).length > 180) {
        throw BackupException('contact', 'Invalid contact record.');
      }
    }
    for (final e in _map(meta['group_key_history']).entries) {
      if (e.key == 'local_groups') continue;
      if (_groupOf(e.key) == null ||
          e.key.length > 220 ||
          (e.key.startsWith('grp_key_') &&
              (e.value is! String || base64Decode(e.value).length != 32)) ||
          (e.key.startsWith('grp_version_') &&
              (e.value is! int || e.value < 1)) ||
          (e.key.startsWith('grp_paused_') && e.value is! bool)) {
        throw BackupException('group', 'Invalid group key history.');
      }
    }
    _mergeLists(
      'conversations',
      _map(meta['chat_preferences'])['conversations'],
    );
    _mergeLists('local_groups', meta['group_key_history']['local_groups']);
  }

  List _mergeLists(String key, dynamic incoming) {
    final live = List.of(prefs.get(key) as List? ?? []);
    String id(dynamic row) {
      final value = key == 'conversations' ? row['peer']['id'] : row['id'];
      if (value is! String || value.isEmpty) {
        throw BackupException('entry', 'Invalid chat metadata.');
      }
      return value;
    }

    final existing = {for (var i = 0; i < live.length; i++) id(live[i]): i};
    for (final row in incoming as List? ?? []) {
      final thread = id(row);
      final index = existing[thread];
      if (index == null) {
        existing[thread] = live.length;
        live.add(row);
      } else if (key == 'conversations' &&
          live[index]['last_message_text'] == '' &&
          row['last_message_id'] is String &&
          history.contains(owner, 'direct', thread, row['last_message_id'])) {
        // Clear Chat blanks the preview but keeps the current peer profile.
        live[index] = {
          ..._map(row),
          'peer': live[index]['peer'],
          'unread_count': 0,
        };
      }
    }
    return live;
  }

  @override
  Future<BackupRestoreResult> commitStagedRestore({
    required String accountId,
    required Map<String, dynamic> metadata,
    required List<BackupMediaEntry> mediaEntries,
    required List<String> missingMediaPaths,
  }) async {
    _check(accountId);
    await _validate(metadata, mediaEntries);
    _check();
    await journal.flush();
    // Durable decision. No live mutation before this point. All subsequent
    // steps are insert-only or idempotent and are replayed after process death.
    await journal.put('decision', {
      'owner': owner,
      'meta': metadata,
      'pages': _page,
      'chunks': _chunks,
      'missing': missingMediaPaths,
    });
    _decided = true;
    await journal.flush();
    onDecision?.call();
    return resume();
  }

  Future<BackupRestoreResult> resume() async {
    final decision = _map(await journal.get('decision'));
    _check(decision['owner']);
    final metadata = _map(decision['meta']);
    final keys = _map(metadata['encryption_keys']);
    final current = await readSecret(_public);
    final preserve =
        current != null && current.isNotEmpty && current != keys[_public];
    if (!preserve) {
      _check();
      await writeSecret(_private, keys[_private]);
      _check();
      await writeSecret(_public, keys[_public]);
      await prefs.put('public_key', keys[_public]);
    }
    int inserted = 0, seen = 0, addedChats = 0, copied = 0;
    final restoredThreads = <String>{};
    for (var page = 0; page < decision['pages']; page++) {
      _check();
      final rows = (await journal.get('p:$page') as List).map(_map);
      final grouped = <(String, String), List<_Map>>{};
      for (final record in rows) {
        final kind = record['kind'] as String,
            thread = record['thread_id'] as String;
        (grouped[(kind, thread)] ??= []).add(_map(record['message']));
        seen++;
      }
      for (final e in grouped.entries) {
        inserted += await history.upsertBatch(
          owner,
          e.key.$1,
          e.key.$2,
          e.value,
          fromBackup: true,
        );
        // Also handle a list-only deletion or an interrupted restore where
        // every archived message is already present on disk.
        final (kind, thread) = e.key;
        if (!restoredThreads.contains(thread) &&
            e.value.any(
              (row) => history.contains(owner, kind, thread, row['id']),
            )) {
          restoredThreads.add(thread);
        }
      }
    }
    for (final chat in metadata['chats'] as List) {
      _check();
      final id = chat['key'] as String;
      if (!contacts.containsKey(id)) {
        await contacts.put(id, chat);
        addedChats++;
      }
    }
    final groups = _map(metadata['group_key_history']);
    for (final entry in groups.entries) {
      _check();
      final id = _groupOf(entry.key);
      if (id == null || prefs.containsKey(entry.key)) continue;
      // An archive cannot grant active group membership or unpause a group.
      if (entry.key.startsWith('grp_paused_')) continue;
      if (!prefs.containsKey('grp_version_$id') &&
          !prefs.containsKey('grp_paused_$id')) {
        await prefs.put('grp_paused_$id', true);
      }
      await prefs.put(entry.key, entry.value);
    }
    for (final name in ['local_groups', 'conversations']) {
      _check();
      final source = name == 'local_groups'
          ? groups
          : _map(metadata['chat_preferences']);
      await prefs.put(name, _mergeLists(name, source[name]));
    }
    await received.create(recursive: true);
    // Re-evaluate references after merging. A file found only in an older
    // deleted or superseded message must not be brought back into the cache.
    final chunks = _map(decision['chunks']);
    final wanted = <String>{};
    if (chunks.isNotEmpty) {
      await for (final page in history.streamForBackup(owner)) {
        for (final entry in page) {
          final media = _media(entry['message']);
          if (media != null && chunks.containsKey(media.$1)) {
            wanted.add(media.$1);
          }
        }
      }
    }
    for (final item in chunks.entries) {
      _check();
      if (!wanted.contains(item.key)) continue;
      final dest = File('${received.path}/${item.key}');
      if (await dest.exists() && await dest.length() > 0) continue;
      final temp = File('${dest.path}.restore.part');
      final out = await temp.open(mode: FileMode.write);
      try {
        for (var i = 0; i < item.value; i++) {
          _check();
          await out.writeFrom(
            await journal.get('f:${item.key}:$i') as Uint8List,
          );
        }
        await out.flush();
      } finally {
        await out.close();
      }
      _check();
      await temp.rename(dest.path);
      copied++;
    }
    _check();
    final hidden = List<String>.from(prefs.get('hidden_chat_ids') ?? const []);
    if (hidden.any(restoredThreads.contains)) {
      hidden.removeWhere(restoredThreads.contains);
      await prefs.put('hidden_chat_ids', hidden);
    }
    await history.flush();
    await contacts.flush();
    await prefs.flush();
    await journal.delete('decision');
    await journal.flush();
    _decided = false;
    await discardStaging();
    return BackupRestoreResult(
      accountId: owner,
      restoredMessages: inserted,
      skippedDuplicates: seen - inserted,
      restoredChats: addedChats,
      restoredMediaFiles: copied,
      missingMediaPaths: List<String>.from(decision['missing']),
      preservedExistingIdentity: preserve,
    );
  }

  @override
  Future<void> discardStaging() async {
    try {
      if (!_decided && !journal.containsKey('decision')) await journal.clear();
    } finally {
      _restoring = false;
    }
  }
}
