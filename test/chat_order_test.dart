import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';

void main() {
  test('only accepted messages support reactions and unsend', () {
    final message = ChatMessage(senderId: 'me', text: 'test', isMe: true);
    for (final status in MessageStatus.values) {
      expect(
        message.copyWith(status: status).canChangeOnServer,
        [MessageStatus.sent, MessageStatus.delivered, MessageStatus.read]
            .contains(status),
      );
    }
    expect(message.copyWith(isDeleted: true).canChangeOnServer, isFalse);
  });

  test('each confirmation keeps a 101-text offline burst in compose order', () {
    final sentAt = DateTime.utc(2026, 12, 18);
    final rows = List.generate(
      101,
      (i) => ChatMessage(
        id: 'local-$i',
        senderId: 'me',
        text: '$i',
        timestamp: sentAt.add(Duration(seconds: i)),
        isMe: true,
        status: MessageStatus.sending,
      ),
    );
    final expected = rows.map((row) => row.text).toList();
    for (var i = 0; i < rows.length; i++) {
      rows[i] = rows[i].copyWith(
        id: 'server-${101 - i}',
        timestamp: sentAt.add(Duration(minutes: 10, microseconds: i)),
        status: MessageStatus.sent,
      );
      rows.sort(compareChatMessages);
      expect(rows.map((row) => row.text), expected, reason: 'ACK $i');
    }
  });
}
