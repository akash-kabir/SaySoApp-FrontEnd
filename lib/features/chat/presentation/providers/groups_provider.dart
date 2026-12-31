import 'dart:async';
import 'dart:convert';
import '../../../../models/message_format.dart';
import '../../../../models/group_confirmation.dart';
import 'package:flutter/foundation.dart';
import '../../../../services/api/api_service.dart';
import '../../../../services/api/websocket_service.dart';
import '../../../../services/crypto/crypto_service.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../../services/api/settings_sync_service.dart';
import '../../../contacts/domain/contact_model.dart';
import 'group_key_preparation.dart';

export 'group_key_preparation.dart';

/// If more posts arrive during a refresh, fetch once more after it completes.
/// Callers waiting for membership or key changes share the final result.
class GroupInboxRefresh {
  GroupInboxRefresh(this.refresh);

  final Future<void> Function() refresh;
  Future<void>? _running;
  bool _again = false;
  Timer? _quiet;

  // Local previews and receipts are immediate. Reconcile the roster once
  // after the burst, unless a membership or reconnect sync gets there first.
  void afterBurst() {
    final session = StorageService.sessionVersion;
    _quiet?.cancel();
    _quiet = Timer(const Duration(milliseconds: 1250), () {
      if (session == StorageService.sessionVersion) unawaited(request());
    });
  }

  Future<void> request() {
    _quiet?.cancel();
    _again = true;
    return _running ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_again) {
        _again = false;
        await refresh();
      }
    } finally {
      _running = null;
    }
  }
}

class GroupsService {
  static int keyVersion(String id) =>
      StorageService.userPrefsBox.get('grp_version_$id') as int? ?? 1;

  // Attachments may outlive the membership that the sender selected.
  static bool canSendAttachment(String id, Object? version) =>
      version == keyVersion(id) && _getGroupKey(id) != null;

  static String _slot(String id, int epoch) =>
      epoch == 1 ? 'grp_key_$id' : 'grp_key_v$epoch:$id';

  static Uint8List? _getGroupKey(String groupId, [int? version]) {
    if (version == null &&
        StorageService.userPrefsBox.get('grp_paused_$groupId') == true) {
      return null;
    }
    final slot = _slot(groupId, version ?? keyVersion(groupId));
    final b64 = StorageService.userPrefsBox.get(slot)?.toString();
    if (b64 == null || b64.isEmpty) return null;
    try {
      final key = base64Decode(b64);
      return key.length == 32 ? key : null;
    } catch (_) {
      return null;
    }
  }

  static String? encryptEnvelope(String groupId, String plainJson) {
    final key = _getGroupKey(groupId);
    if (key == null) return null;
    try {
      final enc = CryptoService.encryptFileBytes(
        Uint8List.fromList(utf8.encode(plainJson)),
        key,
      );
      return jsonEncode({
        'sayso_type': 'grp_e2ee',
        'key_version': keyVersion(groupId),
        'nonce': base64Encode(enc.nonce),
        'cipher': base64Encode(enc.cipherBytes),
      });
    } catch (_) {
      return null;
    }
  }

  static String decryptEnvelope(String groupId, String rawPayload) {
    if (rawPayload.isEmpty || rawPayload == '[deleted]') return rawPayload;
    try {
      final map = jsonDecode(rawPayload);
      if (map is Map && map['sayso_type'] == 'grp_e2ee') {
        final key = _getGroupKey(groupId, map['key_version'] as int? ?? 1);
        if (key == null) return '[Encrypted group message]';
        final nonce = base64Decode(map['nonce']?.toString() ?? '');
        final cipher = base64Decode(map['cipher']?.toString() ?? '');
        final clearBytes = CryptoService.decryptFileBytes(cipher, nonce, key);
        return utf8.decode(clearBytes);
      }
    } catch (_) {
      if (rawPayload.contains('grp_e2ee')) return '[Encrypted group message]';
    }
    return rawPayload;
  }

  static String? _previewForRawPayload(String groupId, String rawPayload) {
    if (rawPayload.isEmpty) return '';
    if (rawPayload == '[deleted]') return 'This message was deleted';
    final decrypted = decryptEnvelope(groupId, rawPayload);
    try {
      if (decrypted == '[Encrypted group message]' &&
          _getGroupKey(groupId) != null) {
        final envelope = jsonDecode(rawPayload);
        if (envelope is Map &&
            envelope['sayso_type'] == 'grp_e2ee' &&
            (envelope['key_version'] as int? ?? 1) < keyVersion(groupId)) {
          // The new device can send, but it has no copy of this old post.
          return null;
        }
      }
    } catch (_) {}
    return _previewText(decrypted);
  }

