import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:sayso_app/components/chat/stacked_media_cards.dart';
import 'package:sayso_app/components/chat/chat_media.dart';
import 'package:sayso_app/features/chat/presentation/widgets/image_bubble.dart';
import 'package:sayso_app/features/chat/presentation/screens/photo_viewer_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_timeline.dart';
import 'package:sayso_app/components/chat/group_timeline_row.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart'
    as domain;
import 'package:sayso_app/models/chat_models.dart';
import 'package:sayso_app/models/reply_index.dart';

void main() {
  domain.ChatMessage media(
    String id, {
    String sender = 'peer',
    bool mine = false,
    String type = 'image',
    bool deleted = false,
  }) => domain.ChatMessage(
    id: id,
    senderId: sender,
    isMe: mine,
    isDeleted: deleted,
    text: '{"sayso_type":"media","media_type":"$type"}',
  );

  final stacks = <String, List<domain.ChatMessage>>{};
  List<bool> render(
    List<domain.ChatMessage> messages, {
    bool group = false,
    List<int> seconds = const [0, 1, 2],
    bool reply = false,
  }) {
    final rows = [
      for (final m in messages)
        ChatMessage(
          id: m.id,
          text: '',
          isMe: m.isMe,
          replyToId: reply && m.id == 'b' ? 'a' : null,
        ),
    ];
    final replies = ReplyIndex(rows);
    final byId = {for (final m in messages) m.id: m};
    final times = [
      for (int i = 0; i < rows.length; i++)
        DateTime(2026, 1, 1, 0, 0, seconds[i]),
    ];
    return [
      for (var i = 0; i < rows.length; i++)
        shouldSkipMediaRow(
          i,
          rows: rows,
          times: times,
          replies: replies,
          byId: byId,
          stacks: stacks,
          isGroup: group,
        ),
    ];
  }

  setUp(stacks.clear);
  test(
    'album boundaries and selection order survive slow and reordered uploads',
    () {
      final a = media('a').inAlbum('one', 0, 2);
      final b = media('b').inAlbum('one', 1, 2);
      final c = media('c').inAlbum('two', 0, 3);
      for (final group in [false, true]) {
        expect(render([b, a, c], seconds: [0, 200, 201], group: group), [
          true,
          false,
          false,
        ]);
        expect(stacks['a'], [a, b]);
        expect(render([a, media('d')], group: group), [false, false]);
      }
      expect(media('d').inAlbum('bad', 3, 3).album, isNull);
      expect(media('e').inAlbum('bad', 0, 999).album, isNull);
    },
  );
  test('group album membership survives upload, storage and reload', () {
    final entries = [
      for (final id in ['g1', 'g2', 'g3'])
        GroupTimelineRow.outgoing(
          ChatMessage(id: id, isMe: true, text: ''),
          DateTime(2026),
          media: media(id, mine: true),
        ),
    ];
    GroupTimelineRow.labelAlbum(entries);
    for (var i = 0; i < entries.length; i++) {
      final row = entries[i];
      row.finishUpload(
        jsonEncode({...row.media!.mediaPayload!, 'url': '/api/media/files/$i'}),
      );
      final saved = row.takeChanges('me')!;
      expect(groupTimelineRow(row.row.id, saved, live: false).media!.album, (
        id: 'g1',
        index: i,
        count: 3,
      ));
    }
  });
  testWidgets('eight photos show four tiles and open the tapped item', (
    tester,
  ) async {
    final photos = List.generate(
      8,
      (i) => media('photo-$i', mine: true).copyWith(
        text:
            '{"sayso_type":"media","media_type":"image","url":"","pending_upload":true}',
        status: domain.MessageStatus.sending,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: StackedMediaCards(messages: photos, isMe: true)),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(ImageBubble), findsNWidgets(4));
    expect(find.text('+4'), findsOneWidget);
    await tester.tap(find.text('+4'));
    // The upload indicator is continuously animated while sending.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final gallery = tester.widget<PhotoStackViewerScreen>(
      find.byType(PhotoStackViewerScreen),
    );
    expect(gallery.messages, orderedEquals(photos));
    expect(gallery.initialIndex, 3);
    await tester.drag(find.byType(PageView), const Offset(-640, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('5 / 8'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(0, 70));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('5 / 8'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(0, 210));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PhotoStackViewerScreen), findsNothing);
    expect(find.text('+4'), findsOneWidget);
  });
  for (final group in [false, true]) {
    testWidgets('group=$group, late first photo keeps other tiles in place', (
      tester,
    ) async {
      final items = <domain.ChatMessage>[];
      Rect? bounds;
      Rect? third;
      for (final i in [2, 0, 3, 1]) {
        items.add(media('p$i').inAlbum('set', i, 4));
        render(items, group: group, seconds: [0, 1, 2, 3]);
        final album = buildChatMedia(
          items.last,
          isMe: false,
          isGroup: group,
          allMessages: items,
          stack: stacks[items.last.id],
        );
        await tester.pumpWidget(MaterialApp(home: Center(child: album)));
        final rect = tester.getRect(find.byType(StackedMediaCards));
        final tile = tester.getRect(
          find.byWidgetPredicate(
            (widget) => widget is ImageBubble && widget.msg.id == 'p2',
          ),
        );
        expect(rect, bounds ??= rect);
        expect(tile, third ??= tile);
        expect(tile.bottomLeft, rect.bottomLeft);
      }
      final old = items.first.copyWith(timestamp: DateTime(2020));
      expect(albumDisplayCount([old]), 1);
    });
    testWidgets(
      'group=$group, sender grid stays fixed through acknowledgments',
      (tester) async {
        final photos = List.generate(
          8,
          (i) => media(
            'p$i',
            mine: true,
          ).inAlbum('set', i, 8).copyWith(status: domain.MessageStatus.sending),
        );
        List<Rect>? initial;
        for (var i = 0; i <= photos.length; i++) {
          render(photos, group: group, seconds: List.generate(8, (i) => i));
          final album = buildChatMedia(
            photos.last,
            isMe: true,
            isGroup: group,
            allMessages: photos,
            stack: stacks[photos.last.id],
          );
          await tester.pumpWidget(MaterialApp(home: Center(child: album)));
          final tiles = List.generate(
            4,
            (n) => tester.getRect(find.byType(ImageBubble).at(n)),
          );
          expect(tiles, initial ??= tiles);
          expect(find.text('+4'), findsOneWidget);
          if (i < photos.length) {
            photos[i] = photos[i].copyWith(
              id: 'ack$i',
              status: domain.MessageStatus.sent,
            );
          }
        }
      },
    );
    for (final count in [2, 3, 4, 8]) {
      testWidgets('group=$group, $count photos reserve one stable grid', (
        tester,
      ) async {
        Rect? grid;
        Rect? first;
        for (var n = 1; n <= count; n++) {
          final messages = List.generate(
            n,
            (i) => media('p$i').inAlbum('set', i, count),
          );
          final album = buildChatMedia(
            messages.last,
            isMe: false,
            isGroup: group,
            allMessages: messages,
            stack: messages,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(body: Center(child: album)),
            ),
          );
          await tester.pump();
          final bounds = tester.getRect(find.byType(StackedMediaCards));
          final tile = tester.getRect(find.byType(ImageBubble).first);
          expect(bounds, grid ??= bounds);
          expect(tile, first ??= tile);
          expect(find.byType(ImageBubble), findsNWidgets(n.clamp(1, 4)));
          if (count == 8) expect(find.text('+4'), findsOneWidget);
          if (n == 2) {
            final second = tester.getRect(find.byType(ImageBubble).at(1));
            expect(second.left - tile.right, closeTo(2, 0.01));
            expect(second.top, tile.top);
            if (count == 3) {
              expect(tile.height, closeTo(2 * second.height + 2, 0.01));
            }
          }
          expect(tester.takeException(), isNull);
        }
      });
    }
  }
  test(
    'eight pending photos stay stacked through each upload and expose failed retries',
    () {
      final items = List.generate(
        8,
        (i) => media('$i', mine: true).copyWith(
          status: domain.MessageStatus.sending,
          text:
              '{"sayso_type":"media","media_type":"image","pending_upload":true}',
        ),
      );
      final times = List.generate(8, (i) => i);
      for (var i = 0; i <= items.length; i++) {
        for (final group in [true, false]) {
          expect(
            render(items, group: group, seconds: times).where((skip) => !skip),
            hasLength(1),
          );
          expect(stacks[items.last.id], orderedEquals(items));
        }
        if (i < items.length) items[i] = media('sent-$i', mine: true);
      }
      items[3] = items[3].copyWith(status: domain.MessageStatus.failed);
      expect(render(items, seconds: times)[3], isFalse);
      expect(stacks[items.last.id], hasLength(4));
    },
  );
  test(
    'mixed media groups by consecutive gaps and keeps chronological order',
    () {
      final items = [media('a'), media('b', type: 'video'), media('c')];
      expect(render(items, seconds: [0, 119, 238]), [true, true, false]);
      expect(stacks['c']!.map((m) => m.id), ['a', 'b', 'c']);
      expect(render(items, seconds: [0, 120, 121]), [false, true, false]);
      expect(stacks['c']!.map((m) => m.id), ['b', 'c']);
      expect(render(items, seconds: [121, 1, 0]), [false, true, false]);
    },
  );
  test('groups also require matching sender IDs', () {
    final items = [media('a'), media('b', sender: 'other')];
    expect(render(items, group: true), [false, false]);
    expect(render(items), [true, false]);
    expect(render([items.first, media('b', mine: true)]), [false, false]);
  });
  test('linked replies, deleted media and audio break a stack', () {
    final items = [media('a'), media('b')];
    expect(render(items), [true, false]);
    expect(render(items, reply: true), [false, false]);
    expect(stacks, isEmpty);
    for (final mid in [media('b', deleted: true), media('b', type: 'audio')]) {
      expect(render([items.first, mid, media('c')]), [false, false, false]);
    }
  });
}
