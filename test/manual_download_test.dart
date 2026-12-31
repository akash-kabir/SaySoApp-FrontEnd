import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/features/chat/presentation/widgets/image_bubble.dart';
import 'package:sayso_app/services/media/media_service.dart';
import 'package:sayso_app/services/storage/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  const url = 'https://example.invalid/media/file.enc';
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('sayso_media_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => dir.path);
    FlutterSecureStorage.setMockInitialValues({});
    await StorageService.saveToken('user_id', 'alice');
    await MediaService.mediaCacheDir;
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });
  test('photo messages contain a tiny preview, not the full image', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const Color(0xff998877), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final original = await picture.toImage(200, 180);
    final bytes = await original.toByteData(format: ui.ImageByteFormat.png);
    final thumb = await MediaService.photoPreview(bytes!.buffer.asUint8List());
    final codec = await ui.instantiateImageCodec(base64Decode(thumb));
    final frame = await codec.getNextFrame();
    expect(frame.image.width, 12);
    expect(frame.image.height, 12);
    frame.image.dispose();
    codec.dispose();
    original.dispose();
    picture.dispose();
  });
  testWidgets('received photo waits for one tap without a dialog', (
    tester,
  ) async {
    int downloads = 0;
    final msg = ChatMessage(
      id: '1',
      senderId: 'bob',
      isMe: false,
      timestamp: DateTime.now(),
      text: jsonEncode({
        'sayso_type': 'media',
        'media_type': 'image',
        'url': url,
        'nonce': 'n',
        'media_key': 'k',
      }),
    );
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: ImageBubble(msg: msg, isMe: false)),
          ),
        );
        // Let each filesystem lookup complete before tapping the control.
        final download = find.bySemanticsLabel('Download photo');
        for (var i = 0; i < 40 && download.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(downloads, 0);
        expect(download, findsOneWidget);
        await tester.tap(find.byType(ImageBubble));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        for (
          var i = 0;
          i < 60 &&
              find.text('Download failed. Tap to retry.').evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(find.byType(SimpleDialog), findsNothing);
        expect(downloads, 1);
        expect(find.text('Download failed. Tap to retry.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient((request) async {
        downloads++;
        return http.Response('', 500);
      }),
    );
  });
  test('failed transfers leave no saved file and can be retried', () async {
    int requests = 0;
    await http.runWithClient(
      () async {
        for (var i = 0; i < 2; i++) {
          expect(await MediaService.saveChatDownload(url, 'k', 'n'), isNull);
          expect(await MediaService.cachedMedia(url, 'k', 'n'), isNull);
        }
      },
      () => MockClient((request) async {
        requests++;
        return http.Response('', 503);
      }),
    );
    expect(requests, 2);
  });
  test(
    'private downloads are account scoped and removed with the cache',
    () async {
      final hash = sha256.convert(utf8.encode(jsonEncode([url, 'k', 'n'])));
      final scope = sha256.convert(utf8.encode('alice'));
      final f = File('${dir.path}/sayso_received/$scope/$hash.media');
      await f.parent.create(recursive: true);
      await f.writeAsString('fixture');

      expect((await MediaService.cachedMedia(url, 'k', 'n'))?.path, f.path);
      await StorageService.saveToken('user_id', 'bob');
      expect(await MediaService.cachedMedia(url, 'k', 'n'), isNull);
      await StorageService.saveToken('user_id', 'alice');
      await MediaService.clearMediaCache();
      expect(await f.exists(), isFalse);
      expect(await MediaService.cachedMedia(url, 'k', 'n'), isNull);
    },
  );
}
