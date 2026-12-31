import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sayso_app/components/avatar_palette.dart';
import 'package:sayso_app/components/legacy_initial.dart';
import 'package:sayso_app/components/user_avatar.dart';
import 'package:sayso_app/core/utils/ui_helpers.dart';

// Reproduce the old signup renderer, independently of the detector.
Future<Uint8List> oldPng(
  int palette,
  String letter, {
  bool opaque = false,
  bool custom = false,
  bool logo = false,
  bool horizontal = false,
  (Color, Color)? originalColors,
}) async {
  final grad = originalColors ?? avatarGradients[palette];
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 256, 256));
  if (opaque) canvas.drawColor(Colors.black, BlendMode.src);
  final paint = Paint()
    ..shader = ui.Gradient.linear(
      horizontal ? const Offset(0, 128) : const Offset(128, 0),
      horizontal ? const Offset(256, 128) : const Offset(128, 256),
      [grad.$1, grad.$2],
    );
  canvas.drawCircle(const Offset(128, 128), 128, paint);
  final builder =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            fontFamily: 'SignupRoboto',
            textAlign: TextAlign.center,
            fontSize: 118,
            fontWeight: FontWeight.w600,
          ),
        )
        ..pushStyle(ui.TextStyle(color: Colors.white))
        ..addText(letter);
  final paragraph = builder.build()
    ..layout(const ui.ParagraphConstraints(width: 256));
  canvas.drawParagraph(paragraph, Offset(0, (256 - paragraph.height) / 2));
  if (custom) {
    canvas.drawCircle(const Offset(128, 128), 35, Paint()..color = Colors.red);
  }
  if (logo) {
    canvas.drawCircle(
      const Offset(128, 128),
      22,
      Paint()..color = Colors.white,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(256, 256);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  paragraph.dispose();
  return Uint8List.sublistView(bytes!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Flutter tests normally render every character as a solid Ahem square.
    final artifacts = File(Platform.resolvedExecutable).parent.parent.parent;
    final font = File('${artifacts.path}/material_fonts/roboto-bold.ttf');
    await (FontLoader(
      'SignupRoboto',
    )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
  });
  test(
    'recognises the old signup artwork across all twelve palettes',
    () async {
      const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
      for (var i = 0; i < letters.length; i++) {
        final png = await oldPng(i % 12, letters[i]);
        expect(
          await isLegacyInitial(png),
          isTrue,
          reason: 'letter ${letters[i]}',
        );
      }
    },
  );

  test(
    'early mint initials use the ID colour without hiding custom images',
    () async {
      const mint = (Color(0xFFA3D9C8), Color(0xFF4CA793));
      final initial = await oldPng(2, 'P', originalColors: mint);
      final custom = await oldPng(2, 'P', originalColors: mint, custom: true);
      expect(await isLegacyInitial(initial), isTrue);
      expect(await isLegacyInitial(custom), isFalse);
    },
  );

  testWidgets('an old photo renders the current name and ID gradient', (
    tester,
  ) async {
    final url = await tester.runAsync(() async {
      final png = await oldPng(3, 'A');
      final url = 'data:image/png;base64,${base64Encode(png)}';
      expect(await getAvatarProvider(url), isNull);
      expect(isGeneratedAvatar(url), isTrue);
      return url;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: UserAvatar(
            name: 'Parker',
            identity: 'peer-42',
            imageUrl: url!,
          ),
        ),
      ),
    );
    expect(find.text('P'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    final box = tester.widget<Container>(
      find.descendant(
        of: find.byType(UserAvatar),
        matching: find.byType(Container),
      ),
    );
    final pair = avatarGradient('peer-42');
    expect((box.decoration! as BoxDecoration).gradient!.colors, [
      pair.$1,
      pair.$2,
    ]);
    clearAvatarCache();
    expect(isGeneratedAvatar(url), isFalse);
  });

  test(
    'private avatars share one GET and a new photo replaces the initial',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      const reference =
          'sayso-avatar:11111111-1111-1111-1111-111111111111/22222222-2222-2222-2222-222222222222';
      final png = await oldPng(2, 'M');
      final photo = await oldPng(2, 'M', opaque: true);
      final requests = <String>[];
      await http.runWithClient(
        () async {
          final first = getAvatarProvider(reference);
          expect(getAvatarProvider(reference), same(first));
          expect(await first, isNull);
          expect(isGeneratedAvatar(reference), isTrue);
          final next = reference.replaceAll('2222', '3333');
          final actual = await getAvatarProvider(next);
          expect((actual as MemoryImage).bytes, photo);
          expect(isGeneratedAvatar(next), isFalse);
        },
        () => MockClient((request) async {
          requests.add(request.method);
          return http.Response.bytes(requests.length == 1 ? png : photo, 200);
        }),
      );
      expect(requests, ['GET', 'GET']);
      clearAvatarCache();
    },
  );

  test(
    'ignores ordinary images, malformed data, and similar custom artwork',
    () async {
      for (final bytes in [
        Uint8List.fromList([255, 216, 255]),
        await oldPng(0, 'A', opaque: true),
        await oldPng(0, 'A', horizontal: true),
        await oldPng(0, 'A', custom: true),
        await oldPng(0, '', logo: true),
        await oldPng(0, ''),
        await oldPng(19, 'A'),
      ]) {
        expect(await isLegacyInitial(bytes), isFalse);
      }
    },
  );
}