  static String _previewText(String decrypted) {
    try {
      final decoded = jsonDecode(decrypted);
      if (decoded is Map) {
        if (decoded['sayso_type'] == 'media') {
          switch (decoded['media_type']) {
            case 'image':
              return '📷 Photo';
            case 'audio':
              return '🎤 Voice message';
            case 'file':
              return '📄 ${decoded['file_name'] ?? 'Document'}';
            case 'location':
              return '📍 Location';
            case 'poll':
              return '📊 ${decoded['question'] ?? 'Poll'}';
            case 'poll_vote':
              return 'Voted in poll';
          }
        }
        final t = decoded['text']?.toString() ?? '';
        if (t.isNotEmpty) return t;
      }
    } catch (_) {}
    return decrypted;
  }

  static Future<void> _installKeys(Map<String, dynamic> group) =>
      installGroupKeys(group, CryptoService.decryptMessageFromStorage);

  @visibleForTesting
  static Future<void> installGroupKeys(
    Map<String, dynamic> group,
    Future<String> Function(String, String) decrypt,
  ) async {
    final id = group['id'] as String;
    final version = group['key_version'] as int? ?? 1;
    if (version < keyVersion(id)) return;
    final owner = StorageService.historyOwner;
    final box = StorageService.userPrefsBox;
    final creator = (group['members'] as List)
        .whereType<Map>()
        .where((m) => m['id'] == group['created_by'])
        .firstOrNull;
    final pub = creator?['identity_public_key']?.toString() ?? '';
    final paused = group['rotation_required'] == true;
    final updates = <String, dynamic>{};
    Future<void> unwrap(int epoch, String ciphertext, String sender) async {
      if (_getGroupKey(id, epoch) != null ||
          sender.isEmpty ||
          ciphertext.isEmpty) {
        return;
      }
      try {
        final raw = await decrypt(ciphertext, sender);
        if (base64Decode(raw).length == 32) updates[_slot(id, epoch)] = raw;
      } catch (_) {
        // Missing or invalid keys must never enable plaintext sends.
      }
    }

    if (!paused) {
      await unwrap(
        version,
        group['my_encrypted_group_key']?.toString() ?? '',
        group['key_sender']?.toString() ?? pub,
      );
    }
    final history = group['previous_keys'];
    final senders = group['previous_key_senders'] as Map?;
    if (history is Map) {
      for (final entry in history.entries) {
        final epoch = int.tryParse(entry.key.toString());
        if (epoch != null && epoch > 0 && epoch < version) {
          await unwrap(
            epoch,
            entry.value.toString(),
            senders?['$epoch']?.toString() ?? pub,
          );
        }
      }
    }
    if (owner != StorageService.historyOwner || version < keyVersion(id)) {
      return;
    }
    await box.putAll({
      ...updates,
      'grp_version_$id': version,
      'grp_paused_$id': paused,
    });
  }

  static Future<bool> inviteMember(String groupId, String memberId) =>
      changeMembers(groupId, add: memberId);

  static Future<bool> changeMembers(
    String id, {
    String? add,
    String? remove,
    String? nextAdmin,
    int? expected,
  }) async {
    final me = await StorageService.getToken('user_id');
    if (me == null || me.isEmpty || add == '' || remove == '') return false;
    final info = await ApiService.get('/groups/$id');
    if (info.statusCode != 200) return false;
    final group = jsonDecode(info.body)['group'] as Map<String, dynamic>;
    if (add == null && remove == null) return false;
    if (expected != null && expected != group['key_version']) return false;
    final changed = await _updateMembers(
      group,
      me,
      add: add,
      remove: remove,
      nextAdmin: nextAdmin,
    );
    if (changed) await syncGroups();
    return changed;
  }

