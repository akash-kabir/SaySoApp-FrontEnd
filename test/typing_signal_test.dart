import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sayso_app/features/chat/presentation/providers/conversations_provider.dart';
import 'package:sayso_app/features/chat/presentation/typing_signal.dart';

void main() {
  testWidgets('a lost stop expires independently for each chat', (tester) async {
    final container = ProviderContainer();
    final users = container.read(typingUsersProvider.notifier);
    users.setTyping('a', true);
    users.setTyping('b', true);
    await tester.pump(const Duration(seconds: 4));
    users.setTyping('b', true);
    await tester.pump(const Duration(seconds: 3));
    expect(container.read(typingUsersProvider), {'b': true});
    users.setTyping('b', false);
    expect(container.read(typingUsersProvider), isEmpty);
    users.setTyping('a', true);
    container.dispose();
  });

  testWidgets('quick sends never flash typing between messages', (
    tester,
  ) async {
    final events = <bool>[];
    final signal = TypingSignal(events.add);
    for (var i = 0; i < 20; i++) {
      signal.changed('$i');
      await tester.pump(const Duration(milliseconds: 150));
      signal.stop();
    }
    await tester.pump(const Duration(seconds: 6));
    expect(events, isEmpty);
  });

  testWidgets('typing starts once, refreshes and stops after idle', (
    tester,
  ) async {
    final events = <bool>[];
    final signal = TypingSignal(events.add);
    for (var i = 0; i < 36; i++) {
      signal.changed('draft $i');
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(events, [true, true]);
    await tester.pump(const Duration(seconds: 2));
    signal.stop();
    expect(events, [true, true, false]);
  });

  testWidgets('clearing or leaving cancels scheduled indicators', (
    tester,
  ) async {
    final events = <bool>[];
    final signal = TypingSignal(events.add);
    signal.changed('draft');
    signal.changed(' ');
    await tester.pump(const Duration(seconds: 1));
    expect(events, isEmpty);
    signal.changed('second draft');
    await tester.pump(const Duration(milliseconds: 450));
    signal.stop();
    await tester.pump(const Duration(seconds: 6));
    expect(events, [true, false]);
  });
}
