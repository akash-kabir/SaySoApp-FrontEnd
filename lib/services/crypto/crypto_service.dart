import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:sodium_libs/sodium_libs.dart';
import '../api/api_service.dart';
import '../storage/storage_service.dart';

/// CryptoService handles all End-to-End Encryption (E2EE) and hashing logic.
/// It wraps libsodium (X25519, XSalsa20-Poly1305) for enterprise-grade security.
class CryptoService {
  static Sodium? _sodiumInstance;
  static Future<Sodium>? _initFuture;
  static Future<void>? _ensureKeyFuture;
  static const int _isolateCryptoThresholdBytes = 64 * 1024;

  static Sodium get _sodium => _sodiumInstance!;
  @visibleForTesting
  static void useTestSodium(Sodium instance) {
    _sodiumInstance = instance;
  }

  // In-process cache — private key bytes loaded once and reused per user.
  static Uint8List? _cachedPrivKey;
  static String? _cachedUserId;

  static Future<Sodium> _getSodium() async {
    if (_sodiumInstance != null) return _sodiumInstance!;
    _initFuture ??= SodiumInit.init().then((s) {
      _sodiumInstance = s;
      return s;
    });
    return _initFuture!;
  }

  static Future<void> init() async {
    await _getSodium();
  }

  static Future<bool> validBackupIdentity(String secret, String public) async {
    final sodium=await _getSodium();
    final bytes=base64Decode(secret);
    try {return _keyPairMatches(sodium,bytes,public);}
    finally {bytes.fillRange(0,bytes.length,0);}
  }

  /// Verifies that [privBytes] and [pubBase64] form a valid matching X25519 keypair
  /// using an ephemeral keypair Diffie-Hellman check.
  static bool _keyPairMatches(Sodium sodium, Uint8List privBytes, String? pubBase64) {
    if (pubBase64 == null || pubBase64.trim().isEmpty) return false;
    try {
      if (privBytes.length != sodium.crypto.box.secretKeyBytes) return false;
      final pubBytes = base64Decode(pubBase64.trim());
      if (pubBytes.length != sodium.crypto.box.publicKeyBytes) return false;

      final myPriv = sodium.secureCopy(privBytes);
      final eph = sodium.crypto.box.keyPair();
      try {
        final encrypted = encryptMessage('keycheck', eph.secretKey, pubBytes);
        final decrypted = decryptMessage(encrypted, myPriv, eph.publicKey);
        return decrypted == 'keycheck';
      } finally {
        myPriv.dispose();
        eph.secretKey.dispose();
      }
    } catch (e) {
      debugPrint('⚠️ KeyPair match check failed: $e');
      return false;
    }
  }

  /// Generates an X25519 KeyPair.
  /// The PrivateKey stays on the device, PublicKey goes to the server.
  static KeyPair generateIdentityKeyPair() {
    return _sodium.crypto.box.keyPair();
  }

  /// Ensures the local device has a valid matching X25519 identity key pair for the active user.
  /// Persisted in secure storage scoped by user_id so signOut() never rotates it.
  static Future<void> ensureIdentityKeyPair() {
    if (_ensureKeyFuture != null) return _ensureKeyFuture!;
    final future = _ensureIdentityKeyPairInternal();
    _ensureKeyFuture = future;
    return future.whenComplete(() {
      if (identical(_ensureKeyFuture, future)) {
        _ensureKeyFuture = null;
      }
    });
  }