  static Future<bool> _updateMembers(
    Map<String, dynamic> group,
    String me, {
    String? add,
    String? remove,
    String? nextAdmin,
  }) async {
    final id = group['id'] as String;
    final version = group['key_version'] as int;
    if (me != StorageService.historyOwner ||
        group['rotation_supported'] != true) {
      return false;
    }
    final leaving = remove == me;
    final renewal = add == null && remove == null && nextAdmin == null;
    final recovering = renewal && group['recover_device'] == true;
    final members = (group['members'] as List).whereType<Map>();
    if (!leaving &&
        !recovering &&
        !(renewal && needsRenewal(group, me)) &&
        !members.any((m) => m['id'] == me && m['role'] == 'admin')) {
      return false;
    }
    final recipients = <String, String>{
      for (final m in members)
        m['id'] as String: m['identity_public_key'] as String,
    };
    if (remove != null && recipients.remove(remove) == null) return false;
    if (leaving &&
        group['created_by'] == me &&
        recipients.isNotEmpty &&
        !recipients.containsKey(nextAdmin)) {
      return false;
    }
    if (add != null) {
      if (recipients.containsKey(add)) return true;
      final profile = await ApiService.get('/users/$add');
      if (profile.statusCode != 200) return false;
      recipients[add] =
          jsonDecode(profile.body)['identity_public_key'] as String;
    }
    final wrapped = <String, String>{};
    if (!leaving) {
      final ownKey = await StorageService.getToken('e2ee_pub_$me');
      if (ownKey == null || ownKey != recipients[me]) return false;
      final fresh = base64Encode(CryptoService.generateMediaKey());
      for (final entry in recipients.entries) {
        wrapped[entry.key] = await CryptoService.encryptMessageFromStorage(
          fresh,
          entry.value,
        );
      }
    }
    final body = {
      'expected_version': version,
      'next_admin_id': ?nextAdmin,
      'encrypted_keys': wrapped,
      if (!leaving) 'recipient_keys': recipients,
      if (recovering) 'recover_device': true,
      if (add != null) 'member_ids': [add],
      if (renewal) 'renew': true,
    };
    if (me != StorageService.historyOwner) return false;
    var result = remove == null
        ? await ApiService.post('/groups/$id/members', body: body)
        : await ApiService.delete('/groups/$id/members/$remove', body: body);
    // Another member may have resumed the group first. Fetch once and
    // install the winning key, without replaying a membership change.
    if (renewal &&
        result.statusCode == 409 &&
        me == StorageService.historyOwner) {
      result = await ApiService.get('/groups/$id');
    }
    if (result.statusCode != 200 || me != StorageService.historyOwner) {
      return false;
    }
    if (leaving) {
      await StorageService.userPrefsBox.put('grp_paused_$id', true);
    } else {
      final updated = jsonDecode(result.body)['group'] as Map<String, dynamic>;
      await _installKeys(updated);
      if (updated['key_version'] != version + 1 || _getGroupKey(id) == null) {
        return false;
      }
      if (renewal) {
        group
          ..clear()
          ..addAll(updated);
      }
    }
    return true;
  }

  @visibleForTesting
  static bool needsRenewal(Map<String, dynamic> group, String me) {
    if (me.isEmpty ||
        group['rotation_required'] != true ||
        group['rotation_supported'] != true) {
      return false;
    }
    if (group['created_by'] == me) return true;
    final members = group['members'];
    return group['member_renewal'] == true &&
        members is List &&
        members.whereType<Map>().any((m) => m['id'] == me);
  }

  static final _inbox = GroupInboxRefresh(_refreshGroups);

  static Future<void> syncGroups() => _inbox.request();

