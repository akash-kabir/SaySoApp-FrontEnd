import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:hive/hive.dart';

import '../../models/message_format.dart' as labels;

typedef Row = Map<String, dynamic>;
Row _row(dynamic raw) => Map<String, dynamic>.from(raw as Map);
String _hash(String s) => sha256.convert(utf8.encode(s)).toString();
String _id(Row m) => (m['id'] ?? m['serverId'] ?? '').toString();
int messageTime(Row m) {
  final raw = m['timestampMs'];
  if (raw is num) return raw.toInt();
  return DateTime.tryParse(
        m['timestamp']?.toString() ?? '',
      )?.millisecondsSinceEpoch ??
      0;
}

int compareRows(Row a, Row b) {
  final cmp = messageTime(a).compareTo(messageTime(b));
  return cmp != 0 ? cmp : _id(a).compareTo(_id(b));
}

// Only descriptors are held in RAM. Changed pages are copied lazily into the
// encrypted lazy box while a reader still needs the previous version.
class _Snapshot {
  _Snapshot(this.owner, this.pages);
  final String owner;
  final Map<String, List<String>> pages;
  final copies = <String, String>{};
  bool active = true;
}

class HistoryRepository {
  final _readers = <_Snapshot>{};
  int _copySeq = 0;
  final _clears = StreamController<(String, String, String)>.broadcast(
    sync: true,
  );
  Stream<(String, String, String)> get clears => _clears.stream;
  final _confirmed = StreamController<(String, Row)>.broadcast(sync: true);

  // Both replay and live ACKs can replace a pending row. Only notify after
  // the replacement commits, and only for the account and group watching it.
  Stream<Row> groupConfirmations(String owner, String group) {
    final key = threadKey(owner, 'group', group);
    return _confirmed.stream.where((e) => e.$1 == key).map((e) => e.$2);
  }

  HistoryRepository({
    required this.indexBox,
    required this.pagesBox,
    this.maxMessagesPerPage = 100,
    this.maxBytesPerPage = 256 * 1024,
    this.activeAccount,
    this.onJournal,
  }) : assert(maxMessagesPerPage > 0),
       assert(maxBytesPerPage > 2);
  final Box<dynamic> indexBox;
  final LazyBox<dynamic> pagesBox;
  final int maxMessagesPerPage, maxBytesPerPage;
  final String? Function()? activeAccount;
  final void Function()? onJournal;
  int pageReads = 0, pageWrites = 0;
  final _locks = <String, Future<void>>{};
  final _closing = <String>{};

  static String threadKey(String account, String kind, String thread) {
    if (account.isEmpty ||
        thread.isEmpty ||
        !['direct', 'group'].contains(kind)) {
      throw ArgumentError('Invalid thread');
    }
    return jsonEncode([account, kind, thread]);
  }

  bool current(String account) =>
      !_closing.contains(account) &&
      (activeAccount == null || activeAccount!() == account);
  void _guard(String account) {
    if (!current(account)) throw StateError('Inactive history account');
  }

  String _prefix(String key) => _hash(key);
  String _loc(String key, String id) => 'i:${_prefix(key)}:${_hash(id)}';
  // Locations are page names. Older builds used false for both a cleared
  // thread and a single deletion. Keep new single deletions distinct.
  static const _deletedMessage = -1;
  static bool _removed(Object? loc) => loc == false || loc == _deletedMessage;
  String _meta(String key) => 'h:${_prefix(key)}';
  Stream<void> watchThread(String owner, String kind, String id) =>
      indexBox.watch(key: _meta(threadKey(owner, kind, id))).map((_) {});
  String _journal(String key) => 'j:${_prefix(key)}';
  Row _index(String key) {
    final v = indexBox.get(_meta(key));
    return v == null ? {'thread': key, 'pages': [], 'seq': 0} : _row(v);
  }

