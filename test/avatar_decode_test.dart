import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/user_avatar.dart';
import 'package:sayso_app/core/utils/ui_helpers.dart';

void main() {
  testWidgets('the same identity keeps its colours after a local rename', (
    tester,
  ) async {
    Future<List<Color>> show(String name, double size) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: UserAvatar(
              identity: 'group_42',
              name: name,
              size: size,
              imageUrl: '',
            ),
          ),
        ),
      );
      final box = tester.widget<Container>(
        find.descendant(
          of: find.byType(UserAvatar),
          matching: find.byType(Container),
        ),
      );
      return (box.decoration! as BoxDecoration).gradient!.colors;
    }

    final original = await show('Test', 56);
    expect(find.text('T'), findsOneWidget);
    expect(await show('Parker', 24), original);
    expect(find.text('P'), findsOneWidget);
    expect(await show('', 24), original);
    expect(find.byIcon(Icons.person), findsOneWidget);
  });

  test('avatar byte cache is bounded and cleared on account changes', () {
    clearAvatarCache();
    const url = 'data:image/png;base64,AA==';
    final first = getAvatarProvider(url);
    expect(first, isA<MemoryImage>());
    expect(getAvatarProvider(url), same(first));
    for (var i = 1; i <= 100; i++) {
      getAvatarProvider(base64Encode([i]));
    }
    final reloaded = getAvatarProvider(url);
    expect(reloaded, isNot(same(first)));
    clearAvatarCache();
    expect(getAvatarProvider(url), isNot(same(reloaded)));
    expect(getAvatarProvider('data:image/png;base64,!!!'), isNull);
  });

  testWidgets('avatar decoding follows screen density and keeps profile detail', (
    tester,
  ) async {
    final url = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(1024, 1024);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return 'data:image/png;base64,${base64Encode(data!.buffer.asUint8List())}';
    });
    for (final (size, density, expected) in [
      (52.0, 2.0, 128),
      (52.0, 3.0, 256),
      (120.0, 3.0, 512),
      (300.0, 3.0, 1024),
    ]) {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(devicePixelRatio: density),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(child: UserAvatar(imageUrl: url!, size: size)),
          ),
        ),
      );
      final avatar = find.byType(Image);
      final provider = tester.widget<Image>(avatar).image;
      await tester.runAsync(
        () => precacheImage(provider, tester.element(avatar)),
      );
      await tester.pump();
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.width,
        expected,
      );
      expect(tester.getSize(avatar), Size.square(size));
    }
  });
}
