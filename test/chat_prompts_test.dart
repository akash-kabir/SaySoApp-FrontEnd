import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/shared/widgets/chat_prompts.dart';

void main() {
  testWidgets('dark profile sheet glides above the keyboard and returns', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(theme: ThemeData.dark(), home: const Scaffold()),
    );
    final result = showInfoSheet<void>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) =>
          const ChatPreferenceSheet(title: 'Nickname', children: [TextField()]),
    );
    await tester.pumpAndSettle();
    final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
    expect(sheet.backgroundColor, const Color(0xFF1B1B1E));
    expect(sheet.showDragHandle, isFalse);
    double fieldY() => tester.getCenter(find.byType(TextField)).dy;
    final start = fieldY();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(fieldY(), inExclusiveRange(start - 260, start));
    await tester.pumpAndSettle();
    expect(fieldY(), closeTo(start - 260, .1));
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(fieldY(), inExclusiveRange(start - 260, start));
    await tester.pumpAndSettle();
    expect(fieldY(), closeTo(start, .1));
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    await result;
  });

  testWidgets('destructive confirmations return the explicit choice', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    for (final accept in [false, true]) {
      final answer = confirmChatAction(
        context,
        title: 'Clear Chat',
        action: 'Clear',
        destructive: true,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CupertinoDialogAction>(
              find.widgetWithText(CupertinoDialogAction, 'Clear'),
            )
            .isDestructiveAction,
        isTrue,
      );
      await tester.tap(find.text(accept ? 'Clear' : 'Cancel'));
      await tester.pumpAndSettle();
      expect(await answer, accept);
    }
  });

  testWidgets(
    'gallery owns its handle and reduced motion sheets return results',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(),
          ),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      for (final gallery in [false, true]) {
        final result = showChatSheet<int>(
          context: context,
          gallery: gallery,
          builder: (sheet) => TextButton(
            onPressed: () => Navigator.pop(sheet, 7),
            child: const Text('Choose'),
          ),
        );
        await tester.pump();
        final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
        expect(sheet.showDragHandle, !gallery);
        expect(sheet.animationController!.value, 1);
        if (gallery) expect(sheet.backgroundColor, Colors.transparent);
        await tester.tap(find.text('Choose'));
        await tester.pumpAndSettle();
        expect(await result, 7);
      }
    },
  );
}
