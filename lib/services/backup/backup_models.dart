import 'dart:typed_data';

/// Exceptions thrown by [BackupService] for validation, auth, and I/O errors.
class BackupException implements Exception {
  BackupException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'BackupException($code): $message';
}

/// Options controlling what is included in a `.sayso` backup archive.
class BackupOptions {
  const BackupOptions({
    this.includePhotos = true,
    this.includeVideos = true,
    this.includeVoiceNotes = true,
    this.includeDocuments = true,
    this.chunkSize = 256 * 1024,
    this.messageBatchSize = 250,
  });

  final bool includePhotos;
  final bool includeVideos;
  final bool includeVoiceNotes;
  final bool includeDocuments;
  final int chunkSize;
  final int messageBatchSize;
}

/// Result returned after creating a `.sayso` backup archive.
class BackupCreateResult {
  const BackupCreateResult({
    required this.archivePath,
    required this.recoveryKey,
    required this.messageCount,
    required this.chatCount,
    required this.mediaCount,
    required this.missingMediaPaths,
    required this.archiveBytes,
  });

  final String archivePath;
  final String recoveryKey;
  final int messageCount;
  final int chatCount;
  final int mediaCount;
  final List<String> missingMediaPaths;
  final int archiveBytes;
}

/// Result returned after verifying or restoring a `.sayso` backup archive.
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.accountId,
    required this.restoredMessages,
    required this.skippedDuplicates,
    required this.restoredChats,
    required this.restoredMediaFiles,
    required this.missingMediaPaths,
    required this.preservedExistingIdentity,
  });

  final String accountId;
  final int restoredMessages;
  final int skippedDuplicates;
  final int restoredChats;
  final int restoredMediaFiles;
  final List<String> missingMediaPaths;
  final bool preservedExistingIdentity;
}

/// Media entry described in the encrypted backup manifest.
class BackupMediaEntry {
  const BackupMediaEntry({
    required this.id,
    required this.relativePath,
    required this.kind,
    required this.sizeBytes,
  });

  final String id;
  final String relativePath;
  final String kind; // 'photo' | 'video' | 'voice' | 'document'
  final int sizeBytes;

  Map<String, dynamic> toJson() => {
    'id': id,
    'relative_path': relativePath,
    'kind': kind,
    'size_bytes': sizeBytes,
  };

  factory BackupMediaEntry.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final rel = json['relative_path'];
    final kind = json['kind'];
    final size = json['size_bytes'];
    if (id is! String || rel is! String || kind is! String || size is! int) {
      throw BackupException('corrupted_manifest', 'Invalid media entry.');
    }
    return BackupMediaEntry(
      id: id,
      relativePath: rel,
      kind: kind,
      sizeBytes: size.toInt(),
    );
  }
}

/// Metadata-only snapshot (chats, keys, prefs, media list) without loading
/// all messages into memory at once.
class BackupMetadataSnapshot {
  const BackupMetadataSnapshot({
    required this.chats,
    required this.messageCount,
    required this.encryptionKeys,
    required this.groupKeyHistory,
    required this.chatPreferences,
    required this.mediaPaths,
  });

  final List<Map<String, dynamic>> chats;
  final int messageCount;
  final Map<String, dynamic> encryptionKeys;
  final Map<String, dynamic> groupKeyHistory;
  final Map<String, dynamic> chatPreferences;
  final List<BackupMediaEntry> mediaPaths;
}

/// Storage abstraction used by [BackupService] so production Hive/File storage
/// and unit-test stores behave identically.
abstract class BackupDataStore {
  Future<BackupMetadataSnapshot> readMetadataSnapshot({
    required String accountId,
    required BackupOptions options,
  });

  /// Streams message batches in bounded memory.
  Stream<List<Map<String, dynamic>>> readMessageBatches({
    required String accountId,
    required int batchSize,
  });

  Future<Uint8List?> readMediaChunk(
    String relativePath,
    int offset,
    int length,
  );

  Future<void> beginStaging();

  Future<void> stageMessageBatch(List<Map<String, dynamic>> batch);

  Future<void> stageMediaChunk(String relativePath, Uint8List bytes);

  Future<BackupRestoreResult> commitStagedRestore({
    required String accountId,
    required Map<String, dynamic> metadata,
    required List<BackupMediaEntry> mediaEntries,
    required List<String> missingMediaPaths,
  });

  Future<void> discardStaging();
}
