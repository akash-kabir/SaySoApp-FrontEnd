import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

const int _minBytesToCompress = 160 * 1024;
const int _maxDimension = 12000;
const int _maxPixels = 16000000;

bool _isJpeg(Uint8List bytes) {
  return bytes.lengthInBytes >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;
}

Future<Uint8List> compressPhoto(Uint8List bytes) =>
    _compress(bytes, longestSide: 1440, quality: 78);

Future<Uint8List> compressProfilePhoto(Uint8List bytes) =>
    _compress(bytes, longestSide: 1600, quality: 82);

Future<Uint8List> _compress(
  Uint8List bytes, {
  required int longestSide,
  required int quality,
}) async {
  if (bytes.lengthInBytes <= _minBytesToCompress || !_isJpeg(bytes)) {
    return bytes;
  }

  try {
    return await compute(_compressPhotoInIsolate, (
      bytes,
      longestSide,
      quality,
    ));
  } catch (_) {
    return bytes;
  }
}

Uint8List _compressPhotoInIsolate((Uint8List, int, int) input) {
  final (bytes, longestSide, quality) = input;
  try {
    final decoder = img.JpegDecoder();
    final info = decoder.startDecode(bytes);
    if (info == null ||
        info.width <= 0 ||
        info.height <= 0 ||
        info.width > _maxDimension ||
        info.height > _maxDimension ||
        info.width * info.height > _maxPixels) {
      return bytes;
    }

    final decoded = decoder.decodeFrame(0);
    if (decoded == null) {
      return bytes;
    }

    var image = img.bakeOrientation(decoded);

    if (image.width > longestSide || image.height > longestSide) {
      if (image.width >= image.height) {
        image = img.copyResize(
          image,
          width: longestSide,
          interpolation: img.Interpolation.average,
        );
      } else {
        image = img.copyResize(
          image,
          height: longestSide,
          interpolation: img.Interpolation.average,
        );
      }
    }

    final encoded = img.encodeJpg(image, quality: quality);
    if (encoded.isEmpty || encoded.lengthInBytes >= bytes.lengthInBytes) {
      return bytes;
    }

    return encoded;
  } catch (_) {
    return bytes;
  }
}