  static Future<void> _refreshGroups() async {
    final myId = StorageService.historyOwner;
    if (myId.isEmpty) return;
    try {
      final res = await ApiService.get('/groups/');
      if (res.statusCode != 200 || myId != StorageService.historyOwner) return;

      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (body['groups'] is! List) return;
      var rawGroups = body['groups'] as List<dynamic>;

      // Login publishes the new device key asynchronously. Don't distribute
      // anything against a roster fetched before that write completed.
      final localKey = await StorageService.getToken('e2ee_pub_$myId');
      if (myId != StorageService.historyOwner) return;
      final roster = rawGroups.whereType<Map>().expand(
        (group) => (group['members'] as List).whereType<Map>(),
      );
      final me = roster.where((member) => member['id'] == myId).firstOrNull;
      if (me != null &&
          localKey != null &&
          me['identity_public_key'] != localKey &&
          await CryptoService.syncPublicKeyWithBackend(force: true)) {
        if (myId != StorageService.historyOwner) return;
        final retry = await ApiService.get('/groups/');
        if (retry.statusCode != 200 || myId != StorageService.historyOwner) {
          return;
        }
        rawGroups = jsonDecode(retry.body)['groups'] as List;
      }
      if (myId != StorageService.historyOwner) return;

      final syncedList = <Map<String, dynamic>>[];
      final syncedIds = <String>{};

      for (final item in rawGroups) {
        if (item is! Map) return;
        final g = Map<String, dynamic>.from(item);
        final gid = g['id']?.toString() ?? '';
        if (gid.isEmpty) return;
        syncedIds.add(gid);

        await _installKeys(g);
        if (myId != StorageService.historyOwner) return;
        if (g['last_readers'] is List) {
          GroupReceipts(gid, myId, cache: StorageService.userPrefsBox)
            ..restore(g)
            ..dispose();
        }
        // Only act on server-confirmed recovery or a pending departure.
        final recover =
            g['recover_device'] == true &&
            g['rotation_supported'] == true &&
            _getGroupKey(gid) == null;
        if (recover || needsRenewal(g, myId)) {
          try {
            await _updateMembers(g, myId);
          } catch (_) {
            // Stay paused and retry on the next sync.
          }
          if (myId != StorageService.historyOwner) return;
        }

        final membersRaw = g['members'] as List<dynamic>? ?? [];
        final memberNames = <String>[];
        final memberIds = <String>[];
        final memberMeta = <String, Map<String, dynamic>>{};
        for (final m in membersRaw) {
          if (m is Map) {
            final id = m['id']?.toString() ?? '';
            final name = m['name']?.toString() ?? 'Sayso User';
            final avatar = m['avatar_url']?.toString() ?? '';
            if (id.isNotEmpty) {
              memberIds.add(id);
              memberMeta[id] = {
                'name': name,
                'avatar': avatar,
                'role': m['role']?.toString() ?? '',
              };
            }
            if (id != myId && name.isNotEmpty) {
              memberNames.add(name);
            }
          }
        }

        String? preview = 'Group created';
        String? lastId;
        String lastTime =
            g['updated_at']?.toString() ?? DateTime.now().toIso8601String();
        if (g['last_message'] is Map) {
          final lm = Map<String, dynamic>.from(g['last_message'] as Map);
          lastId = lm['id'] as String?;
          preview = _previewForRawPayload(
            gid,
            lm['encrypted_payload']?.toString() ?? '',
          );
          if (lm['created_at'] != null) {
            lastTime = lm['created_at'].toString();
          }
        }

        syncedList.add({
          'id': gid,
          'name': g['name']?.toString() ?? 'Group Chat',
          'membersText': memberNames.isNotEmpty
              ? memberNames.join(', ')
              : memberIds.length == 1
              ? '1 member'
              : '${memberIds.length} members',
          'memberIds': memberIds,
          'memberMeta': memberMeta,
          'createdBy': g['created_by']?.toString() ?? '',
          'avatarUrl': g['avatar_url']?.toString() ?? '',
          'lastMessageId': ?lastId,
          'lastMessageText': preview ?? '',
          if (preview == null &&
              StorageService.historyRepository.count(myId, 'group', gid) == 0)
            'membershipOnly': true,
          'lastMessageTime': lastTime,
          'unreadCount': (g['unread_count'] as num?)?.toInt() ?? 0,
          'synced': true,
        });
      }

      // Preserve unsynced local-only groups cleanly alongside server groups
      final existing = List<dynamic>.from(
        StorageService.userPrefsBox.get('local_groups') ?? const [],
      );
      for (final item in existing) {
        if (item is Map &&
            item['synced'] == true &&
            !syncedIds.contains(item['id'])) {
          final removedId = item['id'];
          await StorageService.userPrefsBox.put('grp_paused_$removedId', true);
          if (myId != StorageService.historyOwner) return;
        }
        if (item is Map && item['synced'] != true) {
          final id = item['id']?.toString() ?? '';
          if (id.isNotEmpty && !syncedIds.contains(id)) {
            syncedList.add(Map<String, dynamic>.from(item));
          }
        }
      }

      await StorageService.userPrefsBox.put('local_groups', syncedList);
    } catch (e) {
      debugPrint('⚠️ syncGroups skipped: $e');
    }
  }

