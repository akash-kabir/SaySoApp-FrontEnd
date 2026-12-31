import 'dart:async';
import 'dart:collection';

import '../../../../services/storage/storage_service.dart';
import '../../../contacts/domain/contact_model.dart';
import '../../../contacts/peer_profile.dart';

/// Scoped to one group picker. Only public keys are prefetched, never the
/// group secret. Existing contacts usually already have a usable key.
class GroupKeyPreparation {
  GroupKeyPreparation(this.owner);

  final String owner;
  final _session = StorageService.sessionVersion;
  final _prepared = <String, Future<String?>>{};
  final _waiting = Queue<Completer<void>>();
  int _running = 0;
  bool _disposed = false;

  bool get sameSession =>
      owner.isNotEmpty &&
      owner == StorageService.historyOwner &&
      _session == StorageService.sessionVersion;
  bool get current => !_disposed && sameSession;

  void prepare(SaysoContact peer) {
    if (!current ||
        peer.id.isEmpty ||
        peer.id == owner ||
        peer.identityPublicKey.trim().isNotEmpty) {
      return;
    }
    _prepared.putIfAbsent(peer.id, () => _fetch(peer.id));
  }

  Future<String?> _fetch(String id) async {
    if (_running >= 4) {
      final ready = Completer<void>();
      _waiting.add(ready);
      await ready.future;
      if (_disposed) return null;
    } else {
      _running++;
    }
    try {
      if (!current) return null;
      // peerProfile checks the response ID, account and key, returning null
      // on failure so a failed prefetch can be retried when Create is tapped.
      final peer = await peerProfile(owner, id);
      return current ? peer?.identityPublicKey : null;
    } finally {
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  Future<Map<String, String>> resolve(
    List<SaysoContact> chosen, {
    bool refresh = false,
  }) async {
    if (!current) throw StateError('Account changed');
    final members = {for (final peer in chosen) peer.id: peer};
    if (members.containsKey('') || members.containsKey(owner)) {
      throw StateError('Invalid member identity');
    }
    final keys = await Future.wait(
      members.values.map((peer) async {
        final cached = peer.identityPublicKey.trim();
        if (!refresh && cached.isNotEmpty) return cached;
        final pending = _prepared[peer.id];
        String? key;
        if (!refresh && pending != null) key = await pending;
        if (current && key == null) {
          key = await (_prepared[peer.id] = _fetch(peer.id));
        }
        if (key == null) throw StateError('Missing member key');
        return key;
      }),
      eagerError: true,
    );
    if (!current) throw StateError('Account changed');
    return Map.fromIterables(members.keys, keys);
  }

  void dispose() {
    _disposed = true;
    _prepared.clear();
    while (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    }
  }
}
