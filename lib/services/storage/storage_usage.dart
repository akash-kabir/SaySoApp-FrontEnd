import 'dart:convert';
import 'dart:io';

import 'history_repository.dart';

const int _largeFileThresholdBytes = 5 * 1024 * 1024;

typedef StorageThreadDirectory = Map<String, ({String name, String avatar})>;

class LargeMediaFile {
  final String path;
  final String title;
  final String subtitle;
  final String mediaType;
  final int sizeBytes;

  const LargeMediaFile({
    required this.path,
    required this.title,
    required this.subtitle,
    required this.mediaType,
    required this.sizeBytes,
  });
}

class ChatMediaUsage {
  final String id;
  final String name;
  final String avatarUrl;
  final int mediaBytes;
  final int mediaCount;

  const ChatMediaUsage({
    required this.id,
    required this.name,
    required this.avatarUrl,
    required this.mediaBytes,
    required this.mediaCount,
  });
}

int largeFileBytes(Iterable<LargeMediaFile> files) =>
    files.fold<int>(0, (sum, file) => sum + file.sizeBytes);

Future<
  ({
    int mediaBytes,
    int totalPhone,
    int availablePhone,
    int saysoTotal,
    Map<String, int> largeCandidates,
  })
>
measureDeviceStorage({
  required Future<List<Directory>> Function() cacheFolders,
  required Future<Map<dynamic, dynamic>?> Function() readStorageStats,
}) async {
  int mediaBytes = 0;
  final largeCandidates = <String, int>{};

  try {
    for (final dir in await cacheFolders()) {
      if (await dir.exists()) {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            final len = await entity.length();
            mediaBytes += len;
            if (len > _largeFileThresholdBytes) {
              largeCandidates[entity.path] = len;
            }
          }
        }
      }
    }
  } catch (_) {}

  int totalPhone = 0;
  int availablePhone = 0;
  int saysoTotal = mediaBytes;
  try {
    final raw = await readStorageStats();
    if (raw != null) {
      totalPhone = (raw['totalBytes'] as num?)?.toInt() ?? 0;
      availablePhone = (raw['availableBytes'] as num?)?.toInt() ?? 0;
      final nativeSayso = (raw['saysoBytes'] as num?)?.toInt() ?? 0;
      if (nativeSayso > saysoTotal) {
        saysoTotal = nativeSayso;
      }
    }
  } catch (_) {}

  return (
    mediaBytes: mediaBytes,
    totalPhone: totalPhone,
    availablePhone: availablePhone,
    saysoTotal: saysoTotal,
    largeCandidates: largeCandidates,
  );
}

({
  bool hasPhoneStats,
  int usedPhoneBytes,
  int otherBytes,
  int freeBytes,
  int saysoFlex,
  int otherFlex,
  int freeFlex,
})
phoneStorageBreakdown({
  required int totalPhoneBytes,
  required int availablePhoneBytes,
  required int saysoBytes,
}) {
  final hasPhoneStats = totalPhoneBytes > 0;
  final usedPhoneBytes = (totalPhoneBytes - availablePhoneBytes).clamp(
    0,
    totalPhoneBytes,
  );
  final otherBytes = (usedPhoneBytes - saysoBytes).clamp(0, usedPhoneBytes);
  final freeBytes = availablePhoneBytes.clamp(0, totalPhoneBytes);

  int saysoFlex = 0;
  int otherFlex = 0;
  int freeFlex = 1000;
  if (hasPhoneStats) {
    final rawSayso = ((saysoBytes / totalPhoneBytes) * 1000).round();
    saysoFlex = saysoBytes > 0 ? rawSayso.clamp(16, 980) : 0;
    final remaining = 1000 - saysoFlex;
    final nonSaysoTotal = otherBytes + freeBytes;
    if (nonSaysoTotal > 0) {
      otherFlex = ((otherBytes / nonSaysoTotal) * remaining).round();
      freeFlex = (remaining - otherFlex).clamp(0, remaining);
    } else {
      otherFlex = 0;
      freeFlex = remaining;
    }
  } else {
    saysoFlex = saysoBytes > 0 ? 150 : 20;
    otherFlex = 0;
    freeFlex = 1000 - saysoFlex;
  }

  return (
    hasPhoneStats: hasPhoneStats,
    usedPhoneBytes: usedPhoneBytes,
    otherBytes: otherBytes,
    freeBytes: freeBytes,
    saysoFlex: saysoFlex,
    otherFlex: otherFlex,
    freeFlex: freeFlex,
  );
}

/// Calculates usage for a single history owner, reading messages in batches.
class StorageUsage {
  StorageUsage({
    required this.owner,
    required this.repo,
    required this.mediaCacheDir,
    required this.cachedMedia,
  });

  final String owner;
  final HistoryRepository repo;
  final Future<Directory> Function() mediaCacheDir;
  final Future<File?> Function(String, String, String) cachedMedia;

  ({int directThreads, int groupThreads, int totalMessages}) countHistory() {
    var messages = 0;
    int countChats(String kind) {
      if (owner.isEmpty) return 0;
      var chats = 0;
      for (final id in repo.threads(owner, kind)) {
        final count = repo.count(owner, kind, id);
        if (count <= 0) continue;
        chats++;
        messages += count;
      }
      return chats;
    }

    final direct = countChats('direct');
    final group = countChats('group');
    return (
      directThreads: direct,
      groupThreads: group,
      totalMessages: messages,
    );
  }