  static Future<Map<String, dynamic>> createServerGroup({
    required String name,
    required List<SaysoContact> chosen,
    GroupKeyPreparation? preparation,
  }) async {
    final myId =
        StorageService.getCachedToken('user_id') ??
        await StorageService.getToken('user_id') ??
        '';
    name = name.trim();
    if (name.isEmpty ||
        chosen.isEmpty ||
        myId.isEmpty ||
        myId != StorageService.historyOwner) {
      throw StateError('Missing group name, members or account');
    }
    final keys = preparation ?? GroupKeyPreparation(myId);
    if (keys.owner != myId || !keys.current) {
      throw StateError('Account changed');
    }
    final membersText = chosen.map((c) => c.name).join(', ');
    final memberIds = chosen.map((c) => c.id).toSet().toList();
    final myPubKey = await StorageService.getToken('e2ee_pub_$myId');
    if (!keys.current || myPubKey == null || myPubKey.isEmpty) {
      throw StateError('Missing creator key');
    }
    late String groupKeyB64;
    late final String groupId;
    for (var attempt = 0; ; attempt++) {
      final members = await keys.resolve(chosen, refresh: attempt > 0);
      final recipients = {myId: myPubKey, ...members};
      groupKeyB64 = base64Encode(CryptoService.generateMediaKey());
      final encryptedKeys = <String, String>{};
      for (final member in recipients.entries) {
        if (!keys.current) throw StateError('Account changed');
        encryptedKeys[member.key] =
            await CryptoService.encryptMessageFromStorage(
              groupKeyB64,
              member.value,
            );
      }
      if (!keys.current) throw StateError('Account changed');
      final res = await ApiService.post(
        '/groups/?compact=1',
        body: {
          'name': name,
          'member_ids': memberIds,
          'encrypted_keys': encryptedKeys,
          'recipient_keys': recipients,
        },
      );
      // A committed group still needs its key if the picker closed in flight.
      if (!keys.sameSession) throw StateError('Account changed');
      // A 409 rejects stale keys before insertion. Refresh and retry once.
      if (res.statusCode == 409 && attempt == 0 && keys.current) continue;
      if (res.statusCode != 201 && res.statusCode != 200) {
        throw StateError('Group creation rejected');
      }
      groupId = jsonDecode(res.body)['group']['id'] as String;
      break;
    }
    if (groupId.isEmpty) throw StateError('Missing group ID');

    final entry = <String, dynamic>{
      'id': groupId,
      'name': name,
      'membersText': membersText,
      'memberIds': [myId, ...memberIds],
      'createdBy': myId,
      'memberMeta': {
        myId: {'name': 'You', 'role': 'admin'},
        for (final c in chosen)
          c.id: {'name': c.name, 'avatar': c.avatarUrl, 'role': 'member'},
      },
      'avatarUrl': '',
      'lastMessageText': 'Group created',
      'lastMessageTime': DateTime.now().toIso8601String(),
      'unreadCount': 0,
      'synced': true,
    };

    final groups = List<dynamic>.from(
      StorageService.userPrefsBox.get('local_groups') ?? const [],
    );
    groups.removeWhere((g) => g is Map && g['id'] == groupId);
    groups.insert(0, entry);
    await StorageService.userPrefsBox.putAll({
      'grp_key_$groupId': groupKeyB64,
      'local_groups': groups,
    });
    return entry;
  }