  static Future<void> _ensureIdentityKeyPairInternal() async {
    final sodium = await _getSodium();
    final userId =
        StorageService.getCachedToken('user_id') ??
        await StorageService.getToken('user_id') ??
        'default';
    final privStorageKey = 'e2ee_priv_$userId';
    final pubStorageKey = 'e2ee_pub_$userId';

    final cachedBoxPub =
        StorageService.userPrefsBox.get('public_key')?.toString();
    if (_cachedPrivKey != null &&
        _cachedUserId == userId &&
        _keyPairMatches(sodium, _cachedPrivKey!, cachedBoxPub)) {
      return;
    }

    // 1. Check per-user secure storage first
    final savedPrivB64 = await StorageService.getToken(privStorageKey);
    final savedPubB64 = await StorageService.getToken(pubStorageKey);
    if (savedPrivB64 != null &&
        savedPrivB64.isNotEmpty &&
        savedPubB64 != null &&
        savedPubB64.isNotEmpty) {
      try {
        final bytes = base64Decode(savedPrivB64);
        if (_keyPairMatches(sodium, bytes, savedPubB64)) {
          _cachedPrivKey = bytes;
          _cachedUserId = userId;
          await StorageService.userPrefsBox.delete('private_key');
          await StorageService.userPrefsBox.put('public_key', savedPubB64);
          return;
        }
      } catch (e) {
        debugPrint('Invalid stored keypair (${e.runtimeType})');
      }
    }

    // 2. Migrate from userPrefsBox or 'default' pre-login keypair if valid and matching
    final rawPriv = StorageService.userPrefsBox.get('private_key');
    final candidatePubs = <String?>[
      StorageService.userPrefsBox.get('public_key')?.toString(),
      savedPubB64,
      await StorageService.getToken('e2ee_pub_default'),
    ];

    if (rawPriv != null) {
      try {
        final bytes = rawPriv is Uint8List
            ? rawPriv
            : Uint8List.fromList(List<int>.from(rawPriv as List));
        for (final pubCandidate in candidatePubs) {
          if (pubCandidate != null &&
              pubCandidate.isNotEmpty &&
              _keyPairMatches(sodium, bytes, pubCandidate)) {
            _cachedPrivKey = bytes;
            _cachedUserId = userId;
            await StorageService.saveToken(privStorageKey, base64Encode(bytes));
            await StorageService.saveToken(pubStorageKey, pubCandidate);
            await StorageService.userPrefsBox.delete('private_key');
            await StorageService.userPrefsBox.put('public_key', pubCandidate);
            return;
          }
        }
      } catch (e) {
        debugPrint('⚠️ Local Hive keypair migration failed: $e');
      }
    }

    // 3. Generate new key pair (or heal mismatched pair)
    final keyPair = sodium.crypto.box.keyPair();
    final privBytes = keyPair.secretKey.extractBytes();
    final pubKeyBase64 = base64Encode(keyPair.publicKey);
    keyPair.secretKey.dispose();

    _cachedPrivKey = privBytes;
    _cachedUserId = userId;
    await StorageService.saveToken(privStorageKey, base64Encode(privBytes));
    await StorageService.saveToken(pubStorageKey, pubKeyBase64);
    await StorageService.userPrefsBox.delete('private_key');
    await StorageService.userPrefsBox.put('public_key', pubKeyBase64);
    await StorageService.userPrefsBox.delete('public_key_synced');
  }

  /// Syncs the local public key with the backend database.
  static Future<bool> syncPublicKeyWithBackend({bool force = false}) async {
    try {
      final token = await StorageService.getToken('access_token');
      if (token == null || token.isEmpty) return false;

      await ensureIdentityKeyPair();
      final pubKey = await getMyPublicKey();
      if (pubKey.isEmpty) return false;

      final syncedKey =
          StorageService.userPrefsBox.get('public_key_synced')?.toString();
      if (!force && syncedKey == pubKey) {
        return true; // Already synced this key
      }

      final name = StorageService.userPrefsBox.get('user_name')?.toString() ?? '';
      final body = <String, dynamic>{
        'public_key': pubKey,
      };
      if (name.isNotEmpty) {
        body['name'] = name;
      }

      final res = await ApiService.post('/users/profile', body: body);
      if (res.statusCode == 200) {
        await StorageService.userPrefsBox.put('public_key_synced', pubKey);
        return true;
      } else {
        debugPrint('⚠️ Sync public key HTTP error: ${res.statusCode}');
      }
    } catch (e) {
      debugPrint('⚠️ Failed to sync public key to backend: $e');
    }
    return false;
  }

  /// Returns the current user's Base64 X25519 identity public key.
  /// Never overwrites local key with server's copy.
  static Future<String> getMyPublicKey() async {
    await ensureIdentityKeyPair();
    return StorageService.userPrefsBox.get('public_key')?.toString() ?? '';
  }