  Map<String, dynamic>? _decodeMedia(Row row) {
    final text = (row['mediaJson'] ?? row['audioJson'] ?? row['text'])
            ?.toString() ??
        '';
    if (!text.startsWith('{') || !text.contains('"sayso_type"')) return null;
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic> ||
        (decoded['sayso_type'] ?? decoded['quack_type']) != 'media') {
      return null;
    }
    return decoded;
  }

  Future<List<LargeMediaFile>> largeFiles(
    Map<String, int> largeCandidates,
    StorageThreadDirectory dirMap,
  ) async {
    // Enrich any >5 MB files with chat/media metadata if present in history
    final largeMetaByPath =
        <String, ({String title, String subtitle, String mediaType})>{};
    if (largeCandidates.isNotEmpty && owner.isNotEmpty) {
      final cacheDir = await mediaCacheDir();
      for (final kind in const ['direct', 'group']) {
        for (final threadId in repo.threads(owner, kind)) {
          if (repo.count(owner, kind, threadId) <= 0) continue;
          final chatName =
              dirMap[threadId]?.name ?? (kind == 'group' ? 'Group' : 'Chat');
          await for (final batch in repo.batches(owner, kind, threadId)) {
            for (final row in batch) {
              try {
                final decoded = _decodeMedia(row);
                if (decoded == null) continue;
                final mediaType = decoded['media_type']?.toString() ?? 'file';
                final fileName = decoded['file_name']?.toString() ?? '';
                final defaultTitle = switch (mediaType) {
                  'image' => 'Photo',
                  'video' => 'Video',
                  'audio' => 'Voice message',
                  _ => fileName.isNotEmpty ? fileName : 'Document',
                };

                String? matchedPath;
                final localPath = decoded['local_path']?.toString() ?? '';
                if (localPath.isNotEmpty &&
                    largeCandidates.containsKey(localPath)) {
                  matchedPath = localPath;
                } else {
                  final url = decoded['url']?.toString() ?? '';
                  final key =
                      (decoded['media_key'] ?? decoded['key'])?.toString() ??
                      '';
                  final nonce = decoded['nonce']?.toString() ?? '';
                  if (url.isNotEmpty) {
                    if (key.isNotEmpty && nonce.isNotEmpty) {
                      final cached = await cachedMedia(url, key, nonce);
                      if (cached != null &&
                          largeCandidates.containsKey(cached.path)) {
                        matchedPath = cached.path;
                      }
                    }
                    if (matchedPath == null) {
                      final legacyPath =
                          '${cacheDir.path}/${url.split('/').last}.dec';
                      if (largeCandidates.containsKey(legacyPath)) {
                        matchedPath = legacyPath;
                      }
                    }
                  }
                }

                if (matchedPath != null) {
                  largeMetaByPath[matchedPath] = (
                    title: defaultTitle,
                    subtitle: chatName,
                    mediaType: mediaType,
                  );
                }
              } catch (_) {}
            }
          }
        }
      }
    }

    final largeList = largeCandidates.entries.map((entry) {
      final meta = largeMetaByPath[entry.key];
      final baseName = entry.key.split(Platform.pathSeparator).last;
      return LargeMediaFile(
        path: entry.key,
        title:
            meta?.title ??
            (baseName.endsWith('.media') || baseName.endsWith('.dec')
                ? 'Media file'
                : baseName),
        subtitle: meta?.subtitle ?? 'Cached media',
        mediaType: meta?.mediaType ?? 'file',
        sizeBytes: entry.value,
      );
    }).toList()..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));

    return largeList;
  }

  Future<List<ChatMediaUsage>> topChats(StorageThreadDirectory dirMap) async {
    if (owner.isEmpty) return const [];
    final cacheDir = await mediaCacheDir();
    final usages = <ChatMediaUsage>[];

    for (final kind in const ['direct', 'group']) {
      for (final threadId in repo.threads(owner, kind)) {
        if (repo.count(owner, kind, threadId) <= 0) continue;
        int bytes = 0;
        int mediaCount = 0;
        final countedPaths = <String>{};

        await for (final batch in repo.batches(owner, kind, threadId)) {
          for (final row in batch) {
            try {
              final decoded = _decodeMedia(row);
              if (decoded == null) continue;
              int itemSize = 0;
              final url = decoded['url']?.toString() ?? '';
              final key =
                  (decoded['media_key'] ?? decoded['key'])?.toString() ?? '';
              final nonce = decoded['nonce']?.toString() ?? '';
              if (url.isNotEmpty) {
                File? cached;
                if (key.isNotEmpty && nonce.isNotEmpty) {
                  cached = await cachedMedia(url, key, nonce);
                }
                if (cached == null) {
                  final legacy = File(
                    '${cacheDir.path}/${url.split('/').last}.dec',
                  );
                  if (await legacy.exists()) {
                    cached = legacy;
                  }
                }
                if (cached != null && countedPaths.add(cached.path)) {
                  itemSize = await cached.length();
                }
              }
              if (itemSize > 0) {
                bytes += itemSize;
                mediaCount++;
              }
            } catch (_) {}
          }
        }

        usages.add(
          ChatMediaUsage(
            id: threadId,
            name:
                dirMap[threadId]?.name ?? (kind == 'group' ? 'Group' : 'Chat'),
            avatarUrl: dirMap[threadId]?.avatar ?? '',
            mediaBytes: bytes,
            mediaCount: mediaCount,
          ),
        );
      }
    }

    usages.sort((a, b) => b.mediaBytes.compareTo(a.mediaBytes));
    return usages.take(5).toList();
  }
}
