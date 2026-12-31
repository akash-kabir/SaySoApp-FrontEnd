import 'dart:async';
import 'dart:math';

import 'package:hive/hive.dart';

import '../api/websocket_service.dart';
import '../crypto/crypto_service.dart';
import 'history_repository.dart';
import 'storage_service.dart';

/// One durable copy of each pending direct or group send, independent of open screens.
/// The box uses the same device encryption as history and is excluded from exports.
class MessageOutbox {
  MessageOutbox({
    required this.jobs,
    required this.history,
    required this.owner,
    required this.connected,
    required this.encrypt,
    required this.send,
    this.now = DateTime.now,
  });

  static final instance = MessageOutbox(
    jobs: StorageService.messageOutboxBox,
    history: StorageService.historyRepository,
    owner: () => StorageService.historyOwner,
    connected: () => WebSocketService.isConnected,
    encrypt: CryptoService.encryptInIsolate,
    send: WebSocketService.trySendMessage,
  );

  final Box jobs;
  final HistoryRepository history;
  final String Function() owner;
  final bool Function() connected;
  final Future<String> Function(String, String) encrypt;
  final bool Function(String, String, String, String, String?, String?) send;
  final DateTime Function() now;

  static final _random = Random.secure();
  static String newId() {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  // Serialize sealing and submission. Reconnect and UI retries can race, but
  // must replay identical bytes unless the server rejected the recipient key.
  Future<void> _tail = Future.value();
  Timer? _retry;
  bool _progressSinceFlush = false;
  final _attempts = <String, int>{};
  final _due = <String, DateTime>{};

  Future<T> _run<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  bool contains(String account, String peer, String id) {
    final job = jobs.get(id);
    return job is Map && job['owner'] == account && job['peer'] == peer;
  }

  Future<void> enqueue({
    required String account,
    required String peer,
    required Row row,
    required String wireText,
    required String publicKey,
    String? mediaId,
  }) => _run(() async {
    final id = row['id'] as String;
    if (account.isEmpty ||
        account != owner() ||
        row['sender_id'] != account ||
        row['is_me'] != true ||
        peer.isEmpty ||
        id.isEmpty) {
      throw StateError('Invalid direct send owner or destination');
    }
    if (!jobs.containsKey(id)) {
      if (publicKey.isEmpty) throw StateError('Missing recipient public key');
      // Save before sealing. Recovery can finish a crash between the two writes.
      await jobs.put(id, {
        'owner': account,
        'peer': peer,
        'row': row,
        'wire': wireText,
        'key': publicKey,
        'media_id': ?mediaId,
        'queued': DateTime.now().millisecondsSinceEpoch,
      });
    } else if (!contains(account, peer, id)) {
      throw StateError('Cannot redirect an existing send');
    }
    await _dispatch(id, account);
  });

  // Group encryption is done before enqueueing against the current key
  // version. Never substitute a new audience or re-seal a delayed send.
  Future<void> enqueueGroup({
    required String account,
    required String peer,
    required Row row,
    required String payload,
    String? mediaId,
  }) => _run(() async {
    final id = row['id'] as String;
    if (account.isEmpty ||
        account != owner() ||
        !peer.startsWith('group_') ||
        row['senderId'] != account ||
        row['isMe'] != true ||
        id.isEmpty ||
        payload.isEmpty) {
      throw StateError('Invalid outgoing group message');
    }
    if (!jobs.containsKey(id)) {
      await jobs.put(id, {
        'owner': account,
        'peer': peer,
        'kind': 'group',
        'row': row,
        'payload': payload,
        'media_id': ?mediaId,
        'queued': DateTime.now().millisecondsSinceEpoch,
      });
    } else if (!contains(account, peer, id)) {
      throw StateError('Cannot redirect an existing send');
    }
    await _dispatch(id, account);
  });

  Future<void> _dispatch(String id, String account) async {
    final raw = jobs.get(id);
    if (raw is! Map || raw['owner'] != account || account != owner()) return;
    final job = Row.from(raw);
    final peer = job['peer'] as String;
    final kind = job['kind'] == 'group' ? 'group' : 'direct';
    final old = await history.find(account, kind, peer, id);
    if (account != owner()) return;
    if (history.blocked(
          account,
          kind,
          peer,
          id,
          timestamp: job['queued'] as int,
        ) ||
        (old == null && job['row'] == null) ||
        old?['is_deleted'] == true ||
        old?['isDeleted'] == true ||
        old?['status'] == 'failed' && kind == 'group' ||
        old?['serverId'] != null) {
      await _remove(account, peer, id);
      return;
    }
    if (job['row'] != null) {
      await history.upsertBatch(account, kind, peer, [
        Row.from(job['row'] as Map),
      ], insertOnly: true);
      if (account != owner() || !history.contains(account, kind, peer, id)) {
        return;
      }
      job['payload'] ??= await encrypt(
        job['wire'] as String,
        job['key'] as String,
      );
      job.remove('row');
      job.remove('wire');
      // Keep the recipient public key alongside the ciphertext until ACK.
      if (account != owner()) return;
      // The exact bytes become durable before the first socket write.
      await jobs.put(id, job);
    }
    if (account != owner() ||
        !connected() ||
        !history.contains(account, kind, peer, id)) {
      return;
    }
    // Older sealed jobs have no recorded key. Never guess which key was used.
    if (send(
      account,
      peer,
      job['payload'] as String,
      id,
      job['key'] as String?,
      job['media_id'] as String?,
    )) {
      final attempt = _attempts[id] ?? 0;
      _attempts[id] = min(4, attempt + 1);
      _due[id] = now().add(Duration(seconds: 6 << attempt));
    }
    _schedule();
  }

  // Only the server's explicit rejection of this exact pending send allows
  // a new envelope. A timeout or reconnect alone never changes its bytes.
  Future<bool> recoverRecipientKey({
    required String account,
    required String peer,
    required String id,
    required String rejectedKey,
    required String currentKey,
  }) => _run(() async {
    if (account.isEmpty ||
        owner() != account ||
        rejectedKey.isEmpty ||
        currentKey.isEmpty ||
        rejectedKey == currentKey ||
        !contains(account, peer, id)) {
      return false;
    }
    final job = Row.from(jobs.get(id) as Map);
    if (job['kind'] == 'group' ||
        job['key'] != rejectedKey ||
        job['payload'] is! String) {
      return false;
    }
    final row = await history.find(account, 'direct', peer, id);
    if (owner() != account ||
        row == null ||
        row['serverId'] != null ||
        row['is_deleted'] == true ||
        !const {'sending', 'failed'}.contains(row['status'])) {
      return false;
    }

    final wire = await CryptoService.tryDecryptMessageFromStorage(
      job['payload'] as String,
      rejectedKey,
    );
    if (wire == null || owner() != account) return false;
    final payload = await encrypt(wire, currentKey);
    if (owner() != account ||
        !contains(account, peer, id) ||
        !history.contains(account, 'direct', peer, id)) {
      return false;
    }
    await jobs.put(id, {...job, 'payload': payload, 'key': currentKey});
    await _dispatch(id, account);
    return true;
  });

  void _schedule() {
    if (_retry != null || jobs.isEmpty || !connected()) return;
    _retry = Timer(const Duration(seconds: 6), () {
      _retry = null;
      if (connected()) unawaited(flush(reconnect: false));
    });
  }

  Future<void> flush({bool reconnect = true}) => _run(() async {
    final account = owner();
    if (account.isEmpty || !connected()) return;
    final ids =
        jobs.keys.whereType<String>().where((id) {
          final job = jobs.get(id);
          return job is Map && job['owner'] == account;
        }).toList()..sort(
          (a, b) =>
              (jobs.get(a)['queued'] as int).compareTo(jobs.get(b)['queued']),
        );
    // Probe only one overdue send while confirmations are arriving.
    // After a stall, retry all due jobs. Reconnect always replays everything.
    final progressing = _progressSinceFlush;
    if (reconnect) _progressSinceFlush = false;
    var retried = false;
    for (final id in ids) {
      if (!connected() || owner() != account) return;
      final due = _due[id];
      if (!reconnect && due != null) {
        if ((progressing && retried) || due.isAfter(now())) continue;
        retried = true;
        _progressSinceFlush = false;
      }
      try {
        await _dispatch(id, account);
      } catch (_) {
        // Keep this job durable. A bad record must not strand later sends.
      }
    }
    if (ids.isNotEmpty) _schedule();
  });

  Future<void> _remove(String account, String peer, String id) async {
    if (!contains(account, peer, id)) return;
    await jobs.delete(id);
    if (_attempts.remove(id) != null) _progressSinceFlush = jobs.isNotEmpty;
    _due.remove(id);
    if (jobs.isEmpty) {
      _retry?.cancel();
      _retry = null;
    }
  }

  Future<void> remove(String account, String peer, String id) =>
      _run(() => _remove(account, peer, id));

  Future<void> reject(String account, String peer, String id) => _run(() async {
    if (!contains(account, peer, id) || account != owner()) return;
    final group = jobs.get(id)['kind'] == 'group';
    await history.patch(account, group ? 'group' : 'direct', peer, id, {
      'status': 'failed',
      if (group) 'pending': false,
    });
    await _remove(account, peer, id);
  });

  void dispose() => _retry?.cancel();
}
