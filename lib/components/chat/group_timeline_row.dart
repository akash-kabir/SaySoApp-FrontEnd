import 'dart:convert';

import '../../features/chat/presentation/providers/chat_provider.dart'
    as domain;
import '../../models/chat_models.dart';

/// One entry owns both the bubble and the fields that survive a history write.
class GroupTimelineRow {
  GroupTimelineRow.outgoing(
    this._row,
    this.time, {
    this._media,
  }) : _fields = {'pending': true},
       _dirty = true;

  GroupTimelineRow._stored(this._row, this.time, this._media, this._fields)
    : _dirty = false;

  DateTime time;
  ChatMessage _row;
  domain.ChatMessage? _media;
  Map<String, dynamic> _fields;
  bool _dirty;

  ChatMessage get row => _row;
  domain.ChatMessage? get media => _media;
  String? get senderId => _fields['senderId']?.toString() ?? media?.senderId;
  bool get failed => _fields['status'] == 'failed';
  bool get canChangeOnServer => _fields['pending'] != true && !failed;
  Map<String, dynamic> get outboxRow => _fields;

  void react(String? emoji) {
    _row = row.copyWith(
      singleReaction: emoji,
      clearSingleReaction: emoji == null,
    );
    _dirty = true;
  }

  bool fail() {
    if (!row.isMe || _fields['pending'] != true) return false;
    _fields = {..._fields, 'pending': false, 'status': 'failed'};
    _media = media?.copyWith(status: domain.MessageStatus.failed);
    _dirty = true;
    return true;
  }

  void retryUpload() {
    _fields = {..._fields, 'pending': true}..remove('status');
    _row = row.copyWith(status: MessageReceiptStatus.sending);
    _media = media?.copyWith(status: domain.MessageStatus.sending);
    _dirty = true;
  }

  void finishUpload(String payload, {String? imageUrl}) {
    _media = media!.copyWith(text: payload);
    if (imageUrl != null) {
      _row = row.copyWith(hasPhotos: true, photoUrls: [imageUrl]);
    }
    _dirty = true;
  }

  // The upload finished but the message could not be queued. Keep the
  // encrypted draft and its original membership version available for retry.
  void restoreDraft(Map<String, dynamic> data) {
    _media = media!.copyWith(text: jsonEncode(data));
    _row = row.copyWith(hasPhotos: false, photoUrls: const []);
    _dirty = true;
  }

  static void labelAlbum(Iterable<GroupTimelineRow> batch) {
    final photos = batch
        .where(
          (e) => e.row.replyToId == null && e.media?.isStackableMedia == true,
        )
        .toList();
    if (photos.length < 2) return;
    for (var i = 0; i < photos.length; i++) {
      final entry = photos[i];
      entry._media = entry.media!.inAlbum(
        photos.first.row.id,
        i,
        photos.length,
      );
      entry._dirty = true;
    }
  }

  bool markDelivered() {
    if (!row.isMe ||
        !canChangeOnServer ||
        row.isDeleted ||
        row.status != MessageReceiptStatus.sent) {
      return false;
    }
    _row = row.copyWith(status: MessageReceiptStatus.delivered);
    _fields = {..._fields, 'status': 'delivered'};
    return true;
  }

  /// Keep the canonical bubble, time and media when history won the race.
  void confirm(
    String serverId,
    GroupTimelineRow local,
    Map<String, dynamic>? saved,
  ) {
    final clientId = local.row.id;
    if (identical(this, local)) {
      final ms = saved?['timestampMs'];
      if (ms is int) time = DateTime.fromMillisecondsSinceEpoch(ms);
      _row = row.copyWith(
        id: serverId,
        timestamp: saved?['timestamp']?.toString(),
        status: MessageReceiptStatus.sent,
      );
      _media = media?.copyWith(
        id: serverId,
        timestamp: time,
        status: domain.MessageStatus.sent,
      );
    } else {
      _media ??= local.media?.copyWith(id: serverId);
    }
    _fields = {
      ...local._fields,
      ..._fields,
      ...?saved,
      'id': serverId,
      'pending': false,
      'status': row.status == MessageReceiptStatus.delivered
          ? 'delivered'
          : 'sent',
      'clientId': clientId,
    };
    if (saved?['status'] == 'delivered') markDelivered();
  }

  Map<String, dynamic>? takeChanges(String owner) {
    if (!_dirty) return null;
    _dirty = false;
    return _fields = {
      ..._fields,
      'id': row.id,
      'senderId':
          media?.senderId ?? _fields['senderId'] ?? (row.isMe ? owner : null),
      'pending': row.status == MessageReceiptStatus.sending && !failed,
      'senderName': row.senderName,
      'senderAvatar': row.senderAvatar,
      'text': row.text,
      'timestamp': row.timestamp,
      'timestampMs': time.millisecondsSinceEpoch,
      'isMe': row.isMe,
      'hasPhotos': row.hasPhotos,
      'photoUrls': row.photoUrls,
      'singleReaction': row.singleReaction,
      'clientId': ?row.clientId,
      'replyToId': row.replyToId,
      'replyToSender': row.replyToSender,
      'replyToText': row.replyToText,
      'isVoiceNote': row.isVoiceNote,
      'voiceDuration': row.voiceDuration,
      'mediaJson': ?media?.text,
    };
  }