  List<Row> _pages(Row idx) => (idx['pages'] as List).map(_row).toList();
  Iterable<String> threads(String account, String kind) sync* {
    _guard(account);
    for (final k in indexBox.keys.toList()) {
      if (!k.toString().startsWith('h:')) continue;
      final idx = indexBox.get(k);
      if (idx is! Map) continue;
      final parts = jsonDecode(idx['thread'] as String) as List;
      if (parts[0] == account && parts[1] == kind) yield parts[2] as String;
    }
  }

  Future<T> _locked<T>(String key, Future<T> Function() action) async {
    final owner = (jsonDecode(key) as List).first as String;
    _guard(owner);
    final prev = _locks[key];
    final done = Completer<void>();
    _locks[key] = done.future;
    try {
      if (prev != null) await prev;
      _guard(owner);
      if (pagesBox.containsKey(_journal(key))) await _replay(key);
      return await action();
    } finally {
      done.complete();
      if (identical(_locks[key], done.future)) _locks.remove(key);
    }
  }

  // A persisted redo record covers page bodies, lookup entries and the index.
  // Replay is idempotent, including after interruption between the two boxes.
  Future<void> _replay(String key) async {
    final op = _row(await pagesBox.get(_journal(key)));
    final updates = _row(op['index']);
    final bodies = _row(op['bodies']);
    if (bodies.isNotEmpty) await pagesBox.putAll(bodies);
    pageWrites += bodies.length;
    await indexBox.putAll(updates);
    final remove = List<String>.from(op['remove'] as List);
    if (remove.isNotEmpty) await pagesBox.deleteAll(remove);
    await pagesBox.flush();
    await indexBox.flush();
    await pagesBox.delete(_journal(key));
  }

  Future<void> _commit(
    String key,
    Row idx,
    Row bodies,
    Row updates,
    List<String> remove,
  ) async {
    for (final reader in _readers.toList()) {
      final pinned = reader.pages[key];
      if (pinned == null) continue;
      for (final page in {...bodies.keys, ...remove}) {
        if (!reader.active ||
            !pinned.contains(page) ||
            reader.copies.containsKey(page)) {
          continue;
        }
        final copy = 'snapshot:${_prefix(key)}:${++_copySeq}';
        await pagesBox.put(copy, await _read(page));
        if (reader.active) {
          reader.copies[page] = copy;
        } else {
          await pagesBox.delete(copy);
        }
      }
    }
    updates[_meta(key)] = idx;
    await pagesBox.put(_journal(key), {
      'thread': key,
      'bodies': bodies,
      'index': updates,
      'remove': remove,
    });
    await pagesBox.flush();
    onJournal?.call();
    await _replay(key);
  }

  Future<void> recover(String owner) async {
    _guard(owner);
    if (_readers.isEmpty) {
      final abandoned = pagesBox.keys
          .where((k) => k.toString().startsWith('snapshot:'))
          .toList();
      if (abandoned.isNotEmpty) await pagesBox.deleteAll(abandoned);
    }
    for (final k
        in pagesBox.keys.where((k) => k.toString().startsWith('j:')).toList()) {
      final op = await pagesBox.get(k);
      if (op is! Map) continue;
      final key = op['thread'] as String;
      if ((jsonDecode(key) as List).first == owner) {
        await _locked(key, () async {});
      }
    }
  }

  Future<List<Row>> _read(String page) async {
    pageReads++;
    final v = await pagesBox.get(page);
    if (v is! List) throw StateError('Missing history page');
    return v.map(_row).toList();
  }

  bool blocked(
    String account,
    String kind,
    String thread,
    String id, {
    int? timestamp,
  }) {
    final key = threadKey(account, kind, thread);
    final cut = _index(key)['cleared'] as int?;
    return _removed(indexBox.get(_loc(key, id))) ||
        (cut != null && timestamp != null && timestamp <= cut);
  }

  String? _lookup(String key, String id) {
    final page = indexBox.get(_loc(key, id));
    return page is String ? page : null;
  }

