import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/imessage_bubble.dart';
import 'package:sayso_app/components/chat/swipe_to_reply_wrapper.dart';
import 'package:sayso_app/components/chat/timeline_bubble.dart';
import 'package:sayso_app/models/chat_models.dart';

void main() {
  Widget frame(
    String kind, {
    bool outgoing = false,
    bool group = false,
    String text = 'text',
  }) => MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => buildTimelineBubble(
          context,
          ChatMessage(id: 'id', text: text, isMe: outgoing),
          showTail: outgoing,
          selected: true,
          deleted: true,
          maxWidth: 220,
          fontSize: 18,
          swipeEnabled: false,
          onReply: () {},
          media: kind == 'media' ? const Text('media') : null,
          voice: kind == 'voice' ? const Text('voice') : null,
          withSender: group
              ? (child) => Column(
                  children: [
                    const Text('Sender'),
                    Flexible(child: child),
                  ],
                )
              : null,
        ),
      ),
    ),
  );

  for (final outgoing in [true, false]) {
    testWidgets('long message stays expanded (outgoing=$outgoing)', (
      tester,
    ) async {
      final body = List.filled(12, 'Line').join('\n');
      await tester.pumpWidget(frame('text', outgoing: outgoing, text: body));
      expect(tester.widget<Text>(find.text(body)).maxLines, isNull);
    });
    testWidgets(
      'timeline alignment, tail and deleted style (outgoing=$outgoing)',
      (tester) async {
        await tester.pumpWidget(frame('text', outgoing: outgoing));
        final bubble = tester.widget<IMessageBubble>(
          find.byType(IMessageBubble),
        );
        expect(bubble.isMe, outgoing);
        expect(bubble.showTail, outgoing);
        expect(bubble.borderColor, isNot(Colors.transparent));
        expect(bubble.maxWidth, 220);
        final style = tester.widget<Text>(find.text('text')).style!;
        expect(style.fontStyle, FontStyle.italic);
        expect(style.fontSize, 18);
        expect(
          tester
              .widget<SwipeToReplyWrapper>(find.byType(SwipeToReplyWrapper))
              .enabled,
          isFalse,
        );
        expect(
          tester.getCenter(find.text('text')).dx,
          outgoing ? greaterThan(400) : lessThan(400),
        );
      },
    );
  }
  testWidgets(
    'sender stays outside media swipes and inside text and voice swipes',
    (tester) async {
      for (final kind in ['media', 'text', 'voice']) {
        await tester.pumpWidget(frame(kind, group: true));
        expect(find.text(kind), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SwipeToReplyWrapper),
            matching: find.text('Sender'),
          ),
          kind == 'media' ? findsNothing : findsOneWidget,
        );
      }
    },
  );
}
