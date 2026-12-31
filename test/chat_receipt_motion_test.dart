import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/chat_header.dart';
import 'package:sayso_app/services/api/websocket_service.dart';
import 'package:sayso_app/components/chat/timeline_bubble.dart';
import 'package:sayso_app/models/chat_models.dart';

void main() {
  testWidgets('brief reconnect stays hidden and offline clears on recovery', (
    tester,
  ) async {
    Future<void> show(ChatConnection state) => tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ChatConnectionCue(state))),
    );
    await show(ChatConnection.reconnecting);
    await tester.pump(const Duration(milliseconds: 400));
    final fade = find.descendant(
      of: find.byType(ChatConnectionCue),
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(fade).opacity, 0);
    await tester.pumpAndSettle();
    expect(tester.widget<Opacity>(fade).opacity, 1);
    await show(ChatConnection.offline);
    await tester.pumpAndSettle();
    expect(find.text('Offline'), findsOneWidget);
    await show(ChatConnection.normal);
    expect(find.text('Offline'), findsNothing);
    expect(find.text('Reconnecting…'), findsNothing);
  });

  testWidgets('fast receipts skip the sending flash and retain line height', (
    tester,
  ) async {
    Future<void> show(ChatReceipt receipt) =>
        tester.pumpWidget(MaterialApp(home: Center(child: receipt)));
    await show(const ChatReceipt(status: MessageReceiptStatus.sending));
    final height = tester.getSize(find.byType(ChatReceipt)).height;
    await tester.pump(const Duration(milliseconds: 95));
    expect(
      tester
          .widget<Opacity>(
            find.descendant(
              of: find.byType(ChatReceipt),
              matching: find.byType(Opacity),
            ),
          )
          .opacity,
      0,
    );
    for (final status in [
      MessageReceiptStatus.sent,
      MessageReceiptStatus.delivered,
      MessageReceiptStatus.read,
    ]) {
      await show(ChatReceipt(status: status));
      expect(find.text('Sending…'), findsNothing);
      expect(tester.getSize(find.byType(ChatReceipt)).height, height);
      await tester.pump(const Duration(milliseconds: 45));
    }
    await tester.pumpAndSettle();
    expect(find.text('Seen'), findsOneWidget);
    var retries = 0;
    await show(ChatReceipt.failed(onRetry: () => retries++));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    await tester.tap(find.text('Failed · Tap to retry'));
    expect(retries, 1);
    await show(const ChatReceipt.failed());
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.text('Not sent'), findsOneWidget);
  });
}