  bool contains(String a, String k, String t, String id) =>
      _lookup(threadKey(a, k, t), id) != null;
  Future<Row?> find(String a, String k, String t, String id) {
    final key = threadKey(a, k, t);
    return _locked(key, () async {
      final p = _lookup(key, id);
      if (p == null) return null;
      for (final row in await _read(p)) {
        if (_id(row) == id ||
            row['clientId'] == id &&
                (row['is_me'] == true || row['isMe'] == true)) {
          return row;
        }
      }
      return null;
    });
  }

  Future<List<Row>> loadLatest(
    String a,
    String k,
    String t, {
    int limit = 100,
  }) => _load(threadKey(a, k, t), limit, null);
  Future<List<Row>> loadBefore(
    String a,
    String k,
    String t, {
    required int beforeTsMs,
    required String beforeId,
    int limit = 100,
  }) => _load(threadKey(a, k, t), limit, {
    'timestampMs': beforeTsMs,
    'id': beforeId,
  });
  Future<List<Row>> _load(String key, int limit, Row? before) =>
      _locked(key, () async {
        final result = <Row>[];
        for (final p in _pages(_index(key)).reversed) {
          if (before != null && compareRows(_row(p['first']), before) >= 0) {
            continue;
          }
          final rows = await _read(p['key']);
          for (final row in rows.reversed) {
            if (before == null || compareRows(row, before) < 0) result.add(row);
            if (result.length == limit) return result.reversed.toList();
          }
        }
        return result.reversed.toList();
      });
  _Snapshot _capture(String owner, Iterable<String> keys) {
    _guard(owner);
    final reader = _Snapshot(owner, {
      for (final key in keys)
        key: [for (final p in _pages(_index(key))) p['key'] as String],
    });
    _readers.add(reader);
    return reader;
  }

  Future<void> _release(_Snapshot reader) async {
    reader.active = false;
    _readers.remove(reader);
    if (reader.copies.isNotEmpty) {
      await pagesBox.deleteAll(reader.copies.values.toList());
    }
  }

  Stream<List<Row>> _scan(_Snapshot reader, String key, int size) async* {
    if (size <= 0) throw ArgumentError.value(size);
    final batch = <Row>[];
    for (final p in reader.pages[key]!) {
      final rows = await _locked(key, () async {
        if (!reader.active) throw StateError('History session ended');
        return _read(reader.copies[p] ?? p);
      });
      for (final row in rows) {
        if (!reader.active) throw StateError('History session ended');
        _guard(reader.owner);
        batch.add(row);
        if (batch.length >= size) {
          yield List<Row>.of(batch);
          batch.clear();
        }
      }
    }
    if (batch.isNotEmpty) yield batch;
  }

  Stream<List<Row>> batches(
    String a,
    String k,
    String t, {
    int size = 100,
  }) async* {
    final key = threadKey(a, k, t);
    final reader = await _locked(key, () async => _capture(a, [key]));
    try {
      yield* _scan(reader, key, size);
    } finally {
      await _release(reader);
    }
  }

  Stream<List<Row>> streamForBackup(String a, {int batchSize = 100}) async* {
    // No await between draining writers and pinning committed descriptors.
    await flush();
    while (_locks.isNotEmpty) {
      await Future.wait(_locks.values.toList());
    }
    final reader = _capture(a, [
      for (final kind in ['direct', 'group'])
        for (final id in threads(a, kind)) threadKey(a, kind, id),
    ]);
    try {
      for (final key in reader.pages.keys) {
        final parts = jsonDecode(key) as List;
        await for (final batch in _scan(reader, key, batchSize)) {
          yield [
            for (final m in batch)
              {'kind': parts[1], 'thread_id': parts[2], 'message': m},
          ];
        }
      }
    } finally {
      await _release(reader);
    }
  }

  int count(String a, String k, String t) => _pages(
    _index(threadKey(a, k, t)),
  ).fold(0, (n, p) => n + (p['count'] as int));
  Future<int> upsertBatch(
    String a,
    String k,
    String t,
    List<Row> incoming, {
    bool insertOnly = false,
    bool fromBackup = false,
  }) {
    final key = threadKey(a, k, t);
    return _locked(key, () async {
      int total = 0;
      for (
        int start = 0;
        start < incoming.length;
        start += maxMessagesPerPage
      ) {
        _guard(a);
        total += await _mutate(
          key,
          incoming.skip(start).take(maxMessagesPerPage),
          insertOnly: insertOnly || fromBackup,
          fromBackup: fromBackup,
        );
      }
      return total;
    });
  }

