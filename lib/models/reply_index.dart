import 'chat_models.dart';

/// Links only the current conversation's loaded rows. Older quotes without
/// an ID remain readable but never identify a parent by matching its text.
class ReplyIndex {
  final Map<String, ChatMessage> _rows = {};
  final Map<String, ChatMessage?> _aliases = {};
  final Map<String, ChatMessage> _parents = {};
  final Map<String, ChatMessage> _roots = {};
  final Map<String, int> _counts = {};

  ReplyIndex(List<ChatMessage> messages) {
    for (final row in messages) {
      _rows[row.id] = row;
      final alias = row.clientId;
      if (alias != null && alias.isNotEmpty && alias != row.id) {
        _aliases[alias] = _aliases.containsKey(alias) ? null : row;
      }
    }
    // Build in parent-first order even if an ACK changed timestamp order.
    // Cyclic links never reach a root and are ignored.
    final children = <String, List<ChatMessage>>{};
    final ordered = <ChatMessage>[];
    for (final row in _rows.values) {
      final parent = find(row.replyToId);
      if (parent == null || parent.isDeleted || row.isDeleted) {
        ordered.add(row);
      } else {
        (children[parent.id] ??= []).add(row);
      }
    }
    for (var i = 0; i < ordered.length; i++) {
      final parent = ordered[i];
      for (final row in children[parent.id] ?? const <ChatMessage>[]) {
        _parents[row.id] = parent;
        _roots[row.id] = _roots[parent.id] ?? parent;
        ordered.add(row);
      }
    }
    for (final row in ordered.reversed) {
      final parent = _parents[row.id];
      if (parent != null) {
        _counts[parent.id] = count(parent) + 1 + count(row);
      }
    }
  }

  ChatMessage? find(String? id) =>
      id == null || id.isEmpty ? null : _rows[id] ?? _aliases[id];

  ChatMessage? parentOf(ChatMessage row) => _parents[row.id];
  ChatMessage rootOf(ChatMessage row) => _roots[row.id] ?? row;
  bool inThread(ChatMessage row) =>
      _parents.containsKey(row.id) || count(row) > 0;
  int count(ChatMessage row) => _counts[row.id] ?? 0;
  bool linked(ChatMessage row) => row.replyToText != null || inThread(row);

  /// A reply count or a new quoted message breaks a run of bubbles.
  bool canGroup(ChatMessage a, ChatMessage b) {
    if (a.isMe != b.isMe) return false;
    if (!linked(a) && !linked(b)) return true;
    return parentOf(a) != null &&
        parentOf(b) != null &&
        rootOf(a).id == rootOf(b).id;
  }

  /// Walk only on open. Preserve conversation order between branches.
  List<ChatMessage> thread(ChatMessage target) {
    final root = rootOf(target);
    return [
      root,
      for (final row in _rows.values)
        if (_roots[row.id] == root) row,
    ];
  }
}
