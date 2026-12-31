import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/features/pip/pip.dart';
import 'package:sayso_app/screens/contact_media_grid.dart';
import 'package:sayso_app/shared/widgets/empty_state_text.dart';

void main() {
  testWidgets('Empty states show just the label in both themes', (
    tester,
  ) async {
    for (final dark in [false, true]) {
      const label = 'No matching chats';
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: const Scaffold(body: EmptyStateText(label)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Pip), findsNothing);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  });

  testWidgets('large empty-state labels remain accessible above a keyboard', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: const SizedBox(
              width: 240,
              height: 84,
              child: EmptyStateText('No matching chats'),
            ),
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('No matching chats'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('No matching chats').hitTestable(), findsOneWidget);
  });

  testWidgets('media gallery distinguishes empty, waiting and retry states', (
    tester,
  ) async {
    final data = ValueNotifier<Future<List<ChatMessage>>>(Future.value([]));
    addTearDown(data.dispose);
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContactMediaGrid(media: data, retry: () => retries++),
        ),
      ),
    );
    expect(find.text('No shared media yet'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(Pip), findsNothing);
    expect(find.text('No shared media yet'), findsOneWidget);
    data.value = Future.delayed(
      const Duration(milliseconds: 10),
      () => throw StateError('Unavailable'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('No shared media yet'), findsNothing);
    await tester.tap(find.text('Couldn’t load media. Retry'));
    expect(retries, 1);
  });
}