  /// Encrypts a message using XSalsa20-Poly1305.
  /// Requires our private key and the recipient's public key.
  static Uint8List encryptMessage(
    String plaintext,
    SecureKey myPrivateKey,
    Uint8List theirPublicKey,
  ) {
    final messageBytes = utf8.encode(plaintext);
    final nonce = _sodium.randombytes.buf(_sodium.crypto.box.nonceBytes);

    final ciphertext = _sodium.crypto.box.easy(
      message: Uint8List.fromList(messageBytes),
      nonce: nonce,
      publicKey: theirPublicKey,
      secretKey: myPrivateKey,
    );

    // Prepend the nonce to the ciphertext (required for decryption later)
    final result = BytesBuilder();
    result.add(nonce);
    result.add(ciphertext);
    return result.toBytes();
  }

  /// Decrypts a message using XSalsa20-Poly1305.
  /// Requires our private key and the sender's public key.
  static String decryptMessage(
    Uint8List encryptedData,
    SecureKey myPrivateKey,
    Uint8List theirPublicKey,
  ) {
    final nonceBytes = _sodium.crypto.box.nonceBytes;
    final nonce = encryptedData.sublist(0, nonceBytes);
    final ciphertext = encryptedData.sublist(nonceBytes);

    final decryptedBytes = _sodium.crypto.box.openEasy(
      cipherText: ciphertext,
      nonce: nonce,
      publicKey: theirPublicKey,
      secretKey: myPrivateKey,
    );

    return utf8.decode(decryptedBytes);
  }

  // --- High-Level Helpers for UI ---

  /// Loads the private key from Hive/secure storage once and caches it in memory per user.
  static Future<Uint8List?> _loadPrivKey() async {
    final userId =
        StorageService.getCachedToken('user_id') ??
        await StorageService.getToken('user_id') ??
        'default';
    if (_cachedPrivKey != null && _cachedUserId == userId) {
      return _cachedPrivKey;
    }
    await ensureIdentityKeyPair();
    if (_cachedPrivKey != null && _cachedUserId == userId) {
      return _cachedPrivKey;
    }
    final rawPriv = StorageService.userPrefsBox.get('private_key');
    if (rawPriv == null) return null;
    _cachedPrivKey = rawPriv is Uint8List
        ? rawPriv
        : Uint8List.fromList(List<int>.from(rawPriv as List));
    _cachedUserId = userId;
    return _cachedPrivKey;
  }

  /// Clears the in-memory key cache (call on logout).
  static void clearKeyCache() {
    _cachedPrivKey = null;
    _cachedUserId = null;
  }

  static Future<String> encryptMessageFromStorage(
    String plaintext,
    String theirPublicKeyBase64,
  ) async {
    final sodium = await _getSodium();
    final privateBytes = await _loadPrivKey();
    if (privateBytes == null) {
      throw Exception('Missing private key on device');
    }

    final trimmedPubKey = theirPublicKeyBase64.trim();
    if (trimmedPubKey.isEmpty) {
      throw Exception('Recipient public key is empty');
    }

    final myPrivKey = sodium.secureCopy(privateBytes);
    try {
      final theirPubKey = base64Decode(trimmedPubKey);
      final encryptedBytes = encryptMessage(plaintext, myPrivKey, theirPubKey);
      return base64Encode(encryptedBytes);
    } finally {
      myPrivKey.dispose(); // Securely wipe from memory
    }
  }

  static Future<String> decryptMessageFromStorage(
    String encryptedBase64,
    String theirPublicKeyBase64,
  ) async =>
      await tryDecryptMessageFromStorage(encryptedBase64, theirPublicKeyBase64) ??
      '[Encrypted message]';

  // A push isolate can only use the existing identity. Never open the main
  // isolate's Hive boxes or generate new keys from a background callback.
  static Future<String> openBackgroundMessage(
    String payload, String senderKey, String identity,
  ) async {
    final sodium = await _getSodium();
    final bytes = base64Decode(identity);
    final key = sodium.secureCopy(bytes);
    bytes.fillRange(0, bytes.length, 0);
    try {
      return decryptMessage(base64Decode(payload), key, base64Decode(senderKey));
    } finally {
      key.dispose();
    }
  }

