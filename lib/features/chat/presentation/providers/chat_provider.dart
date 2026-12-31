import 'package:sayso_app/services/media/photo_compression.dart';
import '../../../../models/message_format.dart';
import 'dart:async';
import 'dart:convert';
import '../../../../services/media/pending_media.dart';
import '../../../../services/media/transfer_progress.dart';
import '../../../../services/media/album_transfer.dart';
import '../../../../services/media/attachment_payload.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// Chat state and E2EE message models

import '../../../../services/api/api_service.dart';
import '../../../../services/api/settings_sync_service.dart';
import '../../../../services/api/websocket_service.dart';
import '../../../../services/crypto/crypto_service.dart';
import '../../../../services/media/media_service.dart';
import '../../../../services/storage/storage_service.dart';
import '../../../../services/storage/message_outbox.dart';
import '../../../contacts/domain/contact_model.dart';
import '../../../contacts/peer_profile.dart';
import 'conversations_provider.dart';

enum MessageStatus { sending, sent, delivered, read, failed, deleted }

MessageStatus messageStatusFromString(String? s) {
  switch (s) {
    case 'sending':
      return MessageStatus.sending;
    case 'delivered':
      return MessageStatus.delivered;
    case 'read':
      return MessageStatus.read;
    case 'failed':
      return MessageStatus.failed;
    case 'deleted':
      return MessageStatus.deleted;
    case 'sent':
    default:
      return MessageStatus.sent;
  }
}

class ChatMessage {
  final String id;
  final String? clientId;
  final String senderId;
  final String text;
  final bool isMe;
  final DateTime timestamp;
  final MessageStatus status;
  final ChatMessage? repliedMessage;
  final String? reaction;
  final bool isDeleted;
  final bool isStarred;

  // The server replaces the draft ID while the same bubble is still visible.
  String get timelineId =>
      isMe && clientId?.isNotEmpty == true ? clientId! : id;

  bool get canChangeOnServer =>
      !isDeleted &&
      (status == MessageStatus.sent ||
          status == MessageStatus.delivered ||
          status == MessageStatus.read);

  ChatMessage({
    String? id,
    this.clientId,
    required this.senderId,
    required this.text,
    required this.isMe,
    DateTime? timestamp,
    this.status = MessageStatus.sent,
    this.repliedMessage,
    this.reaction,
    this.isDeleted = false,
    this.isStarred = false,
  }) : id = id ?? DateTime.now().microsecondsSinceEpoch.toString(),
       timestamp = timestamp ?? DateTime.now();

  ChatMessage copyWith({
    String? id,
    String? senderId,
    String? text,
    bool? isMe,
    DateTime? timestamp,
    MessageStatus? status,
    ChatMessage? repliedMessage,
    String? reaction,
    bool? clearReaction,
    bool? isDeleted,
    bool? isStarred,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      clientId: clientId ?? (id != null && id != this.id ? this.id : null),
      senderId: senderId ?? this.senderId,
      text: text ?? this.text,
      isMe: isMe ?? this.isMe,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      repliedMessage: repliedMessage ?? this.repliedMessage,
      reaction: clearReaction == true ? null : (reaction ?? this.reaction),
      isDeleted: isDeleted ?? this.isDeleted,
      isStarred: isStarred ?? this.isStarred,
    );
  }

  // Store a single parent reference. Never copy a chain of nested replies
  // or a forwarded attachment's original conversation into the wire payload.
  String wireText({required String owner, required String peer}) {
    final reply = repliedMessage;
    final media = mediaPayload;
    if (reply == null && media?.containsKey('reply_to') != true) return text;
    final payload = media == null
        ? <String, dynamic>{'sayso_type': 'reply', 'text': text}
        : (Map<String, dynamic>.of(media)..remove('reply_to'));
    if (reply != null) {
      payload['reply_to'] = {
        'id': reply.id,
        'text': reply.previewText,
        'sender_id': reply.senderId.isNotEmpty
            ? reply.senderId
            : (reply.isMe ? owner : peer),
      };
    }
    return jsonEncode(payload);
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'clientId': ?clientId,
    'sender_id': senderId,
    'text': text,
    'is_me': isMe,
    'timestamp': timestamp.toIso8601String(),
    'status': status.name,
    'replied_id': repliedMessage?.id,
    'replied_text': repliedMessage?.previewText,
    'replied_sender_id': repliedMessage?.senderId,
    'replied_is_me': repliedMessage?.isMe,
    'reaction': reaction,
    'is_deleted': isDeleted,
    'is_starred': isStarred,
  };

