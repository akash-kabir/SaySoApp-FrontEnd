import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../components/legacy_initial.dart';
import '../../components/private_avatar.dart';

final _avatarCache = <String, FutureOr<ImageProvider?>>{};

// Bound the original bytes as well as the number of entries. Private photos
// can be several megabytes even when their decoded thumbnail is small.
void _cachePhoto(String url, MemoryImage photo) {
  _avatarCache[url] = photo;
  var bytes = _avatarCache.values.whereType<MemoryImage>().fold<int>(
    0,
    (sum, item) => sum + item.bytes.length,
  );
  if (bytes <= 8 << 20) return;
  _avatarCache.removeWhere((_, item) {
    if (item is! MemoryImage || bytes <= 8 << 20) return false;
    bytes -= item.bytes.length;
    return true;
  });
}

/// Clears the avatar provider cache when a profile picture is updated or removed.
void clearAvatarCache() => _avatarCache.clear();

/// Helper to decode avatar images whether they are remote URLs or base64 data URIs.
/// Uses an in-memory cache to avoid repeated CPU-intensive base64 decoding on every build frame.
FutureOr<ImageProvider?> getAvatarProvider(String? url) {
  if (url == null || url.isEmpty) return null;
  if (url.startsWith('http://') || url.startsWith('https://')) {
    return NetworkImage(url);
  }
  if (_avatarCache.containsKey(url)) return _avatarCache[url];
  if (_avatarCache.length >= 100) _avatarCache.remove(_avatarCache.keys.first);
  if (url.startsWith('sayso-avatar:')) {
    return _resolveAvatar(
      url,
      fetchPrivateAvatar(url).then((bytes) => MemoryImage(bytes)),
    );
  }
  try {
    final provider = MemoryImage(
      base64Decode(url.substring(url.lastIndexOf(',') + 1)),
    );
    if (mayBeLegacyInitial(provider.bytes)) {
      return _resolveAvatar(url, Future.value(provider));
    }
    _cachePhoto(url, provider);
    return provider;
  } on FormatException {
    return null;
  }
}

// Share a single lookup across avatar sizes. Ignore late completions after
// switching accounts. A null cache entry is a confirmed legacy initial.
Future<ImageProvider?> _resolveAvatar(String url, Future<MemoryImage> source) {
  late final Future<ImageProvider?> pending;
  pending = source
      .then<ImageProvider?>((photo) async {
        final result = await isLegacyInitial(photo.bytes) ? null : photo;
        if (!identical(_avatarCache[url], pending)) return null;
        if (result == null) {
          _avatarCache[url] = null;
        } else {
          _cachePhoto(url, result);
        }
        return result;
      })
      .catchError((Object error) {
        if (identical(_avatarCache[url], pending)) _avatarCache.remove(url);
        return null;
      });
  _avatarCache[url] = pending;
  return pending;
}

bool isGeneratedAvatar(String url) =>
    _avatarCache.containsKey(url) && _avatarCache[url] == null;
