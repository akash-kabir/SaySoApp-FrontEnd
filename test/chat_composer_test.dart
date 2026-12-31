import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_composer.dart';

void main() {
  for (final bouncing in [true, false]) {
    testWidgets(
      'keyboard anchors history and follows newest (bounce=$bouncing)',
      (tester) async {
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView.builder(
                reverse: true,
                controller: scroll,
                physics: ChatScrollPhysics(
                  parent: bouncing
                      ? const BouncingScrollPhysics()
                      : const ClampingScrollPhysics(),
                ),
                itemExtent: 50,
                itemCount: 80,
                itemBuilder: (_, index) => Text('row $index'),
              ),
            ),
          ),
        );
        Future<void> resize(double inset) async {
          tester.view.viewInsets = FakeViewPadding(
            bottom: inset * tester.view.devicePixelRatio,
          );
          await tester.pump();
        }

        scroll.jumpTo(500);
        await tester.pump();
        final row = find.text('row 17');
        final top = tester.getTopLeft(row).dy;
        for (final inset in [60.0, 180.0, 250.0, 120.0, 0.0]) {
          await resize(inset);
          expect(tester.getTopLeft(row).dy, top);
        }
        scroll.jumpTo(0);
        await resize(230);
        expect(scroll.offset, 0);
        expect(
          tester.getBottomLeft(find.text('row 0')).dy,
          tester.getBottomLeft(find.byType(ListView)).dy,
        );
      },
    );
  }

  for (final reduced in [false, true]) {
    testWidgets(
      'mic and send share a stable target, press and cancel (reduced=$reduced)',
      (tester) async {
        final controller = TextEditingController();
        final focus = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focus.dispose);
        var sends = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: ChatComposer(
                  controller: controller,
                  focusNode: focus,
                  hint: 'Message',
                  onAttach: () {},
                  onSend: () {
                    sends++;
                    controller.clear();
                  },
                  prepareVoice: () =>
                      throw StateError('Unexpected voice recording'),
                ),
              ),
            ),
          ),
        );
        final mic = find.byIcon(CupertinoIcons.mic_fill);
        final send = find.byIcon(CupertinoIcons.arrow_up);
        final target = tester.getCenter(mic);
        await tester.enterText(find.byType(TextField), 'Hi');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 55));
        expect(send, findsOneWidget);
        expect(mic, reduced ? findsNothing : findsOneWidget);
        await tester.pumpAndSettle();
        expect(tester.getCenter(send), target);
        final press = await tester.startGesture(target);
        await tester.pump(const Duration(milliseconds: 120));
        final scale = find.ancestor(
          of: send,
          matching: find.byType(AnimatedScale),
        );
        expect(tester.widget<AnimatedScale>(scale).scale, lessThan(1));
        if (reduced) {
          expect(tester.widget<AnimatedScale>(scale).duration, Duration.zero);
        }
        await press.cancel();
        await tester.pumpAndSettle();
        expect(tester.widget<AnimatedScale>(scale).scale, 1);
        expect(sends, 0);
        await tester.tapAt(target);
        await tester.pumpAndSettle();
        expect(sends, 1);
        expect(mic, findsOneWidget);
        expect(send, findsNothing);
      },
    );
  }

  testWidgets(
    'keyboard and draft resize together without moving the action off the bottom',
    (tester) async {
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatViewport(
              header: const SizedBox.shrink(),
              timeline: (_) => const SizedBox.shrink(),
              jump: const SizedBox.shrink(),
              composer: ChatComposer(
                controller: controller,
                focusNode: focus,
                hint: 'Message',
                onAttach: () {},
                onSend: controller.clear,
                prepareVoice: () => (_) async {},
              ),
            ),
          ),
        ),
      );
      final composer = find.byType(ChatComposer);
      final send = find.byIcon(CupertinoIcons.arrow_up);
      final baseline = tester.getBottomLeft(composer).dy;
      await tester.enterText(find.byType(TextField), 'one');
      await tester.pumpAndSettle();
      final actionY = tester.getCenter(send).dy;
      await tester.enterText(find.byType(TextField), 'one\ntwo\nthree');
      for (final inset in [50.0, 140.0, 240.0]) {
        tester.view.viewInsets = FakeViewPadding(
          bottom: inset * tester.view.devicePixelRatio,
        );
        await tester.pump(const Duration(milliseconds: 40));
        expect(tester.getBottomLeft(composer).dy, baseline - inset);
        expect(tester.getCenter(send).dy, closeTo(actionY - inset, .01));
      }
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(controller.text, isEmpty);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(composer).dy, baseline);
    },
  );

  testWidgets('multiline drafts reserve space and retain focus in replies', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    Widget app({bool replying = false}) => MaterialApp(
      home: Scaffold(
        body: ChatViewport(
          header: const SizedBox.shrink(),
          timeline: (inset) => ListView(
            reverse: true,
            padding: EdgeInsets.only(bottom: inset + 6),
            children: const [Text('Latest'), SizedBox(height: 1400)],
          ),
          jump: const Positioned(bottom: 14, right: 12, child: Text('Jump')),
          thread: replying ? const Text('Thread') : null,
          composer: ChatComposer(
            controller: controller,
            focusNode: focus,
            hint: 'Message',
            onAttach: () {},
            onSend: controller.clear,
            prepareVoice: () => (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpWidget(app());
    double bottom() => tester.getBottomLeft(find.text('Latest')).dy;
    final initial = bottom();
    final list = find.byType(ListView);
    final composer = find.byType(ChatComposer);
    expect(tester.getBottomLeft(list).dy, tester.getBottomLeft(composer).dy);
    expect(initial, tester.getTopLeft(composer).dy - 6);
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    scroll.jumpTo(30);
    await tester.pump();
    expect(bottom(), greaterThan(tester.getTopLeft(composer).dy));
    expect(bottom(), lessThan(tester.getBottomLeft(composer).dy));
    scroll.jumpTo(0);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'one\ntwo\nthree');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 65));
    final midway = bottom();
    await tester.pumpAndSettle();
    expect(midway, inExclusiveRange(bottom(), initial));
    expect(
      bottom(),
      lessThanOrEqualTo(tester.getTopLeft(find.byType(ChatComposer)).dy),
    );
    await tester.pumpWidget(app(replying: true));
    expect(focus.hasFocus, isTrue);
    expect(controller.text, 'one\ntwo\nthree');
    await tester.tap(find.byIcon(CupertinoIcons.arrow_up));
    await tester.pumpAndSettle();
    expect(bottom(), initial);
    expect(find.byIcon(CupertinoIcons.mic_fill), findsOneWidget);
  });

  testWidgets(
    'a pending microphone request cannot start twice or send on denial',
    (tester) async {
      const recorder = MethodChannel('com.llfbandit.record/messages');
      final permission = Completer<bool>();
      final calls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(recorder, (call) async {
        calls.add(call.method);
        if (call.method == 'hasPermission') return permission.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(recorder, null));
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatComposer(
              controller: controller,
              focusNode: focus,
              hint: 'Message',
              onAttach: () {},
              onSend: () => fail('Unexpected text send'),
              prepareVoice: () =>
                  (_) async => fail('Unexpected voice send'),
            ),
          ),
        ),
      );
      final mic = find.byIcon(CupertinoIcons.mic_fill);
      await tester.tap(mic);
      await tester.pump();
      await tester.tap(mic);
      await tester.pump();
      expect(calls.where((method) => method == 'hasPermission'), hasLength(1));
      permission.complete(false);
      await tester.pumpAndSettle();
      expect(find.textContaining('Check microphone access'), findsOneWidget);
      expect(calls, isNot(contains('start')));
      expect(mic, findsOneWidget);
    },
  );

  testWidgets('composer keeps draft and routes attach, typing and send once', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    final events = <String>[];
    Widget app({bool selecting = false}) => MaterialApp(
      home: Scaffold(
        body: ChatComposer(
          controller: controller,
          focusNode: focus,
          hint: 'Reply',
          onAttach: () => events.add('attach'),
          onChanged: events.add,
          onSend: () => events.add('send'),
          prepareVoice: () => (_) async {},
          selection: selecting
              ? ChatSelectionBar(
                  onCopy: () => events.add('copy'),
                  onDelete: () => events.add('delete'),
                )
              : null,
        ),
      ),
    );
    await tester.pumpWidget(app());
    expect(find.byIcon(CupertinoIcons.mic_fill), findsOneWidget);
    expect(find.text('Reply'), findsOneWidget);
    await tester.tap(find.byIcon(CupertinoIcons.add));
    await tester.enterText(find.byType(TextField), 'draft');
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(selecting: true));
    expect(find.byIcon(Icons.push_pin_outlined), findsNothing);
    expect(find.byIcon(CupertinoIcons.star), findsNothing);
    expect(find.byIcon(CupertinoIcons.arrowshape_turn_up_right), findsNothing);
    await tester.tap(find.byIcon(CupertinoIcons.doc_on_doc));
    await tester.tap(find.byIcon(CupertinoIcons.trash));
    await tester.pumpWidget(app());
    expect(find.text('draft'), findsOneWidget);
    await tester.tap(find.byIcon(CupertinoIcons.arrow_up));
    expect(events, ['attach', 'draft', 'copy', 'delete', 'send']);
  });

  testWidgets('direct selection retains working actions', (tester) async {
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatSelectionBar(
            onStar: () => events.add('star'),
            onForward: () => events.add('forward'),
            onCopy: () {},
            onDelete: () {},
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.push_pin_outlined), findsNothing);
    await tester.tap(find.byIcon(CupertinoIcons.star));
    await tester.tap(find.byIcon(CupertinoIcons.arrowshape_turn_up_right));
    expect(events, ['star', 'forward']);
  });
}