  Future<int> _mutate(
    String key,
    Iterable<Row> incoming, {
    bool insertOnly = false,
    bool fromBackup = false,
    Set<String> deleted = const {},
  }) async {
    final idx = _index(key);
    final descriptors = _pages(idx);
    final dirty = <String, Map<String, Row>>{};
    final locations = <String, String>{};
    final updates = <String, dynamic>{};
    final cut = idx['cleared'] as int?;
    int seq = idx['seq'];
    String allocate() => 'p:${_prefix(key)}:${++seq}';
    Future<Map<String, Row>> edit(String page) async {
      if (dirty[page] != null) return dirty[page]!;
      final rows = await _read(page);
      return dirty[page] = {for (final row in rows) _id(row): row};
    }

    Future<void> erase(String id) async {
      final page = locations[id] ?? _lookup(key, id);
      if (page != null) {
        final items = await edit(page);
        final actual = items.containsKey(id)
            ? id
            : items.values
                  .where(
                    (m) =>
                        m['clientId'] == id &&
                        (m['is_me'] == true || m['isMe'] == true),
                  )
                  .map(_id)
                  .firstOrNull;
        final removed = items.remove(actual);
        if (actual != null) updates[_loc(key, actual)] = _deletedMessage;
        if (removed != null &&
            removed['clientId'] != null &&
            (removed['is_me'] == true || removed['isMe'] == true)) {
          updates[_loc(key, removed['clientId'])] = _deletedMessage;
        }
      }
      updates[_loc(key, id)] = _deletedMessage;
    }

    for (final id in deleted) {
      await erase(id);
    }
    List<Row>? confirmed;
    int inserted = 0;
    for (final raw in incoming) {
      final row = Row.of(raw);
      if (row['serverId'] is String &&
          row['serverId'] != '' &&
          row['serverId'] != row['id'] &&
          (row['is_me'] == true || row['isMe'] == true)) {
        row['clientId'] ??= row['id'];
        row['id'] = row['serverId'];
      }
      final id = _id(row);
      if (id.isEmpty) throw FormatException('Missing message ID');
      final loc = _loc(key, id);
      // Only an authenticated archive may insert pre-clear history. Keep the
      // cutoff in place for network replays and the outgoing queue.
      final preClear = cut != null && messageTime(row) <= cut;
      final restoringClear = fromBackup && preClear;
      final location = indexBox.get(loc);
      if (location == _deletedMessage ||
          location == false && !restoringClear ||
          _removed(updates[loc]) ||
          preClear && !fromBackup && location is! String) {
        continue;
      }
      if (fromBackup && (location is String || locations.containsKey(id))) {
        continue;
      }
      final client = row['clientId']?.toString();
      if (client != null &&
          client.isNotEmpty &&
          client != id &&
          (row['is_me'] == true || row['isMe'] == true)) {
        final source = locations[client] ?? _lookup(key, client);
        final clientLocation = indexBox.get(_loc(key, client));
        if (clientLocation == _deletedMessage ||
            clientLocation == false && !restoringClear ||
            fromBackup && source != null) {
          continue;
        }
        if (source != null) {
          final pending = (await edit(source))[client];
          if (pending != null &&
              (pending['is_me'] == true || pending['isMe'] == true)) {
            await erase(client);
            if (pending['isMe'] == true && row['isMe'] == true) {
              row['serverId'] = id;
              row['pending'] = false;
              row['status'] ??= 'sent';
              if (_confirmed.hasListener) (confirmed ??= []).add(row);
            }
          }
        }
      }
      final original = locations[id] ?? _lookup(key, id);
      if (original != null) {
        final items = await edit(original);
        final old = items[id];
        if (old == null) continue;
        final groupDelivered =
            old['isMe'] == true &&
            old['pending'] != true &&
            old['status'] != 'delivered' &&
            old['isDeleted'] != true &&
            row['isMe'] == true &&
            row['status'] == 'delivered';
        if (insertOnly) {
          if (!groupDelivered) continue;
          // A history replay may carry a newer receipt. Keep local media and reactions.
          row
            ..addAll(old)
            ..['status'] = 'delivered';
        }
        if (groupDelivered && _confirmed.hasListener) {
          (confirmed ??= []).add(row);
        }
        if (old['clientId'] != null) row['clientId'] = old['clientId'];
        if (old['serverId'] != null) row['serverId'] = old['serverId'];
        if (row['text'] == '[Encrypted message]' &&
            old['text'] != '[Encrypted message]') {
          continue;
        }
        if (row['text'] == '[Encrypted message]' &&
            !row.containsKey('encrypted_payload') &&
            old['encrypted_payload'] != null) {
          row['encrypted_payload'] = old['encrypted_payload'];
        }
        if (old['pending'] == false && row['pending'] == true) {
          row['pending'] = false;
        }
        if (old['status'] == 'read' &&
            ['sent', 'delivered', 'sending'].contains(row['status'])) {
          row['status'] = 'read';
        }
        if (old['status'] == 'delivered' &&
            ['sent', 'sending'].contains(row['status'])) {
          row['status'] = 'delivered';
        }
        if ((old['is_deleted'] == true || old['isDeleted'] == true) &&
            row['is_deleted'] != true &&
            row['isDeleted'] != true) {
          continue;
        }
        if (jsonEncode(old) == jsonEncode(row)) continue;
        items.remove(id);
      } else {
        inserted++;
      }
      if (descriptors.isEmpty) {
        final p = allocate();
        dirty[p] = {};
        descriptors.add({'key': p, 'first': _cursor(row)});
      }
      int low = 0, high = descriptors.length;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        if (compareRows(_row(descriptors[mid]['first']), row) <= 0) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      final page = descriptors[low == 0 ? 0 : low - 1]['key'] as String;
      (await edit(page))[id] = row;
      locations[id] = page;
    }
    final next = <Row>[];
    final bodies = <String, dynamic>{};
    final remove = <String>[];
    for (final p in descriptors) {
      final page = p['key'] as String;
      if (!dirty.containsKey(page)) {
        next.add(p);
        continue;
      }
      final sorted = dirty[page]!.values.toList()..sort(compareRows);
      if (sorted.isEmpty) {
        remove.add(page);
        continue;
      }
      var chunk = <Row>[];
      int bytes = 2;
      bool first = true;
      void emit() {
        final name = first ? page : allocate();
        first = false;
        if (name == page && p['digest'] == _hash(jsonEncode(chunk))) {
          next.add(p);
          return;
        }
        bodies[name] = chunk;
        next.add({
          'key': name,
          'first': _cursor(chunk.first),
          'count': chunk.length,
          'digest': _hash(jsonEncode(chunk)),
        });
        for (final row in chunk) {
          updates[_loc(key, _id(row))] = name;
          if (row['clientId'] != null &&
              (row['is_me'] == true || row['isMe'] == true)) {
            updates[_loc(key, row['clientId'])] = name;
          }
        }
      }

      for (final row in sorted) {
        final length = utf8.encode(jsonEncode(row)).length + 1;
        if (length + 2 > maxBytesPerPage) {
          throw StateError('Message exceeds page limit');
        }
        if (chunk.isNotEmpty &&
            (chunk.length >= maxMessagesPerPage ||
                bytes + length > maxBytesPerPage)) {
          emit();
          chunk = [];
          bytes = 2;
        }
        chunk.add(row);
        bytes += length;
      }
      if (chunk.isNotEmpty) emit();
    }
    if (bodies.isNotEmpty || updates.isNotEmpty || remove.isNotEmpty) {
      idx['pages'] = next;
      idx['seq'] = seq;
      idx['revision'] = (idx['revision'] as int? ?? 0) + 1;
      await _commit(key, idx, bodies, updates, remove);
      if (confirmed != null) {
        for (final row in confirmed) {
          _confirmed.add((key, row));
        }
      }
    }
    return inserted;
  }

