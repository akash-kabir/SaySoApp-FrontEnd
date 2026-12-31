import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_timeline.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/contacts/domain/contact_model.dart';
import 'package:sayso_app/models/chat_models.dart' show MessageReceiptStatus;
import 'package:sayso_app/services/media/media_service.dart';

Conversation row(String peer, int tick) => Conversation(
  peer: SaysoContact(
    id: peer,
    phoneHash: '',
    name: peer,
    avatarUrl: '',
    identityPublicKey: '',
  ),
  lastMessageTime: DateTime(2026, 1, 1, 0, tick),
  lastMessageId: '$tick',
  lastMessageText: 'message $tick',
  unreadCount: 1,
);

void main() {
  test(
    'a receipt preserves unrelated rows and never hides an edit or vote',
    () {
      final messages = List.generate(
        1000,
        (i) => ChatMessage(
          id: '$i',
          senderId: 'me',
          isMe: true,
          text: 'text $i',
          timestamp: DateTime(2026, 1, 1, 0, 2),
        ),
      );
      final timeline = ChatTimeline()..update(messages, 'peer');
      final old = timeline.rows;
      timeline.update(messages, 'peer');
      expect(identical(timeline.rows, old), isTrue);
      final updated = [...messages];
      updated[500] = updated[500].copyWith(status: MessageStatus.read);
      updated[700] = updated[700].copyWith(text: 'edited');
      updated.add(
        messages.last.copyWith(
          id: 'vote',
          text: '{"sayso_type":"media","media_type":"poll_vote"}',
        ),
      );
      timeline.update(updated, 'peer');
      expect(timeline.rows, hasLength(1000));
      expect(timeline.rows[500].status, MessageReceiptStatus.read);
      expect(timeline.rows[700].text, 'edited');
      expect(timeline.rows[0].timestamp, '12:02 AM');
      expect(
        timeline.rows.indexed.where((e) => identical(e.$2, old[e.$1])).length,
        998,
      );
      expect(timeline.byId.containsKey('vote'), isFalse);
      expect(timeline.reversedIndex('vote', 1), isNull);
      expect(timeline.reversedIndex('500', 0), 499);
      expect(timeline.reversedIndex('500', 1), 500);
      expect(timeline.lastReadOutgoingIndex, 500);
      timeline.update(const [], 'peer');
      expect(timeline.reversedIndex('500', 0), isNull);
      expect(timeline.lastReadOutgoingIndex, -1);
    },
  );

  testWidgets('unchanged bubble bodies are reused until layout inputs change', (
    tester,
  ) async {
    var builds = 0;
    Future<void> render(Object? inputs) => tester.pumpWidget(
      ChatBubbleBody(
        inputs: inputs,
        buildBody: () {
          builds++;
          return const SizedBox();
        },
      ),
    );
    await render(('id', false));
    await render(('id', false));
    expect(builds, 1);
    await render(('id', true));
    expect(builds, 2);
    await render(null);
    await render(null);
    expect(builds, 4);
  });

  test('pages preserve live updates, reads, removals and unvisited chats', () {
    final cached = [row('a', 1), row('b', 2), row('c', 3), row('d', 4)];
    final original = {for (final c in cached) c.peer.id: c};
    final first = mergeInboxPage(
      current: cached,
      original: original,
      page: [row('e', 9)],
      keep: (_) => true,
    );
    expect(first.map((c) => c.peer.id), ['e', 'd', 'c', 'b', 'a']);
    final next = mergeInboxPage(
      current: [
        first.first,
        row('a', 10),
        cached[1].copyWith(unreadCount: 0),
        cached.last,
      ],
      original: original,
      page: [row('a', 5), row('b', 2), row('c', 3), row('d', 6)],
      keep: (_) => true,
    );
    expect(next.map((c) => c.peer.id), ['a', 'e', 'd', 'b']);
    expect(next.last.unreadCount, 0);
    expect(next.first.lastMessageId, '10');
    expect(next[2].lastMessageId, '6');
  });

  test('worker streams exact file bytes and signed content headers', () async {
    final root = await Directory.systemTemp.createTemp('sayso_stream');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    final bytes = Uint8List.fromList(
      List.generate(256 * 1024 + 7, (i) => i % 251),
    );
    final file = await File('${root.path}/stage.enc').writeAsBytes(bytes);
    final received = server.asyncMap((request) async {
      final data = await request.fold<BytesBuilder>(
        BytesBuilder(),
        (b, chunk) => b..add(chunk),
      );
      request.response.statusCode = 200;
      await request.response.close();
      return (
        request.method,
        request.headers.contentType?.mimeType,
        request.contentLength,
        data.takeBytes(),
      );
    }).first;
    expect(
      await compute(MediaService.putFile, (
        file.path,
        'http://127.0.0.1:${server.port}/file.enc',
      )),
      isTrue,
    );
    final result = await received;
    expect(result.$1, 'PUT');
    expect(result.$2, 'application/octet-stream');
    expect(result.$3, bytes.length);
    expect(result.$4, bytes);
  });
}
