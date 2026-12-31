/// Stored chat timestamps use 12-hour labels before device preferences are applied.
String messageTime(DateTime time) {
  final hour = time.hour % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  return '${hour == 0 ? 12 : hour}:$minute ${time.hour >= 12 ? "PM" : "AM"}';
}

String voiceTime(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
