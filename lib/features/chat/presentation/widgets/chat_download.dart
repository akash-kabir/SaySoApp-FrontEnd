import 'dart:io';
import 'package:flutter/material.dart';
import '../../../../services/media/media_service.dart';
import '../../../../services/storage/storage_service.dart';
import '../providers/chat_provider.dart';

class ChatDownload {
  static Future<File?> local(ChatMessage message) async {
    if (message.isMe && message.isVideo &&
        message.mediaPayload?['pending_upload'] == true) {
      final video = MediaService.pendingVideo(message.mediaNonce);
      if (video != null && await video.exists()) return video;
    }
    final url = message.mediaUrl;
    if (url == null || url.isEmpty) return null;
    if (!url.startsWith('http') && !url.startsWith('/api/')) {
      final f = File(url);
      return await f.exists() ? f : null;
    }
    return MediaService.cachedMedia(
      url,
      message.mediaKey ?? '',
      message.mediaNonce ?? '',
    );
  }

  static Future<File?> open(BuildContext context, ChatMessage message) async {
    final owner = StorageService.getCachedToken('user_id');
    final cached = await local(message);
    if (!context.mounted || owner != StorageService.getCachedToken('user_id')) {
      return null;
    }
    if (cached != null) return cached;
    final url = message.mediaUrl,
        key = message.mediaKey,
        nonce = message.mediaNonce;
    final messenger = ScaffoldMessenger.of(context);
    if (url == null ||
        key == null ||
        nonce == null ||
        (!url.startsWith('https://') && !url.startsWith('/api/'))) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Media unavailable')),
      );
      return null;
    }
    final file = await MediaService.saveChatDownload(url, key, nonce);
    if (!context.mounted || owner != StorageService.getCachedToken('user_id')) {
      return null;
    }
    if (file == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Download failed. Tap to retry.')),
      );
      return null;
    }
    return file;
  }
}
