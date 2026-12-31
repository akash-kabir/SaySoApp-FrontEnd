/// Use member IDs across the timeline, replies and read receipts. An explicit
/// empty photo from the roster must override an older message's saved photo.
class GroupMemberDirectory {
  final names = <String, String>{};
  final avatars = <String, String>{};
  Map? _lastCache;

  String photo(String? senderId, String? snapshot) =>
      avatars[senderId] ?? snapshot?.trim() ?? '';

  bool loadCache(Object? meta) {
    if (meta is! Map || identical(meta, _lastCache)) return false;
    _lastCache = meta;
    var changed = false;
    for (final entry in meta.entries) {
      final value = entry.value;
      if (value is Map && _merge(entry.key, value)) changed = true;
    }
    return changed;
  }

  bool loadMembers(Iterable members, {bool contacts = false}) {
    var changed = false;
    for (final row in members.whereType<Map>()) {
      if (_merge(row['user_id'] ?? row['id'], row, contacts: contacts)) {
        changed = true;
      }
    }
    return changed;
  }

  bool _merge(Object? key, Map row, {bool contacts = false}) {
    final id = key?.toString().trim() ?? '';
    if (id.isEmpty) return false;
    var changed = false;
    for (final field in const ['name', 'display_name', 'username']) {
      final name = row[field]?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      if (names[id] != name) {
        names[id] = name;
        changed = true;
      }
      break;
    }
    for (final field in const ['avatar_url', 'avatarUrl', 'avatar']) {
      if (!row.containsKey(field)) continue;
      final photo = row[field]?.toString().trim() ?? '';
      if ((!contacts || photo.isNotEmpty) && avatars[id] != photo) {
        avatars[id] = photo;
        changed = true;
      }
      break;
    }
    return changed;
  }
}
