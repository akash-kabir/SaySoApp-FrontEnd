import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/message_context_menu.dart';
import 'package:sayso_app/components/chat/message_info_card.dart';
import 'package:sayso_app/models/chat_models.dart';

void main() {
  testWidgets('group info expands and pairs each handle with its local seen time', (tester) async {
    final data = MessageReceipts.fromJson({
      'readers': ['a', 'b'],
      'reader_info': {
        'a': {'username': 'alia', 'seen_at': DateTime(2026, 12, 30, 13, 42).toUtc().toIso8601String()},
        'b': {'username': 'bea', 'seen_at': null},
      },
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: MessageInfoCard(
        timestamp: '1:00 PM',
        actions: const Text('Reply'),
        groupNames: const {'a': 'Alice', 'b': 'Bea'},
        onLoad: () async => data,
      ),
    ))));
    final card = find.byType(MessageInfoCard);
    expect(tester.getSize(card).width, 220);
    await tester.tap(find.byTooltip('Message info'));
    await tester.pumpAndSettle();
    expect(tester.getSize(card).width, 330);
    final who = tester.getCenter(find.text('@alia'));
    final when = tester.getCenter(find.text('1:42 PM'));
    expect(when.dx, greaterThan(who.dx));
    expect(when.dy, closeTo(who.dy, 1));
    expect(tester.getCenter(find.text('—')).dy, closeTo(tester.getCenter(find.text('@bea')).dy, 1));
  });

  final events = <String>[];
  setUp(events.clear);

  Future<void> showMenu(
    WidgetTester tester, {
    bool isMe = false,
    bool canUnsend = true,
    String text = 'Hello',
    Rect? rect,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageContextMenu(
            message: ChatMessage(
              id: 'one',
              text: text,
              timestamp: '09:45',
              isMe: isMe,
            ),
            maxBubbleWidth: 280,
            fontSize: 18,
            bubbleRect: rect,
            fallbackTop: 100,
            onDismiss: () => events.add('dismiss'),
            onReaction: events.add,
            onReply: () => events.add('reply'),
            onForward: () => events.add('forward'),
            onCopy: () => events.add('copy'),
            onSelect: () => events.add('select'),
            onDelete: () => events.add('delete'),
            onUnsend: canUnsend ? () => events.add('unsend') : null,
          ),
        ),
      ),
    );
  }

  testWidgets('unmeasured incoming preview keeps its anchor and routes taps', (
    tester,
  ) async {
    await showMenu(tester);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Hello')), const Offset(28, 111));
    expect(tester.widget<Text>(find.text('Hello')).style!.fontSize, 18);
    expect(find.text('Unsend'), findsNothing);
    for (final emoji in ['❤️', '😂', '🔥', '👀', '🫠', '👍']) {
      await tester.tap(find.text(emoji));
    }
    expect(find.text('🙏'), findsNothing);
    await tester.tap(find.byIcon(CupertinoIcons.plus));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byTooltip('Use system keyboard'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '👩🏽‍💻');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hello'));
    await tester.tap(find.text('09:45'));
    expect(events, ['❤️', '😂', '🔥', '👀', '🫠', '👍', '👩🏽‍💻']);
    events.clear();
    for (final title in [
      'Reply',
      'Forward',
      'Copy',
      'Select',
      'Delete for you',
    ]) {
      await tester.tap(find.text(title));
    }
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(events, [
      'dismiss',
      'reply',
      'forward',
      'copy',
      'select',
      'delete',
      'dismiss',
    ]);
  });

  testWidgets('Android back closes the menu once after the exit transition', (
    tester,
  ) async {
    await showMenu(tester);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 65));
    expect(events, isEmpty);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(events, ['dismiss']);
  });

  testWidgets('dismissing mid-open reverses from the current bubble position', (
    tester,
  ) async {
    await showMenu(
      tester,
      isMe: true,
      rect: const Rect.fromLTWH(0, 450, 150, 50),
    );
    final bubble = find.text('Hello');
    await tester.pump(const Duration(milliseconds: 80));
    final mid = tester.getTopLeft(bubble).dy;
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    expect(tester.getTopLeft(bubble).dy, closeTo(mid, 0.01));
    await tester.pump(const Duration(milliseconds: 25));
    expect(tester.getTopLeft(bubble).dy, inExclusiveRange(mid, 461));
    await tester.pumpAndSettle();
    expect(events, ['dismiss']);
  });

  testWidgets('reduced motion skips both menu transitions', (tester) async {
    final platform = tester.binding.platformDispatcher;
    platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    await showMenu(
      tester,
      isMe: true,
      rect: const Rect.fromLTWH(0, 450, 150, 50),
    );
    expect(tester.getTopRight(find.text('Hello')).dy, 205);
    await tester.tapAt(const Offset(5, 5));
    expect(events, ['dismiss']);
    await tester.pumpAndSettle();
  });

  testWidgets('only outgoing messages have an info action', (tester) async {
    await showMenu(tester);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Message info'), findsNothing);
    await showMenu(tester, isMe: true, canUnsend: false);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Message info'), findsOneWidget);
  });

  testWidgets('reaction strip leads actions and both settle without shifting text', (tester) async {
    await showMenu(tester);
    final anchor = tester.getTopLeft(find.text('Hello'));
    double opacity(String label) => tester.widget<Opacity>(
      find.ancestor(of: find.text(label), matching: find.byType(Opacity)).first,
    ).opacity;
    await tester.pump(const Duration(milliseconds: 16));
    expect(opacity('😂'), greaterThan(0));
    expect(opacity('Reply'), 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacity('Reply'), greaterThan(0));
    expect(tester.getTopLeft(find.text('Hello')), anchor);
    await tester.pumpAndSettle();
    expect(opacity('😂'), 1);
    expect(opacity('Reply'), 1);
    expect(tester.getTopLeft(find.text('Hello')), anchor);
  });

  testWidgets('reduced motion changes group receipt size instantly', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MediaQuery(
      data: const MediaQueryData(disableAnimations: true, size: Size(400, 800)),
      child: Center(child: MessageInfoCard(
        timestamp: '09:45',
        actions: const Text('Reply'),
        groupNames: const {'a': 'Alice'},
        onLoad: () async => MessageReceipts(readers: const {'a'}),
      )),
    ))));
    await tester.tap(find.byTooltip('Message info'));
    await tester.pump();
    expect(tester.getSize(find.byType(MessageInfoCard)).width, 330);
    expect(find.text('Alice'), findsOneWidget);
    await tester.tap(find.byTooltip('Back to actions'));
    await tester.pump();
    expect(tester.getSize(find.byType(MessageInfoCard)).width, 220);
  });

  for (final group in [false, true]) {
    testWidgets('info replaces actions and returns in place, group=$group', (
      tester,
    ) async {
      var calls = 0;
      final pending = Completer<MessageReceipts>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              child: MessageInfoCard(
                timestamp: '09:45',
                actions: const Text('Reply'),
                groupNames: group ? const {'a': 'Alice', 'b': 'Bob'} : null,
                readers: group ? const {'a'} : const {},
                initial: group
                    ? null
                    : MessageReceipts(delivered: DateTime(2026, 12, 30, 9, 47)),
                seen: true,
                onLoad: () {
                  calls++;
                  return pending.future;
                },
              ),
            ),
          ),
        ),
      );
      expect(calls, 1);
      await tester.tap(find.byTooltip('Message info'));
      await tester.pump();
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      expect(find.text(group ? 'Alice' : '9:47 AM'), findsOneWidget);
      if (!group) expect(find.text('✓'), findsOneWidget);
      pending.complete(
        MessageReceipts(
          delivered: DateTime(2026, 12, 30, 9, 47),
          seen: DateTime(2026, 12, 30, 9, 50),
          readers: const {'a', 'b'},
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Reply'), findsNothing);
      for (final label
          in group
              ? ['Seen by', 'Alice', 'Bob']
              : ['Delivered', '9:47 AM', 'Seen', '9:50 AM']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.byTooltip('Back to actions'));
      await tester.pumpAndSettle();
      expect(find.text('Reply'), findsOneWidget);
      await tester.tap(find.byTooltip('Message info'));
      await tester.pump();
      expect(find.text(group ? 'Bob' : '9:50 AM'), findsOneWidget);
      expect(calls, 1);
    });
  }

  for (final emoji in ['🇮🇳', '3️⃣', '🙂']) {
    testWidgets('keyboard accepts $emoji and rejects text or multiple emoji', (
      tester,
    ) async {
      await showMenu(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(CupertinoIcons.plus));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Use system keyboard'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      for (final invalid in ['a', '3', '🙂🙂']) {
        await tester.enterText(field, invalid);
        await tester.pumpAndSettle();
        expect(events, isEmpty);
      }
      await tester.enterText(field, emoji);
      await tester.pumpAndSettle();
      expect(events, [emoji]);
    });
  }

  testWidgets('plus opens the emoji grid and selecting a heart returns once', (
    tester,
  ) async {
    await showMenu(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More reactions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Hearts'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('💙'));
    await tester.pumpAndSettle();
    expect(events, ['💙']);
    expect(find.byType(TabBarView), findsNothing);
  });

  testWidgets('message menu keeps single forward but hides unsupported pin', (
    tester,
  ) async {
    await showMenu(tester);
    await tester.pumpAndSettle();
    expect(find.text('Pin'), findsNothing);
    await tester.tap(find.text('Forward'));
    expect(events, ['forward']);
  });

  testWidgets('outgoing preview slides up only enough to fit the actions', (
    tester,
  ) async {
    const rect = Rect.fromLTWH(0, 450, 150, 50);
    await showMenu(tester, isMe: true, rect: rect);
    final preview = find.text('Hello');
    expect(tester.getTopRight(preview), const Offset(770, 461));
    await tester.pump(const Duration(milliseconds: 110));
    expect(tester.getTopRight(preview).dy, inExclusiveRange(205, 461));
    await tester.pump(const Duration(milliseconds: 110));
    // 600px viewport less 16px inset, 330px menu, 10px gap and 50px bubble.
    expect(tester.getTopRight(preview), const Offset(770, 205));
    await tester.tap(find.text('Unsend'));
    expect(events, ['unsend']);
    await showMenu(tester, isMe: true, rect: rect, canUnsend: false);
    await tester.pumpAndSettle();
    expect(find.text('Unsend'), findsNothing);
  });

  testWidgets(
    'opening mid-message fades in at the first line without sliding',
    (tester) async {
      final text = List.filled(70, 'Line').join('\n');
      await showMenu(
        tester,
        text: text,
        rect: const Rect.fromLTWH(0, -350, 280, 800),
      );
      for (final ms in [0, 90, 110]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(tester.getTopLeft(find.text(text)).dy, 81);
      }
      await tester.dragFrom(const Offset(50, 170), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(text)).dy, lessThan(81));
      await tester.pumpWidget(const SizedBox.shrink());
      await showMenu(
        tester,
        text: text,
        rect: const Rect.fromLTWH(0, -350, 280, 800),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(text)).dy, 81);
    },
  );

  testWidgets('tall preview scrolls independently between pinned controls', (
    tester,
  ) async {
    final text = List.filled(70, 'Line').join('\n');
    await showMenu(
      tester,
      text: text,
      rect: const Rect.fromLTWH(0, 200, 100, 1500),
    );
    await tester.pumpAndSettle();
    final preview = find.text(text);
    final reaction = tester.getTopLeft(find.text('😂'));
    final action = tester.getTopLeft(find.text('Reply'));
    expect(tester.getTopLeft(preview), const Offset(28, 81));
    expect(reaction.dy, inInclusiveRange(12, 36));
    final viewport = find.ancestor(
      of: preview,
      matching: find.byType(SingleChildScrollView),
    );
    expect(tester.getBottomLeft(viewport).dy, greaterThan(action.dy + 60));
    await tester.dragFrom(const Offset(50, 170), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(preview).dy, lessThan(81));
    expect(tester.getBottomLeft(preview).dy, lessThan(action.dy));
    final bubble = find
        .ancestor(of: preview, matching: find.byType(DecoratedBox))
        .first;
    expect(
      tester.getBottomLeft(bubble).dy - tester.getBottomLeft(preview).dy,
      closeTo(11, 0.1),
    );
    expect(tester.getTopLeft(find.text('😂')), reaction);
    expect(tester.getTopLeft(find.text('Reply')), action);
    expect(events, isEmpty);
  });
}
