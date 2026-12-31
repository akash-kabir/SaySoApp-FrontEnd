import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/day_header_label.dart';

void main() {
  test('headings separate local dates even a minute apart', () {
    final times = [
      DateTime(2026, 12, 26, 23, 59),
      DateTime(2026, 12, 27),
      DateTime(2026, 12, 27, 9),
    ];
    expect(startsChatDay(times, 0), isTrue);
    expect(startsChatDay(times, 1), isTrue);
    expect(startsChatDay(times, 2), isFalse);
  });
  final now = DateTime(2026, 12, 16, 10, 30);

  test('same calendar day is Today, even late the previous evening is not', () {
    expect(chatDayHeaderLabel(DateTime(2026, 12, 16, 0, 1), now: now), 'Today');
    expect(
      chatDayHeaderLabel(DateTime(2026, 12, 15, 23, 59), now: now),
      'Yesterday',
    );
  });

  test('older days show a date, with the year only when it differs', () {
    expect(chatDayHeaderLabel(DateTime(2026, 12, 6, 9), now: now), '6 Dec');
    expect(chatDayHeaderLabel(DateTime(2025, 3, 1, 9), now: now), '1 Mar 2025');
  });

  test('a timestamp slightly in the future never goes negative', () {
    expect(chatDayHeaderLabel(DateTime(2026, 12, 17, 0, 5), now: now), 'Today');
  });
}
