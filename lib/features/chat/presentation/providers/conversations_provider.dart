import 'dart:async';
import 'groups_provider.dart';
import 'dart:convert';
import 'dart:isolate';
import '../../../contacts/peer_profile.dart';
import 'dart:ui' show IsolateNameServer;
import '../../../../services/notification/background_delivery.dart';
import '../../../../models/group_confirmation.dart';
import '../../../../services/api/settings_sync_service.dart';
import '../../../../services/storage/message_outbox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/api/api_service.dart';
import '../../../../services/api/websocket_service.dart';
import '../../../../services/crypto/crypto_service.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../contacts/domain/contact_model.dart';

String formatMessagePreview(String rawText, {bool isMe = false}) {
  final trimmed = rawText.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed == '[deleted]') return 'This message was deleted';

  // Normalize any legacy emoji-prefixed cached previews into clean text
  if (trimmed.startsWith('📷')) {
    final rest = trimmed.substring(2).trim();
    if (rest.isEmpty || rest == 'Photo') {
      return isMe ? 'You sent a photo' : 'Sent a photo';
    }
    return isMe ? 'You sent a photo: $rest' : 'Sent a photo: $rest';
  }
  if (trimmed.startsWith('🎤')) {
    return isMe ? 'You sent a voice message' : 'Sent a voice message';
  }
  if (trimmed.startsWith('📄')) {
    return isMe ? 'You sent a file' : 'Sent a file';
  }
  if (trimmed.startsWith('📍')) {
    return isMe ? 'You shared a location' : 'Shared a location';
  }
  if (trimmed.startsWith('📊')) {
    return isMe ? 'You created a poll' : 'Created a poll';
  }

  if (!trimmed.startsWith('{')) return rawText;
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) return rawText;
    final saysoType = decoded['sayso_type']?.toString();
    if (saysoType == 'reply') {
      final inner = decoded['text']?.toString() ?? '';
      return formatMessagePreview(inner, isMe: isMe);
    }
    if (saysoType == 'media') {
      final mediaType = decoded['media_type']?.toString();
      switch (mediaType) {
        case 'image':
          final caption = decoded['caption']?.toString().trim();
          if (caption != null && caption.isNotEmpty) {
            return isMe
                ? 'You sent a photo: $caption'
                : 'Sent a photo: $caption';
          }
          return isMe ? 'You sent a photo' : 'Sent a photo';
        case 'video':
          return isMe ? 'You sent a video' : 'Sent a video';
        case 'audio':
          return isMe ? 'You sent a voice message' : 'Sent a voice message';
        case 'file':
          final fname = (decoded['file_name']?.toString() ?? '').toLowerCase();
          if (fname.endsWith('.mp4') ||
              fname.endsWith('.mov') ||
              fname.endsWith('.mkv') ||
              fname.endsWith('.webm') ||
              fname.endsWith('.m4v') ||
              fname.endsWith('.3gp')) {
            return isMe ? 'You sent a video' : 'Sent a video';
          }
          if (fname.endsWith('.heic') ||
              fname.endsWith('.heif') ||
              fname.endsWith('.jpg') ||
              fname.endsWith('.jpeg') ||
              fname.endsWith('.png') ||
              fname.endsWith('.webp')) {
            return isMe ? 'You sent a photo' : 'Sent a photo';
          }
          return isMe ? 'You sent a file' : 'Sent a file';
        case 'location':
          return isMe ? 'You shared a location' : 'Shared a location';
        case 'poll':
          return isMe ? 'You created a poll' : 'Created a poll';
        case 'poll_vote':
          return isMe ? 'You voted in a poll' : 'Voted in a poll';
      }
    }
  } catch (_) {}
  return rawText;
}

String _mergeMediaBatchPreview(
  Conversation? existing,
  String nextPreview,
  DateTime nextTime, {
  required bool isMe,
}) {
  if (existing == null || existing.isLastMessageMe != isMe) return nextPreview;
  if (nextTime.difference(existing.lastMessageTime).inSeconds.abs() > 25) {
    return nextPreview;
  }

  final prefix = isMe ? 'You sent ' : 'Sent ';
  String? kindOf(String s) {
    if (s == '${prefix}a photo') return 'photo';
    if (s == '${prefix}a video') return 'video';
    if (RegExp('^$prefix(\\d+) photos\$').hasMatch(s)) return 'photo';
    if (RegExp('^$prefix(\\d+) videos\$').hasMatch(s)) return 'video';
    if (RegExp('^$prefix(\\d+) media\$').hasMatch(s)) return 'media';
    return null;
  }

  int countOf(String s) {
    if (s == '${prefix}a photo' || s == '${prefix}a video') return 1;
    final m = RegExp('^$prefix(\\d+) (?:photos|videos|media)\$').firstMatch(s);
    return m != null ? (int.tryParse(m.group(1)!) ?? 1) : 0;
  }

  final prevKind = kindOf(existing.lastMessageText);
  final newKind = kindOf(nextPreview);
  if (prevKind == null || newKind == null) return nextPreview;

  final total = countOf(existing.lastMessageText) + countOf(nextPreview);
  if (total <= 1) return nextPreview;
  if (prevKind == 'photo' && newKind == 'photo') {
    return '$prefix$total photos';
  }
  if (prevKind == 'video' && newKind == 'video') {
    return '$prefix$total videos';
  }
  return '$prefix$total media';
}

