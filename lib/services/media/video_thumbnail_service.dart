import 'dart:io';
import 'package:flutter/services.dart';

class VideoThumbInfo {
  final File thumbFile;
  final Duration duration;

  const VideoThumbInfo({
    required this.thumbFile,
    required this.duration,
  });
}

/// Lightweight, ExoPlayer-free video thumbnail & duration extractor backed by
/// Android's native `MediaMetadataRetriever` on a 2-thread background pool.
/// Prevents Android hardware MediaCodec decoder pool exhaustion when rendering
/// multiple video bubbles, stacks, or storage grid tiles simultaneously.
class VideoThumbnailService {
  static const _channel = MethodChannel('com.kiazzen.sayso/device');
  static final Map<String, VideoThumbInfo> _memoryCache = {};
  static final Map<String, Future<VideoThumbInfo?>> _inFlight = {};

  static void clearCache() {
    _memoryCache.clear();
    _inFlight.clear();
  }

  static VideoThumbInfo? getCached(String videoPath) {
    final hit = _memoryCache[videoPath];
    if (hit != null && hit.thumbFile.existsSync()) {
      return hit;
    }
    if (hit != null) {
      _memoryCache.remove(videoPath);
    }
    return null;
  }

  static Future<VideoThumbInfo?> getThumbnail(
    String videoPath, {
    int maxDim = 480,
  }) async {
    return _inFlight.putIfAbsent(videoPath, () async {
      try {
        final cached = _memoryCache[videoPath];
        if (cached != null && await cached.thumbFile.exists()) return cached;
        final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'getVideoThumbnail',
          {'path': videoPath, 'maxDim': maxDim},
        );
        if (raw == null) return null;
        final thumbPath = raw['path']?.toString() ?? '';
        final durationMs = (raw['durationMs'] as num?)?.toInt() ?? 0;
        if (thumbPath.isEmpty) return null;
        final file = File(thumbPath);
        if (!await file.exists()) return null;

        final info = VideoThumbInfo(
          thumbFile: file,
          duration: Duration(milliseconds: durationMs),
        );
        if (_memoryCache.length > 200) {
          _memoryCache.remove(_memoryCache.keys.first);
        }
        _memoryCache[videoPath] = info;
        return info;
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(videoPath);
      }
    });
  }
}
