import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'transfer_progress.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../api/api_service.dart';
import '../crypto/crypto_service.dart';
import '../storage/storage_service.dart';
import 'video_thumbnail_service.dart';

class MediaService {
  static Directory? _mediaCacheDir;
  static String? _cacheOwner;

  static Future<Directory> get mediaCacheDir async {
    final suffix = StorageService.accountSuffix;
    if (_mediaCacheDir != null && _cacheOwner == suffix) return _mediaCacheDir!;
    final baseDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${baseDir.path}/sayso_media$suffix');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheOwner = suffix;
    _mediaCacheDir = dir;
    return _mediaCacheDir!;
  }

  // Pass only the path and signed URL to the worker, never the file contents.
  static Future<bool> putFile((String, String) upload) =>
      _putFile((upload.$1, upload.$2, null));

  static Future<bool> _putFile((String, String, SendPort?) upload) async {
    final client = HttpClient();
    final timeout = Timer(
      const Duration(seconds: 45),
      () => client.close(force: true),
    );
    try {
      final file = File(upload.$1);
      final request = await client.putUrl(Uri.parse(upload.$2));
      request.headers.contentType = ContentType.binary;
      request.contentLength = await file.length();
      await request.addStream(
        TransferProgress.measure(
          file.openRead(),
          request.contentLength,
          (value) => upload.$3?.send(value),
        ),
      );
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode >= 200 && response.statusCode < 300;
    } finally {
      timeout.cancel();
      client.close(force: true);
    }
  }