class Conversation {
  final SaysoContact peer;
  final String lastMessageText;
  final String? lastMessageId;
  final DateTime lastMessageTime;
  final int unreadCount;
  final bool isLastMessageMe;
  final bool isLastMessageRead;

  Conversation({
    required this.peer,
    required this.lastMessageText,
    this.lastMessageId,
    required this.lastMessageTime,
    this.unreadCount = 0,
    this.isLastMessageMe = false,
    this.isLastMessageRead = false,
  });

  Conversation copyWith({
    SaysoContact? peer,
    String? lastMessageText,
    String? lastMessageId,
    DateTime? lastMessageTime,
    int? unreadCount,
    bool? isLastMessageMe,
    bool? isLastMessageRead,
  }) {
    return Conversation(
      peer: peer ?? this.peer,
      lastMessageText: lastMessageText ?? this.lastMessageText,
      lastMessageId: lastMessageId ?? this.lastMessageId,
      lastMessageTime: lastMessageTime ?? this.lastMessageTime,
      unreadCount: unreadCount ?? this.unreadCount,
      isLastMessageMe: isLastMessageMe ?? this.isLastMessageMe,
      isLastMessageRead: isLastMessageRead ?? this.isLastMessageRead,
    );
  }

  Map<String, dynamic> toMap() => {
    'peer': peer.toJson(),
    'last_message_text': lastMessageText,
    'last_message_id': lastMessageId,
    'last_message_time': lastMessageTime.toIso8601String(),
    'unread_count': unreadCount,
    'is_last_message_me': isLastMessageMe,
    'is_last_message_read': isLastMessageRead,
  };

  factory Conversation.fromMap(Map<dynamic, dynamic> map) => Conversation(
    peer: SaysoContact.fromJson(Map<String, dynamic>.from(map['peer'] as Map)),
    lastMessageId: map['last_message_id']?.toString(),
    lastMessageText: map['last_message_text']?.toString() ?? '',
    lastMessageTime: map['last_message_time'] != null
        ? (DateTime.tryParse(map['last_message_time'].toString())?.toLocal() ??
              DateTime.now())
        : DateTime.now(),
    unreadCount: (map['unread_count'] as num?)?.toInt() ?? 0,
    isLastMessageMe: map['is_last_message_me'] == true,
    isLastMessageRead: map['is_last_message_read'] == true,
  );
}

final conversationsProvider =
    NotifierProvider<ConversationsNotifier, List<Conversation>>(
      () => ConversationsNotifier(),
    );

class TypingUsersNotifier extends Notifier<Map<String, bool>> {
  final _timeouts = <(String, String), Timer>{};

  @override
  Map<String, bool> build() {
    ref.onDispose(() {
      for (final timer in _timeouts.values) {
        timer.cancel();
      }
      _timeouts.clear();
    });
    return {};
  }

  void setTyping(String userId, bool isTyping, {String? groupId}) {
    final chatId = groupId ?? userId;
    final key = (chatId, userId);
    final previous = _timeouts.remove(key);
    previous?.cancel();
    if (!isTyping) {
      if (previous == null) return;
      // A message or stop from one member must not hide the other typists.
      if (groupId != null && _timeouts.keys.any((k) => k.$1 == chatId)) return;
      state = {...state}..remove(chatId);
      return;
    }
    // Allow a missed refresh, but never leave the indicator stuck on disconnect.
    _timeouts[key] = Timer(
      const Duration(seconds: 7),
      () => setTyping(userId, false, groupId: groupId),
    );
    if (!state.containsKey(chatId)) state = {...state, chatId: true};
  }
}

final typingUsersProvider =
    NotifierProvider<TypingUsersNotifier, Map<String, bool>>(
      () => TypingUsersNotifier(),
    );

/// Merge one server page without undoing messages, reads or removals that
/// arrived over the socket while the refresh was in flight.
List<Conversation> mergeInboxPage({
  required List<Conversation> current,
  required Map<String, Conversation> original,
  required List<Conversation> page,
  required bool Function(Conversation) keep,
}) {
  final rows = {for (final c in current) c.peer.id: c};
  for (final incoming in page) {
    final id = incoming.peer.id;
    final local = rows[id];
    if (!identical(local, original[id])) continue;
    if (local != null &&
        local.lastMessageId != incoming.lastMessageId &&
        local.lastMessageTime.isAfter(incoming.lastMessageTime)) {
      continue;
    }
    rows[id] = incoming;
  }
  return rows.values
      .where((c) => !identical(c, original[c.peer.id]) || keep(c))
      .toList()
    ..sort((a, b) => b.lastMessageTime.compareTo(a.lastMessageTime));
}

