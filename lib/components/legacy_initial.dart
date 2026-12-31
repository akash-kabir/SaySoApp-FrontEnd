import 'dart:typed_data';
import 'dart:ui' as ui;

import 'avatar_palette.dart';

/// Both old signup screens emitted 256px RGBA PNGs. Skip all other photos
/// before decoding, including JPEGs from the custom picker.
bool mayBeLegacyInitial(Uint8List bytes) {
  if (bytes.length < 33 || bytes.length > 128 * 1024) return false;
  final header = ByteData.sublistView(bytes);
  return header.getUint32(0) == 0x89504e47 &&
      header.getUint32(4) == 0x0d0a1a0a &&
      header.getUint32(12) == 0x49484452 &&
      header.getUint32(16) == 256 &&
      header.getUint32(20) == 256 &&
      bytes[24] == 8 &&
      bytes[25] == 6;
}

/// Display-only compatibility for the old signup artwork. Never change the
/// stored asset. An unrecognised image should still use the normal photo path.
Future<bool> isLegacyInitial(Uint8List bytes) async {
  if (!mayBeLegacyInitial(bytes)) return false;
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    if (codec.frameCount != 1) return false;
    image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return pixels != null && _matchesArtwork(Uint8List.sublistView(pixels));
  } catch (_) {
    return false;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

bool _matchesArtwork(Uint8List rgba) {
  // Early signups also used a lighter mint than the current palette.
  // Keep the same mask, gradient and glyph checks for that artwork.
  for (final (top, bottom) in [
    ...avatarGradients.take(12),
    const (ui.Color(0xFFA3D9C9), ui.Color(0xFF4CA893)),
  ]) {
    bool matches(int x, int y) {
      final i = (y * 256 + x) * 4;
      final color = ui.Color.lerp(top, bottom, (y + .5) / 256)!;
      return rgba[i + 3] == 255 &&
          (rgba[i] - color.r * 255).abs() <= 4 &&
          (rgba[i + 1] - color.g * 255).abs() <= 4 &&
          (rgba[i + 2] - color.b * 255).abs() <= 4;
    }

    if (!matches(128, 16) || !matches(128, 240)) continue;
    // Check the circular alpha mask, the full gradient around the glyph,
    // and white ink in the middle. Allow for font and edge antialiasing.
    var white = 0;
    var firstInk = 256;
    var lastInk = 0;
    for (var y = 3; y < 256; y += 6) {
      for (var x = 3; x < 256; x += 6) {
        final dx = x - 127.5;
        final dy = y - 127.5;
        final r2 = dx * dx + dy * dy;
        final i = (y * 256 + x) * 4;
        if (r2 > 130 * 130) {
          if (rgba[i + 3] != 0) return false;
        } else if (r2 < 126 * 126) {
          if (rgba[i + 3] != 255) return false;
          if (matches(x, y)) continue;
          if (dx.abs() > 63 || dy.abs() > 66) return false;
          if (rgba[i] >= 248 && rgba[i + 1] >= 248 && rgba[i + 2] >= 248) {
            white++;
            if (firstInk == 256) firstInk = y;
            lastInk = y;
          } else {
            // Antialiased edges can only lighten the original background.
            final edge = (y * 256 + 60) * 4;
            for (var c = 0; c < 3; c++) {
              if (rgba[i + c] + 4 < rgba[edge + c]) return false;
            }
          }
        }
      }
    }
    // A single 118px capital or digit is about 84px tall.
    final height = lastInk - firstInk;
    return white >= 12 && white <= 230 && height >= 60 && height <= 102;
  }
  return false;
}
