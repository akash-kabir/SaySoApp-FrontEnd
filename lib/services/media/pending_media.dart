import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../crypto/crypto_service.dart';
import '../storage/storage_service.dart';
import '../storage/history_repository.dart';
import 'media_service.dart';
import 'transfer_progress.dart';

/// Only ciphertext goes to disk. The key stays in encrypted message history.
/// Never open a path supplied by a message, including a forwarded message.
class PendingMedia {
  PendingMedia(this.owner, this.peer, this.id, {this.directory});
  final String owner;
  final String peer;
  final String id;
  final Directory? directory;
  String get _legacyName =>
      sha256.convert(utf8.encode(jsonEncode([owner, peer, id]))).toString();
  static String _prefix(String owner) =>
      '${sha256.convert(utf8.encode(owner))}-';
  String get _name => '${_prefix(owner)}$_legacyName';
  static final _active = <String>{};
  bool get busy => _active.contains(_name);

  Future<File> _file() async {
    final root = directory ?? await getApplicationSupportDirectory();
    final current = File('${root.path}/pending_media/$_name.enc');
    if (!await current.exists()) {
      final legacy = File('${root.path}/pending_media/$_legacyName.enc');
      if (await legacy.exists()) return legacy;
    }
    return current;
  }

  // New drafts carry an owner prefix even if interrupted before the message
  // was saved. Older drafts can only be attributed using that user's history.
  static Future<void> eraseAccount(
    String owner,
    HistoryRepository history,
  ) async {
    final root = await getApplicationSupportDirectory();
    final dir = Directory('${root.path}/pending_media');
    if (!await dir.exists()) return;
    final prefix = _prefix(owner);
    final legacy = <String, File>{};
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (name.startsWith(prefix) && name.endsWith('.enc')) {
        await entry.delete();
      } else if (name.length == 68 && name.endsWith('.enc')) {
        legacy[name] = entry;
      }
    }
    if (legacy.isEmpty) return;
    await for (final batch in history.streamForBackup(owner)) {
      for (final item in batch) {
        final row = item['message'] as Map;
        for (final id in [row['id'], row['clientId']].whereType<String>()) {
          final draft = PendingMedia(owner, item['thread_id'], id);
          final file = legacy.remove('${draft._legacyName}.enc');
          if (file != null) await file.delete();
        }
        if (legacy.isEmpty) return;
      }
    }
  }

  Future<Map<String, dynamic>> stage(
    Uint8List bytes,
    Map<String, dynamic> fields,
  ) async {
    final key = CryptoService.generateMediaKey();
    final blob = await CryptoService.encryptFileBytesAsync(bytes, key);
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsBytes(blob.cipherBytes, flush: true);
    return {
      'sayso_type': 'media',
      ...fields,
      'url': '',
      'media_key': base64Encode(key),
      'nonce': base64Encode(blob.nonce),
      'pending_upload': true,
    };
  }

  static bool ready(Map<String, dynamic> data) {
    if (data['pending_upload'] == true) return false;
    if (!const {
      'audio',
      'image',
      'video',
      'file',
    }.contains(data['media_type'])) {
      return true;
    }
    final url = data['url']?.toString() ?? '';
    final uri = Uri.tryParse(url);
    return (url.startsWith('/api/media/files/') ||
            (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty)) &&
        data['media_key']?.toString().isNotEmpty == true &&
        data['nonce']?.toString().isNotEmpty == true;
  }

  Future<Map<String, dynamic>> upload(
    Map<String, dynamic> data, {
    required bool Function() current,
    Future<String?> Function(Uint8List)? send,
  }) async {
    if (data['pending_upload'] != true || !current() || !_active.add(_name)) {
      throw StateError('Attachment is no longer pending');
    }
    try {
      final file = await _file();
      if (!current()) throw StateError('Attachment cancelled');
      final url = send == null
          ? await MediaService.uploadEncryptedBlob(
              file,
              onProgress: (value) =>
                  TransferProgress.active.update(data['nonce']?.toString(), value),
            )
          : await send(await file.readAsBytes());
      final payload = {...data, 'url': url}
        ..remove('pending_upload')
        ..remove('upload_version');
      if (!ready(payload) || !current() || !await file.exists()) {
        throw StateError('Attachment not uploaded');
      }
      // Keep the completed transfer visible while earlier album items publish.
      if (send == null) {
        TransferProgress.active.update(data['nonce']?.toString(), 100);
      }
      return payload;
    } finally {
      _active.remove(_name);
    }
  }

  Future<void> discard() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // A concurrent cancellation or cleanup can already have removed it.
    }
  }

  /// Rebuild the sender's local cache one file at a time after a batch upload.
  Future<void> cacheUploaded(
    Map<String, dynamic> data, {
    Uint8List? rawBytes,
  }) async {
    data.remove('download_tracking');
    try {
      final bytes =
          rawBytes ??
          MediaService.pendingPhoto(data['nonce'] as String?) ??
          await CryptoService.decryptFileBytesAsync(
            await (await _file()).readAsBytes(),
            base64Decode(data['nonce'] as String),
            base64Decode(data['media_key'] as String),
          );
      if (owner != StorageService.historyOwner) return;
      final url = data['url'] as String;
      await MediaService.cacheLocalMedia(
        url,
        data['media_key'] as String,
        data['nonce'] as String,
        bytes,
      );
      if (MediaService.chatMediaId(url) != null) {
        data['download_tracking'] = true;
      }
    } catch (_) {
      // A missing cache entry can be downloaded later. Never resend for it.
    }
  }

  static String? trackedId(Map<String, dynamic>? data) =>
      data?['download_tracking'] == true
      ? MediaService.chatMediaId(data!['url'].toString())
      : null;

  // Forwarding creates a new audience with its own download deadline.
  Future<Map<String, dynamic>> stageForward(
    Map<String, dynamic> source, {
    required bool Function() current,
  }) async {
    if (!current() || !ready(source) || trackedId(source) == null) {
      throw StateError('Invalid attachment');
    }
    final file = await MediaService.saveChatDownload(
      source['url'] as String,
      source['media_key'] as String,
      source['nonce'] as String,
    );
    if (file == null || !current()) throw StateError('Attachment unavailable');
    return stage(
      await file.readAsBytes(),
      {...source}
        ..remove('album')
        ..remove('reply_to')
        ..remove('local_path')
        ..remove('download_tracking'),
    );
  }
}
