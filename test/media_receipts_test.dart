import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sayso_app/services/media/album_transfer.dart';
import 'package:sayso_app/services/media/media_service.dart';
import 'package:sayso_app/services/media/pending_media.dart';
import 'package:sayso_app/services/media/transfer_progress.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

import 'support/test_sodium.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const id = 'a989d2e9-3113-4e1b-9a2e-037700ee744c';
  const url = 'https://example.invalid/media/$id.enc';
  late Directory root;
  late Directory support;

  setUpAll(() async {
    await initializeTestSodium();
    root = await Directory.systemTemp.createTemp('sayso_receipts_');
    support = await Directory('${root.path}/support').create();
    final temp = await Directory('${root.path}/temp').create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return call.method == 'getApplicationSupportDirectory'
              ? support.path
              : temp.path;
        });
    Hive.init(root.path);
    StorageService.userPrefsBox = await Hive.openBox('prefs');
    FlutterSecureStorage.setMockInitialValues({});
    await StorageService.saveToken('user_id', 'alice');
    await StorageService.saveToken('access_token', 'fixture');
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await Hive.close();
    await root.delete(recursive: true);
  });

  test(
    'real upload stream waits for storage confirmation before 100%',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final draft = PendingMedia('alice', 'bob', 'upload-progress');
      final data = await draft.stage(Uint8List(512 * 1024), {
        'media_type': 'file',
        'file_name': 'clip.mp4',
      });
      final nonce = data['nonce'] as String;
      final progress = TransferProgress.active;
      final values = <int>[];
      void record() => values.add(progress[nonce]!);
      progress.addListener(record);
      addTearDown(() async {
        progress.removeListener(record);
        progress.finish(nonce);
        await draft.discard();
      });
      final received = Completer<void>();
      final release = Completer<void>();
      server.listen((request) async {
        await request.drain<void>();
        received.complete();
        await release.future;
        await request.response.close();
      });
      final uploading = http.runWithClient(
        () => draft.upload(data, current: () => true),
        () => MockClient(
          (request) async => http.Response(
            jsonEncode({
              'upload_url': 'http://127.0.0.1:${server.port}/upload',
              'public_url': url,
            }),
            200,
          ),
        ),
      );
      try {
        await received.future.timeout(const Duration(seconds: 5));
        for (var i = 0; i < 100 && progress[nonce] != 99; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(values.first, 0);
        expect(values.any((value) => value > 0 && value < 99), isTrue);
        expect(values.last, 99);
        expect(values, isNot(contains(100)));
      } finally {
        release.complete();
      }
      expect((await uploading)['url'], url);
      expect(values.last, 100);
    },
  );

  test(
    'large media round-trips in workers and rejects damaged files',
    () async {
      final data = Uint8List(256 * 1024)..last = 42;
      final key = CryptoService.generateMediaKey();
      final blob = await CryptoService.encryptFileBytesAsync(data, key);
      final opened = await CryptoService.decryptFileBytesAsync(
        blob.cipherBytes,
        blob.nonce,
        key,
      );
      expect(opened, orderedEquals(data));
      blob.cipherBytes[0] ^= 1;
      await expectLater(
        CryptoService.decryptFileBytesAsync(blob.cipherBytes, blob.nonce, key),
        throwsA(anything),
      );
    },
  );

  test('batch history preserves order and isolates a damaged entry', () async {
    await CryptoService.ensureIdentityKeyPair();
    final key = await CryptoService.getMyPublicKey();
    final batch = [
      for (var i = 0; i < 12; i++)
        await CryptoService.encryptMessageFromStorage('message $i', key),
    ];
    batch[4] = 'invalid';
    expect(await CryptoService.tryDecryptBatch(batch, key), [
      for (var i = 0; i < 12; i++) i == 4 ? null : 'message $i',
    ]);
  });

  test(
    'a saved file survives a lost receipt and only its owner retries',
    () async {
      final clear = Uint8List.fromList(utf8.encode('downloaded photo'));
      final keyBytes = CryptoService.generateMediaKey();
      final blob = await CryptoService.encryptFileBytesAsync(clear, keyBytes);
      final nonce = base64Encode(blob.nonce);
      final key = base64Encode(keyBytes);
      final firstAttempt = Completer<void>();
      final receipts = <http.Request>[];
      final savedAtReceipt = <List<int>?>[];
      var downloads = 0;

      await http.runWithClient(
        () async {
          final saved = await MediaService.saveChatDownload(url, key, nonce);
          expect(saved, isNotNull);
          expect(saved!.path, startsWith('${support.path}/sayso_received/'));
          expect(saved.path, endsWith('.media'));
          await firstAttempt.future.timeout(const Duration(seconds: 5));
          expect(savedAtReceipt.single, clear);

          await Hive.close();
          StorageService.userPrefsBox = await Hive.openBox('prefs');
          await StorageService.saveToken('user_id', 'bob');
          expect(await MediaService.cachedMedia(url, key, nonce), isNull);
          await MediaService.flushDownloads();
          expect(receipts, hasLength(1));

          await StorageService.saveToken('user_id', 'alice');
          await MediaService.flushDownloads();
          await MediaService.flushDownloads();
          expect(receipts, hasLength(2));
          for (final request in receipts) {
            expect(request.method, 'POST');
            expect(request.url.path, '/api/media/received');
            expect(request.headers['Authorization'], 'Bearer fixture');
            expect(jsonDecode(request.body), {'id': id, 'saved': true});
          }
          expect(
            (await MediaService.saveChatDownload(url, key, nonce))?.path,
            saved.path,
          );
          expect(downloads, 1);
          expect(await saved.readAsBytes(), clear);
        },
        () => MockClient((request) async {
          if (request.method == 'GET') {
            downloads++;
            return http.Response.bytes(blob.cipherBytes, 200);
          }
          receipts.add(request);
          final file = await MediaService.cachedMedia(url, key, nonce);
          savedAtReceipt.add(await file?.readAsBytes());
          if (receipts.length == 1) {
            firstAttempt.complete();
            throw const SocketException('offline');
          }
          return http.Response('', 204);
        }),
      );
    },
  );

  test(
    'forward after original expires creates an independent encrypted copy',
    () async {
      const newId = '32b4d1d4-b3d0-4c95-9c97-b29155c40eb3';
      const nextUrl = '/api/media/files/$newId.enc';
      final bytes = Uint8List.fromList(utf8.encode('original'));
      final original = PendingMedia('alice', 'old', 'one');
      final draft = await original.stage(bytes, {
        'media_type': 'file',
        'album': {'id': 'first'},
      });
      final data = await original.upload(
        draft,
        current: () => true,
        send: (_) async => url,
      );
      expect(PendingMedia.trackedId(data), isNull);
      await original.cacheUploaded(data);
      expect(PendingMedia.trackedId(data), id);
      await original.discard();
      final fwd = PendingMedia('alice', 'new', 'two');
      late Uint8List encrypted;
      final pending = await http.runWithClient(
        () => fwd.stageForward(data, current: () => true),
        () => MockClient((_) async => http.Response('', 404)),
      );
      await expectLater(
        fwd.upload(
          pending,
          current: () => true,
          send: (_) async => throw const SocketException('offline'),
        ),
        throwsA(isA<SocketException>()),
      );
      final retry = PendingMedia('alice', 'new', 'two');
      final copy = await retry.upload(
        pending,
        current: () => true,
        send: (blob) async {
          encrypted = blob;
          return nextUrl;
        },
      );
      await retry.cacheUploaded(copy);
      await retry.discard();
      expect(PendingMedia.trackedId(copy), newId);
      expect(copy.containsKey('album'), isFalse);
      expect(copy['media_key'], isNot(data['media_key']));
      expect(
        CryptoService.decryptFileBytes(
          encrypted,
          base64Decode(copy['nonce']),
          base64Decode(copy['media_key']),
        ),
        bytes,
      );
      final saved = await MediaService.cachedMedia(
        nextUrl,
        copy['media_key'],
        copy['nonce'],
      );
      expect(await saved?.readAsBytes(), bytes);
    },
  );

  test(
    'only four small sender previews are held and accounts stay isolated',
    () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      MediaService.rememberPhoto('huge', Uint8List(2 * 1024 * 1024 + 1));
      expect(MediaService.pendingPhoto('huge'), isNull);
      for (var i = 0; i < 5; i++) {
        MediaService.rememberPhoto('preview$i', bytes);
      }
      expect(MediaService.pendingPhoto('preview0'), same(bytes));
      expect(MediaService.pendingPhoto('preview4'), isNull);
      await StorageService.saveToken('user_id', 'bob');
      expect(MediaService.pendingPhoto('preview0'), isNull);
      await StorageService.saveToken('user_id', 'alice');
      for (var i = 0; i < 4; i++) {
        MediaService.forgetPreview('preview$i');
      }
      expect(MediaService.pendingPhoto('preview0'), isNull);
    },
  );

  test(
    'two encrypted photos download together and only a failed item retries',
    () async {
      final clear = Uint8List.fromList(utf8.encode('album'));
      final keyBytes = CryptoService.generateMediaKey();
      final blob = await CryptoService.encryptFileBytesAsync(clear, keyBytes);
      final nonce = base64Encode(blob.nonce);
      final key = base64Encode(keyBytes);
      final started = <String>[];
      final together = Completer<void>();
      final saved = <String, File?>{};
      await http.runWithClient(
        () async {
          Future<void> download() => transferAlbum(
            ['one', 'two', 'three'],
            isPhoto: (_) => true,
            transfer: (name, _) async {
              saved[name] = await MediaService.saveChatDownload(
                'https://example.invalid/media/$name.enc',
                key,
                nonce,
              );
            },
          );
          await download();
          expect(started.take(2), unorderedEquals(['one.enc', 'two.enc']));
          expect(started.last, 'three.enc');
          expect(saved['two'], isNull);
          expect(await saved['one']!.readAsBytes(), clear);
          expect(await saved['three']!.readAsBytes(), clear);
          await download();
          expect(started, hasLength(4));
          expect(started.last, 'two.enc');
          expect(await saved['two']!.readAsBytes(), clear);
        },
        () => MockClient((request) async {
          final name = request.url.pathSegments.last;
          started.add(name);
          if (started.length == 2) together.complete();
          await together.future.timeout(const Duration(seconds: 3));
          if (name == 'two.enc' && started.length <= 2) {
            return http.Response('', 503);
          }
          return http.Response.bytes(blob.cipherBytes, 200);
        }),
      );
    },
  );

  test('an unreadable attachment sends no receipt', () async {
    const local = '/api/media/files/$id.enc';
    expect(MediaService.chatMediaId(local), id);
    final key = base64Encode(CryptoService.generateMediaKey());
    final nonce = base64Encode(Uint8List(24));
    final methods = <String>[];
    await http.runWithClient(
      () async {
        expect(await MediaService.saveChatDownload(local, key, nonce), isNull);
        expect(await MediaService.cachedMedia(local, key, nonce), isNull);
        await MediaService.flushDownloads();
      },
      () => MockClient((request) async {
        methods.add(request.method);
        return http.Response.bytes(Uint8List(40), 200);
      }),
    );
    expect(methods, ['GET']);
  });
}
