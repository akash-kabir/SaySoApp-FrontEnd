import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/group_timeline_row.dart';
import 'package:sayso_app/models/chat_models.dart';
import 'package:sayso_app/models/group_confirmation.dart';
import 'package:sayso_app/models/message_format.dart';

void main() {
  test('failed group enqueue keeps the original photo draft for retry', () {
    final draft = {
      'sayso_type': 'media',
      'media_type': 'image',
      'url': '',
      'pending_upload': true,
      'upload_version': 7,
      'nonce': 'photo',
    };
    final item = groupTimelineRow('local', {
      'isMe': true,
      'pending': true,
      'mediaJson': jsonEncode(draft),
    }, live: false);
    item.finishUpload(
      jsonEncode({
        ...draft,
        'url': 'https://example.invalid/file.enc',
        'pending_upload': false,
      }),
      imageUrl: 'https://example.invalid/file.enc',
    );
    expect(item.fail(), isTrue);
    item.restoreDraft(draft);
    final saved = groupTimelineRow(
      'local',
      item.takeChanges('me')!,
      live: false,
    );
    expect(saved.failed, isTrue);
    expect(saved.row.photoUrls, isEmpty);
    saved.retryUpload();
    expect(saved.media?.mediaPayload, draft);
  });

  test('a group receipt updates the existing bubble and survives a reload', () {
    final item = groupTimelineRow('msg', {
      'isMe': true,
      'status': 'sent',
    }, live: false);
    expect(item.markDelivered(), isTrue);
    expect(item.markDelivered(), isFalse);
    expect(item.row.status, MessageReceiptStatus.delivered);
    item.react('like');
    final stored = item.takeChanges('me')!;
    expect(
      groupTimelineRow('msg', stored, live: false).row.status,
      MessageReceiptStatus.delivered,
    );
    expect(
      groupTimelineRow('peer', {'isMe': false}, live: false).markDelivered(),
      isFalse,
    );
  });
  test('chat timestamps preserve midnight, noon, and unpadded hours', () {
    expect(messageTime(DateTime(2026, 1, 1)), '12:00 AM');
    expect(messageTime(DateTime(2026, 1, 1, 12, 5)), '12:05 PM');
    expect(messageTime(DateTime(2026, 1, 1, 13, 30)), '1:30 PM');
    expect(voiceTime(0), '0:00');
    expect(voiceTime(125), '2:05');
  });

  test(
    'group rows preserve identity, reply and pending versus live receipts',
    () {
      final data = {
        'clientId': 'local',
        'pending': true,
        'replyToId': 'parent',
        'timestampMs': 1234,
        'text': 'Hi',
      };
      final saved = groupTimelineRow('acked', data, live: false);
      expect(saved.row.id, 'acked');
      expect(saved.row.clientId, 'local');
      expect(saved.row.replyToId, 'parent');
      expect(saved.row.status, MessageReceiptStatus.sending);
      expect(saved.time.millisecondsSinceEpoch, 1234);
      expect(saved.media, isNull);
      expect(
        groupTimelineRow('acked', data, live: true).row.status,
        MessageReceiptStatus.read,
      );
      expect(
        groupTimelineRow('acked', {}, live: false).row.status,
        MessageReceiptStatus.sent,
      );
    },
  );

  test(
    'older voice rows retain duration fallback and real duration takes priority',
    () {
      for (final duration in [0, 1500]) {
        final item = groupTimelineRow('a', {
          'isVoiceNote': true,
          'voiceDuration': '1:03',
          'senderId': 'alice',
          'audioJson': jsonEncode({
            'sayso_type': 'audio',
            'duration_ms': duration,
          }),
        }, live: false);
        expect(item.media!.isAudio, isTrue);
        expect(item.media!.id, item.row.id);
        expect(item.media!.timestamp, item.time);
        expect(item.media!.senderId, 'alice');
        expect(item.media!.mediaDurationMs, duration == 0 ? 63000 : duration);
      }
    },
  );

  test('only local legacy photos are promoted to media', () {
    for (final url in ['/api/foo', 'https://example.com/file', '/local/file']) {
      final item = groupTimelineRow('img', {
        'hasPhotos': true,
        'photoUrls': [url],
      }, live: false);
      expect(item.row.photoUrls, [url]);
      expect(item.media?.mediaUrl, url.startsWith('/local') ? url : null);
    }
  });

  test('history sorts by millisecond then ID without detaching media', () {
    final rows = {
      for (final id in ['z', 'b', 'a'])
        id: groupTimelineRow(id, {
          'timestampMs': id == 'a' ? 2 : 1,
          'hasPhotos': true,
          'photoUrls': ['/local/$id'],
        }, live: false),
    };
    sortGroupTimeline(rows);
    expect(rows.keys, ['b', 'z', 'a']);
    for (final entry in rows.values) {
      expect(entry.media!.mediaUrl, '/local/${entry.row.id}');
      expect(entry.media!.timestamp, entry.time);
      expect(entry.takeChanges('owner'), isNull);
    }
  });

  test(
    'reaction writes retain legacy fields and retry only the latest snapshot',
    () {
      const audio = '{"sayso_type":"audio"}';
      final entry = groupTimelineRow('a', {
        'audioJson': audio,
        'voiceDuration': '0:24',
        'isVoiceNote': true,
        'senderId': 'alice',
        'legacy': 42,
      }, live: false);
      entry.react('like');
      final first = entry.takeChanges('owner')!;
      expect(first['audioJson'], audio);
      expect(first['legacy'], 42);
      expect(first['senderId'], 'alice');
      expect(first['singleReaction'], 'like');
      expect(jsonDecode(first['mediaJson'])['duration_ms'], 24000);
      entry.react(null);
      final latest = entry.takeChanges('owner')!;
      expect(latest['singleReaction'], isNull);
      entry.saveFailed(first);
      expect(entry.takeChanges('owner'), isNull);
      entry.saveFailed(latest);
      expect(entry.takeChanges('owner'), latest);
      expect(entry.takeChanges('owner'), isNull);
    },
  );

  test('a refresh keeps the pending photos after the confirmed ones', () {
    final rows = {
      for (var i = 0; i < 8; i++)
        'm$i': groupTimelineRow('m$i', {
          'pending': i >= 2,
          'isMe': true,
          'timestampMs': (i >= 2 ? 1000 : 2000) + i,
        }, live: false),
    };
    sortGroupTimeline(rows);
    expect(rows.keys, orderedEquals(List.generate(8, (i) => 'm$i')));
  });

  test('failed attachment retry updates payload, photos and ACK together', () {
    final entry = groupTimelineRow('local', {
      'isMe': true,
      'status': 'failed',
      'senderId': 'owner',
      'timestampMs': 1234,
      'mediaJson':
          '{"sayso_type":"media","media_type":"image","pending_upload":true}',
    }, live: false);
    expect(entry.failed, isTrue);
    expect(entry.media!.status.name, 'failed');
    expect(entry.canChangeOnServer, isFalse);
    entry.retryUpload();
    expect(entry.media!.status.name, 'sending');
    final retry = entry.takeChanges('owner')!;
    expect(retry['pending'], isTrue);
    expect(retry.containsKey('status'), isFalse);
    expect(entry.row.status, MessageReceiptStatus.sending);
    const ready =
        '{"sayso_type":"media","media_type":"image","url":"/uploaded"}';
    entry.finishUpload(ready, imageUrl: '/uploaded');
    final sent = entry.takeChanges('owner')!;
    expect(sent['mediaJson'], ready);
    expect(sent['photoUrls'], ['/uploaded']);
    expect(entry.outboxRow, same(sent));
    confirmOutgoingGroupMessage({'local': entry}, 'local', 'server');
    expect(entry.media!.id, 'server');
    expect(entry.media!.status.name, 'sent');
    expect(entry.media!.timestamp, entry.time);
    expect(entry.row.hasPhotos, isTrue);
    expect(entry.canChangeOnServer, isTrue);
    expect(entry.outboxRow['timestampMs'], 1234);
    expect(entry.takeChanges('owner'), isNull);
    entry.react('like');
    final updated = entry.takeChanges('owner')!;
    expect(updated['timestampMs'], 1234);
    expect(updated['id'], 'server');
    expect(updated['mediaJson'], ready);
  });
}
