import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sayso_app/services/media/photo_compression.dart';

void main() {
  test('small photos and non-JPEG input are unchanged', () async {
    for (final input in [
      Uint8List.fromList([255, 216, 255]),
      Uint8List(200000),
    ]) {
      expect(await compressPhoto(input), same(input));
    }
  });
  img.Image pattern(int width, int height) {
    final image = img.Image(width: width, height: height);
    for (final p in image) {
      p.setRgb(p.x % 256, p.y % 256, (p.x * p.y) % 256);
    }
    return image;
  }

  test('large chat JPEG shrinks to 1440 while profiles keep 1600', () async {
    final input = img.encodeJpg(pattern(1800, 360), quality: 100);
    final bytes = await compressPhoto(input);
    expect(bytes.length, lessThan(input.length));
    final chat = img.decodeJpg(bytes)!;
    expect((chat.width, chat.height), (1440, 288));
    final profile = img.decodeJpg(await compressProfilePhoto(input))!;
    expect((profile.width, profile.height), (1600, 320));
  });

  test(
    'chat JPEG preserves the displayed orientation of a rotated photo',
    () async {
      final image = pattern(1800, 360);
      image.exif.imageIfd.orientation = 6;
      final input = img.encodeJpg(image, quality: 100);
      final photo = img.decodeJpg(await compressPhoto(input))!;
      expect((photo.width, photo.height), (288, 1440));
    },
  );

  test('in-bounds JPEG uses chat quality 78 without upscaling', () async {
    final input = img.encodeJpg(pattern(900, 450), quality: 100);
    expect(input.length, greaterThan(160 * 1024));
    final expected = img.encodeJpg(img.decodeJpg(input)!, quality: 78);
    expect(await compressPhoto(input), expected);
  });

  test('unsafe dimensions and malformed JPEGs return original bytes', () async {
    final oversized = img.encodeJpg(pattern(12001, 40), quality: 100);
    expect(oversized.length, greaterThan(160 * 1024));
    expect(await compressPhoto(oversized), oversized);
    final invalid = Uint8List(200000)..setAll(0, [255, 216, 255]);
    expect(await compressPhoto(invalid), invalid);
  });
}