  /// A failed open must never be mistaken for a message the user typed.
  static Future<String?> tryDecryptMessageFromStorage(
    String encryptedBase64,
    String theirPublicKeyBase64,
  ) async {
    final sodium = await _getSodium();
    final privateBytes = await _loadPrivKey();
    if (privateBytes == null) {
      debugPrint('⚠️ Decrypt failed: missing local private key');
      return null;
    }

    final trimmedPubKey = theirPublicKeyBase64.trim();
    final trimmedEncrypted = encryptedBase64.trim();
    if (trimmedPubKey.isEmpty || trimmedEncrypted.isEmpty) {
      debugPrint('⚠️ Decrypt skipped: peerPubEmpty=${trimmedPubKey.isEmpty}, payloadEmpty=${trimmedEncrypted.isEmpty}');
      return null;
    }

    final myPrivKey = sodium.secureCopy(privateBytes);
    try {
      final theirPubKey = base64Decode(trimmedPubKey);
      final encryptedData = base64Decode(trimmedEncrypted);
      final plaintext = decryptMessage(encryptedData, myPrivKey, theirPubKey);
      return plaintext;
    } catch (_) {
      return null;
    } finally {
      myPrivKey.dispose(); // Securely wipe from memory
    }
  }

  // ---------------------------------------------------------------------------
  // Isolate batch decrypt — used by chat_provider to avoid main-thread blocking
  // ---------------------------------------------------------------------------

  /// Decrypts a batch of messages off the UI thread when large enough to
  /// justify isolate dispatch.
  static Future<List<String?>> tryDecryptBatch(
    List<String> encryptedBase64List,
    String theirPublicKeyBase64,
  ) async {
    if (encryptedBase64List.isEmpty) return [];
    final trimmedPubKey = theirPublicKeyBase64.trim();
    if (trimmedPubKey.isEmpty) {
      return List<String?>.filled(encryptedBase64List.length, null);
    }
    Future<List<String?>> individually() async {
      final results = <String?>[];
      for (final enc in encryptedBase64List) {
        results.add(await tryDecryptMessageFromStorage(enc, trimmedPubKey));
      }
      return results;
    }
    if (encryptedBase64List.length < 8) return individually();

    final privateBytes = await _loadPrivKey();
    if (privateBytes == null) {
      return List<String?>.filled(encryptedBase64List.length, null);
    }
    final Uint8List theirPubBytes;
    try {
      theirPubBytes = base64Decode(trimmedPubKey);
    } on FormatException {
      return List<String?>.filled(encryptedBase64List.length, null);
    }
    // A plain isolate has no Flutter plugin registry. Pass the native loader.
    final createSodium = (await _getSodium()).isolateFactory;
    final privCopy = Uint8List.fromList(privateBytes);
    final batchCopy = List<String>.of(encryptedBase64List);

    try {
      return await Isolate.run(() async {
        final sodium = await createSodium();
        final myPrivKey = sodium.secureCopy(privCopy);
        try {
          final nonceLen = sodium.crypto.box.nonceBytes;
          final out = <String?>[];
          for (final raw in batchCopy) {
            final trimmed = raw.trim();
            if (trimmed.isEmpty) {
              out.add(null);
              continue;
            }
            try {
              final data = base64Decode(trimmed);
              if (data.length <= nonceLen) {
                out.add(null);
                continue;
              }
              final nonce = data.sublist(0, nonceLen);
              final cipher = data.sublist(nonceLen);
              final plain = sodium.crypto.box.openEasy(
                cipherText: cipher,
                nonce: nonce,
                publicKey: theirPubBytes,
                secretKey: myPrivKey,
              );
              out.add(utf8.decode(plain));
            } catch (_) {
              out.add(null);
            }
          }
          return out;
        } finally {
          myPrivKey.dispose();
          privCopy.fillRange(0, privCopy.length, 0);
        }
      });
    } catch (_) {
      // A worker startup failure must not silently drop the entire page.
      return individually();
    } finally {
      privCopy.fillRange(0, privCopy.length, 0);
    }
  }

