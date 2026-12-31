import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_timeline.dart';
import 'package:sayso_app/components/chat/reply_thread.dart';
import 'package:sayso_app/components/chat/imessage_bubble.dart';
import 'package:sayso_app/core/theme/app_theme.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart'
    as domain;
import 'package:sayso_app/features/chat/presentation/providers/groups_provider.dart';
import 'package:sayso_app/models/chat_models.dart';
import 'package:sayso_app/models/reply_index.dart';

const root = ChatMessage(id: 'r', text: 'Can you help me move?', isMe: false);
const other = ChatMessage(id: 'o', text: 'Can you help me move?', isMe: false);
const first = ChatMessage(
  id: '1',
  text: 'What time?',
  isMe: true,
  replyToId: 'r',
  replyToText: 'Can you help me move?',
);
const nested = ChatMessage(
  id: '2',
  text: '8:30 pm',
  isMe: false,
  replyToId: '1',
  replyToText: 'What time?',
);
const rows = [root, first, other, nested];

void main() {
  test('reply preview preserves deletion, media and legacy fallback order', () {
    const empty = ChatMessage(id: 'x', text: '', isMe: true);
    expect(
      replyPreview(
        const ChatMessage(
          id: 'x',
          text: 'removed',
          isMe: true,
          isDeleted: true,
        ),
        'media',
      ),
      'This message was deleted',
    );
    expect(replyPreview(root, 'media'), 'media');
    expect(replyPreview(root, ''), '');
    expect(replyPreview(root, null), root.text);
    expect(
      replyPreview(empty.copyWith(isVoiceNote: true), null),
      'Voice message',
    );
    expect(replyPreview(empty.copyWith(hasPhotos: true), null), 'Photo');
    expect(replyPreview(empty, null), 'Attachment');
  });

  test('direct text and media encode one parent, forwards omit the quote', () {
    final parent = domain.ChatMessage(
      id: 'parent',
      senderId: 'them',
      isMe: false,
      text: 'A question',
    );
    final media = jsonEncode({
      'sayso_type': 'media',
      'media_type': 'file',
      'file_name': 'notes.pdf',
      'reply_to': {'text': 'old conversation'},
    });
    for (final text in ['Yes', media]) {
      final reply = domain.ChatMessage(
        text: text,
        isMe: true,
        senderId: 'me',
        repliedMessage: parent,
      );
      final wire = jsonDecode(reply.wireText(owner: 'me', peer: 'them'));
      expect(wire['reply_to'], {
        'id': 'parent',
        'text': 'A question',
        'sender_id': 'them',
      });
      expect(wire['sayso_type'], text == media ? 'media' : 'reply');
    }
    final forward = domain.ChatMessage(text: media, isMe: true, senderId: 'me');
    final wire = jsonDecode(forward.wireText(owner: 'me', peer: 'other'));
    expect(wire['file_name'], 'notes.pdf');
    expect(wire['reply_to'], isNull);
  });

  test('siblings stay together when replay changes the order', () {
    const second = ChatMessage(
      id: 'second',
      isMe: false,
      text: 'Today',
      replyToId: 'r',
      replyToText: 'Can you help me move?',
    );
    final index = ReplyIndex([first, other, root, second, nested]);
    expect(index.count(root), 3);
    expect(index.thread(second), [root, first, second, nested]);
  });

  test('nested counts and the wall use IDs despite identical text', () {
    final index = ReplyIndex(rows);
    expect(index.count(root), 2);
    expect(index.count(first), 1);
    expect(index.count(other), 0);
    expect(index.thread(nested), [root, first, nested]);
    expect(index.parentOf(nested), first);
    expect(ReplyIndex([first, root]).count(root), 1);
    expect(ReplyIndex([first]).parentOf(first), isNull);
  });

  test('a reply made before an ACK follows its parent after app restart', () {
    final pending = domain.ChatMessage(
      id: 'pending',
      senderId: 'me',
      isMe: true,
      text: 'Here',
    );
    final reply = domain.ChatMessage(
      id: 'child',
      senderId: 'me',
      isMe: true,
      text: 'Now',
      repliedMessage: pending,
    );
    final messages = [
      pending.copyWith(id: 'server'),
      reply,
    ].map((m) => domain.ChatMessage.fromMap(m.toMap())).toList();
    final timeline = ChatTimeline()..update(messages, 'Peer');
    expect(timeline.replies.parentOf(timeline.rows.last)?.id, 'server');
    expect(timeline.replies.count(timeline.rows.first), 1);
    final legacy = domain.ChatMessage.fromMap(
      reply.toMap()..remove('replied_id'),
    );
    timeline.update([messages.first, legacy], 'Peer');
    expect(timeline.replies.count(timeline.rows.first), 0);
    expect(timeline.rows.last.replyToText, 'Here');
  });

  test(
    'an ID-less answer closes the current direct thread only for a unique adjacent quote',
    () {
      domain.ChatMessage message(
        String id,
        String text, {
        bool mine = false,
        domain.ChatMessage? reply,
      }) => domain.ChatMessage(
        id: id,
        text: text,
        senderId: mine ? 'me' : 'peer',
        isMe: mine,
        repliedMessage: reply,
      );
      final question = message('q', 'Dinner?');
      final yes = message('yes', 'Sure', mine: true, reply: question);
      final when = message('when', 'What time?', mine: true, reply: question);
      final answer = message(
        'a',
        'At eight',
        reply: message('', when.text, mine: true),
      );
      final timeline = ChatTimeline();
      final conversation = [question, yes, when, answer];
      timeline.update(conversation, 'Peer');
      expect(timeline.replies.count(timeline.rows.first), 3);
      expect(timeline.replies.thread(timeline.rows.last), timeline.rows);
      expect(answer.repliedMessage!.id, isEmpty);

      // Re-evaluate the same cached messages after paging or interleaving.
      for (final sequence in [
        [message('dup', when.text, mine: true), ...conversation],
        [when, question, answer],
        [
          when,
          message(
            'b',
            'At eight',
            reply: message('missing', when.text, mine: true),
          ),
        ],
        [when, message('c', 'At eight', reply: message('', when.text))],
        [when.copyWith(isDeleted: true), answer],
      ]) {
        timeline.update(sequence, 'Peer');
        expect(timeline.replies.parentOf(timeline.rows.last), isNull);
      }
    },
  );

  test('group replay keeps the same reply metadata on text and files', () {
    for (final media in [false, true]) {
      final row = GroupsService.decodeGroupRow(
        'g',
        {
          'id': 'reply',
          'sender_id': 'sam',
          'client_id': 'pending',
          'encrypted_payload': jsonEncode({
            if (media) ...{'sayso_type': 'media', 'media_type': 'file'},
            'text': 'Got it',
            'replyToId': 'root',
            'replyToText': 'Here',
          }),
        },
        'me',
        {},
        {},
      );
      expect(row['replyToId'], 'root');
      expect(row['replyToText'], 'Here');
      expect(row['clientId'], 'pending');
    }
  });

  test('deleted messages and malformed cycles do not create links', () {
    const deleted = ChatMessage(id: 'r', text: '', isMe: true, isDeleted: true);
    final deletedIndex = ReplyIndex([deleted, first]);
    expect(deletedIndex.parentOf(first), isNull);
    const loop = ChatMessage(id: 'r', text: 'bad', isMe: false, replyToId: '2');
    expect(ReplyIndex([loop, first, nested]).thread(loop), [loop]);
  });

  testWidgets(
    'a continuous nested exchange has one count and no repeated quotes',
    (tester) async {
      const sequence = [root, first, nested];
      final index = ReplyIndex(sequence);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Column(
              children: [
                for (final (i, row) in sequence.indexed)
                  LinkedReply(
                    index: index,
                    message: row,
                    previous: i > 0 ? sequence[i - 1] : null,
                    next: i + 1 < sequence.length ? sequence[i + 1] : null,
                    preview: (m) => m.text,
                    open: (_) {},
                    child: SizedBox(height: 48, child: Text(row.text)),
                  ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('2 Replies'), findsOneWidget);
      expect(find.text('1 Reply'), findsNothing);
      expect(find.byType(IMessageBubble), findsNothing);
      expect(index.parentOf(nested), first);
      expect(replyHint(first, (m) => m.text), 'Reply to “What time?”');
    },
  );

  for (final mine in [false, true]) {
    testWidgets(
      'first reply keeps the same edge when the thread grows (mine=$mine)',
      (tester) async {
        final question = ChatMessage(id: 'q', text: 'When?', isMe: mine);
        final answer = ChatMessage(
          id: 'a',
          text: 'At eight',
          isMe: !mine,
          replyToId: 'q',
        );
        final followUp = ChatMessage(
          id: 'b',
          text: 'See you',
          isMe: mine,
          replyToId: 'a',
        );
        for (final continued in [false, true]) {
          final items = [question, answer, if (continued) followUp];
          final index = ReplyIndex(items);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 320,
                  child: Column(
                    children: [
                      for (final (i, item) in items.indexed)
                        LinkedReply(
                          index: index,
                          message: item,
                          previous: i == 0 ? null : items[i - 1],
                          next: i + 1 < items.length ? items[i + 1] : null,
                          preview: (m) => m.text,
                          open: (_) {},
                          child: SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: Text(item.text),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          expect(find.text(replyLabel(items.length - 1)), findsOneWidget);
          expect(find.text('When?'), findsOneWidget);
          final lead = find.descendant(
            of: find.byType(LinkedReply).first,
            matching: find.byType(DecoratedBox),
          );
          final edge = tester.getCenter(lead).dx;
          expect(edge, mine ? 306 : 14);
          final paint = tester.widget<CustomPaint>(
            find.descendant(
              of: find.byType(LinkedReply).at(1),
              matching: find.byType(CustomPaint),
            ),
          );
          final canvas = TestRecordingCanvas();
          paint.painter!.paint(canvas, const Size(320, 48));
          final call = canvas.invocations.singleWhere(
            (c) => c.invocation.memberName == #drawPath,
          );
          final path = call.invocation.positionalArguments.first as Path;
          expect(
            canvas.invocations.any((c) => c.invocation.memberName == #scale),
            mine,
          );
          expect(path.getBounds().width, lessThanOrEqualTo(28));
          final metric = path.computeMetrics().single;
          final tip = metric.getTangentForOffset(metric.length)!;
          if (continued) {
            expect(path.getBounds().width, greaterThan(10));
            expect(tip.position.dy, closeTo(48, .1));
          } else {
            expect(tip.vector.dy, closeTo(0, .01));
            expect(tip.position.dy, closeTo(24, .1));
          }
        }
      },
    );

    testWidgets(
      'same-side replies stay flush and the last bend ends horizontally (mine=$mine)',
      (tester) async {
        final start = ChatMessage(id: 'a', text: 'Question', isMe: mine);
        final middle = ChatMessage(
          id: 'b',
          text: 'Detail',
          isMe: mine,
          replyToId: 'a',
        );
        final end = ChatMessage(
          id: 'c',
          text: 'Done',
          isMe: !mine,
          replyToId: 'a',
        );
        final index = ReplyIndex([start, middle, end]);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: SizedBox(
                width: 320,
                child: Column(
                  children: [
                    for (final row in [middle, end])
                      LinkedReply(
                        index: index,
                        message: row,
                        previous: row == middle ? start : middle,
                        next: row == middle ? end : null,
                        preview: (m) => m.text,
                        open: (_) {},
                        child: SizedBox(
                          key: ValueKey(row.id),
                          width: double.infinity,
                          height: 72,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(tester.getSize(find.byKey(const ValueKey('b'))).width, 320);
        final paint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(LinkedReply).last,
            matching: find.byType(CustomPaint),
          ),
        );
        final canvas = TestRecordingCanvas();
        paint.painter!.paint(canvas, const Size(320, 72));
        final draw = canvas.invocations.singleWhere(
          (call) => call.invocation.memberName == #drawPath,
        );
        final path = draw.invocation.positionalArguments.first as Path;
        final metric = path.computeMetrics().single;
        final tip = metric.getTangentForOffset(metric.length)!;
        expect(tip.vector.dy, closeTo(0, .01));
        expect(tip.position.dy, lessThan(36));
        expect(
          canvas.invocations.any(
            (call) => call.invocation.memberName == #scale,
          ),
          mine,
        );
      },
    );
  }

  testWidgets('consecutive replies share one tail and sit above the composer', (
    tester,
  ) async {
    const second = ChatMessage(
      id: 's',
      text: 'What day?',
      isMe: true,
      replyToId: 'r',
    );
    const different = ChatMessage(
      id: 'd',
      text: 'Where?',
      isMe: true,
      replyToId: 'o',
    );
    final index = ReplyIndex([root, first, second, nested, other, different]);
    expect(index.canGroup(first, second), isTrue);
    expect(index.canGroup(second, different), isFalse);
    expect(index.canGroup(first, nested), isFalse);
    expect(index.canGroup(root, other), isFalse);

    Future<void> show(double height, int minutes) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SizedBox(
              height: height,
              child: ReplyWall(
                index: index,
                target: first,
                preview: (m) => m.text,
                timeOf: (m) =>
                    DateTime(2026, 1, 1, 10, m == second ? minutes : 0),
                onMessageTap: (_, _) {},
                close: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder bubble(ChatMessage row) => find.ancestor(
      of: find.text(row.text),
      matching: find.byType(IMessageBubble),
    );
    for (final height in [580.0, 340.0]) {
      await show(height, 1);
      expect(tester.widget<IMessageBubble>(bubble(first)).showTail, isFalse);
      expect(tester.widget<IMessageBubble>(bubble(second)).showTail, isTrue);
      expect(
        tester.getTopLeft(bubble(second)).dy -
            tester.getBottomLeft(bubble(first)).dy,
        closeTo(3, .1),
      );
      expect(tester.getBottomLeft(bubble(nested)).dy, closeTo(height - 11, .1));
    }
    await show(580, 2);
    expect(tester.widget<IMessageBubble>(bubble(first)).showTail, isTrue);
  });

  testWidgets('resuming a sent thread uses its own side and opens its root', (
    tester,
  ) async {
    const sent = ChatMessage(id: 's', text: 'On my way', isMe: true);
    const answer = ChatMessage(
      id: 'a',
      text: 'See you!',
      isMe: false,
      replyToId: 's',
    );
    final index = ReplyIndex([sent, other, answer]);
    ChatMessage? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: LinkedReply(
            index: index,
            message: answer,
            previous: other,
            preview: (m) => m.text,
            open: (m) => opened = m,
            child: const SizedBox(width: double.infinity, height: 50),
          ),
        ),
      ),
    );
    expect(tester.getCenter(find.text(sent.text)).dx, greaterThan(400));
    await tester.tap(find.text(sent.text));
    expect(opened, sent);
  });

  testWidgets(
    'group thread preserves attachments and dismisses on empty space',
    (tester) async {
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Stack(
              children: [
                const Positioned.fill(child: ReplyBackdrop()),
                ReplyWall(
                  index: ReplyIndex(rows),
                  target: first,
                  preview: (m) => m.text,
                  sender: (_) => 'Tara',
                  avatar: (_) => '',
                  onMessageTap: (_, _) {},
                  close: () => closed = true,
                  media: (row) => row == first ? const Icon(Icons.image) : null,
                  failed: (row) => row == first,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.image), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.text('Tara'), findsNWidgets(2));
      expect(find.textContaining('↳'), findsNothing);
      await tester.tapAt(const Offset(40, 50));
      expect(closed, isTrue);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'count opens a focused thread, retarget and close (dark=$dark)',
      (tester) async {
        final index = ReplyIndex(rows);
        ChatMessage? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, update) {
                  void choose(ChatMessage target) =>
                      update(() => selected = target);
                  return selected != null
                      ? ReplyWall(
                          index: index,
                          target: selected!,
                          onMessageTap: (row, _) => choose(row),
                          close: () => update(() => selected = null),
                          preview: (m) => m.text,
                        )
                      : Column(
                          children: [
                            for (final (i, row) in rows.indexed)
                              LinkedReply(
                                index: index,
                                message: row,
                                previous: i == 0 ? null : rows[i - 1],
                                next: i + 1 < rows.length ? rows[i + 1] : null,
                                preview: (m) => m.text,
                                open: choose,
                                child: Text(row.text),
                              ),
                          ],
                        );
                },
              ),
            ),
          ),
        );
        expect(find.text('1 Reply'), findsNothing);
        await tester.tap(find.text('2 Replies').first);
        await tester.pumpAndSettle();
        expect(find.byType(IMessageBubble), findsNWidgets(3));
        expect(find.text(root.text), findsOneWidget);
        await tester.tap(find.text(first.text));
        await tester.pump();
        expect(selected, first);
        await tester.tap(find.byTooltip('Close replies'));
        await tester.pumpAndSettle();
        expect(find.text('2 Replies'), findsNWidgets(2));
      },
    );
  }
}
