import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/reaction_motion.dart';

void main() {
  Widget badge(String? emoji, {bool reduce = false, VoidCallback? remove}) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: reduce),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ReactionMotion(
              emoji: emoji,
              child: emoji == null
                  ? null
                  : GestureDetector(
                      onTap: remove,
                      child: SizedBox(
                        width: 36,
                        height: 24,
                        child: Text(emoji),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('reaction pops in, shrinks out and releases its space', (
    tester,
  ) async {
    final slot = find.byType(ReactionMotion);
    double height() => tester.getSize(slot).height;
    double scale() => tester
        .widget<Transform>(
          find.descendant(of: slot, matching: find.byType(Transform)),
        )
        .transform
        .entry(0, 0);
    var taps = 0;
    await tester.pumpWidget(badge(null));
    expect(height(), 0);
    await tester.pumpWidget(badge('❤️', remove: () => taps++));
    await tester.pump(const Duration(milliseconds: 45));
    expect(height(), inExclusiveRange(0, 24));
    expect(scale(), lessThan(1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(scale(), greaterThan(1));
    await tester.pumpAndSettle();
    expect(height(), 24);
    expect(scale(), 1);
    await tester.tap(find.text('❤️'));
    expect(taps, 1);
    await tester.pumpWidget(badge(null));
    await tester.pump(const Duration(milliseconds: 75));
    expect(height(), inExclusiveRange(0, 24));
    expect(scale(), lessThan(1));
    await tester.tap(find.text('❤️'), warnIfMissed: false);
    expect(taps, 1);
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('❤️'), findsNothing);
    expect(height(), 0);
  });

  testWidgets(
    'existing badges stay still and rapid changes keep only the latest emoji',
    (tester) async {
      await tester.pumpWidget(badge('❤️'));
      expect(tester.getSize(find.byType(ReactionMotion)).height, 24);
      await tester.pumpWidget(badge('🔥'));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpWidget(badge(null));
      await tester.pump(const Duration(milliseconds: 12));
      await tester.pumpWidget(badge('👍'));
      await tester.pumpAndSettle();
      expect(find.text('👍'), findsOneWidget);
      expect(find.text('❤️'), findsNothing);
      expect(find.text('🔥'), findsNothing);
    },
  );

  testWidgets('replacing a reaction never collapses the message row', (tester) async {
    await tester.pumpWidget(badge('❤️'));
    await tester.pumpWidget(badge('🔥'));
    for (var frame = 0; frame < 15; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getSize(find.byType(ReactionMotion)).height, 24);
    }
    expect(find.text('🔥'), findsOneWidget);
    expect(find.text('❤️'), findsNothing);
  });

  testWidgets('reduced motion changes reactions immediately', (tester) async {
    await tester.pumpWidget(badge(null, reduce: true));
    await tester.pumpWidget(badge('❤️', reduce: true));
    expect(tester.getSize(find.byType(ReactionMotion)).height, 24);
    await tester.pumpWidget(badge(null, reduce: true));
    expect(find.text('❤️'), findsNothing);
    expect(tester.getSize(find.byType(ReactionMotion)).height, 0);
  });
}