  factory ChatMessage.fromMap(Map<dynamic, dynamic> map) => ChatMessage(
    id: map['id']?.toString(),
    clientId: map['clientId']?.toString(),
    senderId: map['sender_id']?.toString() ?? '',
    text: map['text']?.toString() ?? '',
    isMe: map['is_me'] == true,
    timestamp: map['timestamp'] != null
        ? (DateTime.tryParse(map['timestamp'].toString())?.toLocal() ??
              DateTime.now())
        : DateTime.now(),
    status: messageStatusFromString(map['status']?.toString()),
    repliedMessage: map['replied_text'] != null
        ? ChatMessage(
            id: map['replied_id']?.toString() ?? '',
            senderId: map['replied_sender_id']?.toString() ?? '',
            text: map['replied_text'].toString(),
            isMe: map['replied_is_me'] == true,
          )
        : null,
    reaction: map['reaction']?.toString(),
    isDeleted:
        map['is_deleted'] == true ||
        map['status'] == 'deleted' ||
        map['text'] == '[deleted]',
    isStarred: map['is_starred'] == true,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatMessage &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          status == other.status &&
          reaction == other.reaction &&
          isDeleted == other.isDeleted &&
          isStarred == other.isStarred;

  @override
  int get hashCode =>
      Object.hash(id, status, reaction, isDeleted, isStarred);

  // --- E2EE Media & Voice Note Helpers ---

  Map<String, dynamic>? _cachedMediaPayload;
  bool _mediaPayloadParsed = false;

  Map<String, dynamic>? get mediaPayload {
    if (_mediaPayloadParsed) return _cachedMediaPayload;
    _mediaPayloadParsed = true;
    if (text.startsWith('{') &&
        (text.contains('"sayso_type"') || text.contains('"quack_type"'))) {
      try {
        final data = jsonDecode(text) as Map<String, dynamic>;
        if ((data['sayso_type'] ?? data['quack_type']) == 'media') {
          _cachedMediaPayload = data;
        }
      } catch (_) {
        _cachedMediaPayload = null;
      }
    }
    return _cachedMediaPayload;
  }

  bool get isMedia => mediaPayload != null;
  bool get isImage => mediaPayload?['media_type'] == 'image';
  bool get isAudio => mediaPayload?['media_type'] == 'audio';
  bool get isFile => mediaPayload?['media_type'] == 'file';
  bool get isVideo {
    if (mediaPayload?['media_type'] == 'video') return true;
    if (!isFile) return false;
    final name = (fileName ?? '').toLowerCase();
    final url = (mediaUrl ?? '').toLowerCase();
    for (final s in [name, url]) {
      if (s.endsWith('.mp4') ||
          s.endsWith('.mov') ||
          s.endsWith('.mkv') ||
          s.endsWith('.webm') ||
          s.endsWith('.m4v') ||
          s.endsWith('.avi') ||
          s.endsWith('.3gp')) {
        return true;
      }
    }
    return false;
  }

  bool get isStackableMedia => isImage || isVideo;

  // Inside the encrypted attachment payload, so the first photo can reserve
  // the final layout without waiting for the other uploads.
  ({String id, int index, int count})? get album {
    if (mediaPayload?['album'] case {
      'id': String id, 'index': int index, 'count': int count,
    } when id.isNotEmpty && id.length <= 128 && count >= 2 && count <= 20 &&
        index >= 0 && index < count) {
      return (id: id, index: index, count: count);
    }
    return null;
  }

  ChatMessage inAlbum(String id, int index, int count) => copyWith(
    text: jsonEncode({
      ...mediaPayload!,
      'album': {'id': id, 'index': index, 'count': count},
    }),
  );
  bool get isLocation => mediaPayload?['media_type'] == 'location';
  bool get isPoll => mediaPayload?['media_type'] == 'poll';
  bool get isPollVote => mediaPayload?['media_type'] == 'poll_vote';
  String? get mediaUrl => mediaPayload?['url']?.toString();
  String? get mediaKey => mediaPayload?['media_key']?.toString();
  String? get mediaNonce => mediaPayload?['nonce']?.toString();
  String? get mediaThumbnail => mediaPayload?['thumbnail']?.toString();
  String? get mediaCaption => mediaPayload?['caption']?.toString();
  int? get mediaDurationMs => (mediaPayload?['duration_ms'] as num?)?.toInt();
  List<double>? get mediaWaveforms =>
      (mediaPayload?['waveforms'] as List<dynamic>?)
          ?.map((e) => (e as num).toDouble())
          .toList();
  String? get fileName => mediaPayload?['file_name']?.toString();
  int get fileSize =>
      (mediaPayload?['file_size'] as num?)?.toInt() ??
      (mediaPayload?['size'] as num?)?.toInt() ??
      0;
  double? get locationLat => (mediaPayload?['lat'] as num?)?.toDouble();
  double? get locationLng => (mediaPayload?['lng'] as num?)?.toDouble();
  String? get locationLabel => mediaPayload?['label']?.toString();
  String? get pollId => mediaPayload?['poll_id']?.toString();
  String? get pollQuestion => mediaPayload?['question']?.toString();
  List<String> get pollOptions =>
      (mediaPayload?['options'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList() ??
      const [];
  int? get pollVoteOptionIndex =>
      (mediaPayload?['option_index'] as num?)?.toInt();

  String get previewText {
    if (isDeleted) return 'This message was deleted';
    if (isImage) {
      final caption = mediaCaption;
      return caption != null && caption.isNotEmpty ? '📷 $caption' : '📷 Photo';
    }
    if (isAudio) {
      final ms = mediaDurationMs ?? 0;
      final totalSec = (ms / 1000).round();
      return '🎤 Voice message (${voiceTime(totalSec)})';
    }
    if (isFile) {
      return '📄 ${fileName ?? 'Document'}';
    }
    if (isLocation) {
      return '📍 ${locationLabel?.isNotEmpty == true ? locationLabel : 'Location'}';
    }
    if (isPoll) {
      return '📊 ${pollQuestion ?? 'Poll'}';
    }
    if (isPollVote) {
      return 'Voted in poll';
    }
    return text;
  }
}

class ChatState {
  final List<ChatMessage> messages;
  final bool isLoadingHistory;
  // Present only on a live insertion, never on history or receipt updates.
  final String? newMessageId;

  const ChatState({
    this.messages = const [],
    this.isLoadingHistory = false,
    this.newMessageId,
  });
}

final chatProvider = NotifierProvider<ChatNotifier, ChatState>(
  () => ChatNotifier(),
);

// Server timestamps arrive one by one as an offline backlog is committed.
// Pending bubbles stay after the committed prefix, in local compose order.
int compareChatMessages(ChatMessage a, ChatMessage b) {
  final aPending = a.isMe && a.status == MessageStatus.sending;
  final bPending = b.isMe && b.status == MessageStatus.sending;
  if (aPending != bPending) return aPending ? 1 : -1;
  final time = a.timestamp.compareTo(b.timestamp);
  return time == 0 ? a.id.compareTo(b.id) : time;
}

class ChatNotifier extends Notifier<ChatState> {
  ChatNotifier({this.sendReaction = WebSocketService.sendReaction});

  final bool Function(String peer, String id, String emoji) sendReaction;
  SaysoContact? _contact;
  String _myId = '';
  final _saved = <String, ChatMessage>{};
  final _uploading = <String>{};
  ChatMessage? _oldestLocal;

  Future<void>? _keyRefreshFuture;
  bool _hasMoreHistory = true;
  bool _isLoadingMoreHistory = false;

  @override
  ChatState build() {
    ref.onDispose(cleanup);
    return const ChatState(messages: []);
  }

  StreamSubscription<(String, String, String)>? _clearListener;

  bool isOpenFor(String peer) =>
      _contact?.id == peer &&
      _myId.isNotEmpty &&
      _myId == StorageService.historyOwner;

  void clearActiveChat() {
    cleanup();
    _contact = null;
    ref.read(conversationsProvider.notifier).setActiveChat(null);
  }

  Future<void> _ensureContactPublicKey({bool forceRefresh = false}) async {
    final target = _contact?.id;
    final owner = _myId;
    if (target == null) return;
    if (!forceRefresh && _contact!.identityPublicKey.trim().isNotEmpty) return;

    if (!forceRefresh) {
      // 1. Check local Hive contacts cache
      final cachedPeer = StorageService.contactsBox.get(_contact!.id);
      if (cachedPeer != null) {
        final c = SaysoContact.fromJson(
          Map<String, dynamic>.from(cachedPeer as Map),
        );
        if (c.identityPublicKey.trim().isNotEmpty) {
          _contact = _contact!.copyWith(
            username: c.username,
            identityPublicKey: c.identityPublicKey.trim(),
          );
          return;
        }
      }
    }

    final fresh = await peerProfile(owner, target);
    if (fresh == null ||
        target != _contact?.id ||
        owner != StorageService.historyOwner) {
      return;
    }
    _contact = _contact!.copyWith(
      username: fresh.username,
      identityPublicKey: fresh.identityPublicKey,
    );
    try {
      await StorageService.contactsBox.put(target, _contact!.toJson());
    } catch (_) {
      debugPrint('Could not cache contact profile');
    }
  }

  Future<void> initChat(SaysoContact contact) async {
    cleanup();
    _contact = contact;
    state = const ChatState(messages: []);
    _clearListener = StorageService.historyRepository.clears.listen((event) {
      if (event == (_myId, 'direct', contact.id) &&
          _contact?.id == contact.id) {
        _saved.clear();
        _oldestLocal = null;
        state = const ChatState(messages: []);
        ref.read(conversationsProvider.notifier).onMessageDeleted(contact.id);
      }
    });
    _myId =
        StorageService.getCachedToken('user_id') ??
        await StorageService.getToken('user_id') ??
        '';

    if (_contact?.id != contact.id || _myId != StorageService.historyOwner) {
      return;
    }
    // Always refresh peer's latest identity public key on chat open
    _keyRefreshFuture = _ensureContactPublicKey(forceRefresh: true);
    if (_contact!.identityPublicKey.trim().isEmpty) {
      await _keyRefreshFuture;
    }

    if (_contact?.id != contact.id || _myId != StorageService.historyOwner) {
      return;
    }
    // Mark as active & read in conversations provider
    ref.read(conversationsProvider.notifier)
      ..setActiveChat(
        () => isOpenFor(contact.id) ? _contact : null,
        onImported: _showImported,
        onKeyChanged: (key) {
          _contact = _contact?.copyWith(identityPublicKey: key);
        },
      )
      ..markAsRead(contact.id);

    _saved.clear();
    _hasMoreHistory = true;
    final local = await StorageService.historyRepository.loadLatest(
      _myId,
      'direct',
      contact.id,
      limit: 40,
    );
    if (_contact?.id != contact.id || _myId != StorageService.historyOwner) {
      return;
    }
    final cached = local.map(ChatMessage.fromMap).map((m) {
      _saved[m.id] = m;
      if (m.isMe &&
          m.status == MessageStatus.sending &&
          !_uploading.contains(m.id) &&
          !MessageOutbox.instance.contains(_myId, contact.id, m.id)) {
        return m.copyWith(status: MessageStatus.failed);
      }
      return m;
    }).toList();
    _oldestLocal = cached.firstOrNull;
    // A live import may have finished while we were reading the local page.
    if (state.messages.isNotEmpty) {
      final live = {for (final message in state.messages) message.id: message};
      cached.removeWhere((message) => live.containsKey(message.id));
      cached.addAll(live.values);
      _saved.addAll(live);
    }
    cached.sort(compareChatMessages);
    if (cached.isNotEmpty || state.messages.isNotEmpty) {
      state = ChatState(messages: cached, isLoadingHistory: true);
    }

    // 2. Register WebSocket listeners for real-time events & reconnect sync
    WebSocketService.removeReconnectCallback(_onReconnect);
    WebSocketService.addReconnectCallback(_onReconnect);
    WebSocketService.addListener(_onMessageReceived);
    WebSocketService.connect();

    // 4. Defer remote history fetch until after the 220ms route transition settles
    await Future.delayed(const Duration(milliseconds: 240));
    if (_contact?.id == contact.id) {
      await _fetchRemoteHistory(contact);
    }
  }

  void _showImported(Map<String, dynamic> row, SaysoContact peer) {
    if (!ref.mounted || !isOpenFor(peer.id)) return;
    if (peer.identityPublicKey.isNotEmpty &&
        peer.identityPublicKey != _contact!.identityPublicKey) {
      _contact = _contact!.copyWith(identityPublicKey: peer.identityPublicKey);
    }
    final messages = state.messages;
    final index = messages.indexWhere((m) => m.id == row['id']);
    if (index >= 0 && messages[index].text != '[Encrypted message]') return;
    final message = ChatMessage.fromMap(row);
    _saved[message.id] = message;
    final updated = [...messages];
    if (index < 0) {
      updated.add(message);
    } else {
      updated[index] = message.copyWith(
        reaction: messages[index].reaction,
        isStarred: messages[index].isStarred,
      );
    }
    // Most live messages append in order. Keep the full ordering rule for
    // replays, repaired rows and arrivals while our own sends are pending.
    if (index >= 0 ||
        (messages.isNotEmpty && compareChatMessages(messages.last, message) > 0)) {
      updated.sort(compareChatMessages);
    }
    state = ChatState(
      messages: updated,
      isLoadingHistory: state.isLoadingHistory,
      newMessageId: index < 0 && (message.album?.index ?? 0) == 0
          ? message.id
          : null,
    );
  }

  void refreshOnResume(String peer) {
    if (isOpenFor(peer)) _onReconnect();
  }

  void _onReconnect() {
    if (_contact == null) return;
    // Catch up any incoming messages or reactions missed while disconnected
    _fetchRemoteHistory(_contact!);
  }

  bool _removed(String peer, String id, Map item) =>
      StorageService.historyRepository.blocked(
        _myId,
        'direct',
        peer,
        id,
        timestamp: DateTime.tryParse(
          item['created_at']?.toString() ?? '',
        )?.millisecondsSinceEpoch,
      );

  // History and socket replay can arrive together. Only a successfully
  // decrypted and committed incoming row qualifies for a delivery receipt.
  Future<void> _commitIncoming(
    String owner,
    String peer,
    List<ChatMessage> rows,
  ) async {
    for (final msg in rows) {
      if (msg.isMe ||
          msg.isDeleted ||
          msg.senderId != peer ||
          msg.text.isEmpty) {
        continue;
      }
      if (owner != StorageService.historyOwner) return;
      final added = await StorageService.historyRepository.persistIncoming(
        owner,
        peer,
        msg.toMap(),
        decoded: true,
        acknowledge: () => WebSocketService.sendDeliveryAck(peer, [msg.id]),
      );
      if (added && owner == StorageService.historyOwner) {
        SettingsSyncService.setChatHidden(peer, false);
      }
    }
  }

  Map<String, String> _historyReactions(Map<String, dynamic> data) {
    final result = <String, String>{};
    final reactions = data['reactions'];
    if (reactions is! List) return result;
    for (final row in reactions.whereType<Map>()) {
      final id = row['message_id']?.toString();
      final emoji = row['emoji']?.toString();
      if (id != null && emoji != null && emoji.isNotEmpty) result[id] = emoji;
    }
    return result;
  }

  bool _historyDeleted(Map row) =>
      row['status'] == 'deleted' || row['encrypted_payload'] == '[deleted]';

  Future<List<ChatMessage>> _decodeHistoryPage(
    String owner,
    SaysoContact contact,
    Iterable<Map> rows,
    Map<String, String> reactions,
  ) async {
    final excluded = state.messages.map((m) => m.id).toSet();
    final deletedIds = StorageService.messagesBox.get('deleted_msg_ids');
    if (deletedIds is List) {
      excluded.addAll(deletedIds.map((id) => id.toString()));
    }

    // Deleted placeholders don't consume a slot in the decryption batch.
    final items = <({Map row, String id, int? slot})>[];
    final payloads = <String>[];
    for (final row in rows) {
      final id = row['id']?.toString();
      final payload = row['encrypted_payload']?.toString() ?? '';
      if (id == null ||
          id.isEmpty ||
          payload.isEmpty ||
          !excluded.add(id) ||
          _removed(contact.id, id, row)) {
        continue;
      }
      final slot = _historyDeleted(row) ? null : payloads.length;
      items.add((row: row, id: id, slot: slot));
      if (slot != null) payloads.add(payload);
    }

    List<String?> decrypted = const [];
    if (payloads.isNotEmpty && contact.identityPublicKey.isNotEmpty) {
      try {
        decrypted = await CryptoService.tryDecryptBatch(
          payloads,
          contact.identityPublicKey,
        );
      } catch (_) {
        // Keep deletion markers even if this batch could not be decrypted.
      }
    }
    if (owner != _myId || !isOpenFor(contact.id)) return const [];
    final messages = <ChatMessage>[];
    for (final (:row, :id, :slot) in items) {
      final plaintext = slot == null
          ? 'This message was deleted'
          : decrypted.elementAtOrNull(slot);
      if (plaintext == null || plaintext.isEmpty) continue;
      final sender = row['sender_id']?.toString() ?? '';
      final isMe = sender == owner;
      final (text, reply) = _decodeEnvelope(plaintext);
      messages.add(
        ChatMessage(
          id: id,
          clientId: row['client_id']?.toString(),
          senderId: sender,
          text: text,
          isMe: isMe,
          timestamp: DateTime.tryParse(
            row['created_at']?.toString() ?? '',
          )?.toLocal(),
          status: slot == null
              ? MessageStatus.deleted
              : isMe
              ? messageStatusFromString(row['status']?.toString())
              : MessageStatus.delivered,
          repliedMessage: reply,
          isDeleted: slot == null,
          reaction: slot == null ? null : reactions[id],
        ),
      );
    }
    return messages;
  }

  Future<void> _fetchRemoteHistory(SaysoContact contact) async {
    final owner = _myId;
    try {
      final response = await ApiService.get(
        '/messages/${contact.id}?limit=50&include_status=1',
      );
      if (response.statusCode == 200) {
        if (owner != _myId || !isOpenFor(contact.id)) return;
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final rawList = (data['messages'] as List? ?? const [])
            .whereType<Map>();
        final aliases = <String, String>{};
        final acceptedTimes = <String, DateTime?>{};
        for (final item in rawList) {
          final client = item['client_id']?.toString();
          final server = item['id']?.toString();
          if (item['sender_id'] == _myId &&
              client != null &&
              client.isNotEmpty &&
              server != null &&
              server != client &&
              (MessageOutbox.instance.contains(owner, contact.id, client) ||
                  StorageService.historyRepository.contains(
                    owner,
                    'direct',
                    contact.id,
                    client,
                  ))) {
            if (owner != StorageService.historyOwner ||
                _contact?.id != contact.id) {
              return;
            }
            aliases[client] = server;
            acceptedTimes[client] = DateTime.tryParse(
              item['created_at']?.toString() ?? '',
            )?.toLocal();
            await StorageService.historyRepository.applyReceipt(
              _myId,
              'direct',
              contact.id,
              messageId: client,
              serverId: server,
              status: item['status']?.toString(),
              timestamp: DateTime.tryParse(
                item['created_at']?.toString() ?? '',
              ),
            );
            await MessageOutbox.instance.remove(owner, contact.id, client);
          }
        }
        if (owner != _myId || !isOpenFor(contact.id)) return;
        if (aliases.isNotEmpty) {
          final seen = <String>{};
          final reconciled = state.messages
              .map(
                (m) => m.isMe && aliases.containsKey(m.id)
                    ? m.copyWith(
                        id: aliases[m.id],
                        status: MessageStatus.sent,
                        timestamp: acceptedTimes[m.id],
                      )
                    : m,
              )
              .where((m) => seen.add(m.id))
              .toList();
          state = ChatState(
            messages: reconciled..sort(compareChatMessages),
            isLoadingHistory: state.isLoadingHistory,
          );
        }
        final reactionMap = _historyReactions(data);
        final remoteById = {
          for (final row in rawList) row['id']?.toString(): row,
        };

        // Check if any cached message status or reaction changed on remote
        bool localChanged = false;
        final snapshot = {for (final m in state.messages) m.id: m};
        final updatedExisting = state.messages.map((local) {
          final remoteMatch = remoteById[local.id];
          if (remoteMatch != null) {
            final remoteStatusStr = remoteMatch['status']?.toString();
            final isRemoteDeleted = _historyDeleted(remoteMatch);
            final remoteReaction = isRemoteDeleted
                ? null
                : reactionMap[local.id];

            bool shouldUpdate = false;
            ChatMessage updated = local;
            final remoteStatus = messageStatusFromString(remoteStatusStr);
            if (local.isMe &&
                !local.isDeleted &&
                (remoteStatus == MessageStatus.delivered ||
                    remoteStatus == MessageStatus.read) &&
                remoteStatus.index > local.status.index) {
              updated = local.copyWith(status: remoteStatus);
              shouldUpdate = true;
            }
            if (isRemoteDeleted && !local.isDeleted) {
              updated = updated.copyWith(
                isDeleted: true,
                text: 'This message was deleted',
                status: MessageStatus.deleted,
              );
              shouldUpdate = true;
            }
            if (remoteReaction != local.reaction) {
              updated = updated.copyWith(
                reaction: remoteReaction,
                clearReaction: remoteReaction == null,
              );
              shouldUpdate = true;
            }
            if (shouldUpdate) {
              localChanged = true;
              return updated;
            }
          }
          return local;
        }).toList();

        final newRemoteMessages = await _decodeHistoryPage(
          owner,
          _contact!,
          rawList,
          reactionMap,
        );
        if (owner != _myId || !isOpenFor(contact.id)) return;
        if (newRemoteMessages.isNotEmpty) {
          await _commitIncoming(owner, contact.id, newRemoteMessages);
          if (owner != _myId || !isOpenFor(contact.id)) return;
        }
        final byId = {for (final m in updatedExisting) m.id: m};
        final List<ChatMessage> merged = [
          // A live delivery/read event can arrive during batch decryption.
          for (final m in state.messages)
            identical(snapshot[m.id], m) ? (byId[m.id] ?? m) : m,
        ];
        if (newRemoteMessages.isNotEmpty) {
          final current = merged.map((m) => m.id).toSet();
          merged.addAll(newRemoteMessages.where((m) => current.add(m.id)));
          merged.sort(compareChatMessages);
        }
        _hasMoreHistory = data['has_more'] == true;

        state = ChatState(messages: merged, isLoadingHistory: false);
        if (localChanged || newRemoteMessages.isNotEmpty) {
          _saveToHive(contact.id, merged);
        }
      } else if (owner == _myId && isOpenFor(contact.id)) {
        state = ChatState(messages: state.messages, isLoadingHistory: false);
      }
    } catch (_) {
      if (!ref.mounted || owner != _myId || !isOpenFor(contact.id)) return;
      state = ChatState(messages: state.messages, isLoadingHistory: false);
    }
  }

  /// Loads older paginated messages before the oldest currently loaded message.
  Future<void> loadMoreHistory() async {
    if (_contact == null || _isLoadingMoreHistory || state.messages.isEmpty) {
      return;
    }
    _isLoadingMoreHistory = true;
    try {
      final peer = _contact!.id;
      final owner = _myId;
      // A sparse server response can include much older rows than this page.
      final first = _oldestLocal ?? state.messages.first;
      final page = await StorageService.historyRepository.loadBefore(
        _myId,
        'direct',
        peer,
        beforeTsMs: first.timestamp.millisecondsSinceEpoch,
        beforeId: first.id,
        limit: 50,
      );
      if (owner != _myId || !isOpenFor(peer)) return;
      if (page.isNotEmpty) {
        _oldestLocal = ChatMessage.fromMap(page.first);
        final existing = state.messages.map((m) => m.id).toSet();
        final older = page
            .map(ChatMessage.fromMap)
            .where((m) => existing.add(m.id))
            .toList();
        for (final m in older) {
          _saved[m.id] = m;
        }
        state = ChatState(
          messages: [...older, ...state.messages]..sort(compareChatMessages),
          isLoadingHistory: false,
        );
        return;
      }
      if (!_hasMoreHistory) return;
      final oldest = state.messages.first;
      final response = await ApiService.get(
        '/messages/$peer?limit=50&before=${Uri.encodeComponent(oldest.timestamp.toUtc().toIso8601String())}'
        '&before_id=${Uri.encodeComponent(oldest.id)}',
      );
      if (owner != _myId || !isOpenFor(peer)) return;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final rawList = (data['messages'] as List? ?? const [])
            .whereType<Map>();
        _hasMoreHistory = data['has_more'] == true;
        if (rawList.isEmpty) return;
        final older = await _decodeHistoryPage(
          owner,
          _contact!,
          rawList,
          _historyReactions(data),
        );
        if (owner != _myId || !isOpenFor(peer) || older.isEmpty) return;
        await _commitIncoming(owner, peer, older);
        if (owner != _myId || !isOpenFor(peer)) return;
        final current = state.messages.map((m) => m.id).toSet();
        final merged = [
          ...older.where((m) => current.add(m.id)),
          ...state.messages,
        ]..sort(compareChatMessages);
        state = ChatState(messages: merged, isLoadingHistory: false);
        _saveToHive(_contact!.id, merged);
      }
    } catch (_) {
    } finally {
      _isLoadingMoreHistory = false;
    }
  }

  void _onMessageReceived(Map<String, dynamic> data) {
    if (_myId.isEmpty || _myId != StorageService.historyOwner) return;
    final type = data['type']?.toString();
    if (type == 'message_blocked' || type == 'message_rejected') {
      if (data['receiver_id'] == _contact?.id) {
        _markMessageFailed(data['client_id']?.toString() ?? '');
      }
      return;
    }

    // 1. Handle status updates (delivered, read)
    if (type == 'status_update') {
      final peerId = data['peer_id']?.toString();
      if (_contact == null || peerId != _contact!.id) return;

      final newStatus = messageStatusFromString(data['status']?.toString());
      final idsList =
          (data['message_ids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toSet() ??
          {};

      bool changed = false;
      final updatedMessages = state.messages.map((m) {
        if (m.isMe &&
            idsList.contains(m.id) &&
            !m.isDeleted &&
            (newStatus == MessageStatus.delivered ||
                newStatus == MessageStatus.read) &&
            m.status.index < newStatus.index) {
          changed = true;
          final updated = m.copyWith(status: newStatus);
          _saved[m.id] = updated;
          return updated;
        }
        return m;
      }).toList();

      if (changed) {
        state = ChatState(
          messages: updatedMessages,
          isLoadingHistory: state.isLoadingHistory,
        );
        // The inbox listener persists receipts for open and closed chats.
      }
      return;
    }

    // 2. Handle server confirmation for outgoing message
    if (type == 'message_sent') {
      if (data['receiver_id'] != _contact?.id) return;
      final assignedId = data['id']?.toString();
      final clientId = data['client_id']?.toString();
      final status = messageStatusFromString(data['status']?.toString());
      if (assignedId != null && assignedId.isNotEmpty) {
        final updatedMessages = List<ChatMessage>.from(state.messages);
        int confirmed = -1;

        // Try exact match by clientId first
        if (clientId != null && clientId.isNotEmpty) {
          for (int i = 0; i < updatedMessages.length; i++) {
            if (updatedMessages[i].isMe && updatedMessages[i].id == clientId) {
              _saved.remove(clientId);
              updatedMessages[i] = updatedMessages[i].copyWith(
                id: assignedId,
                status: status,
                timestamp: DateTime.tryParse(
                  data['created_at']?.toString() ?? '',
                )?.toLocal(),
              );
              confirmed = i;
              break;
            }
          }
        }

        if (confirmed >= 0 && _contact != null) {
          final row = updatedMessages[confirmed];
          // The inbox persists the ID change before removing the outbox job.
          _saved[row.id] = row;
          if ((confirmed > 0 &&
                  compareChatMessages(updatedMessages[confirmed - 1], row) > 0) ||
              (confirmed + 1 < updatedMessages.length &&
                  compareChatMessages(row, updatedMessages[confirmed + 1]) > 0)) {
            updatedMessages.sort(compareChatMessages);
          }
          state = ChatState(
            messages: updatedMessages,
            isLoadingHistory: state.isLoadingHistory,
          );
        }
      }
      return;
    }

    if ((type == 'delete_message' || type == 'reaction') &&
        data.containsKey('receiver_id') &&
        messageEventThread(data, _myId) != ('direct', _contact?.id)) {
      return;
    }

    // 3. Handle message deletion ("Delete for Everyone")
    if (type == 'delete_message') {
      final messageId = data['message_id']?.toString();
      if (messageId == null) return;

      bool found = false;
      final updatedMessages = state.messages.map((m) {
        if (m.id == messageId) {
          found = true;
          return m.copyWith(
            isDeleted: true,
            text: 'This message was deleted',
            status: MessageStatus.deleted,
            clearReaction: true,
          );
        }
        return m;
      }).toList();

      if (found && _contact != null) {
        state = ChatState(
          messages: updatedMessages,
          isLoadingHistory: state.isLoadingHistory,
        );
        _saveToHive(_contact!.id, updatedMessages);
        final lastMsg = updatedMessages.isNotEmpty
            ? updatedMessages.last
            : null;
        ref
            .read(conversationsProvider.notifier)
            .onMessageDeleted(
              _contact!.id,
              newLastText: lastMsg != null
                  ? (lastMsg.isDeleted
                        ? 'This message was deleted'
                        : lastMsg.text)
                  : null,
              newLastTime: lastMsg?.timestamp,
              newIsLastMe: lastMsg?.isMe,
            );
      }
      return;
    }

    // 4. Handle emoji reaction
    if (type == 'reaction') {
      final messageId = data['message_id']?.toString();
      final reaction = data['reaction']?.toString();
      if (messageId == null) return;
      _setReaction(state.messages.indexWhere((m) => m.id == messageId), reaction);
    }
  }

  Future<void> _queueDirect(SaysoContact recipient, ChatMessage msg) async {
    final owner = msg.senderId;
    final peer = recipient.id;
    if (owner.isEmpty || owner != StorageService.historyOwner) {
      throw StateError('Send session ended');
    }

    if (msg.isMedia && !PendingMedia.ready(msg.mediaPayload!)) {
      throw StateError('Attachment upload is incomplete');
    }
    var key = recipient.identityPublicKey.trim();
    if (key.isEmpty && _contact?.id == peer) {
      await _keyRefreshFuture;
      if (owner != StorageService.historyOwner || _contact?.id != peer) {
        throw StateError('Missing original recipient key');
      }
      key = _contact!.identityPublicKey.trim();
    }
    final wire = msg.wireText(owner: owner, peer: peer);
    await MessageOutbox.instance.enqueue(
      account: owner,
      peer: peer,
      row: msg.toMap(),
      wireText: wire,
      publicKey: key,
      mediaId: PendingMedia.trackedId(msg.mediaPayload),
    );
    if (owner != StorageService.historyOwner) return;
    if (_contact?.id == peer) _saved[msg.id] = msg;
    if (!WebSocketService.isConnected) unawaited(WebSocketService.connect());
  }

  Future<void> sendMessage(String text, {ChatMessage? replyTo}) async {
    final recipient = _contact;
    final owner = _myId;
    if (text.isEmpty ||
        recipient == null ||
        owner.isEmpty ||
        owner != StorageService.historyOwner) {
      return;
    }
    final message = ChatMessage(
      id: MessageOutbox.newId(),
      senderId: owner,
      text: text,
      isMe: true,
      status: MessageStatus.sending,
      repliedMessage: replyTo,
    );

    state = ChatState(
      messages: [...state.messages, message],
      isLoadingHistory: state.isLoadingHistory,
      newMessageId: message.id,
    );
    try {
      await _queueDirect(recipient, message);
      if (owner != StorageService.historyOwner) return;
      ref
          .read(conversationsProvider.notifier)
          .onMessageSent(
            recipient,
            message.previewText,
            message.timestamp,
            messageId: message.id,
          );
    } catch (_) {
      if (_contact?.id == recipient.id &&
          owner == StorageService.historyOwner) {
        _markMessageFailed(message.id);
      }
    }
  }

  static const int maxFileBytes = 100 * 1024 * 1024;

  Future<bool> sendVoiceNote(
    Uint8List audioBytes,
    int durationMs,
    List<double> waveforms, {
    ChatMessage? replyTo,
  }) =>
      _sendAttachment(audioBytes, voiceFields(durationMs, waveforms), replyTo);

  Future<bool> sendFile(
    Uint8List fileBytes,
    String fileName, {
    String? localPath,
    ChatMessage? replyTo,
  }) => sendAttachments(
    1,
    (_) async => (fileBytes, fileFields(fileName, fileBytes.length)),
    sourcePath: (_) => localPath,
    replyTo: replyTo,
  );

  Future<bool> _sendAttachment(
    Uint8List bytes,
    Map<String, dynamic> fields,
    ChatMessage? reply,
  ) => sendAttachments(1, (_) async => (bytes, fields), replyTo: reply);

  /// Stage each file separately, then publish one complete stack before
  /// starting any network work. Only the visible tiles keep a small preview.
  Future<bool> sendAttachments(
    int count,
    Future<(Uint8List, Map<String, dynamic>)?> Function(int) read, {
    String? Function(int)? sourcePath,
    ChatMessage? replyTo,
  }) async {
    final recipient = _contact;
    final owner = _myId;
    if (recipient == null || !isOpenFor(recipient.id) || count < 1) {
      return false;
    }
    final peer = recipient.id;
    final repo = StorageService.historyRepository;
    final batch = <ChatMessage>[];
    Uint8List? single;
    Future<void>? cryptoReady;
    final time = DateTime.now();
    for (int i = 0; i < count; i++) {
      if (owner != StorageService.historyOwner) break;
      final id = MessageOutbox.newId();
      final staged = PendingMedia(owner, peer, id);
      try {
        final item = await read(i);
        if (item == null || item.$1.length > maxFileBytes) continue;
        final path = sourcePath?.call(i);
        var (bytes, fields) = item;
        await (cryptoReady ??= CryptoService.init());
        if (fields['media_type'] == 'image') {
          bytes = await compressPhoto(bytes);
          fields = {
            ...fields,
            'thumbnail':
                fields['thumbnail'] ?? await MediaService.photoPreview(bytes),
          };
        }
        final data = await staged.stage(bytes, {
          ...fields,
          'size': bytes.length,
        });
        if (count == 1) single = bytes;
        if (fields['media_type'] == 'image' && owner == StorageService.historyOwner) {
          MediaService.rememberPhoto(data['nonce'] as String, bytes);
        }
        batch.add(
          ChatMessage(
            id: id,
            senderId: owner,
            text: jsonEncode(data),
            isMe: true,
            timestamp: time.add(Duration(microseconds: i)),
            status: MessageStatus.sending,
            repliedMessage: i == 0 ? replyTo : null,
          ),
        );
        if (path != null && batch.last.isVideo && owner == StorageService.historyOwner) {
          MediaService.rememberVideo(data['nonce'] as String, path);
        }
      } catch (_) {
        await staged.discard();
      }
    }
    if (batch.isEmpty) return false;
    // Count only successfully staged photos. A linked reply has its own row.
    final start = batch.first.repliedMessage == null ? 0 : 1;
    final length = batch.length - start;
    if (length > 1) {
      final albumId = batch[start].id;
      for (var i = start; i < batch.length; i++) {
        batch[i] = batch[i].inAlbum(albumId, i - start, length);
      }
    }
    final ids = batch.map((m) => m.id).toSet();
    _uploading.addAll(ids);
    try {
      if (owner == StorageService.historyOwner) {
        await repo.upsertBatch(owner, 'direct', peer, [
          for (final msg in batch) msg.toMap(),
        ]);
      }
      if (owner != StorageService.historyOwner ||
          !repo.contains(owner, 'direct', peer, batch.last.id)) {
        for (final msg in batch) {
          await PendingMedia(owner, peer, msg.id).discard();
        }
        return false;
      }
      if (isOpenFor(peer)) {
        for (final msg in batch) {
          _saved[msg.id] = msg;
        }
        state = ChatState(
          messages: [
            ...state.messages.where((m) => !ids.contains(m.id)),
            ...batch,
          ]..sort(compareChatMessages),
          isLoadingHistory: state.isLoadingHistory,
          newMessageId: batch.last.id,
        );
      }
      final last = batch.last;
      var preview = last.previewText;
      if (batch.length > 1) {
        final videos = batch.where((m) => m.isVideo).length;
        final kind = videos == 0
            ? 'photos'
            : videos == batch.length
            ? 'videos'
            : 'media';
        preview = 'You sent ${batch.length} $kind';
      }
      ref
          .read(conversationsProvider.notifier)
          .onMessageSent(
            recipient,
            preview,
            last.timestamp,
            messageId: last.id,
          );
      var ok = batch.length == count;
      await transferAlbum(
        batch,
        isPhoto: (msg) => msg.isImage,
        transfer: (msg, previous) async {
          if (owner != StorageService.historyOwner) return;
          try {
            await _uploadDirect(recipient, msg, bytes: single, previous: previous);
          } catch (_) {
            ok = false;
            if (owner == StorageService.historyOwner && isOpenFor(peer)) {
              _markMessageFailed(msg.id);
            }
          } finally {
            _uploading.remove(msg.id);
          }
        },
      );
      return ok && owner == StorageService.historyOwner;
    } catch (_) {
      for (final msg in batch) {
        if (!repo.contains(owner, 'direct', peer, msg.id)) {
          await PendingMedia(owner, peer, msg.id).discard();
        }
      }
      return false;
    } finally {
      _uploading.removeAll(ids);
      for (final msg in batch) {
        MediaService.forgetPreview(msg.mediaNonce);
      }
    }
  }

  Future<void> _uploadDirect(
    SaysoContact recipient,
    ChatMessage msg, {
    Uint8List? bytes,
    Future<void>? previous,
  }) async {
    final owner = msg.senderId;
    final peer = recipient.id;
    final repo = StorageService.historyRepository;
    final staged = PendingMedia(owner, peer, msg.id);
    bool current() =>
        owner == StorageService.historyOwner &&
        repo.contains(owner, 'direct', peer, msg.id) &&
        !repo.blocked(owner, 'direct', peer, msg.id);
    try {
      final data = await staged.upload(msg.mediaPayload!, current: current);
      if (previous != null) await previous;
      if (!current()) throw StateError('Attachment cancelled');
      await staged.cacheUploaded(data, rawBytes: bytes);
      if (!current()) throw StateError('Attachment cancelled');
      final ready = msg.copyWith(text: jsonEncode(data));
      await repo.patch(owner, 'direct', peer, msg.id, {
        'text': ready.text,
        'status': 'sending',
      });
      if (!current()) throw StateError('Attachment cancelled');
      if (_contact?.id == peer) {
        _saved[msg.id] = ready;
        state = ChatState(
          messages: state.messages
              .map((m) => m.id == msg.id ? ready : m)
              .toList(),
          isLoadingHistory: state.isLoadingHistory,
        );
      }
      await _queueDirect(recipient, ready);
      await staged.discard();
    } finally {
      TransferProgress.active.finish(msg.mediaNonce);
    }
  }

  /// Forwards one or more messages to another contact without switching active chat.
  Future<bool> forwardMessagesTo(
    SaysoContact target,
    List<ChatMessage> messages, {
    required String owner,
  }) async {
    // A group can be the first chat opened, before initChat has run.
    if (owner.isEmpty ||
        owner != StorageService.historyOwner ||
        messages.isEmpty) {
      return false;
    }
    var peerPubKey = target.identityPublicKey.trim();
    if (peerPubKey.isEmpty) {
      final fresh = await peerProfile(owner, target.id);
      peerPubKey = fresh?.identityPublicKey ?? '';
    }
    if (peerPubKey.isEmpty) return false;

    bool allOk = true;
    final repo = StorageService.historyRepository;
    for (final m in messages) {
      if (StorageService.historyOwner != owner) return false;
      final tempId = MessageOutbox.newId();
      PendingMedia? staged;
      try {
        var text = m.text;
        final media = m.mediaPayload;
        if (media != null && PendingMedia.trackedId(media) != null) {
          staged = PendingMedia(owner, target.id, tempId);
          text = jsonEncode(
            await staged.stageForward(
              media,
              current: () => StorageService.historyOwner == owner,
            ),
          );
          if (owner != StorageService.historyOwner) {
            await staged.discard();
            return false;
          }
        } else if (m.album != null) {
          text = jsonEncode({...media!}..remove('album'));
        }
        final fwd = ChatMessage(
          id: tempId,
          senderId: owner,
          text: text,
          isMe: true,
          timestamp: DateTime.now(),
          status: MessageStatus.sending,
        );
        final recipient = target.copyWith(identityPublicKey: peerPubKey);
        if (staged == null) {
          await _queueDirect(recipient, fwd);
        } else {
          _uploading.add(tempId);
          await repo.upsertBatch(owner, 'direct', target.id, [fwd.toMap()]);
          await _uploadDirect(recipient, fwd);
        }
        if (StorageService.historyOwner != owner) return false;
        ref
            .read(conversationsProvider.notifier)
            .onMessageSent(
              target,
              fwd.previewText,
              fwd.timestamp,
              messageId: fwd.id,
            );
      } catch (_) {
        allOk = false;
        if (staged != null && owner == StorageService.historyOwner) {
          if (repo.contains(owner, 'direct', target.id, tempId)) {
            await repo.patch(owner, 'direct', target.id, tempId, {'status': 'failed'});
          } else {
            await staged.discard();
          }
        }
      } finally {
        _uploading.remove(tempId);
      }
    }
    if (_contact?.id == target.id && owner == StorageService.historyOwner) {
      final existing = await repo.loadLatest(
        owner,
        'direct',
        target.id,
        limit: state.messages.length + messages.length,
      );
      if (_contact?.id == target.id) {
        state = ChatState(
          messages: existing.map(ChatMessage.fromMap).toList(),
          isLoadingHistory: false,
        );
      }
    }
    return allOk;
  }

  (String, ChatMessage?) _decodeEnvelope(String rawPlaintext) {
    if (rawPlaintext.startsWith('{"sayso_type"')) {
      try {
        final map = jsonDecode(rawPlaintext) as Map<String, dynamic>;
        final replyRaw = map['reply_to'];
        ChatMessage? replied;
        if (replyRaw is Map) {
          final replySenderId = replyRaw['sender_id']?.toString() ?? '';
          replied = ChatMessage(
            id: replyRaw['id']?.toString() ?? '',
            senderId: replySenderId,
            text: replyRaw['text']?.toString() ?? '',
            isMe: _myId.isNotEmpty && replySenderId == _myId,
          );
        }
        if (map['sayso_type'] == 'reply') {
          return (map['text']?.toString() ?? rawPlaintext, replied);
        }
        return (rawPlaintext, replied);
      } catch (_) {}
    }
    return (rawPlaintext, null);
  }

  void _markMessageFailed(String messageId) {
    bool changed = false;
    final updated = state.messages.map((m) {
      if (m.id == messageId && m.status == MessageStatus.sending) {
        changed = true;
        return m.copyWith(status: MessageStatus.failed);
      }
      return m;
    }).toList();

    if (changed && _contact != null) {
      state = ChatState(
        messages: updated,
        isLoadingHistory: state.isLoadingHistory,
      );
      _saveToHive(_contact!.id, updated);
    }
  }

  Future<void> resendMessage(String messageId) async {
    final recipient = _contact;
    final owner = _myId;
    final index = state.messages.indexWhere((m) => m.id == messageId);
    if (index < 0 ||
        recipient == null ||
        owner.isEmpty ||
        StorageService.historyOwner != owner) {
      return;
    }
    final msg = state.messages[index];
    if (!msg.isMe ||
        msg.senderId != owner ||
        msg.isDeleted ||
        msg.status != MessageStatus.failed) {
      return;
    }
    final pending = msg.copyWith(status: MessageStatus.sending);
    final updated = List<ChatMessage>.from(state.messages)..[index] = pending;
    state = ChatState(
      messages: updated,
      isLoadingHistory: state.isLoadingHistory,
    );
    try {
      if (pending.mediaPayload?['pending_upload'] == true) {
        await _uploadDirect(recipient, pending);
      } else {
        await _queueDirect(recipient, pending);
      }
    } catch (_) {
      if (_contact?.id == recipient.id &&
          owner == StorageService.historyOwner) {
        _markMessageFailed(messageId);
      }
    }
  }

  // The socket echoes both changes after the write succeeds. Until then keep
  // the original bubble, especially when a queued send has no server ID yet.
  bool deleteMessageForEveryone(String messageId) {
    final msg = state.messages.where((m) => m.id == messageId).firstOrNull;
    if (_contact == null ||
        msg == null ||
        !msg.isMe ||
        !msg.canChangeOnServer) {
      return false;
    }
    return WebSocketService.sendDeleteMessage(_contact!.id, messageId);
  }

  bool toggleReaction(String messageId, String emoji) {
    final index = state.messages.indexWhere((m) => m.id == messageId);
    if (_contact == null || index < 0) return false;
    final msg = state.messages[index];
    final next = msg.reaction == emoji ? '' : emoji;
    if (!msg.canChangeOnServer ||
        !sendReaction(_contact!.id, messageId, next)) {
      return false;
    }
    _setReaction(index, next);
    return true;
  }

  void _setReaction(int index, String? emoji) {
    if (_contact == null || index < 0) return;
    final msg = state.messages[index];
    final next = emoji == null || emoji.isEmpty ? null : emoji;
    if (msg.isDeleted || msg.reaction == next) return;
    final updated = List<ChatMessage>.of(state.messages);
    updated[index] = msg.copyWith(reaction: next, clearReaction: next == null);
    state = ChatState(messages: updated, isLoadingHistory: state.isLoadingHistory);
    _saveToHive(_contact!.id, updated);
  }

  void deleteMessage(ChatMessage msg) {
    if (_contact == null) return;
    _removeIds([msg.id]);
    final updated = state.messages.where((m) => m.id != msg.id).toList();
    state = ChatState(
      messages: updated,
      isLoadingHistory: state.isLoadingHistory,
    );
    if (_contact != null) {
      _saveToHive(_contact!.id, updated);
      final lastMsg = updated.isNotEmpty ? updated.last : null;
      ref
          .read(conversationsProvider.notifier)
          .onMessageDeleted(
            _contact!.id,
            newLastText: lastMsg?.text,
            newLastTime: lastMsg?.timestamp,
            newIsLastMe: lastMsg?.isMe,
          );
    }
  }

  /// Toggle star on one or more messages (if all are starred, unstar them; else star them)
  void toggleStarMessages(List<String> messageIds) {
    if (_contact == null || messageIds.isEmpty) return;

    final targetMessages = state.messages
        .where((m) => messageIds.contains(m.id))
        .toList();
    if (targetMessages.isEmpty) return;

    final allStarred = targetMessages.every((m) => m.isStarred);
    final newStarredState = !allStarred;

    final updated = state.messages.map((m) {
      if (messageIds.contains(m.id)) {
        return m.copyWith(isStarred: newStarredState);
      }
      return m;
    }).toList();

    state = ChatState(
      messages: updated,
      isLoadingHistory: state.isLoadingHistory,
    );
    _saveToHive(_contact!.id, updated);
  }

  /// Batch delete messages (Delete for Me)
  void deleteMessages(List<String> messageIds) {
    if (_contact == null || messageIds.isEmpty) return;

    _removeIds(messageIds);
    final updated = state.messages
        .where((m) => !messageIds.contains(m.id))
        .toList();
    state = ChatState(
      messages: updated,
      isLoadingHistory: state.isLoadingHistory,
    );
    _saveToHive(_contact!.id, updated);
    final lastMsg = updated.isNotEmpty ? updated.last : null;
    ref
        .read(conversationsProvider.notifier)
        .onMessageDeleted(
          _contact!.id,
          newLastText: lastMsg?.text,
          newLastTime: lastMsg?.timestamp,
          newIsLastMe: lastMsg?.isMe,
        );
  }

  void _removeIds(Iterable<String> ids) {
    for (final id in ids) {
      if (_saved.remove(id)?.mediaPayload?['pending_upload'] == true) {
        unawaited(PendingMedia(_myId, _contact!.id, id).discard());
      }
      unawaited(MessageOutbox.instance.remove(_myId, _contact!.id, id));
      unawaited(
        StorageService.historyRepository
            .markDeleted(_myId, 'direct', _contact!.id, id)
            .catchError((Object e) {
              debugPrint('History deletion failed');
            }),
      );
    }
  }

  void _saveToHive(String contactId, List<ChatMessage> messages) {
    if (contactId != _contact?.id ||
        _myId.isEmpty ||
        _myId != StorageService.historyOwner) {
      return;
    }
    final changed = messages.where((m) => !identical(_saved[m.id], m)).toList();
    if (changed.isEmpty) return;
    for (final m in changed) {
      _saved[m.id] = m;
    }
    unawaited(
      StorageService.historyRepository
          .upsertBatch(
            _myId,
            'direct',
            contactId,
            changed.map((m) => m.toMap()).toList(),
          )
          .then<void>(
            (_) {},
            onError: (Object e) {
              for (final m in changed) {
                if (identical(_saved[m.id], m)) _saved.remove(m.id);
              }
              debugPrint('History persistence failed');
            },
          ),
    );
  }

  void cleanup() {
    _clearListener?.cancel();
    _clearListener = null;
    _oldestLocal = null;
    _saved.clear();
    WebSocketService.removeReconnectCallback(_onReconnect);
    WebSocketService.removeListener(_onMessageReceived);
  }
}
