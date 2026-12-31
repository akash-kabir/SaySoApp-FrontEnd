import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show MemoryImage;
import 'package:flutter/services.dart';

import '../../core/utils/ui_helpers.dart';
import '../storage/storage_service.dart';
import 'chat_alerts.dart';

/// The UI isolate owns chat history. Only look up messages referenced by a
/// notification, never open the same Hive boxes from a background engine.
class NotificationInbox {
  static String? previewFor(
    Map<String, dynamic>? row,
    String sender,
    bool group,
  ) {
    if (row == null ||
        row[group ? 'senderId' : 'sender_id'] != sender ||
        row[group ? 'isMe' : 'is_me'] != false ||
        row['is_deleted'] == true ||
        row['isDeleted'] == true ||
        row['missingKey'] == true) {
      return null;
    }
    final text = row['mediaJson'] ?? row['text'];
    if (text is! String ||
        text.isEmpty ||
        text == '[Encrypted message]' ||
        text == '[Encrypted group message]' ||
        text == '[deleted]') {
      return null;
    }
    return text;
  }

  static bool _active(String owner) {
    if (owner.isEmpty || owner != StorageService.historyOwner) return false;
    final privacy = StorageService.userPrefsBox.get('privacy_settings');
    return privacy is! Map || privacy['appLockEnabled'] != true;
  }

  static Future<void> lookup(MethodCall call) async {
    final owner = call.arguments['owner'] as String;
    final chat = call.arguments['chat'] as String;
    final id = call.arguments['id'] as String;
    final sender = call.arguments['sender'] as String;
    final group = chat.startsWith('group_');
    if (!_active(owner) || sender == owner || (!group && sender != chat)) {
      return;
    }
    unawaited(_photo(owner, chat, sender));
    final repo = StorageService.historyRepository;
    final kind = group ? 'group' : 'direct';
    // A socket ACK may have already purged the server copy. Subscribe before
    // reading so a concurrent socket or background import cannot be missed.
    final ready = Completer<void>();
    final subscription = repo.watchThread(owner, kind, chat).listen((_) {
      if (!ready.isCompleted &&
          _active(owner) &&
          repo.contains(owner, kind, chat, id)) {
        ready.complete();
      }
    });
    try {
      if (!repo.contains(owner, kind, chat, id)) {
        await ready.future.timeout(const Duration(seconds: 12));
      }
      if (!_active(owner)) return;
      final row = await repo.find(owner, kind, chat, id);
      final text = previewFor(row, sender, group);
      if (text != null && _active(owner)) {
        await ChatAlerts.preview(owner, chat, id, text);
      }
    } on TimeoutException {
      // FlutterFire may still supply a preview when the network returns.
    } finally {
      await subscription.cancel();
    }
  }

  static final _loading = <(String, String, String)>{};
  static Future<void> _photo(String owner, String chat, String sender) async {
    final key = (owner, chat, sender);
    if (!_loading.add(key)) return;
    try {
      final contact = StorageService.contactsBox.get(sender);
      String? url = contact is Map ? contact['avatar_url'] as String? : null;
      if ((url == null || url.isEmpty) && chat.startsWith('group_')) {
        final groups = StorageService.userPrefsBox.get('local_groups');
        if (groups is List) {
          final group = groups
              .whereType<Map>()
              .where((g) => g['id'] == chat)
              .firstOrNull;
          url = group?['memberMeta']?[sender]?['avatar'] as String?;
        }
      }
      if (url == null || url.isEmpty) return;
      final provider = await getAvatarProvider(url);
      if (provider is! MemoryImage || !_active(owner)) return;
      final codec = await ui.instantiateImageCodec(
        provider.bytes,
        targetWidth: 96,
        targetHeight: 96,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data != null && _active(owner)) {
            await ChatAlerts.photo(
              owner,
              chat,
              sender,
              data.buffer.asUint8List(),
            );
          }
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      // Keep the matching gradient initial when the photo isn't available.
    } finally {
      _loading.remove(key);
    }
  }
}