  static Row _cursor(Row row) => {
    'timestampMs': messageTime(row),
    'id': _id(row),
  };
  Future<void> patch(String a, String k, String t, String id, Row changes) {
    final key = threadKey(a, k, t);
    return _locked(key, () async {
      final page = _lookup(key, id);
      if (page == null) return;
      for (final old in await _read(page)) {
        if (_id(old) != id &&
            (old['clientId'] != id ||
                old['is_me'] != true && old['isMe'] != true)) {
          continue;
        }
        await _mutate(key, [
          {...old, ...changes},
        ]);
        return;
      }
    });
  }

  Future<void> applyReceipt(
    String a,
    String k,
    String t, {
    required String messageId,
    String? serverId,
    String? status,
    DateTime? timestamp,
  }) {
    final key = threadKey(a, k, t);
    return _locked(key, () async {
      final rename =
          serverId != null && serverId.isNotEmpty && serverId != messageId;
      if (rename && blocked(a, k, t, messageId)) {
        await _mutate(key, [], deleted: {serverId});
        return;
      }
      final page = _lookup(key, messageId);
      if (page == null) return;
      for (final row in await _read(page)) {
        if (row['isMe'] != true && row['is_me'] != true) continue;
        if (_id(row) != messageId && row['clientId'] != messageId) continue;
        if (rename && _id(row) != messageId && _id(row) != serverId) return;
        if (rename && blocked(a, k, t, serverId)) {
          await _mutate(key, [], deleted: {messageId});
          return;
        }
        await _mutate(key, [
          {
            ...row,
            if (rename) ...{
              'id': serverId,
              'clientId': messageId,
              'serverId': serverId,
            },
            'status': ?status,
            if (timestamp != null) ...{
              'timestamp': k == 'group'
                  ? labels.messageTime(timestamp.toLocal())
                  : timestamp.toLocal().toIso8601String(),
              if (row.containsKey('timestampMs'))
                'timestampMs': timestamp.millisecondsSinceEpoch,
            },
            if (k == 'group' && rename) 'pending': false,
          },
        ]);
        return;
      }
    });
  }