  /// Uploads encrypted files using direct R2 presign when available,
  /// falling back to `/media/upload` and refreshing expired tokens on 401.
  static Future<String?> uploadEncryptedBlob(
    File file, {
    String purpose = "chat",
    ValueChanged<int>? onProgress,
  }) async {
    // Writing the last chunk doesn't mean storage has accepted the file.
    var active = true;
    void report(int percent) {
      if (active) onProgress?.call(percent.clamp(0, 99));
    }

    try {
      report(0);
      var token = await StorageService.getToken('access_token');
      if (token == null || token.isEmpty) return null;

      // 1. Try direct presigned R2 upload first (zero-bandwidth)
      final presignRes = await http
          .post(
            Uri.parse('${ApiService.baseUrl}/media/presign'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'file_extension': 'enc',
              'purpose': purpose,
              'file_size': await file.length(),
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (presignRes.statusCode == 200) {
        final pData = jsonDecode(presignRes.body);
        final uploadUrl = pData['upload_url']?.toString() ?? '';
        final publicUrl = pData['public_url']?.toString() ?? '';
        if (uploadUrl.isNotEmpty && publicUrl.isNotEmpty) {
          final port = ReceivePort();
          port.listen((value) => report(value as int));
          try {
            final uploaded = await compute(_putFile, (
              file.path,
              uploadUrl,
              port.sendPort,
            ));
            if (uploaded) return publicUrl;
          } finally {
            port.close();
          }
        }
      } else if (presignRes.statusCode == 401) {
        if (await ApiService.refreshTokens()) {
          token = await StorageService.getToken('access_token');
        }
      }

      // 2. Fallback to backend multipart /media/upload (with 401 retry)
      for (int attempt = 0; attempt < 2; attempt++) {
        report(0);
        final uri = Uri.parse('${ApiService.baseUrl}/media/upload');
        final request = http.MultipartRequest('POST', uri);
        if (token != null) {
          request.headers['Authorization'] = 'Bearer $token';
        }
        final length = await file.length();
        request.files.add(
          http.MultipartFile(
            'file',
            TransferProgress.measure(file.openRead(), length, report),
            length,
            filename: 'payload.enc',
          ),
        );
        final streamedRes = await request.send().timeout(
          const Duration(seconds: 45),
        );
        final res = await http.Response.fromStream(streamedRes);
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          return data['url']?.toString();
        }
        if (res.statusCode == 401 && attempt == 0) {
          if (await ApiService.refreshTokens()) {
            token = await StorageService.getToken('access_token');
            continue;
          }
        }
        break;
      }
    } catch (_) {
      return null;
    } finally {
      // A timed-out multipart stream can still emit chunks after cleanup.
      active = false;
    }
    return null;
  }

  static int _activeDownloads = 0;
  static final List<Completer<void>> _downloadQueue = [];

  static Future<void> _acquireDownloadSlot() async {
    if (_activeDownloads < 2) {
      _activeDownloads++;
      return;
    }
    final completer = Completer<void>();
    _downloadQueue.add(completer);
    await completer.future;
  }

  static void _releaseDownloadSlot() {
    if (_downloadQueue.isNotEmpty) {
      final next = _downloadQueue.removeAt(0);
      next.complete();
    } else {
      if (_activeDownloads > 0) _activeDownloads--;
    }
  }

  // Generate a tiny inline preview before encrypting the message.
  static Future<String> photoPreview(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 12,
        targetHeight: 12,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data != null) {
            return base64Encode(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            );
          }
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      /* Unsupported image formats still get a download button. */
    }
    return '';
  }

  static final Set<VoidCallback> _clearListeners = {};

  // Hold at most the four visible album tiles while the encrypted files upload.
  // Reuse the encoded bytes. Never put paths or full previews in a message.
  static final _pendingPhotos = <String, (String, Uint8List)>{};

  static void rememberPhoto(String nonce, Uint8List bytes) {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty ||
        bytes.buffer.lengthInBytes > 2 * 1024 * 1024 ||
        _pendingPhotos.length >= 4) {
      return;
    }
    _pendingPhotos[nonce] = (owner, bytes);
  }

  static Uint8List? pendingPhoto(String? nonce) {
    final entry = _pendingPhotos[nonce];
    return entry != null && entry.$1 == StorageService.historyOwner
        ? entry.$2
        : null;
  }

  // The picker's original file stays on this device, outside the message and
  // backup. Keep only a reference, never another copy of the video bytes.
  static final _pendingVideos = <String, (String, File)>{};

  static void rememberVideo(String nonce, String path) {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty || path.isEmpty) return;
    _pendingVideos[nonce] = (owner, File(path));
    unawaited(VideoThumbnailService.getThumbnail(path));
  }

  static File? pendingVideo(String? nonce) {
    final entry = _pendingVideos[nonce];
    return entry != null && entry.$1 == StorageService.historyOwner
        ? entry.$2
        : null;
  }

  static void forgetPreview(String? nonce) {
    _pendingPhotos.remove(nonce);
    _pendingVideos.remove(nonce);
  }

  static void registerClearListener(VoidCallback listener) {
    _clearListeners.add(listener);
  }

  static Directory? _downloadCache;
  static Future<Directory> get downloadCache async {
    if (_downloadCache != null) return _downloadCache!;
    final root = await getApplicationSupportDirectory();
    final dir = Directory('${root.path}/sayso_received');
    final old = Directory(
      '${(await getTemporaryDirectory()).path}/sayso_received',
    );
    if (old.path != dir.path && !await dir.exists() && await old.exists()) {
      try {
        await old.rename(dir.path);
      } on FileSystemException {
        // Another download may have moved the folder concurrently.
        if (!await dir.exists()) rethrow;
      }
    }
    return _downloadCache = dir;
  }

  static Future<Directory> get videoThumbCache async {
    final root = await getTemporaryDirectory();
    return Directory('${root.path}/vthumbs');
  }

  static Future<Directory> get filePickerCache async {
    final root = await getTemporaryDirectory();
    return Directory('${root.path}/file_picker');
  }

  static Future<List<Directory>> get cacheFolders async => [
    await mediaCacheDir,
    if (StorageService.historyOwner.isNotEmpty)
      await _receivedFor(StorageService.historyOwner),
    await videoThumbCache,
    await filePickerCache,
  ];

  static Future<Directory> _receivedFor(String owner) async {
    final root = await downloadCache;
    final scope = sha256.convert(utf8.encode(owner));
    return Directory('${root.path}/$scope');
  }

  static Future<void> clearMediaCache() async {
    _pendingPhotos.clear();
    _pendingVideos.clear();
    for (final dir in await cacheFolders) {
      if (!await dir.exists()) continue;
      await for (final item in dir.list(followLinks: false)) {
        try {
          await item.delete(recursive: true);
        } catch (_) {}
      }
    }
    // Also remove Sayso temporary picker/crop/normalization files in cacheDir
    try {
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final item in tempDir.list(followLinks: false)) {
          if (item is File) {
            final name = item.uri.pathSegments.last;
            if (name.startsWith('multi_') ||
                name.startsWith('crop_') ||
                name.startsWith('norm_')) {
              try {
                await item.delete();
              } catch (_) {}
            }
          }
        }
      }
    } catch (_) {}

    resetSession();
  }

  static void resetSession() {
    _pendingPhotos.clear();
    _pendingVideos.clear();
    VideoThumbnailService.clearCache();
    for (final listener in List<VoidCallback>.of(_clearListeners)) {
      try {
        listener();
      } catch (_) {}
    }
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
  }

  static Future<File> _savedFile(String url, String key, String nonce) async {
    final owner = StorageService.getCachedToken('user_id');
    if (owner == null || owner.isEmpty) throw StateError('No signed in user');
    final root = await _receivedFor(owner);
    final id = sha256.convert(utf8.encode(jsonEncode([url, key, nonce])));
    return File('${root.path}/$id.media');
  }

  static Future<File?> cachedMedia(String url, String key, String nonce) async {
    try {
      if (StorageService.getCachedToken('user_id') != null) {
        final saved = await _savedFile(url, key, nonce);
        if (await saved.exists()) return saved;
      }
      final cache = await mediaCacheDir;
      final old = File('${cache.path}/${url.split('/').last}.dec');
      if (await old.exists()) return old;
    } catch (_) {}
    return null;
  }

  static final _running = <String, Future<File?>>{};
  static Future<File?> saveChatDownload(
    String url,
    String key,
    String nonce,
  ) async {
    try {
      final owner = StorageService.historyOwner;
      final saved = await _savedFile(url, key, nonce);
      if (owner != StorageService.historyOwner) return null;
      if (await saved.exists()) return saved;
      return await _running.putIfAbsent(
        saved.path,
        () => _fetchChat(saved, url, key, nonce).whenComplete(() {
          _running.remove(saved.path);
        }),
      );
    } catch (_) {
      return null;
    }
  }

  static String? chatMediaId(String url) => RegExp(
    r'/media/(?:files/)?([0-9a-f-]{36})\.enc$',
  ).firstMatch(Uri.tryParse(url)?.path ?? '')?.group(1);

  // Persist only the object ID. A connection loss after the file was saved
  // must not require the user to download it again to send the receipt.
  static Future<void> _ack(String owner, String id) async {
    if (owner.isEmpty || owner != StorageService.historyOwner) return;
    final key = 'media_saved:$owner:$id';
    try {
      final prefs = StorageService.userPrefsBox;
      if (!prefs.containsKey(key)) {
        await prefs.put(key, DateTime.now().millisecondsSinceEpoch);
      }
      if (owner != StorageService.historyOwner) return;
      final res = await ApiService.post(
        '/media/received',
        body: {'id': id, 'saved': true},
      );
      if (res.statusCode == 204) await prefs.delete(key);
    } catch (_) {}
  }

  static Future<void> flushDownloads() async {
    final owner = StorageService.historyOwner;
    if (owner.isEmpty) return;
    final prefix = 'media_saved:$owner:';
    final prefs = StorageService.userPrefsBox;
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .millisecondsSinceEpoch;
    for (final key
        in prefs.keys
            .whereType<String>()
            .where((k) => k.startsWith(prefix))
            .toList()) {
      if (owner != StorageService.historyOwner) return;
      final saved = prefs.get(key);
      if (saved is! int) continue;
      if (saved < cutoff) {
        await prefs.delete(key);
      } else {
        await _ack(owner, key.substring(prefix.length));
      }
    }
  }

  static Future<File?> _fetchChat(
    File saved,
    String url,
    String key,
    String nonce,
  ) async {
    final temp = File('${saved.path}.part');
    final owner = StorageService.historyOwner;
    try {
      await saved.parent.create(recursive: true);
      final file = await getOrDownloadMedia(
        fileUrl: url,
        nonceBase64: nonce,
        mediaKeyBase64: key,
        destination: temp,
      );
      if (file == null || owner != StorageService.historyOwner) return null;
      final result = await temp.rename(saved.path);
      final id = chatMediaId(url);
      if (id != null) unawaited(_ack(owner, id));
      return result;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  static Future<http.Response> _download(String url, String id) async {
    final client = http.Client();
    try {
      final response = await client.send(http.Request('GET', Uri.parse(url)));
      final body = TransferProgress.measure(
        response.stream,
        response.contentLength,
        (value) => TransferProgress.active.update(id, value),
      );
      return http.Response.bytes(
        await http.ByteStream(body).toBytes(),
        response.statusCode,
      );
    } finally {
      client.close();
      TransferProgress.active.finish(id);
    }
  }

  /// Checks if file is already decrypted in local cache, otherwise downloads and decrypts it
  static Future<File?> getOrDownloadMedia({
    required String fileUrl,
    required String nonceBase64,
    required String mediaKeyBase64,
    File? destination,
  }) async {
    try {
      final filename = fileUrl.split('/').last;
      final localFile =
          destination ?? File('${(await mediaCacheDir).path}/$filename.dec');

      // 1. Instant 0ms local cache hit
      if (destination == null && await localFile.exists()) {
        return localFile;
      }

      await _acquireDownloadSlot();
      try {
        // Double-check cache in case another task completed it while waiting
        if (destination == null && await localFile.exists()) {
          return localFile;
        }

        // 2. Download encrypted cipher blob from server
        final fullUrl = fileUrl.startsWith('http')
            ? fileUrl
            : '${ApiService.baseUrl.replaceFirst('/api', '')}$fileUrl';

        final res = await _download(
          fullUrl,
          nonceBase64,
        ).timeout(const Duration(seconds: 40));
        if (res.statusCode != 200) {
          debugPrint(
            '❌ downloadAndDecrypt HTTP ${res.statusCode} for $fullUrl',
          );
          return null;
        }

        final cipherBytes = res.bodyBytes;
        final nonce = base64Decode(nonceBase64);
        final mediaKey = base64Decode(mediaKeyBase64);

        // 3. Decrypt bytes off the UI thread
        final decryptedBytes = await CryptoService.decryptFileBytesAsync(
          cipherBytes,
          nonce,
          mediaKey,
        );

        // 4. Save to disk cache
        await localFile.writeAsBytes(decryptedBytes, flush: true);
        return localFile;
      } finally {
        _releaseDownloadSlot();
      }
    } catch (e) {
      debugPrint('Media download failed (${e.runtimeType})');
      return null;
    }
  }

  /// Only opt into early expiry when the sender has a complete private copy.
  static Future<void> cacheLocalMedia(
    String fileUrl,
    String key,
    String nonce,
    Uint8List rawBytes,
  ) async {
    final saved = await _savedFile(fileUrl, key, nonce);
    final temp = File('${saved.path}.part');
    await saved.parent.create(recursive: true);
    try {
      await temp.writeAsBytes(rawBytes, flush: true);
      await temp.rename(saved.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