  static Map<String, dynamic> decodeGroupRow(
    String groupId,
    Map<String, dynamic> m,
    String myId,
    Map<String, Map<String, dynamic>> memberMeta,
    Map<String, String> reactionsByMsg, {
    String? stagedText,
  }) {
    final id = m['id']?.toString() ?? '';
    final senderId = m['sender_id']?.toString() ?? '';
    final isMe = myId.isNotEmpty && senderId == myId;
    final createdStr = m['created_at']?.toString();
    final dt =
        (createdStr != null ? DateTime.tryParse(createdStr) : null)
            ?.toLocal() ??
        DateTime.now();

    final rawPayload = m['encrypted_payload']?.toString() ?? '';
    final status = m['status']?.toString() ?? 'sent';
    final decrypted = status == 'deleted' || rawPayload == '[deleted]'
        ? '[deleted]'
        : stagedText ?? decryptEnvelope(groupId, rawPayload);

    String text = decrypted;
    String? replyId;
    String? replySender;
    String? replyText;
    String? mediaJson;
    bool isVoice = false;
    String? voiceDuration;
    bool hasPhotos = false;
    List<String> photoUrls = const [];

    if (decrypted != '[deleted]') {
      try {
        final envelope = jsonDecode(decrypted);
        if (envelope is Map) {
          replyId = envelope['replyToId']?.toString();
          replySender = envelope['replyToSender']?.toString();
          replyText = envelope['replyToText']?.toString();
          if (envelope['sayso_type'] == 'media') {
            mediaJson = decrypted;
            final mt = envelope['media_type']?.toString();
            if (mt == 'audio') {
              isVoice = true;
              final ms = (envelope['duration_ms'] as num?)?.toInt() ?? 0;
              final sec = (ms / 1000).round().clamp(1, 35999);
              voiceDuration = voiceTime(sec);
              text = '';
            } else if (mt == 'image') {
              hasPhotos = true;
              final u = envelope['url']?.toString() ?? '';
              if (u.isNotEmpty) photoUrls = [u];
              text = '';
            } else {
              text = '';
            }
          } else if (envelope['text'] != null) {
            text = envelope['text'].toString();
          }
        }
      } catch (_) {}
    }

    final meta = memberMeta[senderId];
    return {
      'id': id,
      'clientId': m['client_id']?.toString(),
      'senderId': senderId,
      'senderName': isMe ? 'You' : (meta?['name']?.toString() ?? 'Member'),
      'senderAvatar': meta?['avatar']?.toString() ?? '',
      'text': decrypted == '[deleted]' ? 'This message was deleted' : text,
      'timestamp': messageTime(dt),
      'timestampMs': dt.millisecondsSinceEpoch,
      'isMe': isMe,
      if (status == 'delivered') 'status': 'delivered',
      'isDeleted': decrypted == '[deleted]',
      if (decrypted == '[Encrypted group message]') 'missingKey': true,
      'hasPhotos': hasPhotos,
      'photoUrls': photoUrls,
      'singleReaction': reactionsByMsg[id],
      'replyToId': replyId,
      'replyToSender': replySender,
      'replyToText': replyText,
      'isVoiceNote': isVoice,
      'voiceDuration': voiceDuration,
      'mediaJson': ?mediaJson,
    };
  }

  // The inbox and an open group receive the same socket event. Share the
  // write until it finishes. History remains the authority on later retries.
  static final _incoming =
      <(String, String, String), Future<Map<String, dynamic>?>>{};

  static Future<Map<String, dynamic>?>? pendingIncoming(
    String group,
    String id,
  ) => _incoming[(StorageService.historyOwner, group, id)];

  static Future<Map<String, dynamic>?> storeIncoming(
    String groupId,
    Map<String, dynamic> event, {
    String? stagedText,
  }) {
    final owner = StorageService.historyOwner;
    final id = event['id']?.toString() ?? '';
    final sender = event['sender_id']?.toString() ?? '';
    if (owner.isEmpty ||
        id.isEmpty ||
        sender.isEmpty ||
        event['receiver_id'] != groupId) {
      return Future.value(null);
    }
    final key = (owner, groupId, id);
    return _incoming.putIfAbsent(
      key,
      () => _saveIncoming(owner, groupId, sender, event, stagedText)
          .whenComplete(() {
            _incoming.remove(key);
          }),
    );
  }

  static Future<Map<String, dynamic>?> _saveIncoming(
    String owner,
    String groupId,
    String sender,
    Map<String, dynamic> event,
    String? stagedText,
  ) async {
    if (sender == owner) return null;
    Map<String, dynamic> decode() => decodeGroupRow(
      groupId,
      event,
      owner,
      {
        sender: {
          'name': event['sender_name'],
          'avatar': event['sender_avatar'],
        },
      },
      {},
      stagedText: stagedText,
    );
    var row = decode();
    if (row['missingKey'] == true) {
      // The first message can arrive before the group update finishes.
      await syncGroups();
      if (owner != StorageService.historyOwner) return null;
      row = decode();
      if (row['missingKey'] == true) return row;
    }
    final added = await StorageService.historyRepository.upsertBatch(
      owner,
      'group',
      groupId,
      [row],
      insertOnly: true,
    );
    if (owner != StorageService.historyOwner) return null;
    _ackSaved(owner, groupId, [row]);
    if (added == 0) return null;
    SettingsSyncService.setChatHidden(groupId, false);
    _updateInbox(
      groupId,
      row['id'] as String,
      incoming: row,
      createdAt: event['created_at']?.toString(),
    );
    return row;
  }