  static Future<String> encryptInIsolate(
    String plaintext,
    String theirPublicKeyBase64,
  ) async {
    return encryptMessageFromStorage(plaintext, theirPublicKeyBase64);
  }

  // --- High-Speed Symmetric Media Encryption (Zero-Knowledge Files) ---

  /// Generates a random 256-bit symmetric media key for file encryption
  static Uint8List generateMediaKey() {
    return _sodium.randombytes.buf(_sodium.crypto.secretBox.keyBytes);
  }

  /// Encrypts raw binary file bytes (photos, audio notes) using XSalsa20-Poly1305 SecretBox
  static EncryptedBlob encryptFileBytes(
    Uint8List fileBytes,
    Uint8List mediaKey,
  ) {
    final nonce = _sodium.randombytes.buf(_sodium.crypto.secretBox.nonceBytes);
    final secureKey = _sodium.secureCopy(mediaKey);
    try {
      final ciphertext = _sodium.crypto.secretBox.easy(
        message: fileBytes,
        nonce: nonce,
        key: secureKey,
      );
      return EncryptedBlob(cipherBytes: ciphertext, nonce: nonce);
    } finally {
      secureKey.dispose();
    }
  }

  /// Encrypts raw binary file bytes off the UI thread for payloads >= 64 KB.
  static Future<EncryptedBlob> encryptFileBytesAsync(
    Uint8List fileBytes,
    Uint8List mediaKey,
  ) async {
    final engine = await _getSodium();
    if (fileBytes.lengthInBytes < _isolateCryptoThresholdBytes) {
      return encryptFileBytes(fileBytes, mediaKey);
    }
    final createSodium = engine.isolateFactory;
    final keyCopy = Uint8List.fromList(mediaKey);
    try {
      return await Isolate.run(() async {
        final sodium = await createSodium();
        final nonce = sodium.randombytes.buf(sodium.crypto.secretBox.nonceBytes);
        final secureKey = sodium.secureCopy(keyCopy);
        try {
          final ciphertext = sodium.crypto.secretBox.easy(
            message: fileBytes,
            nonce: nonce,
            key: secureKey,
          );
          // Detach the result from native allocations owned by this worker.
          return EncryptedBlob(
            cipherBytes: Uint8List.fromList(ciphertext),
            nonce: Uint8List.fromList(nonce),
          );
        } finally {
          secureKey.dispose();
          keyCopy.fillRange(0, keyCopy.length, 0);
        }
      });
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }

  /// Decrypts encrypted media file bytes off the UI thread for payloads >= 64 KB.
  static Future<Uint8List> decryptFileBytesAsync(
    Uint8List cipherBytes,
    Uint8List nonce,
    Uint8List mediaKey,
  ) async {
    final engine = await _getSodium();
    if (cipherBytes.lengthInBytes < _isolateCryptoThresholdBytes) {
      return decryptFileBytes(cipherBytes, nonce, mediaKey);
    }
    final createSodium = engine.isolateFactory;
    final keyCopy = Uint8List.fromList(mediaKey);
    try {
      return await Isolate.run(() async {
        final sodium = await createSodium();
        final secureKey = sodium.secureCopy(keyCopy);
        try {
          final clear = sodium.crypto.secretBox.openEasy(
            cipherText: cipherBytes,
            nonce: nonce,
            key: secureKey,
          );
          return Uint8List.fromList(clear);
        } finally {
          secureKey.dispose();
          keyCopy.fillRange(0, keyCopy.length, 0);
        }
      });
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }

  /// Decrypts encrypted media file bytes using the shared ephemeral media key
  static Uint8List decryptFileBytes(
    Uint8List cipherBytes,
    Uint8List nonce,
    Uint8List mediaKey,
  ) {
    final secureKey = _sodium.secureCopy(mediaKey);
    try {
      final decrypted = _sodium.crypto.secretBox.openEasy(
        cipherText: cipherBytes,
        nonce: nonce,
        key: secureKey,
      );
      return decrypted;
    } finally {
      secureKey.dispose();
    }
  }
}

class EncryptedBlob {
  final Uint8List cipherBytes;
  final Uint8List nonce;

  const EncryptedBlob({required this.cipherBytes, required this.nonce});
}
