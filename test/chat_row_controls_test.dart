import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/message_selection_control.dart';
import 'package:sayso_app/components/chat/swipe_to_reply_wrapper.dart';

void main() {
  testWidgets('selection controls appear, toggle, and leave the row', (
    tester,
  ) async {
    var taps = 0;
    Future<void> show(bool visible, {bool selected = false}) async {
      await tester.pumpWidget(
        CupertinoApp(
          home: Row(
            children: [
              MessageSelectionControl(
                visible: visible,
                selected: selected,
                onTap: () => taps++,
              ),
              const Text('bubble'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(false);
    final start = tester.getTopLeft(find.text('bubble'));
    expect(find.byType(Icon), findsNothing);
    await show(true);
    expect(tester.getTopLeft(find.text('bubble')), start + const Offset(34, 0));
    await tester.tap(find.byIcon(CupertinoIcons.circle));
    expect(taps, 1);
    await show(true, selected: true);
    expect(find.byIcon(CupertinoIcons.checkmark_circle_fill), findsOneWidget);
    await show(false);
    expect(find.byType(Icon), findsNothing);
    expect(tester.getTopLeft(find.text('bubble')), start);
  });

  testWidgets('swiping to reply repeatedly returns the bubble to its origin', (
    tester,
  ) async {
    var replies = 0;
    await tester.pumpWidget(
      CupertinoApp(
        home: Center(
          child: SwipeToReplyWrapper(
            onReply: () => replies++,
            child: const SizedBox(
              width: 200,
              height: 60,
              child: Text('bubble'),
            ),
          ),
        ),
      ),
    );
    final bubble = find.text('bubble');
    final start = tester.getTopLeft(bubble);
    for (final distance in [30.0, 100.0, 100.0]) {
      await tester.drag(bubble, Offset(distance, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(bubble), start);
    }
    expect(replies, 2);
    expect(tester.takeException(), isNull);
  });
}