class ConversationsNotifier extends Notifier<List<Conversation>> {
  ConversationsNotifier({BackgroundDelivery? delivery})
    : _delivery = delivery ?? BackgroundDelivery();

  final BackgroundDelivery _delivery;
  String _myId = '';
  SaysoContact? Function()? _activeContact;
  String? get _activeChatPeerId => _activeContact?.call()?.id;

  void Function(Map<String, dynamic>, SaysoContact)? _onImported;
  void Function(String)? _onKeyChanged;
  void setActiveChat(
    SaysoContact? Function()? contact, {
    void Function(Map<String, dynamic>, SaysoContact)? onImported,
    void Function(String)? onKeyChanged,
  }) {
    _onKeyChanged = onKeyChanged;
    _activeContact = contact;
    _onImported = onImported;
  }

  Future<void> _imports = Future.value();

  Future<void> importNotifications() => _importPushes();

  SaysoContact? notificationPeer(String id) =>
      state.where((chat) => chat.peer.id == id).firstOrNull?.peer;

  void showNotificationReply(
    SaysoContact peer,
    Map<String, dynamic> row,
    DateTime time,
  ) {
    if (!ref.mounted || row['sender_id'] != StorageService.historyOwner) return;
    if (_activeChatPeerId == peer.id) _onImported?.call(row, peer);
    onMessageSent(
      peer,
      row['text'] as String,
      time,
      messageId: row['id'] as String,
    );
  }