  static void showNotificationReply(String group, Map<String, dynamic> row) {
    if (row['senderId'] != StorageService.historyOwner) return;
    _updateInbox(group, row['id'] as String, incoming: row);
  }

  // Only a newly persisted post increments the badge. A delayed successful
  // read for an older post must never clear a newer arrival.
  static void _updateInbox(
    String groupId,
    String id, {
    Map<String, dynamic>? incoming,
    String? createdAt,
  }) {
    final box = StorageService.userPrefsBox;
    final groups = List<dynamic>.from(box.get('local_groups') ?? const []);
    final index = groups.indexWhere((g) => g is Map && g['id'] == groupId);
    if (index == -1 || box.get('grp_paused_$groupId') == true) {
      unawaited(syncGroups());
      return;
    }
    _inbox.afterBurst();
    final group = Map<String, dynamic>.from(groups[index] as Map);
    final lastId = group['lastMessageId'];
    if (incoming == null) {
      if (lastId != id || group['unreadCount'] == 0) return;
      group['unreadCount'] = 0;
    } else {
      if (lastId == id) return;
      final last = DateTime.tryParse(
        group['lastMessageTime']?.toString() ?? '',
      );
      final time =
          DateTime.tryParse(createdAt ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(incoming['timestampMs'] as int);
      if (lastId != null && last != null && time.isBefore(last)) return;
      group['lastMessageId'] = id;
      group['lastMessageTime'] = time.toIso8601String();
      group['lastMessageText'] = incoming['mediaJson'] is String
          ? _previewText(incoming['mediaJson'])
          : incoming['text'];
      final count = group.remove('membershipOnly') == true
          ? 0
          : (group['unreadCount'] as int? ?? 0);
      group['unreadCount'] = incoming['isMe'] == true
          ? 0
          : incoming['isDeleted'] == true
          ? count
          : count + 1;
    }
    groups[index] = group;
    unawaited(
      box.put('local_groups', groups).catchError((Object _) {
        debugPrint('Group preview update failed. Waiting for inbox refresh.');
      }),
    );
  }

  // A push or a failed decrypt isn't delivery. Only acknowledge committed rows.
  static void _ackSaved(
    String owner,
    String group,
    List<Map<String, dynamic>> rows,
  ) {
    if (owner != StorageService.historyOwner) return;
    final history = StorageService.historyRepository;
    WebSocketService.sendDeliveryAck(group, [
      for (final row in rows)
        if (row['isMe'] == false &&
            row['missingKey'] != true &&
            row['isDeleted'] != true &&
            row['status'] != 'delivered' &&
            history.contains(owner, 'group', group, row['id'] as String))
          row['id'] as String,
    ]);
  }

  // Only catch up groups with missed posts. This never advances the read marker.
  static Future<void> catchUpInbox() async {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty) return;
    await syncGroups();
    if (owner != StorageService.historyOwner) return;
    final groups = StorageService.userPrefsBox.get('local_groups');
    if (groups is! List) return;
    for (final group in groups.whereType<Map>()) {
      if (owner != StorageService.historyOwner ||
          !WebSocketService.isConnected) {
        return;
      }
      if ((group['unreadCount'] as int? ?? 0) > 0) {
        await fetchGroupHistory(group['id'] as String, owner);
      }
    }
  }