  Future<void> markDeleted(String a, String k, String t, String id) {
    final key = threadKey(a, k, t);
    return _locked(key, () async {
      await _mutate(key, [], deleted: {id});
    });
  }

  Future<void> clearThread(String a, String k, String t) {
    final key = threadKey(a, k, t);
    return _locked(key, () async {
      final idx = _index(key);
      final remove = [for (final p in _pages(idx)) p['key'] as String];
      final updates = <String, dynamic>{};
      final prefix = 'i:${_prefix(key)}:';
      for (final k in indexBox.keys) {
        if (!k.toString().startsWith(prefix)) continue;
        final loc = indexBox.get(k);
        if (loc is String) {
          updates[k] = false;
        } else if (loc == false && idx['cleared'] == null) {
          // Before the first clear, old false entries are individual deletes.
          updates[k] = _deletedMessage;
        }
      }
      idx['cleared'] = DateTime.now().millisecondsSinceEpoch;
      idx['pages'] = [];
      idx['migrated'] = true;
      idx['revision'] = (idx['revision'] as int? ?? 0) + 1;
      await _commit(key, idx, {}, updates, remove);
      _clears.add((a, k, t));
    });
  }

  // Only migrate the device's existing authenticated session, never a fresh login.
  Future<void> migrateBox(
    String a,
    Box<dynamic> box, {
    String? recordedOwner,
  }) async {
    _guard(a);
    if (recordedOwner != null &&
        recordedOwner.isNotEmpty &&
        recordedOwner != a) {
      throw StateError('Legacy owner mismatch');
    }
    final deleted = (box.get('deleted_msg_ids') as List? ?? [])
        .map((v) => v.toString())
        .toSet();
    for (final key in box.keys.whereType<String>().toList()) {
      final direct = key.startsWith('chat_');
      if (!direct && !key.startsWith('group_msgs_')) continue;
      final id = key.substring(direct ? 5 : 11);
      final rows = box.get(key);
      if (rows is! List || id.isEmpty) {
        throw FormatException('Invalid legacy thread');
      }
      if (direct && rows.isNotEmpty) {
        await _importOlderMirror(a, id, rows, deleted);
      }
      await migrateLegacyThread(
        a,
        direct ? 'direct' : 'group',
        id,
        rows,
        deleted: direct ? deleted : const {},
      );
      _guard(a);
      await box.delete(key);
    }
    await box.flush();
  }

