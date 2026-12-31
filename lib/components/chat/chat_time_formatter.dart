import 'package:flutter/material.dart';

/// Formats a time string (e.g. "4:38 PM" or "8:22PM") into the user device's
/// 12-hour or 24-hour preference without registering a full MediaQuery rebuild listener.
String formatDeviceTime(BuildContext context, String timeStr) {
  if (timeStr.isEmpty) return '';
  final is24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
  final trimmed = timeStr.trim().toUpperCase();

  final match = RegExp(r'^(\d{1,2}):(\d{2})\s*(AM|PM)?$').firstMatch(trimmed);
  if (match == null) return timeStr;

  int hour = int.parse(match.group(1)!);
  final String minuteStr = match.group(2)!;
  final String? meridiem = match.group(3);

  if (meridiem != null) {
    if (meridiem == 'PM' && hour < 12) hour += 12;
    if (meridiem == 'AM' && hour == 12) hour = 0;
  }

  if (is24Hour) {
    return '${hour.toString().padLeft(2, '0')}:$minuteStr';
  } else {
    final period = hour >= 12 ? 'PM' : 'AM';
    int displayHour = hour % 12;
    if (displayHour == 0) displayHour = 12;
    return '$displayHour:$minuteStr $period';
  }
}
