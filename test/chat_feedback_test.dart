import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_composer.dart';
import 'package:sayso_app/components/chat/swipe_to_reply_wrapper.dart';

void main() {
  testWidgets(
    'one pulse per send and per swipe even across repeated crossings',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final feedback = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          feedback.add(call.arguments as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final draft = TextEditingController(text: 'hello');
      final focus = FocusNode();
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      var replies = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ChatComposer(
                  controller: draft,
                  focusNode: focus,
                  hint: 'Text',
                  onAttach: () {},
                  onSend: draft.clear,
                  prepareVoice: () => (_) async {},
                ),
                SwipeToReplyWrapper(
                  onReply: () => replies++,
                  child: const Text('message'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(CupertinoIcons.arrow_up));
      await tester.pumpAndSettle();
      expect(draft.text, isEmpty);
      expect(feedback, ['HapticFeedbackType.lightImpact']);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('message')),
      );
      for (final delta in [25.0, 55.0, -28.0, 35.0]) {
        await gesture.moveBy(Offset(delta, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(replies, 1);
      expect(feedback, List.filled(2, 'HapticFeedbackType.lightImpact'));
    },
  );
}
