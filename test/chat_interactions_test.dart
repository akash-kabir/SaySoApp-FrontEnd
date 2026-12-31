import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_interactions.dart';
import 'package:sayso_app/components/chat/chat_skeleton.dart';
import 'package:sayso_app/components/chat/imessage_bubble.dart';
import 'package:sayso_app/components/chat/new_messages_divider.dart';
import 'package:sayso_app/components/chat/scroll_to_bottom_button.dart';
import 'package:sayso_app/components/chat/typing_indicator_bubble.dart';
import 'package:sayso_app/models/chat_models.dart';

class _Thread extends StatefulWidget {
  const _Thread({this.unread = false, this.empty});
  final bool unread;
  final bool? empty;
  @override
  State<_Thread> createState() => _ThreadState();
}

class _ThreadState extends State<_Thread>
    with SingleTickerProviderStateMixin, ChatInteractions<_Thread> {
  int builds = 0;
  @override
  void initState() {
    super.initState();
    if (widget.unread) unreadBoundary.capture(1, 'a');
  }

  void startReply() => setState(() => replyingToMessage = message);
  var message = ChatMessage(
    id: 'a',
    text: 'One',
    timestamp: '10:12',
    isMe: false,
  );

  @override
  Widget build(BuildContext context) {
    builds++;
    if (widget.empty != null) {
      return Scaffold(
        body: historyLayer(
          ListView(controller: scrollController, children: [
            if (!widget.empty!) const Text('Cached message'),
          ]),
          empty: widget.empty!,
          inset: 76,
        ),
      );
    }
    return Scaffold(
      body: Stack(
        children: [
          timestampGestures(
            child: ListView(
              reverse: true,
              controller: scrollController,
              children: [
                timestampRow(
                  message: message,
                  startsUnread: unreadBoundary.indexIn([message]) == 0,
                  child: const SizedBox(height: 100, child: Text('One')),
                ),
                const SizedBox(height: 1400),
              ],
            ),
          ),
          jumpButton(),
          menuLayer(() => const Text('Menu')),
        ],
      ),
    );
  }
}