  Future<void> _importPushes() {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty) return Future.value();
    return _imports = _imports
        .then((_) async {
          if (!ref.mounted || owner != StorageService.historyOwner) return;
          await _delivery.drain(owner, (event) async {
            if (!ref.mounted || owner != StorageService.historyOwner) {
              return false;
            }
            final peer = event['sender_id'] as String;
            final id = event['id'] as String;
            final receiver = event['receiver_id'] as String;
            if (receiver.startsWith('group_')) {
              final repo = StorageService.historyRepository;
              if (repo.blocked(
                owner,
                'group',
                receiver,
                id,
                timestamp: DateTime.parse(
                  event['created_at'],
                ).millisecondsSinceEpoch,
              )) {
                return true;
              }
              await GroupsService.storeIncoming(
                receiver,
                event,
                stagedText: event['text'] as String,
              );
              return owner == StorageService.historyOwner &&
                  repo.contains(owner, 'group', receiver, id);
            }
            await _storeEvent({
              ...event,
              'type': 'message',
            }, stagedText: event['text'] as String);
            if (!ref.mounted || owner != StorageService.historyOwner) {
              return false;
            }
            final repo = StorageService.historyRepository;
            if (repo.blocked(
              owner,
              'direct',
              peer,
              id,
              timestamp: DateTime.parse(
                event['created_at'],
              ).millisecondsSinceEpoch,
            )) {
              return true;
            }
            final row = await repo.find(owner, 'direct', peer, id);
            return row != null && row['encrypted_payload'] == null;
          });
        })
        .catchError((Object _) {
          // Retain the encrypted handoff on an interrupted import.
        });
  }

  @override
  List<Conversation> build() {
    // 1. Immediately read cached conversations from Hive for instant 0ms offline display
    final cached = _loadCachedConversations();

    // 2. Connect WebSocket and register global listener for real-time background messages
    final port = ReceivePort();
    final registered = IsolateNameServer.registerPortWithName(
      port.sendPort,
      BackgroundDelivery.portName,
    );
    port.listen((owner) {
      if (owner == StorageService.historyOwner) _importPushes();
    });
    _initGlobalWebSocket();
    ref.onDispose(() {
      _previewTimer?.cancel();
      _previewTimer = null;
      _pendingPreview = null;
      if (registered) {
        IsolateNameServer.removePortNameMapping(BackgroundDelivery.portName);
      }
      port.close();
      WebSocketService.removeListener(handleSocketEvent);
      WebSocketService.removeReconnectCallback(_onWsReconnect);
    });

    // 3. Fetch latest from server
    _fetchFromServer();

    return cached;
  }

  List<Conversation> _loadCachedConversations() {
    try {
      final raw =
          StorageService.userPrefsBox.get('conversations') as List<dynamic>?;
      if (raw != null && raw.isNotEmpty) {
        final owner = StorageService.historyOwner;
        if (owner.isEmpty) return [];
        return raw
            .map((e) => Conversation.fromMap(e as Map))
            .where((c) => hasLocalChat(owner, c.peer.id))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static bool hasLocalChat(String owner, String peer) =>
      owner.isNotEmpty &&
      peer.isNotEmpty &&
      StorageService.historyRepository.count(owner, 'direct', peer) > 0;

  void _onWsReconnect() {
    _fetchFromServer();
  }

  void _initGlobalWebSocket() async {
    _myId = StorageService.historyOwner;
    if (_myId.isEmpty) {
      _myId = await StorageService.getToken('user_id') ?? '';
    }
    if (!ref.mounted || _myId != StorageService.historyOwner) return;
    WebSocketService.addListener(handleSocketEvent);
    WebSocketService.addReconnectCallback(_onWsReconnect);
    WebSocketService.connect();
  }

  Future<void>? _inboxRefresh;

  // A replay burst for a new contact needs one profile lookup.
  Future<void> _fetchFromServer() => _inboxRefresh ??= _refreshInbox()
      .whenComplete(() => _inboxRefresh = null);

  Future<void> _refreshInbox() async {
    final owner = await StorageService.getToken('user_id') ?? '';
    if (!ref.mounted || owner.isEmpty || owner != StorageService.historyOwner) {
      return;
    }
    _myId = owner;
    await _importPushes();
    if (!ref.mounted || owner != StorageService.historyOwner) return;
    try {
      final original = {for (final c in state) c.peer.id: c};
      final seenPeers = <String>{};
      var offset = 0;
      while (ref.mounted && owner == StorageService.historyOwner) {
        final response = await ApiService.get(
          offset == 0 ? '/conversations' : '/conversations?offset=$offset',
        );
        if (!ref.mounted ||
            owner != StorageService.historyOwner ||
            response.statusCode != 200) {
          return;
        }
        final data = jsonDecode(response.body);
        final rawList = data['conversations'] as List;
        final more = data['has_more'] == true;
        if (more && rawList.isEmpty) return;
        offset += rawList.length;
        final contacts = <String, dynamic>{};
        final parsed = <Conversation>[];
        final repo = StorageService.historyRepository;
        for (final item in rawList) {
          if (!ref.mounted || owner != StorageService.historyOwner) return;
          final peerMap = item['peer'] as Map<String, dynamic>?;
          if (peerMap == null) continue;
          final peer = SaysoContact.fromJson(peerMap);
          if (peer.id.isEmpty || !seenPeers.add(peer.id)) continue;
          final last = item['last_message'] as Map<String, dynamic>?;
          final id = last?['id']?.toString() ?? '';
          final status = last?['status']?.toString();
          final cached = original[peer.id];

          // Only a real pending delivery may create history on this install.
          // An old server summary is neither a contact nor a local message.
          if (last != null &&
              id.isNotEmpty &&
              status == 'sent' &&
              last['sender_id'] == peer.id &&
              last['receiver_id'] == owner &&
              (last['encrypted_payload']?.toString().isNotEmpty ?? false) &&
              !repo.contains(owner, 'direct', peer.id, id)) {
            await _storeEvent({...last, 'type': 'message'}, knownPeer: peer);
            if (!ref.mounted || owner != StorageService.historyOwner) return;
          }
          if (!hasLocalChat(owner, peer.id)) continue;
          final mine = last?['sender_id'] == owner;
          if (mine &&
              (status == 'read' || status == 'delivered') &&
              repo.contains(owner, 'direct', peer.id, id)) {
            await repo.updateStatuses(owner, peer.id, {id}, status!);
          }
          final unread = (item['unread_count'] as num?)?.toInt() ?? 0;
          final count = repo.count(owner, 'direct', peer.id);
          // The server cannot see private reads. Only a new local message
          // should increase the badge, even if receipts are later enabled.
          int badgeFor(String? localId, {required bool isMe}) {
            if (_activeChatPeerId == peer.id || isMe) return 0;
            if (cached != null &&
                localId != null &&
                localId.isNotEmpty &&
                cached.lastMessageId == localId) {
              final limit = status == 'deleted'
                  ? unread.clamp(0, count)
                  : count;
              return cached.unreadCount.clamp(0, limit);
            }
            return unread.clamp(0, count);
          }

          if (cached != null &&
              cached.lastMessageId == id &&
              cached.lastMessageText.isNotEmpty &&
              status != 'deleted' &&
              repo.contains(owner, 'direct', peer.id, id)) {
            parsed.add(
              cached.copyWith(
                peer: peer,
                unreadCount: badgeFor(id, isMe: cached.isLastMessageMe),
                isLastMessageRead:
                    cached.isLastMessageRead || (mine && status == 'read'),
              ),
            );
          } else {
            final rows = await repo.loadLatest(
              owner,
              'direct',
              peer.id,
              limit: 1,
            );
            if (rows.isEmpty || rows.last['encrypted_payload'] != null) {
              continue;
            }
            final row = rows.last;
            final isMe = row['is_me'] == true;
            final same = row['id'] == id;
            parsed.add(
              Conversation(
                peer: peer,
                lastMessageText: same && status == 'deleted'
                    ? 'This message was deleted'
                    : formatMessagePreview(
                        row['text']?.toString() ?? '',
                        isMe: isMe,
                      ),
                lastMessageId: row['id']?.toString(),
                lastMessageTime:
                    DateTime.tryParse(
                      row['timestamp']?.toString() ?? '',
                    )?.toLocal() ??
                    DateTime.fromMillisecondsSinceEpoch(0),
                unreadCount: badgeFor(row['id']?.toString(), isMe: isMe),
                isLastMessageMe: isMe,
                isLastMessageRead:
                    isMe &&
                    (row['status'] == 'read' || (same && status == 'read')),
              ),
            );
          }
          contacts[peer.id] = peer.toJson();
        }
        if (!ref.mounted || owner != StorageService.historyOwner) return;
        if (contacts.isNotEmpty) {
          await StorageService.contactsBox.putAll(contacts);
        }
        if (!ref.mounted || owner != StorageService.historyOwner) return;

        // Show the newest page immediately. Complete older pages in the
        // background for search, notification taps and offline peer lookup.
        final cutoff = DateTime.now().subtract(const Duration(seconds: 20));
        final merged = mergeInboxPage(
          current: state,
          original: original,
          page: parsed,
          keep: (c) =>
              more ||
              seenPeers.contains(c.peer.id) ||
              c.lastMessageTime.isAfter(cutoff) ||
              StorageService.historyRepository.count(
                    owner,
                    'direct',
                    c.peer.id,
                  ) >
                  0,
        );
        state = merged;
        if (rawList.length == offset || !more) _saveToCache(merged);
        if (!more) return;
      }
    } catch (_) {
      // Offline: keep cached conversations intact
    }
  }

  Future<void> refresh() async {
    await _fetchFromServer();
  }

  Future<void> handleSocketEvent(Map<String, dynamic> data) =>
      _storeEvent(data).catchError((Object _) {
        // A failed write is deliberately left unacknowledged for replay.
      });

  // Only older servers omit the original receiver on reactions and deletes.
  (String, String)? _legacyMessageThread(String owner, String id) {
    final repo = StorageService.historyRepository;
    for (final kind in ['direct', 'group']) {
      for (final thread in repo.threads(owner, kind)) {
        if (repo.contains(owner, kind, thread, id)) return (kind, thread);
      }
    }
    return null;
  }

  Future<void> _storeEvent(
    Map<String, dynamic> data, {
    SaysoContact? knownPeer,
    String? stagedText,
  }) async {
    final type = data['type']?.toString();

    final owner = _myId;
    if (owner.isEmpty || owner != StorageService.historyOwner) return;
    final repo = StorageService.historyRepository;
    final receiver = data['receiver_id']?.toString();
    if (type == 'group_read') {
      // Also catch reads arriving while the sender is outside this chat.
      final group = data['group_id'];
      if (group is String && group.startsWith('group_')) {
        GroupReceipts(group, owner, cache: StorageService.userPrefsBox)
          ..apply(data, const {})
          ..dispose();
      }
      return;
    }
    if (type == 'delete_message' || type == 'reaction') {
      final id = data['message_id']?.toString();
      if (id == null || id.isEmpty) return;
      final target = data.containsKey('receiver_id')
          ? messageEventThread(data, owner)
          : _legacyMessageThread(owner, id);
      if (target == null) return;
      final (kind, thread) = target;
      if (!repo.contains(owner, kind, thread, id)) return;
      if (type == 'reaction') {
        await repo.patch(owner, kind, thread, id, {
          (kind == 'group' ? 'singleReaction' : 'reaction'): data['reaction'],
        });
      } else if (kind == 'group') {
        await repo.markDeleted(owner, kind, thread, id);
      } else {
        await repo.patch(owner, kind, thread, id, {
          'status': 'deleted',
          'is_deleted': true,
          'text': 'This message was deleted',
          'reaction': null,
        });
        if (!ref.mounted || owner != StorageService.historyOwner) return;
        final index = state.indexWhere(
          (c) => c.peer.id == thread && c.lastMessageId == id,
        );
        if (index >= 0) {
          final next = List<Conversation>.from(state);
          next[index] = next[index].copyWith(
            lastMessageText: 'This message was deleted',
            isLastMessageRead: false,
          );
          state = next;
          _saveToCache(next);
        }
      }
      return;
    }
    if (type == 'recipient_key_changed') {
      final previous = data['rejected_key'];
      final replacement = data['recipient_key'];
      final client = data['client_id'];
      if (receiver == null ||
          client is! String ||
          previous is! String ||
          replacement is! String) {
        return;
      }
      final changed = await MessageOutbox.instance.recoverRecipientKey(
        account: owner,
        peer: receiver,
        id: client,
        rejectedKey: previous,
        currentKey: replacement,
      );
      if (!changed || !ref.mounted || !repo.current(owner)) return;
      final active = _activeContact?.call();
      if (active?.id == receiver && active?.identityPublicKey == previous) {
        _onKeyChanged?.call(replacement);
      }
      final index = state.indexWhere(
        (c) => c.peer.id == receiver && c.peer.identityPublicKey == previous,
      );
      if (index >= 0) {
        final next = List<Conversation>.of(state);
        final item = next[index];
        next[index] = item.copyWith(
          peer: item.peer.copyWith(identityPublicKey: replacement),
        );
        state = next;
        _saveToCache(next);
      }
      return;
    }
    if (type == 'group_send_rejected' ||
        type == 'message_rejected' ||
        type == 'message_blocked') {
      final client = data['client_id']?.toString();
      if (receiver != null &&
          receiver.isNotEmpty &&
          client != null &&
          client.isNotEmpty) {
        await MessageOutbox.instance.reject(owner, receiver, client);
      }
      return;
    }
    if (type == 'message_sent') {
      final client = data['client_id']?.toString();
      final server = data['id']?.toString();
      if (receiver != null &&
          receiver.isNotEmpty &&
          client != null &&
          client.isNotEmpty &&
          server != null &&
          server.isNotEmpty) {
        final group = receiver.startsWith('group_');
        final accepted = DateTime.tryParse(
          data['created_at']?.toString() ?? '',
        )?.toLocal();
        await repo.applyReceipt(
          owner,
          group ? 'group' : 'direct',
          receiver,
          messageId: client,
          serverId: server,
          status: data['status']?.toString(),
          timestamp: accepted,
        );
        if (repo.current(owner)) {
          await MessageOutbox.instance.remove(owner, receiver, client);
          if (group || !ref.mounted || !repo.current(owner)) return;
          final idx = state.indexWhere(
            (c) => c.peer.id == receiver && c.lastMessageId == client,
          );
          if (idx != -1) {
            final next = List<Conversation>.from(state);
            next[idx] = next[idx].copyWith(
              lastMessageId: server,
              lastMessageTime: accepted,
              isLastMessageRead: data['status'] == 'read',
            );
            state = next;
            _saveToCache(next);
          }
        }
      }
      return;
    }
    // Handle read/delivered receipt status updates for inbox checkmark & Hive messages
    if (type == 'status_update') {
      final peerId = data['peer_id']?.toString();
      final status = data['status']?.toString();
      if (peerId != null && (status == 'read' || status == 'delivered')) {
        final ids = (data['message_ids'] as List? ?? [])
            .whereType<String>()
            .where((id) => id.isNotEmpty)
            .toSet();
        if (ids.isEmpty) return;
        if (status == 'read') {
          final idx = state.indexWhere((c) => c.peer.id == peerId);
          if (idx != -1 &&
              state[idx].isLastMessageMe &&
              ids.contains(state[idx].lastMessageId) &&
              !state[idx].isLastMessageRead) {
            final nextList = List<Conversation>.from(state);
            nextList[idx] = nextList[idx].copyWith(isLastMessageRead: true);
            state = nextList;
            _saveToCache(nextList);
          }
        }
        await repo.updateStatuses(owner, peerId, ids, status!);
      }
      return;
    }

    final senderId = data['sender_id']?.toString();
    if (senderId == null || senderId.isEmpty || senderId == owner) return;
    if (receiver != null && receiver.startsWith('group_')) {
      if (type == 'typing' && data['is_typing'] == true) {
        final groups = StorageService.userPrefsBox.get('local_groups');
        if (groups is! List) return;
        final group = groups
            .whereType<Map>()
            .where((g) => g['id'] == receiver)
            .firstOrNull;
        final members = group?['memberIds'];
        if (members is! List ||
            !members.contains(owner) ||
            !members.contains(senderId)) {
          return;
        }
      } else if (type != 'typing' && type != 'message') {
        return;
      }
      ref
          .read(typingUsersProvider.notifier)
          .setTyping(
            senderId,
            type == 'typing' && data['is_typing'] == true,
            groupId: receiver,
          );
      return;
    }
    if (type == 'typing') {
      if (receiver == owner) {
        ref
            .read(typingUsersProvider.notifier)
            .setTyping(senderId, data['is_typing'] == true);
      }
      return;
    }

    final encryptedPayload = data['encrypted_payload']?.toString();
    final createdAtStr = data['created_at']?.toString();
    final messageId = data['id']?.toString();
    if (type != 'message' ||
        receiver != owner ||
        encryptedPayload == null ||
        messageId == null ||
        messageId.isEmpty) {
      return;
    }

    if (knownPeer == null && stagedText == null) {
      ref.read(typingUsersProvider.notifier).setTyping(senderId, false);
    }
    final timestamp = createdAtStr != null
        ? (DateTime.tryParse(createdAtStr)?.toLocal() ?? DateTime.now())
        : DateTime.now();

    // Look up peer contact from contactsBox or existing conversations
    final active = _activeContact?.call();
    SaysoContact? peer = knownPeer ?? (active?.id == senderId ? active : null);
    final existingIndex = state.indexWhere((c) => c.peer.id == senderId);
    if (peer == null && existingIndex != -1) {
      peer = state[existingIndex].peer;
    } else if (peer == null) {
      final cachedPeer = StorageService.contactsBox.get(senderId);
      if (cachedPeer != null) {
        peer = SaysoContact.fromJson(
          Map<String, dynamic>.from(cachedPeer as Map),
        );
      }
    }

    if (stagedText != null) {
      peer ??= SaysoContact(
        id: senderId,
        phoneHash: '',
        name: data['sender_name'] ?? 'SaySo User',
        avatarUrl: '',
        identityPublicKey: data['sender_key'],
      );
    }
    // Fallback so an incoming message is never silently dropped from the inbox
    var resolvedPeer =
        peer ??
        SaysoContact(
          id: senderId,
          phoneHash: '',
          name: data['sender_name']?.toString() ?? 'Sayso User',
          avatarUrl: '',
          identityPublicKey: '',
        );

    // Never ask a peer to silently re-encrypt old history for a new identity.
    String? plaintext = stagedText;
    final hadCachedKey = resolvedPeer.identityPublicKey.isNotEmpty;
    if (plaintext == null && !hadCachedKey) {
      final fresh = await peerProfile(owner, senderId);
      if (fresh != null) {
        resolvedPeer = fresh.copyWith(
          phonebookName: peer?.phonebookName,
          phoneHash: peer?.phoneHash,
          phoneNumber: peer?.phoneNumber,
        );
      }
    }
    if (!repo.current(owner) || !ref.mounted) return;
    if (plaintext == null && resolvedPeer.identityPublicKey.isNotEmpty) {
      plaintext = await CryptoService.tryDecryptMessageFromStorage(
        encryptedPayload,
        resolvedPeer.identityPublicKey,
      );
    }
    if (!repo.current(owner) || !ref.mounted) return;
    if (plaintext == null &&
        knownPeer == null &&
        stagedText == null &&
        hadCachedKey) {
      // A reinstalled sender can have a different identity than our cache.
      final fresh = await peerProfile(owner, senderId);
      if (!repo.current(owner) || !ref.mounted) return;
      if (fresh != null &&
          fresh.identityPublicKey != resolvedPeer.identityPublicKey) {
        resolvedPeer = fresh.copyWith(
          phonebookName: resolvedPeer.phonebookName,
          phoneHash: resolvedPeer.phoneHash,
          phoneNumber: resolvedPeer.phoneNumber,
        );
        plaintext = await CryptoService.tryDecryptMessageFromStorage(
          encryptedPayload,
          fresh.identityPublicKey,
        );
      }
    }
    if (!repo.current(owner) || !ref.mounted) return;
    if (plaintext == null || plaintext.isEmpty) {
      // Old ciphertext addressed to a previous installation stays on the
      // server for retry. It must not create a ghost row on this device.
      if (!hasLocalChat(owner, senderId)) return;
      await repo.upsertBatch(owner, 'direct', senderId, [
        {
          'id': messageId,
          'sender_id': senderId,
          'is_me': false,
          'timestamp': timestamp.toIso8601String(),
          'text': '[Encrypted message]',
          'encrypted_payload': encryptedPayload,
        },
      ], insertOnly: true);
      return;
    }
    final row = <String, dynamic>{
      'id': messageId,
      'clientId': data['client_id']?.toString(),
      'sender_id': senderId,
      'is_me': false,
      'timestamp': timestamp.toIso8601String(),
      'text': plaintext,
      'status': 'delivered',
    };
    if (plaintext.startsWith('{')) {
      try {
        final envelope = jsonDecode(plaintext);
        if (envelope is Map &&
            (envelope['sayso_type'] == 'reply' ||
                envelope['sayso_type'] == 'media') &&
            envelope['reply_to'] is Map) {
          final reply = envelope['reply_to'];
          if (envelope['sayso_type'] == 'reply') {
            row['text'] = envelope['text'] ?? plaintext;
          }
          row['replied_id'] = reply['id'];
          row['replied_sender_id'] = reply['sender_id'];
          row['replied_text'] = reply['text'];
          row['replied_is_me'] = reply['sender_id'] == owner;
        }
      } on FormatException {
        /* Plain message starting with a brace. */
      }
    }
    try {
      var committed = false;
      final added = await repo.persistIncoming(
        owner,
        senderId,
        row,
        decoded: true,
        acknowledge: () {
          committed = true;
          WebSocketService.sendDeliveryAck(senderId, [messageId]);
        },
      );
      if (!ref.mounted || owner != StorageService.historyOwner) return;
      if (!committed) return;
      if (added) SettingsSyncService.setChatHidden(senderId, false);
      if ((!added && _activeChatPeerId != senderId) ||
          repo.blocked(
            owner,
            'direct',
            senderId,
            messageId,
            timestamp: timestamp.millisecondsSinceEpoch,
          )) {
        return;
      }
      if (_activeChatPeerId == senderId) _onImported?.call(row, resolvedPeer);
    } catch (_) {
      return;
    }

    // Update conversation list
    final currentIndex = state.indexWhere((c) => c.peer.id == senderId);
    final existing = currentIndex != -1 ? state[currentIndex] : null;
    if (existing != null && existing.lastMessageTime.isAfter(timestamp)) {
      return; // Replaying older rows must never replace a newer inbox preview.
    }
    final formatted = formatMessagePreview(plaintext, isMe: false);
    final mergedPreview = _mergeMediaBatchPreview(
      existing,
      formatted,
      timestamp,
      isMe: false,
    );
    final updatedConversation = Conversation(
      peer: resolvedPeer,
      lastMessageText: mergedPreview,
      lastMessageId: messageId,
      lastMessageTime: timestamp,
      unreadCount: _activeChatPeerId == senderId
          ? 0
          : (currentIndex != -1 ? state[currentIndex].unreadCount : 0) +
                (existing?.lastMessageId == messageId ? 0 : 1),
      isLastMessageMe: false,
    );

    final nextList = List<Conversation>.from(state);
    if (currentIndex != -1) {
      nextList.removeAt(currentIndex);
    }
    nextList.insert(0, updatedConversation);
    state = nextList;
    _saveToCache(nextList);
  }

  void onMessageSent(
    SaysoContact peer,
    String text,
    DateTime time, {
    String? messageId,
  }) {
    SettingsSyncService.setChatHidden(peer.id, false);
    final existingIndex = state.indexWhere((c) => c.peer.id == peer.id);
    final existing = existingIndex != -1 ? state[existingIndex] : null;
    final formatted = formatMessagePreview(text, isMe: true);
    final mergedPreview = _mergeMediaBatchPreview(
      existing,
      formatted,
      time,
      isMe: true,
    );
    final updatedConversation = Conversation(
      peer: peer,
      lastMessageText: mergedPreview,
      lastMessageId: messageId,
      lastMessageTime: time,
      unreadCount: 0,
      isLastMessageMe: true,
      isLastMessageRead: false,
    );

    final nextList = List<Conversation>.from(state);
    if (existingIndex != -1) {
      nextList.removeAt(existingIndex);
    }
    nextList.insert(0, updatedConversation);
    state = nextList;
    _saveToCache(nextList);
  }

  void markAsRead(String peerId) {
    final index = state.indexWhere((c) => c.peer.id == peerId);
    if (index != -1 && state[index].unreadCount > 0) {
      final nextList = List<Conversation>.from(state);
      nextList[index] = nextList[index].copyWith(unreadCount: 0);
      state = nextList;
      _saveToCache(nextList);
    }
  }

  void onMessageDeleted(
    String peerId, {
    String? newLastText,
    DateTime? newLastTime,
    bool? newIsLastMe,
  }) {
    final existingIndex = state.indexWhere((c) => c.peer.id == peerId);
    if (existingIndex == -1) return;

    final nextList = List<Conversation>.from(state);
    nextList[existingIndex] = nextList[existingIndex].copyWith(
      lastMessageText: formatMessagePreview(newLastText ?? ''),
      lastMessageTime: newLastTime ?? DateTime.now(),
      isLastMessageMe: newIsLastMe ?? false,
    );
    state = nextList;
    _saveToCache(nextList);
  }

  Timer? _previewTimer;
  List<Conversation>? _pendingPreview;
  int _previewSession = -1;

  // The message store and outbox are already durable. Save the first inbox
  // snapshot immediately, then only the newest preview during a short burst.
  void _saveToCache(List<Conversation> list) {
    if (_myId.isEmpty || _myId != StorageService.historyOwner) return;
    _pendingPreview = list;
    _previewSession = StorageService.sessionVersion;
    if (_previewTimer != null) return;
    unawaited(flushPreviews());
    _previewTimer = Timer(const Duration(milliseconds: 120), flushPreviews);
  }

  Future<void> flushPreviews() async {
    _previewTimer?.cancel();
    _previewTimer = null;
    final list = _pendingPreview;
    _pendingPreview = null;
    if (list == null ||
        _myId != StorageService.historyOwner ||
        _previewSession != StorageService.sessionVersion) {
      return;
    }
    try {
      await StorageService.userPrefsBox.put(
        'conversations',
        list.map((c) => c.toMap()).toList(),
      );
    } catch (_) {}
  }
}
