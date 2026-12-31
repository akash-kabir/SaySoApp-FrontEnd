import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/services/notification/chat_alerts.dart';
import 'package:sayso_app/services/notification/notification_inbox.dart';

void main() {
  test('local previews match the incoming sender and ignore unsafe rows', () {
    const direct = {'is_me': false, 'sender_id': 'p', 'text': 'hi'};
    const group = {'isMe': false, 'senderId': 'p', 'text': 'hello'};
    final preview = NotificationInbox.previewFor;
    expect(preview(direct, 'p', false), 'hi');
    expect(preview(group, 'p', true), 'hello');
    expect(preview(direct, 'other', false), isNull);
    expect(preview(group, 'other', true), isNull);
    expect(preview({...direct, 'is_me': true}, 'p', false), isNull);
    expect(preview({...direct, 'is_deleted': true}, 'p', false), isNull);
    expect(preview({...group, 'isDeleted': true}, 'p', true), isNull);
    expect(preview({...group, 'missingKey': true}, 'p', true), isNull);
    expect(
      preview({...direct, 'text': '[Encrypted message]'}, 'p', false),
      isNull,
    );
    final photo = preview(
      {
        ...group,
        'mediaJson':
            '{"sayso_type":"media","media_type":"image","url":"private"}',
      },
      'p',
      true,
    );
    expect(ChatAlerts.previewText(photo!), 'Photo');
  });

  test('direct text, group text and replies show only the new message', () {
    expect(ChatAlerts.previewText('hello\nthere'), 'hello there');
    expect(ChatAlerts.previewText('{"text":"hi","replyToText":"old"}'), 'hi');
    expect(
      ChatAlerts.previewText(
        '{"sayso_type":"reply","text":"new","reply_to":{"text":"old"}}',
      ),
      'new',
    );
    expect(ChatAlerts.previewText('x' * 300), '${'x' * 179}…');
  });

  test('attachments show a label without any wire fields', () {
    String label(String kind, [String? file]) => ChatAlerts.previewText(
      jsonEncode({
        'sayso_type': 'media',
        'media_type': kind,
        'media_key': 'private',
        'url': 'private',
        'file_name': file,
      }),
    );
    expect(label('image'), 'Photo');
    expect(label('video'), 'Video');
    expect(label('file', 'clip.MP4'), 'Video');
    expect(label('audio'), 'Voice message');
    expect(label('file', 'private.pdf'), 'File');
    expect(label('unknown'), 'New message');
    expect(
      ChatAlerts.previewText('{"sayso_type":"grp_e2ee","cipher":"private"}'),
      'New message',
    );
    expect(ChatAlerts.previewText('{"media_key":"private"'), 'New message');
  });
}
