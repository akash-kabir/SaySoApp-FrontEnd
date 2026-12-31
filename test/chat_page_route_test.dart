import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_page_route.dart';

void main() {
  for (final id in ['peer', 'group_1']) {
    testWidgets('$id opens and follows a cancelled and completed edge swipe', (
      tester,
    ) async {
      Widget avatar() => Hero(
        tag: 'inbox-avatar-$id',
        transitionOnUserGestures: true,
        child: const SizedBox.square(dimension: 44),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Row(
                children: [
                  avatar(),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      ChatPageRoute(
                        builder: (_) => Scaffold(body: Center(child: avatar())),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final chat = ModalRoute.of(tester.element(find.byType(Hero)))!;
      expect(chat, isA<ChatPageRoute>());
      final gesture = await tester.startGesture(const Offset(1, 240));
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(180, 0));
      await tester.pump();
      expect(chat.animation!.value, inExclusiveRange(0.5, 1.0));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(chat.isCurrent, isTrue);
      await tester.dragFrom(const Offset(1, 240), const Offset(620, 0));
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
