import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../components/chat/group_timeline_row.dart';
import 'chat_models.dart';
import 'message_format.dart';

/// Project socket receipts immediately. The inbox still owns durable delivery.
/// A read identifies an individual, whereas Delivered requires the entire group.
class GroupReceipts extends ChangeNotifier {
  GroupReceipts(this.group, this.owner, {this.cache}) {
    final stored = cache?.get(_key);
    if (stored is! Map) return;
    for (final entry in stored.entries) {
      final readers = entry.value;
      if (readers is List) {
        for (final reader in readers) {
          _add(entry.key, reader);
        }
      }
    }
  }

  final String group;
  final String owner;
  final Box? cache;
  String get _key => 'grp_seen_${owner}_$group';
  final _seen = <String, Set<String>>{};
  String? latestOutgoing;

  Set<String> readers(String id) => _seen[id] ?? const {};

  // Retain a few exact receipts across route changes. A newer message or a
  // different account must never inherit the previous message's readers.
  void _save(String id) {
    final box = cache;
    if (box == null || !box.isOpen) return;
    final previous = box.get(_key);
    final recent = previous is Map ? Map.of(previous) : <dynamic, dynamic>{};
    final saved = recent[id];
    final merged = <String>{
      if (saved is List) ...saved.whereType<String>(),
      ...readers(id),
    };
    if (saved is List && merged.length == saved.length) return;
    recent.remove(id);
    recent[id] = merged.toList();
    while (recent.length > 8) {
      recent.remove(recent.keys.first);
    }
    box.put(_key, recent).catchError((Object _) {
      // A cache failure must not prevent showing the live receipt.
    });
  }

  bool _add(Object? id, Object? reader) {
    if (id is! String ||
        id.isEmpty ||
        reader is! String ||
        reader.isEmpty ||
        reader == owner) {
      return false;
    }
    if (!(_seen[id] ??= <String>{}).add(reader)) return false;
    // Keep the displayed receipt plus a small window for reads racing ACKs.
    if (_seen.length > 64) {
      _seen.remove(_seen.keys.firstWhere((key) => key != latestOutgoing));
    }
    return true;
  }

  bool restore(Map snapshot) {
    final last = snapshot['last_message'];
    final ids = snapshot['last_readers'];
    if (snapshot['id'] != group ||
        last is! Map ||
        last['sender_id'] != owner ||
        ids is! List) {
      return false;
    }
    var changed = false;
    for (final reader in ids) {
      if (_add(last['id'], reader)) changed = true;
    }
    if (changed) {
      _save(last['id'] as String);
      notifyListeners();
    }
    return changed;
  }

  void delivered(GroupTimelineRow? entry) {
    if (entry?.markDelivered() == true) notifyListeners();
  }

  bool apply(Map<String, dynamic> event, Map<String, GroupTimelineRow> rows) {
    if (event['type'] == 'group_read' && event['group_id'] == group) {
      final changed = _add(event['message_id'], event['reader_id']);
      if (changed) {
        _save(event['message_id'] as String);
        notifyListeners();
      }
      return changed;
    }
    final ids = event['message_ids'];
    if (event['type'] != 'status_update' ||
        event['peer_id'] != group ||
        event['status'] != 'delivered' ||
        ids is! List) {
      return false;
    }
    var changed = false;
    for (final id in ids.whereType<String>()) {
      if (rows[id]?.markDelivered() == true) changed = true;
    }
    if (changed) notifyListeners();
    return changed;
  }
}

/// Project the server ACK immediately while the inbox persists it for replay.
Map<String, dynamic>? groupSocketConfirmation(
  String groupId,
  Map<String, dynamic> event,
) {
  if (event['type'] != 'message_sent' || event['receiver_id'] != groupId) {
    return null;
  }
  final clientId = event['client_id'];
  final id = event['id'];
  if (clientId is! String || clientId.isEmpty || id is! String || id.isEmpty) {
    return null;
  }
  final time = DateTime.tryParse(
    event['created_at']?.toString() ?? '',
  )?.toLocal();
  return {
    'clientId': clientId,
    'id': id,
    'serverId': id,
    if (event['status'] == 'delivered') 'status': 'delivered',
    if (time != null) 'timestampMs': time.millisecondsSinceEpoch,
    if (time != null) 'timestamp': messageTime(time),
  };
}

/// A page read before the live ACK can still contain the temporary ID.
Set<String> groupTimelineIds(Map<String, GroupTimelineRow> rows) => {
  ...rows.keys,
  for (final entry in rows.values)
    if (entry.row.isMe) ?entry.row.clientId,
};

/// ACK and history can arrive in either order. Keep one server row.
ChatMessage? confirmOutgoingGroupMessage(
  Map<String, GroupTimelineRow> rows,
  String clientId,
  String serverId, {
  Map<String, dynamic>? saved,
}) {
  if (clientId.isEmpty || serverId.isEmpty || clientId == serverId) return null;
  final local = rows[clientId];
  if (local == null || !local.row.isMe) return null;
  final original = local.row;
  final server = rows[serverId];
  if (server != null) {
    server.confirm(serverId, local, saved);
    rows.remove(clientId);
  } else {
    // Replacing a map key with remove/insert would move the bubble to the end.
    local.confirm(serverId, local, saved);
    final ordered = rows.values.toList();
    rows
      ..clear()
      ..addEntries(ordered.map((entry) => MapEntry(entry.row.id, entry)));
  }
  return original;
}