  // Earlier builds mirrored some direct threads into account-prefixed pages.
  // A missing list can mean "clear chat". Only trust an overlapping mirror,
  // and only for records older than the authoritative list.
  Future<void> _importOlderMirror(
    String a,
    String peer,
    List<dynamic> rows,
    Set<String> deleted,
  ) async {
    final key = '$a::direct::$peer';
    final old = indexBox.get(key);
    final descriptors = old is Map ? old['pages'] : old;
    if (descriptors is! List || descriptors.isEmpty) return;
    final ids = rows.map((m) => _id(_row(m))).toSet();
    final cutoff = rows
        .map(_row)
        .reduce((x, y) => compareRows(x, y) < 0 ? x : y);
    final pages = <String>[];
    bool overlap = false;
    for (final desc in descriptors) {
      final suffix = desc is Map ? desc['page_id']?.toString() : null;
      if (suffix == null) return;
      final candidates = pagesBox.keys
          .whereType<String>()
          .where(
            (k) =>
                k.startsWith('$key::') &&
                (k == suffix || k.endsWith('::$suffix')),
          )
          .toList();
      if (candidates.length != 1) return;
      final body = await pagesBox.get(candidates.single);
      if (body is! List) return;
      pages.add(candidates.single);
      if (body.any((r) => ids.contains(_id(_row(r))))) overlap = true;
    }
    if (!overlap) return;
    for (final page in pages) {
      final body = await _read(page);
      await upsertBatch(a, 'direct', peer, [
        for (final row in body)
          if (!deleted.contains(_id(row)) &&
              !ids.contains(_id(row)) &&
              compareRows(row, cutoff) < 0)
            row,
      ], insertOnly: true);
    }
  }

  Future<bool> persistIncoming(
    String owner,
    String peer,
    Row message, {
    required bool decoded,
    required void Function() acknowledge,
  }) async {
    _guard(owner);
    final id = _id(message);
    final text = message['text'];
    if (!decoded ||
        id.isEmpty ||
        text is! String ||
        text.isEmpty ||
        message['sender_id'] != peer ||
        message['is_me'] != false) {
      return false;
    }
    final key = threadKey(owner, 'direct', peer);
    return _locked(key, () async {
      if (blocked(owner, 'direct', peer, id, timestamp: messageTime(message))) {
        return false;
      }
      // Keep duplicate detection, placeholder repair and ACK in one thread
      // lock. A second listener may be handling this exact replay concurrently.
      final page = _lookup(key, id);
      final stored = page == null
          ? null
          : (await _read(page)).where((row) => _id(row) == id).firstOrNull;
      if (page != null &&
          (stored == null ||
              stored['sender_id'] != peer ||
              stored['is_me'] != false)) {
        return false;
      }
      if (stored == null || stored['encrypted_payload'] != null) {
        final row = {...?stored, ...message, 'encrypted_payload': null};
        final inserted = await _mutate(key, [row]);
        if (stored == null && inserted != 1) return false;
      }
      _guard(owner);
      acknowledge();
      return stored == null;
    });
  }

