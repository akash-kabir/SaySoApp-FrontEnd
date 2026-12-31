import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart' show BuildContextColors;

bool startsChatDay(List<DateTime> times, int index) =>
    index == 0 ||
    !DateUtils.isSameDay(times[index - 1].toLocal(), times[index].toLocal());

class ChatDayHeading extends StatelessWidget {
  const ChatDayHeading(this.time, {super.key});
  final DateTime time;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 8),
    child: Text(
      chatDayHeaderLabel(time),
      textAlign: TextAlign.center,
      style: TextStyle(
        color: context.colors.textSecondary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// Calendar headings for local days.
/// `Today`, `Yesterday`, `16 Dec` (same year) or `16 Dec 2025`.
String chatDayHeaderLabel(DateTime time, {DateTime? now}) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final current = (now ?? DateTime.now()).toLocal();
  final t = time.toLocal();
  // Compare calendar days independently of daylight saving transitions.
  final today = DateTime.utc(current.year, current.month, current.day);
  final day = DateTime.utc(t.year, t.month, t.day);
  final diffDays = today.difference(day).inDays;

  if (diffDays <= 0) return 'Today';
  if (diffDays == 1) return 'Yesterday';
  final base = '${t.day} ${months[t.month - 1]}';
  return t.year == current.year ? base : '$base ${t.year}';
}