  void saveFailed(Map<String, dynamic> snapshot) {
    if (identical(snapshot, _fields)) _dirty = true;
  }
}

void sortGroupTimeline(Map<String, GroupTimelineRow> rows) {
  final sorted = rows.entries.toList()
    ..sort((a, b) {
      // Confirmations replace local timestamps one at a time. Keep unsent
      // photos behind the accepted ones when a replay sorts the timeline.
      final leftPending =
          a.value.row.status == MessageReceiptStatus.sending && !a.value.failed;
      final rightPending =
          b.value.row.status == MessageReceiptStatus.sending && !b.value.failed;
      if (leftPending != rightPending) return leftPending ? 1 : -1;
      final cmp = a.value.time.millisecondsSinceEpoch.compareTo(
        b.value.time.millisecondsSinceEpoch,
      );
      return cmp == 0 ? a.key.compareTo(b.key) : cmp;
    });
  rows
    ..clear()
    ..addEntries(sorted);
}

/// Convert a stored or live group row once, keeping display and attachment IDs in sync.
GroupTimelineRow groupTimelineRow(
  String id,
  Map<String, dynamic> m, {
  required bool live,
}) {
  final tsMs = (m['timestampMs'] as num?)?.toInt();
  final msgTime = tsMs != null
      ? DateTime.fromMillisecondsSinceEpoch(tsMs)
      : DateTime.now();

  final photoUrls =
      (m['photoUrls'] as List?)?.map((e) => e.toString()).toList() ??
      const <String>[];

  final row = ChatMessage(
    id: id,
    senderName: m['senderName']?.toString(),
    senderAvatar: m['senderAvatar']?.toString(),
    text: m['text']?.toString() ?? '',
    timestamp: m['timestamp']?.toString() ?? '',
    isMe: m['isMe'] == true,
    hasPhotos: m['hasPhotos'] == true,
    photoUrls: photoUrls,
    singleReaction: m['singleReaction']?.toString(),
    clientId: m['clientId']?.toString(),
    isDeleted: m['isDeleted'] == true,
    replyToId: m['replyToId']?.toString(),
    replyToSender: m['replyToSender']?.toString(),
    replyToText: m['replyToText']?.toString(),
    isVoiceNote: m['isVoiceNote'] == true,
    voiceDuration: m['voiceDuration']?.toString(),
    status: live
        ? MessageReceiptStatus.read
        : m['pending'] == true
        ? MessageReceiptStatus.sending
        : m['isMe'] == true && m['status'] == 'delivered'
        ? MessageReceiptStatus.delivered
        : MessageReceiptStatus.sent,
  );
  final raw = m['mediaJson']?.toString() ?? m['audioJson']?.toString();
  String? payload;
  if (raw != null && raw.isNotEmpty) {
    payload = _normalizeMediaJson(raw, fallbackDuration: row.voiceDuration);
  } else if (row.hasPhotos && photoUrls.isNotEmpty) {
    final url = photoUrls.first;
    if (!url.startsWith('http') && !url.startsWith('/api/')) {
      payload = jsonEncode({
        'sayso_type': 'media',
        'media_type': 'image',
        'url': url,
      });
    }
  }
  final media = payload == null
      ? null
      : domain.ChatMessage(
          id: id,
          clientId: row.clientId,
          senderId: m['senderId']?.toString() ?? (row.isMe ? 'me' : 'peer'),
          text: payload,
          status: m['status'] == 'failed'
              ? domain.MessageStatus.failed
              : m['pending'] == true
              ? domain.MessageStatus.sending
              : domain.MessageStatus.sent,
          isMe: row.isMe,
          timestamp: msgTime,
        );
  return GroupTimelineRow._stored(row, msgTime, media, m);
}

int parseVoiceDurationMs(String? durationText) {
  if (durationText == null || durationText.isEmpty) return 0;
  final parts = durationText.split(':');
  if (parts.length != 2) return 0;
  final min = int.tryParse(parts[0]) ?? 0;
  final sec = int.tryParse(parts[1]) ?? 0;
  return ((min * 60) + sec) * 1000;
}

String _normalizeMediaJson(String rawJson, {String? fallbackDuration}) {
  try {
    final map = jsonDecode(rawJson);
    if (map is Map<String, dynamic>) {
      if (map['sayso_type'] == 'audio') {
        map['sayso_type'] = 'media';
        map['media_type'] = 'audio';
      }
      if (map['media_type'] == 'audio') {
        final ms = (map['duration_ms'] as num?)?.toInt() ?? 0;
        if (ms <= 0 && fallbackDuration != null) {
          final parsedMs = parseVoiceDurationMs(fallbackDuration);
          if (parsedMs > 0) {
            map['duration_ms'] = parsedMs;
          }
        }
      }
      return jsonEncode(map);
    }
  } catch (_) {}
  return rawJson;
}