  Future<void> updateStatuses(
    String owner,
    String peer,
    Set<String> ids,
    String status,
  ) async {
    if (ids.isEmpty || !const {'delivered', 'read'}.contains(status)) return;
    final group = peer.startsWith('group_');
    if (group && status != 'delivered') return;
    final key = threadKey(owner, group ? 'group' : 'direct', peer);
    await _locked(key, () async {
      _guard(owner);
      final pages = ids
          .map((id) => _lookup(key, id))
          .whereType<String>()
          .toSet();
      for (final page in pages) {
        final changes = [
          for (final m in await _read(page))
            if (ids.contains(_id(m)) &&
                (group
                    ? m['isMe'] == true &&
                          m['pending'] != true &&
                          m['isDeleted'] != true &&
                          (m['status'] == null || m['status'] == 'sent')
                    : m['is_me'] == true &&
                          (m['status'] == 'sent' ||
                              m['status'] == 'delivered' && status == 'read')))
              {...m, 'status': status},
        ];
        if (changes.isNotEmpty) await _mutate(key, changes);
      }
    });
  }

  Future<void> migrateLegacyThread(
    String a,
    String k,
    String t,
    List<dynamic> legacy, {
    Set<String> deleted = const {},
  }) {
    final key = threadKey(a, k, t);
    return _locked(key, () async {
      if (_index(key)['migrated'] == true) return;
      final expected = <String>{};
      final batch = <Row>[];
      Future<void> write() async {
        _guard(a);
        await _mutate(key, batch, insertOnly: true);
        for (final m in batch) {
          final id = _id(m);
          if (_removed(indexBox.get(_loc(key, id)))) continue;
          if (_lookup(key, id) == null) {
            throw StateError('Migration incomplete');
          }
          expected.add(id);
        }
        batch.clear();
      }

      for (final raw in legacy) {
        final row = _row(raw);
        if (deleted.contains(_id(row))) {
          await _mutate(key, [], deleted: {_id(row)});
          continue;
        }
        batch.add(row);
        if (batch.length == maxMessagesPerPage) await write();
      }
      if (batch.isNotEmpty) await write();
      final idx = _index(key);
      int observed = 0;
      for (final page in _pages(idx)) {
        final rows = await _read(page['key']);
        if (rows.length != page['count'] ||
            _hash(jsonEncode(rows)) != page['digest']) {
          throw StateError('Migration page mismatch');
        }
        for (final row in rows) {
          observed++;
          expected.remove(_id(row));
          if (row['clientId'] != null &&
              (row['isMe'] == true || row['is_me'] == true)) {
            expected.remove(row['clientId']);
          }
        }
      }
      if (expected.isNotEmpty || observed != count(a, k, t)) {
        throw StateError('Migration count or ID mismatch');
      }
      _guard(a);
      idx['migrated'] = true;
      idx['migrationVersion'] = 2;
      await indexBox.put(_meta(key), idx);
      await indexBox.flush();
    });
  }

  Future<void> flush() async {
    await Future.wait(_locks.values.toList());
    await pagesBox.flush();
    await indexBox.flush();
  }

  Future<void> wipe(String a) async {
    _closing.add(a);
    try {
      await flush();
      for (final reader in _readers.where((r) => r.owner == a).toList()) {
        await _release(reader);
      }
      final keys = <String>{};
      for (final k in indexBox.keys.toList()) {
        final name = k.toString();
        if (name.startsWith('h:')) {
          final thread = indexBox.get(k)['thread'] as String;
          if (jsonDecode(thread)[0] == a) keys.add(_prefix(thread));
        } else if (name.startsWith('$a::') ||
            name.startsWith('migrated_v1::$a::')) {
          await indexBox.delete(k);
        }
      }
      for (final k
          in pagesBox.keys
              .where((v) => v.toString().startsWith('j:'))
              .toList()) {
        final op = await pagesBox.get(k);
        if (op is Map && jsonDecode(op['thread'])[0] == a) {
          keys.add(_prefix(op['thread']));
        }
      }
      bool owned(dynamic k) {
        final name = k.toString();
        final parts = name.split(':');
        return name.startsWith('$a::') ||
            parts.length > 1 && keys.contains(parts[1]);
      }

      await pagesBox.deleteAll(pagesBox.keys.where(owned).toList());
      await indexBox.deleteAll(indexBox.keys.where(owned).toList());
    } finally {
      _closing.remove(a);
    }
  }
}