void main() {
  testWidgets('history shows cached rows immediately and Pip only after loading', (tester) async {
    Future<void> show(bool empty) => tester.pumpWidget(MaterialApp(home: _Thread(empty: empty)));
    await show(true);
    final thread = tester.state<_ThreadState>(find.byType(_Thread));
    final position = thread.scrollController.position;
    expect(find.byType(ChatSkeleton), findsOneWidget);
    expect(find.text('No messages yet'), findsNothing);
    await show(false);
    expect(find.text('Cached message'), findsOneWidget);
    expect(find.byType(ChatSkeleton), findsNothing);
    thread.finishInitialHistory();
    await tester.pump();
    expect(find.text('No messages yet'), findsNothing);
    await show(true);
    expect(find.text('No messages yet'), findsOneWidget);
    expect(thread.scrollController.position, same(position));
  });

  testWidgets('a message during replies does not start a new divider', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    final thread = tester.state<_ThreadState>(find.byType(_Thread));
    thread.startReply();
    thread.scrollController.jumpTo(180);
    thread.noteIncoming('a');
    await tester.pump();
    expect(thread.unreadBoundary.indexIn([thread.message]), -1);
    expect(find.text('New messages'), findsNothing);
  });

  test(
    'unread boundary waits for history and stays anchored across arrivals',
    () {
      const first = ChatMessage(id: 'a', text: 'A', isMe: false);
      const mine = ChatMessage(id: 'b', text: 'B', isMe: true);
      const deleted = ChatMessage(
        id: 'c',
        text: '',
        isMe: false,
        isDeleted: true,
      );
      const last = ChatMessage(id: 'd', text: 'D', isMe: false);
      const extra = ChatMessage(id: 'e', text: 'E', isMe: false);
      final marker = UnreadBoundary()..capture(2, 'd');
      expect(marker.indexIn([first, mine]), -1);
      expect(marker.indexIn([mine, deleted, last]), -1);
      expect(marker.indexIn([first, mine, deleted, last, extra]), 0);
      marker.capture(1, 'e');
      expect(marker.indexIn([mine, first, deleted, last, extra]), 1);
      expect(marker.indexIn([first, last, extra]), 0);
    },
  );

  testWidgets('divider lasts until leaving and reopening a read chat', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const MaterialApp(home: _Thread(unread: true)));
    final label = find.text('New messages');
    expect(
      tester.getBottomLeft(label).dy,
      lessThan(tester.getTopLeft(find.text('One')).dy),
    );
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(label, findsOneWidget);
    tester
        .state<_ThreadState>(find.byType(_Thread))
        .toggleMessageSelection('b');
    await tester.pumpAndSettle();
    expect(label, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    expect(label, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const MaterialApp(home: _Thread(unread: true)));
    expect(label, findsOneWidget);
  });

  testWidgets('cached rows and menus do not consume the divider', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    final thread = tester.state<_ThreadState>(find.byType(_Thread));
    thread.noteIncoming('a');
    expect(thread.unreadBoundary.indexIn([thread.message]), -1);
    thread.scrollController.jumpTo(180);
    thread.noteIncoming('a');
    thread.toggleMessageSelection('b');
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(thread.unreadBoundary.indexIn([thread.message]), 0);
    thread.openContextMenu(thread.message, const Offset(70, 120));
    thread.scrollController.jumpTo(0);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('New messages'), findsOneWidget);
    thread.dismissMenu();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('New messages'), findsOneWidget);
  });

  testWidgets('typing dots use the incoming tail and message inset', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TypingIndicatorBubble())),
    );
    final bubble = find.byType(IMessageBubble);
    expect(tester.widget<IMessageBubble>(bubble).isMe, isFalse);
    expect(tester.widget<IMessageBubble>(bubble).showTail, isTrue);
    expect(tester.getTopLeft(bubble).dx, 12);
    final size = tester.getSize(bubble);
    expect(size.height, 36);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(bubble), size);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('opening and closing the menu only rebuilds the overlay', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    final state = tester.state<_ThreadState>(find.byType(_Thread));
    final initial = state.builds;
    state.openContextMenu(state.message, const Offset(70, 120));
    await tester.pump();
    expect(find.text('Menu'), findsOneWidget);
    state.dismissMenu();
    await tester.pump();
    expect(find.text('Menu'), findsNothing);
    expect(state.builds, initial);
  });

  testWidgets('incoming pop survives a rebuild and plays only once', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    final state = tester.state<_ThreadState>(find.byType(_Thread));
    final row = find.text('One');
    final y = tester.getTopLeft(row).dy;
    state.markNewMessage('a');
    state.toggleMessageSelection('b');
    await tester.pump();
    final start = tester.getTopLeft(row).dy;
    expect(start, greaterThan(y));
    state.clearSelection();
    await tester.pump(const Duration(milliseconds: 70));
    expect(tester.getTopLeft(row).dy, inExclusiveRange(y, start));
    await tester.pumpAndSettle();
    state.toggleMessageSelection('b');
    await tester.pump();
    expect(tester.getTopLeft(row).dy, y);
  });

  testWidgets('server confirmation keeps the outgoing pop in progress', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    final state = tester.state<_ThreadState>(find.byType(_Thread));
    final row = find.text('One');
    final y = tester.getTopLeft(row).dy;
    state.message = const ChatMessage(id: 'local', text: 'One', isMe: true);
    state.markNewMessage('local');
    state.toggleMessageSelection('b');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55));
    final mid = tester.getTopLeft(row).dy;
    expect(mid, greaterThan(y));
    state.message = state.message.copyWith(id: 'server');
    state.clearSelection();
    await tester.pump();
    expect(tester.getTopLeft(row).dy, closeTo(mid, 0.01));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(row).dy, y);
  });

  testWidgets('reduced motion keeps typing and new messages still', (
    tester,
  ) async {
    final platform = tester.binding.platformDispatcher;
    platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    final state = tester.state<_ThreadState>(find.byType(_Thread));
    final row = find.text('One');
    final y = tester.getTopLeft(row).dy;
    state.markNewMessage('a');
    state.toggleMessageSelection('b');
    await tester.pump();
    expect(tester.getTopLeft(row).dy, y);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TypingIndicatorBubble())),
    );
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'copy preserves preview order, skips empty text and clears selection',
    (tester) async {
      final clipboard = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add(call.arguments['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(const MaterialApp(home: _Thread()));
      final state = tester.state<_ThreadState>(find.byType(_Thread));
      state.copySelection(['ignored']);
      state.selectedMessageIds.addAll(['a', 'b', 'c']);
      state.copySelection(['Two', '', 'One']);
      await tester.pump();
      expect(clipboard, ['Two\nOne']);
      expect(state.isSelectionMode, isFalse);
      expect(find.text('3 messages copied to clipboard'), findsOneWidget);
      state.openContextMenu(state.message, const Offset(70, 120));
      state.copyMessage(state.message);
      await tester.pump();
      expect(clipboard.last, 'One');
      expect(state.menuMessageId, isNull);
    },
  );

  testWidgets(
    'left swipe reveals timestamps up to 64px and cancel resets them',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: _Thread()));
      final row = find.text('One');
      final x = tester.getTopLeft(row).dx;
      final gesture = await tester.startGesture(tester.getCenter(row));
      await gesture.moveBy(const Offset(-6, 0));
      await tester.pump();
      expect(tester.getTopLeft(row).dx, x);
      await gesture.moveBy(const Offset(-100, 0));
      await tester.pump();
      expect(tester.getTopLeft(row).dx, x - 64);
      await gesture.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getTopLeft(row).dx, x);
    },
  );

  testWidgets('jump hides during selection and replies and returns to newest', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Thread()));
    final state = tester.state<_ThreadState>(find.byType(_Thread));
    bool visible() => tester
        .widget<ScrollToBottomButton>(find.byType(ScrollToBottomButton))
        .visible;
    state.scrollController.jumpTo(180);
    await tester.pump();
    expect(visible(), isFalse);
    state.scrollController.jumpTo(200);
    await tester.pumpAndSettle();
    expect(visible(), isTrue);
    state.startReply();
    state.openContextMenu(state.message, const Offset(70, 120));
    await tester.pump();
    expect(visible(), isFalse);
    state.enterSelectionModeWith('a');
    await tester.pump();
    expect(state.menuMessageId, isNull);
    expect(state.replyingToMessage, isNull);
    expect(visible(), isFalse);
    state.toggleMessageSelection('b');
    expect(state.selectedMessageIds, {'a', 'b'});
    state.clearSelection();
    await tester.pumpAndSettle();
    expect(visible(), isTrue);
    await tester.tap(find.byType(ScrollToBottomButton));
    await tester.pumpAndSettle();
    expect(state.scrollController.offset, 0);
    expect(visible(), isFalse);
  });
}