  // History is returned oldest-first within each page. Start at the newest
  // page and keep walking back until we reach the previous read boundary.
  // A failed page leaves the watermark untouched, so retry can safely repeat.
  static Future<String?> fetchGroupHistory(String groupId, String owner) async {
    if (!groupId.startsWith('group_') || owner.isEmpty) return null;
    try {
      final memberMeta = <String, Map<String, dynamic>>{};
      final groups = StorageService.userPrefsBox.get('local_groups') as List?;
      for (final group in groups ?? const []) {
        if (group is Map &&
            group['id'] == groupId &&
            group['memberMeta'] is Map) {
          (group['memberMeta'] as Map).forEach((key, value) {
            if (value is Map) {
              memberMeta[key.toString()] = Map<String, dynamic>.from(value);
            }
          });
        }
      }
      return await replayGroupHistory(
        groupId,
        owner,
        memberMeta,
        refreshKeys: () async {
          if (StorageService.historyOwner != owner) {
            throw StateError('Owner changed');
          }
          await syncGroups();
          if (StorageService.historyOwner != owner) {
            throw StateError('Owner changed');
          }
        },
        fetch: (path) async {
          if (StorageService.historyOwner != owner) {
            throw StateError('Owner changed');
          }
          final res = await ApiService.get(path);
          if (res.statusCode != 200 || StorageService.historyOwner != owner) {
            throw StateError('Group history unavailable');
          }
          return jsonDecode(res.body) as Map<String, dynamic>;
        },
        save: (rows) async {
          await StorageService.historyRepository.upsertBatch(
            owner,
            'group',
            groupId,
            rows,
            insertOnly: true,
          );
          _ackSaved(owner, groupId, rows);
        },
      );
    } catch (_) {
      debugPrint('Group history incomplete. Will retry on reconnect.');
      return null;
    }
  }

  @visibleForTesting
  static Future<String?> replayGroupHistory(
    String groupId,
    String owner,
    Map<String, Map<String, dynamic>> memberMeta, {
    required Future<Map<String, dynamic>> Function(String path) fetch,
    required Future<void> Function(List<Map<String, dynamic>> rows) save,
    Future<void> Function()? refreshKeys,
  }) async {
    String? newestId;
    var hasGap = false;
    DateTime? lastRead;
    (DateTime, String)? before;
    while (true) {
      final path = Uri(
        path: '/messages/$groupId',
        queryParameters: {
          'limit': '50',
          if (before != null) ...{
            'before': before.$1.toUtc().toIso8601String(),
            'before_id': before.$2,
          },
        },
      );
      final data = await fetch(path.toString());
      final raw = data['messages'] as List;
      if (raw.isEmpty) return null;
      lastRead ??= DateTime.parse(data['last_read_at'] as String);
      final reactions = <String, String>{};
      for (final r in data['reactions'] as List? ?? const []) {
        if (r is Map && r['emoji']?.toString().isNotEmpty == true) {
          reactions[r['message_id'].toString()] = r['emoji'].toString();
        }
      }
      final rows = <Map<String, dynamic>>[];
      for (final item in raw) {
        final m = item as Map<String, dynamic>;
        if (m['receiver_id'] != groupId ||
            (m['id'] as String).isEmpty ||
            (m['sender_id'] as String).isEmpty) {
          return null;
        }
        var row = decodeGroupRow(groupId, m, owner, memberMeta, reactions);
        // A history page can beat the membership refresh after reconnect.
        // Retry locally once per replay, even when several rows lack a key.
        if (row['missingKey'] == true &&
            refreshKeys != null &&
            DateTime.parse(m['created_at'] as String).isAfter(lastRead)) {
          await refreshKeys();
          refreshKeys = null;
          row = decodeGroupRow(groupId, m, owner, memberMeta, reactions);
        }
        if (row['missingKey'] == true) {
          if (DateTime.parse(m['created_at'] as String).isAfter(lastRead)) {
            hasGap = true;
          }
          continue;
        }
        rows.add(row);
      }
      final oldest = DateTime.parse(raw.first['created_at'] as String);
      final firstId = raw.first['id'] as String;
      if (before != null &&
          (oldest.isAfter(before.$1) ||
              oldest.isAtSameMomentAs(before.$1) &&
                  firstId.compareTo(before.$2) >= 0)) {
        return null;
      }
      if (rows.isNotEmpty) await save(rows);
      newestId ??= raw.last['id'] as String;
      if (data['has_more'] == false || !oldest.isAfter(lastRead)) {
        return hasGap ? null : newestId;
      }
      if (data['has_more'] != true) return null;
      before = (oldest, firstId);
    }
  }

  static Future<bool> markGroupRead(
    String groupId,
    String owner,
    String messageId,
  ) async {
    if (!groupId.startsWith('group_') ||
        owner.isEmpty ||
        owner != StorageService.historyOwner) {
      return false;
    }
    try {
      final response = await ApiService.post(
        '/groups/$groupId/read',
        body: {'last_message_id': messageId},
      );
      if (response.statusCode != 200 || owner != StorageService.historyOwner) {
        return false;
      }
      _updateInbox(groupId, messageId);
      return true;
    } catch (_) {
      debugPrint('Group read not confirmed');
      return false;
    }
  }
}
