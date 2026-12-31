import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import '../../components/avatar_palette.dart';

class ChatAlerts {
  static const _channel = MethodChannel('sayso/notifications');

  static Future<void> _send(String method, Map<String, Object> data) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, data);
    } on MissingPluginException {
      // The generic notification still works without a background engine.
    } on PlatformException {
      // Notification availability must never affect delivery.
    }
  }

  static Future<void> privacy(String owner, bool locked) => _send('privacy', {
    'owner': owner,
    'locked': locked,
    'palette': avatarGradients
        .expand((pair) => [pair.$1, pair.$2])
        .map((color) => color.toARGB32().toSigned(32))
        .join(','),
  });

  static Future<void> listen(
    Future<Object?> Function(MethodCall)? handler,
  ) async {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler(handler);
    await _send(handler == null ? 'stop' : 'listen', {});
  }

  static Future<Map<String, List<String>>> reads(String owner) async {
    if (!Platform.isAndroid) return {};
    try {
      final pending = await _channel.invokeMapMethod<String, dynamic>('reads', {
        'owner': owner,
      });
      return {
        for (final item in pending?.entries ?? <MapEntry<String, dynamic>>[])
          item.key: List<String>.from(item.value),
      };
    } on MissingPluginException {
      return {};
    } on PlatformException {
      return {};
    }
  }

  static Future<void> complete(String owner, String chat, String last) =>
      _send('complete', {'owner': owner, 'chat': chat, 'last': last});

  static Future<void> photo(
    String owner,
    String chat,
    String sender,
    Uint8List bytes,
  ) => _send('photo', {
    'owner': owner,
    'chat': chat,
    'sender': sender,
    'photo': bytes,
  });

  static Future<void> clear(String owner, String chat) =>
      _send('clear', {'owner': owner, 'chat': chat});

  static Future<bool> takeReply(String chat) async {
    if (!Platform.isAndroid) return false;
    try {
      const device = MethodChannel('com.kiazzen.sayso/device');
      return await device.invokeMethod<bool>('takeNotificationReply', chat) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> preview(
    String owner,
    String chat,
    String id,
    String text,
  ) => _send('preview', {
    'owner': owner,
    'chat': chat,
    'id': id,
    'text': previewText(text),
  });

  // Display only the message itself. Never show the wire envelope, attachment
  // URLs, encryption metadata or a quoted message in a notification.
  static String previewText(String text) {
    var line = text.trim();
    if (line.startsWith('{')) {
      try {
        final data = jsonDecode(line);
        if (data is! Map) return 'New message';
        final type = data['sayso_type'] ?? data['quack_type'];
        if (type == 'media' || type == 'audio') {
          return switch (data['media_type'] ?? type) {
            'image' => 'Photo',
            'video' => 'Video',
            'audio' => 'Voice message',
            'file' =>
              RegExp(
                    r'\.(mp4|mov|mkv|webm|m4v|3gp|avi)$',
                    caseSensitive: false,
                  ).hasMatch(data['file_name']?.toString() ?? '')
                  ? 'Video'
                  : 'File',
            _ => 'New message',
          };
        }
        if (type != null && type != 'reply') return 'New message';
        line = data['text'] is String ? (data['text'] as String).trim() : '';
      } on FormatException {
        return 'New message';
      }
    }
    if (line.isEmpty) return 'New message';
    final clean = line.replaceAll(RegExp(r'\s+'), ' ');
    return clean.length <= 180
        ? clean
        : '${String.fromCharCodes(clean.runes.take(179))}…';
  }
}
