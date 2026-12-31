import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:isolate';

import 'package:sodium_libs/sodium_libs_sumo.dart';

import 'backup_models.dart';

/// Encrypted, streaming `.sayso` backup and restore engine backed by libsodium.
class BackupService {
  BackupService({
    required this.sodium,
    required this.store,
    this.opsLimit,
    this.memLimit,
  });

  static const String magic = 'saysoBK1';
  static const int formatVersion = 1;
  static const int maxHeaderBytes = 512 * 1024;
  static const int maxFrameBytes = 32 * 1024 * 1024;
  static const int minChunkSize = 4 * 1024;
  static const int maxChunkSize = 16 * 1024 * 1024;

  static const int _recManifest = 0x01;
  static const int _recMetadata = 0x02;
  static const int _recMessageBatch = 0x03;
  static const int _recMediaChunk = 0x04;
  static const int _recEnd = 0xFF;

  final SodiumSumo sodium;
  final BackupDataStore store;
  final int? opsLimit;
  final int? memLimit;

  static Future<BackupService> createDefault(BackupDataStore store) async {
    final sodium = await SodiumSumoInit.init();
    return BackupService(sodium: sodium, store: store);
  }

  /// Creates an encrypted `.sayso` archive via a temporary file, verifies its
  /// structure, and atomically publishes it to [outputPath].
  Future<BackupCreateResult> createBackup({
    required String accountId,
    required String password,
    required String outputPath,
    BackupOptions options = const BackupOptions(),
  }) async {
    if (password.isEmpty) {
      throw BackupException('invalid_password', 'Backup password is required.');
    }
    if (options.chunkSize < minChunkSize || options.chunkSize > maxChunkSize) {
      throw BackupException('invalid_options', 'Chunk size out of bounds.');
    }

    final meta = await store.readMetadataSnapshot(
      accountId: accountId,
      options: options,
    );

    final backupKey = sodium.randombytes.buf(32);
    final recoveryKeyBytes = sodium.randombytes.buf(32);
    final recoveryKey = base64UrlEncode(recoveryKeyBytes).replaceAll('=', '');

    final salt = sodium.randombytes.buf(sodium.crypto.pwhash.saltBytes);
    final effectiveOps = opsLimit ?? sodium.crypto.pwhash.opsLimitInteractive;
    final effectiveMem = memLimit ?? sodium.crypto.pwhash.memLimitInteractive;

    SecureKey? passwordKek, recoveryKek;
    final Map<String, String> passwordSlot, recoverySlot;
    try {
      passwordKek = await _derivePasswordKey(
        password: password,
        salt: salt,
        opsLimit: effectiveOps,
        memLimit: effectiveMem,
      );
      recoveryKek = _deriveRecoveryKey(recoveryKeyBytes);
      passwordSlot = _wrapKey(
        kek: passwordKek,
        backupKey: backupKey,
        aad: utf8.encode('sayso:$accountId:password'),
      );
      recoverySlot = _wrapKey(
        kek: recoveryKek,
        backupKey: backupKey,
        aad: utf8.encode('sayso:$accountId:recovery'),
      );
    } catch (_) {
      backupKey.fillRange(0, backupKey.length, 0);
      rethrow;
    } finally {
      passwordKek?.dispose();
      recoveryKek?.dispose();
      recoveryKeyBytes.fillRange(0, recoveryKeyBytes.length, 0);
    }

    final streamNoncePrefix = sodium.randombytes.buf(16);

    final presentMedia = <BackupMediaEntry>[];
    final missingMedia = <String>[];
    for (final entry in meta.mediaPaths) {
      _validateSafeRelativePath(entry.relativePath);
      final probe = await store.readMediaChunk(entry.relativePath, 0, 1);
      if (probe == null || probe.isEmpty || entry.sizeBytes <= 0) {
        missingMedia.add(entry.relativePath);
      } else {
        presentMedia.add(entry);
      }
    }

    final headerMap = <String, dynamic>{
      'version': formatVersion,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'account_id': accountId,
      'chunk_size': options.chunkSize,
      'kdf': {
        'alg': 'argon2id',
        'opslimit': effectiveOps,
        'memlimit': effectiveMem,
        'salt_b64': base64Encode(salt),
      },
      'password_slot': passwordSlot,
      'recovery_slot': recoverySlot,
      'stream_nonce_prefix_b64': base64Encode(streamNoncePrefix),
    };

    final headerBytes = utf8.encode(jsonEncode(headerMap));
    final headerHash = sodium.crypto.genericHash(
      message: headerBytes,
      outLen: 32,
    );

    final targetFile = File(outputPath);
    await targetFile.parent.create(recursive: true);
    final tempFile = File(
      '$outputPath.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    final sink = tempFile.openWrite();
    final secureBackupKey = SecureKey.fromList(sodium, backupKey);
    backupKey.fillRange(0, backupKey.length, 0);
    int chunkIndex = 0;
    int exportedMessages = 0;

    try {
      sink.add(utf8.encode(magic));
      sink.add(_uint16BE(formatVersion));
      sink.add(_uint32BE(headerBytes.length));
      sink.add(headerBytes);

      final manifestBytes = utf8.encode(
        jsonEncode({
          'media_entries': presentMedia.map((e) => e.toJson()).toList(),
          'missing_media': missingMedia,
          'chat_count': meta.chats.length,
          'message_count': meta.messageCount,
        }),
      );
      _pushFramedRecord(
        sink,
        secureBackupKey,
        streamNoncePrefix,
        headerHash,
        chunkIndex++,
        _recManifest,
        manifestBytes,
      );

      final metadataBytes = utf8.encode(
        jsonEncode({
          'chats': meta.chats,
          'encryption_keys': meta.encryptionKeys,
          'group_key_history': meta.groupKeyHistory,
          'chat_preferences': meta.chatPreferences,
        }),
      );
      _pushFramedRecord(
        sink,
        secureBackupKey,
        streamNoncePrefix,
        headerHash,
        chunkIndex++,
        _recMetadata,
        metadataBytes,
      );

      await for (final batch in store.readMessageBatches(
        accountId: accountId,
        batchSize: options.messageBatchSize,
      )) {
        if (batch.isEmpty) continue;
        exportedMessages += batch.length;
        _pushFramedRecord(
          sink,
          secureBackupKey,
          streamNoncePrefix,
          headerHash,
          chunkIndex++,
          _recMessageBatch,
          utf8.encode(jsonEncode(batch)),
        );
        await sink.flush();
      }
      if (exportedMessages != meta.messageCount) {
        throw BackupException(
          'changed',
          'Chats changed. Please retry the backup.',
        );
      }

      for (final entry in presentMedia) {
        final idBytes = utf8.encode(entry.relativePath);
        int offset = 0;
        while (offset < entry.sizeBytes) {
          final remaining = entry.sizeBytes - offset;
          final toRead = remaining < options.chunkSize
              ? remaining
              : options.chunkSize;
          final chunk = await store.readMediaChunk(
            entry.relativePath,
            offset,
            toRead,
          );
          if (chunk == null || chunk.isEmpty) {
            throw BackupException(
              'incomplete_media',
              'Media file truncated during export: ${entry.relativePath}',
            );
          }
          final frame = BytesBuilder(copy: false)
            ..add(_uint16BE(idBytes.length))
            ..add(idBytes)
            ..add(chunk);
          _pushFramedRecord(
            sink,
            secureBackupKey,
            streamNoncePrefix,
            headerHash,
            chunkIndex++,
            _recMediaChunk,
            frame.takeBytes(),
          );
          offset += chunk.length;
          if (offset % (1024 * 1024) < chunk.length) await sink.flush();
        }
        if (offset != entry.sizeBytes) {
          throw BackupException(
            'incomplete_media',
            'Media size mismatch for ${entry.relativePath}: $offset != ${entry.sizeBytes}',
          );
        }
      }

      _pushFramedRecord(
        sink,
        secureBackupKey,
        streamNoncePrefix,
        headerHash,
        chunkIndex++,
        _recEnd,
        Uint8List(0),
        isFinal: true,
      );
      await sink.flush();
      await sink.close();

      // Verify every frame before same-directory replacement. Never unlink
      // the previous archive first, even when rename is unsupported.
      await restoreBackup(
        archivePath: tempFile.path,
        expectedAccountId: accountId,
        recoveryKey: recoveryKey,
        verifyOnly: true,
      );
      await tempFile.rename(outputPath);
    } catch (_) {
      await sink.close();
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      rethrow;
    } finally {
      secureBackupKey.dispose();
    }

    return BackupCreateResult(
      archivePath: outputPath,
      recoveryKey: recoveryKey,
      messageCount: exportedMessages,
      chatCount: meta.chats.length,
      mediaCount: presentMedia.length,
      missingMediaPaths: missingMedia,
      archiveBytes: await targetFile.length(),
    );
  }

  /// Verifies and restores a `.sayso` archive using either [password] or
  /// [recoveryKey] for [expectedAccountId].
  Future<BackupRestoreResult> restoreBackup({
    required String archivePath,
    required String expectedAccountId,
    String? password,
    String? recoveryKey,
    bool verifyOnly = false,
  }) async {
    if ((password == null || password.isEmpty) &&
        (recoveryKey == null || recoveryKey.isEmpty)) {
      throw BackupException(
        'missing_credentials',
        'Either a backup password or recovery key is required.',
      );
    }

    final file = File(archivePath);
    if (!await file.exists()) {
      throw BackupException('file_not_found', 'Backup archive not found.');
    }

    final raf = await file.open();
    try {
      final prefix = await raf.read(14);
      if (prefix.length < 14 ||
          utf8.decode(prefix.sublist(0, 8), allowMalformed: true) != magic) {
        throw BackupException('invalid_format', 'Not a valid .sayso archive.');
      }

      final version = _readUint16BE(prefix, 8);
      if (version != formatVersion) {
        throw BackupException(
          'unsupported_version',
          'Unsupported backup version: $version.',
        );
      }

      final headerLen = _readUint32BE(prefix, 10);
      if (headerLen <= 0 || headerLen > maxHeaderBytes) {
        throw BackupException('corrupted_header', 'Invalid header length.');
      }

      final headerBytes = await raf.read(headerLen);
      if (headerBytes.length != headerLen) {
        throw BackupException('truncated_header', 'Truncated backup header.');
      }

      final Map<String, dynamic> header;
      try {
        header = jsonDecode(utf8.decode(headerBytes)) as Map<String, dynamic>;
      } catch (_) {
        throw BackupException('corrupted_header', 'Malformed backup header.');
      }

      try {
        _validateHeader(header, expectedAccountId);
      } on FormatException {
        throw BackupException('corrupted_header', 'Invalid header encoding.');
      }
      final headerHash = sodium.crypto.genericHash(
        message: headerBytes,
        outLen: 32,
      );

      final backupKey = await _unlockBackupKey(
        header: header,
        accountId: expectedAccountId,
        password: password,
        recoveryKey: recoveryKey,
      );

      final streamNoncePrefix = base64Decode(
        header['stream_nonce_prefix_b64'] as String,
      );

      var staging = false;
      var messages = 0;
      var mediaStarted = false;
      var mediaIndex = 0;
      final expectedFiles = <BackupMediaEntry>[];
      Map<String, dynamic>? manifest;
      Map<String, dynamic>? metadata;
      final stagedMediaSizes = <String, int>{};
      bool sawEnd = false;
      int chunkIndex = 0;
      int stage =
          0; // 0: expect manifest, 1: expect metadata, 2: msgs/media, 3: EOF

      try {
        final fileLen = await raf.length();
        if (!verifyOnly) {
          await store.beginStaging();
          staging = true;
        }
        while (await raf.position() < fileLen) {
          if (sawEnd) {
            throw BackupException(
              'trailing_data',
              'Unexpected data after final archive record.',
            );
          }
          final lenBytes = await raf.read(4);
          if (lenBytes.length < 4) {
            throw BackupException(
              'truncated_archive',
              'Truncated encrypted frame.',
            );
          }
          final cipherLen = _readUint32BE(lenBytes, 0);
          if (cipherLen < 21 ||
              cipherLen > maxFrameBytes ||
              cipherLen > fileLen - await raf.position()) {
            throw BackupException(
              'corrupted_archive',
              'Invalid encrypted frame length.',
            );
          }
          final cipherBytes = await raf.read(cipherLen);
          if (cipherBytes.length != cipherLen) {
            throw BackupException(
              'truncated_archive',
              'Truncated encrypted payload.',
            );
          }

          final nonce = _chunkNonce(streamNoncePrefix, chunkIndex);
          Uint8List msg;
          bool isFinal = false;
          try {
            msg = sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
              cipherText: cipherBytes,
              nonce: nonce,
              key: backupKey,
              additionalData: _chunkAad(chunkIndex, false, headerHash),
            );
          } catch (_) {
            try {
              msg = sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
                cipherText: cipherBytes,
                nonce: nonce,
                key: backupKey,
                additionalData: _chunkAad(chunkIndex, true, headerHash),
              );
              isFinal = true;
            } catch (_) {
              throw BackupException(
                'tampered_archive',
                'Archive authentication failed.',
              );
            }
          }
          chunkIndex++;

          if (msg.length < 5) {
            throw BackupException(
              'corrupted_archive',
              'Malformed inner record.',
            );
          }
          final recType = msg[0];
          final recLen = _readUint32BE(msg, 1);
          if (msg.length != 5 + recLen) {
            throw BackupException(
              'corrupted_archive',
              'Inner record length mismatch.',
            );
          }
          final payload = msg.sublist(5);
          if (isFinal != (recType == _recEnd)) {
            throw BackupException('invalid_order', 'Invalid final frame.');
          }

          switch (recType) {
            case _recManifest:
              if (stage != 0) {
                throw BackupException(
                  'invalid_order',
                  'Unexpected manifest record.',
                );
              }
              manifest =
                  jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
              final paths = <String>{};
              final ids = <String>{};
              for (final item in manifest['media_entries'] as List) {
                final entry = BackupMediaEntry.fromJson(
                  item as Map<String, dynamic>,
                );
                _validateSafeRelativePath(entry.relativePath);
                if (!paths.add(entry.relativePath) ||
                    !ids.add(entry.id) ||
                    entry.sizeBytes <= 0 ||
                    entry.id.isEmpty) {
                  throw BackupException(
                    'corrupted_manifest',
                    'Invalid file list.',
                  );
                }
                expectedFiles.add(entry);
              }
              stage = 1;
            case _recMetadata:
              if (stage != 1) {
                throw BackupException(
                  'invalid_order',
                  'Unexpected metadata record.',
                );
              }
              metadata =
                  jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
              stage = 2;
            case _recMessageBatch:
              if (stage != 2 || mediaStarted) {
                throw BackupException(
                  'invalid_order',
                  'Unexpected message batch record.',
                );
              }
              final decoded = jsonDecode(utf8.decode(payload)) as List<dynamic>;
              final batch = decoded
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
              messages += batch.length;
              if (!verifyOnly) await store.stageMessageBatch(batch);
            case _recMediaChunk:
              if (stage != 2) {
                throw BackupException(
                  'invalid_order',
                  'Unexpected media chunk record.',
                );
              }
              if (payload.length < 2) {
                throw BackupException(
                  'corrupted_archive',
                  'Malformed media chunk.',
                );
              }
              final pathLen = _readUint16BE(payload, 0);
              if (payload.length < 2 + pathLen) {
                throw BackupException(
                  'corrupted_archive',
                  'Truncated media path.',
                );
              }
              final relPath = utf8.decode(payload.sublist(2, 2 + pathLen));
              _validateSafeRelativePath(relPath);
              final chunkBytes = payload.sublist(2 + pathLen);
              mediaStarted = true;
              final soFar =
                  (stagedMediaSizes[relPath] ?? 0) + chunkBytes.length;
              if (mediaIndex >= expectedFiles.length ||
                  expectedFiles[mediaIndex].relativePath != relPath ||
                  chunkBytes.isEmpty ||
                  chunkBytes.length > (header['chunk_size'] as int) ||
                  soFar > expectedFiles[mediaIndex].sizeBytes) {
                throw BackupException(
                  'incomplete_media',
                  'Unexpected file chunk.',
                );
              }
              if (soFar == expectedFiles[mediaIndex].sizeBytes) mediaIndex++;
              if (!verifyOnly) await store.stageMediaChunk(relPath, chunkBytes);
              stagedMediaSizes[relPath] =
                  (stagedMediaSizes[relPath] ?? 0) + chunkBytes.length;
            case _recEnd:
              if (stage != 2 || !isFinal || payload.isNotEmpty) {
                throw BackupException(
                  'corrupted_archive',
                  'Invalid end-of-archive marker.',
                );
              }
              sawEnd = true;
              stage = 3;
            default:
              throw BackupException(
                'corrupted_archive',
                'Unknown record type: $recType',
              );
          }
        }

        if (!sawEnd || manifest == null || metadata == null) {
          throw BackupException(
            'truncated_archive',
            'Archive ended before completion.',
          );
        }

        if (manifest['message_count'] is! int ||
            manifest['chat_count'] is! int ||
            manifest['message_count'] != messages ||
            manifest['chat_count'] != (metadata['chats'] as List).length) {
          throw BackupException('count', 'Archive record count mismatch.');
        }
        final mediaEntries = expectedFiles;
        for (final entry in mediaEntries) {
          _validateSafeRelativePath(entry.relativePath);
          final actualSize = stagedMediaSizes[entry.relativePath] ?? 0;
          if (actualSize != entry.sizeBytes) {
            throw BackupException(
              'incomplete_media',
              'Media size mismatch for ${entry.relativePath}: $actualSize != ${entry.sizeBytes}',
            );
          }
        }
        final missingMedia = (manifest['missing_media'] as List<dynamic>)
            .map((e) => e.toString())
            .toList();

        if (verifyOnly) {
          return BackupRestoreResult(
            accountId: expectedAccountId,
            restoredMessages: 0,
            skippedDuplicates: 0,
            restoredChats: 0,
            restoredMediaFiles: 0,
            missingMediaPaths: missingMedia,
            preservedExistingIdentity: false,
          );
        }
        return await store.commitStagedRestore(
          accountId: expectedAccountId,
          metadata: metadata,
          mediaEntries: mediaEntries,
          missingMediaPaths: missingMedia,
        );
      } catch (e) {
        if (staging) await store.discardStaging();
        if (e is FormatException || e is TypeError || e is RangeError) {
          throw BackupException('invalid_format', 'Malformed backup data.');
        }
        rethrow;
      } finally {
        backupKey.dispose();
      }
    } finally {
      await raf.close();
    }
  }

  void _validateHeader(Map<String, dynamic> header, String expectedAccountId) {
    final accountId = header['account_id'];
    if (accountId is! String || accountId != expectedAccountId) {
      throw BackupException(
        'account_mismatch',
        'Backup belongs to a different Sayso account.',
      );
    }
    final chunkSize = header['chunk_size'];
    if (header['version'] != formatVersion ||
        chunkSize is! int ||
        chunkSize.toInt() < minChunkSize ||
        chunkSize.toInt() > maxChunkSize) {
      throw BackupException('corrupted_header', 'Invalid chunk_size.');
    }
    final kdf = header['kdf'];
    if (kdf is! Map<String, dynamic> || kdf['alg'] != 'argon2id') {
      throw BackupException('corrupted_header', 'Unsupported KDF.');
    }
    final ops = kdf['opslimit'];
    final mem = kdf['memlimit'];
    final saltB64 = kdf['salt_b64'];
    if (ops is! int ||
        mem is! int ||
        saltB64 is! String ||
        ops != (opsLimit ?? sodium.crypto.pwhash.opsLimitInteractive) ||
        mem != (memLimit ?? sodium.crypto.pwhash.memLimitInteractive)) {
      throw BackupException(
        'corrupted_header',
        'KDF parameters out of bounds.',
      );
    }
    final salt = base64Decode(saltB64);
    if (salt.length != sodium.crypto.pwhash.saltBytes) {
      throw BackupException('corrupted_header', 'Invalid KDF salt length.');
    }
    final nonceB64 = header['stream_nonce_prefix_b64'];
    for (final key in ['password_slot', 'recovery_slot']) {
      final slot = header[key];
      if (slot is! Map ||
          slot['nonce_b64'] is! String ||
          slot['wrapped_key_b64'] is! String ||
          base64Decode(slot['nonce_b64']).length != 24 ||
          base64Decode(slot['wrapped_key_b64']).length != 48) {
        throw BackupException('corrupted_header', 'Invalid key slot.');
      }
    }
    if (nonceB64 is! String || base64Decode(nonceB64).length != 16) {
      throw BackupException('corrupted_header', 'Invalid stream nonce.');
    }
  }

  static void _validateSafeRelativePath(String path) {
    if (path.isEmpty ||
        path.contains(':') ||
        path.length > 1024 ||
        path.startsWith('/') ||
        path.startsWith(r'\') ||
        path.contains('..') ||
        path.contains(r'\') ||
        path.contains('\x00')) {
      throw BackupException('unsafe_path', 'Unsafe media path: $path');
    }
  }

  Future<SecureKey> _unlockBackupKey({
    required Map<String, dynamic> header,
    required String accountId,
    String? password,
    String? recoveryKey,
  }) async {
    if (password != null && password.isNotEmpty) {
      final kdf = header['kdf'] as Map<String, dynamic>;
      final salt = base64Decode(kdf['salt_b64'] as String);
      final kek = await _derivePasswordKey(
        password: password,
        salt: salt,
        opsLimit: (kdf['opslimit'] as num).toInt(),
        memLimit: (kdf['memlimit'] as num).toInt(),
      );
      try {
        return _unwrapKey(
          kek: kek,
          slot: header['password_slot'] as Map<String, dynamic>,
          aad: utf8.encode('sayso:$accountId:password'),
        );
      } finally {
        kek.dispose();
      }
    }

    final normalized = recoveryKey!.trim();
    final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
    final Uint8List rawRecovery;
    try {
      rawRecovery = base64Url.decode(padded);
    } catch (_) {
      throw BackupException('invalid_recovery_key', 'Invalid recovery key.');
    }
    if (rawRecovery.length != 32) {
      throw BackupException('invalid_recovery_key', 'Invalid recovery key.');
    }
    final kek = _deriveRecoveryKey(rawRecovery);
    rawRecovery.fillRange(0, rawRecovery.length, 0);
    try {
      return _unwrapKey(
        kek: kek,
        slot: header['recovery_slot'] as Map<String, dynamic>,
        aad: utf8.encode('sayso:$accountId:recovery'),
      );
    } finally {
      kek.dispose();
    }
  }

  Future<SecureKey> _derivePasswordKey({
    required String password,
    required Uint8List salt,
    required int opsLimit,
    required int memLimit,
  }) async {
    if (this.opsLimit == null && this.memLimit == null) {
      // Flutter's plugin registry isn't initialized in a plain worker isolate.
      final bytes = await _deriveOnWorker(
        sodium.isolateFactory,
        password,
        salt,
        opsLimit,
        memLimit,
      );
      try {
        return SecureKey.fromList(sodium, bytes);
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    }
    return sodium.crypto.pwhash.call(
      outLen: 32,
      password: Int8List.fromList(utf8.encode(password)),
      salt: salt,
      opsLimit: opsLimit,
      memLimit: memLimit,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
  }

  SecureKey _deriveRecoveryKey(Uint8List recoveryKeyBytes) {
    final contextKey = SecureKey.fromList(
      sodium,
      utf8.encode('sayso-backup-recovery-v1________'.substring(0, 32)),
    );
    try {
      final digest = sodium.crypto.genericHash(
        message: recoveryKeyBytes,
        outLen: 32,
        key: contextKey,
      );
      try {
        return SecureKey.fromList(sodium, digest);
      } finally {
        digest.fillRange(0, digest.length, 0);
      }
    } finally {
      contextKey.dispose();
    }
  }

  Map<String, String> _wrapKey({
    required SecureKey kek,
    required Uint8List backupKey,
    required Uint8List aad,
  }) {
    final nonce = sodium.randombytes.buf(
      sodium.crypto.aeadXChaCha20Poly1305IETF.nonceBytes,
    );
    final wrapped = sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
      message: backupKey,
      nonce: nonce,
      key: kek,
      additionalData: aad,
    );
    return {
      'nonce_b64': base64Encode(nonce),
      'wrapped_key_b64': base64Encode(wrapped),
    };
  }

  SecureKey _unwrapKey({
    required SecureKey kek,
    required Map<String, dynamic> slot,
    required Uint8List aad,
  }) {
    try {
      final nonce = base64Decode(slot['nonce_b64'] as String);
      final wrapped = base64Decode(slot['wrapped_key_b64'] as String);
      final plain = sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: wrapped,
        nonce: nonce,
        key: kek,
        additionalData: aad,
      );
      return SecureKey.fromList(sodium, plain);
    } catch (_) {
      throw BackupException(
        'wrong_credentials',
        'Incorrect backup password or recovery key.',
      );
    }
  }

  void _pushFramedRecord(
    IOSink sink,
    SecureKey key,
    Uint8List noncePrefix,
    Uint8List headerHash,
    int chunkIndex,
    int type,
    Uint8List payload, {
    bool isFinal = false,
  }) {
    if (payload.length + 21 > maxFrameBytes) {
      throw BackupException('large_record', 'Backup record too large.');
    }
    final inner = BytesBuilder(copy: false)
      ..addByte(type)
      ..add(_uint32BE(payload.length))
      ..add(payload);
    final cipher = sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
      message: inner.takeBytes(),
      nonce: _chunkNonce(noncePrefix, chunkIndex),
      key: key,
      additionalData: _chunkAad(chunkIndex, isFinal, headerHash),
    );
    sink.add(_uint32BE(cipher.length));
    sink.add(cipher);
  }

  static Uint8List _chunkNonce(Uint8List prefix, int chunkIndex) {
    final b = ByteData(24);
    for (int i = 0; i < 16; i++) {
      b.setUint8(i, prefix[i]);
    }
    b.setUint64(16, chunkIndex, Endian.big);
    return b.buffer.asUint8List();
  }

  static Uint8List _chunkAad(
    int chunkIndex,
    bool isFinal,
    Uint8List headerHash,
  ) {
    final b = ByteData(41)
      ..setUint64(0, chunkIndex, Endian.big)
      ..setUint8(8, isFinal ? 1 : 0);
    final out = b.buffer.asUint8List();
    out.setRange(9, 41, headerHash);
    return out;
  }

  static Uint8List _uint16BE(int value) {
    final b = ByteData(2)..setUint16(0, value, Endian.big);
    return b.buffer.asUint8List();
  }

  static Uint8List _uint32BE(int value) {
    final b = ByteData(4)..setUint32(0, value, Endian.big);
    return b.buffer.asUint8List();
  }

  static int _readUint16BE(Uint8List bytes, int offset) =>
      ByteData.sublistView(bytes, offset, offset + 2).getUint16(0, Endian.big);

  static int _readUint32BE(Uint8List bytes, int offset) =>
      ByteData.sublistView(bytes, offset, offset + 4).getUint32(0, Endian.big);
}

Future<Uint8List> _deriveOnWorker(
  Future<SodiumSumo> Function() createSodium,
  String password,
  Uint8List salt,
  int ops,
  int mem,
) => Isolate.run(() async {
  final sodium = await createSodium();
  final key = sodium.crypto.pwhash.call(
    outLen: 32,
    password: Int8List.fromList(utf8.encode(password)),
    salt: salt,
    opsLimit: ops,
    memLimit: mem,
    alg: CryptoPwhashAlgorithm.argon2id13,
  );
  try {
    return key.extractBytes();
  } finally {
    key.dispose();
  }
});
