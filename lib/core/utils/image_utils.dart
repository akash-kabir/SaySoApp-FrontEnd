import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class ImageUtils {
  /// Ensures an image is physically decoded, oriented upright based on EXIF / MediaStore orientation angle,
  /// and saved as a clean PNG or JPEG without conflicting EXIF orientation tags.
  ///
  /// This prevents native cropper tools (like uCrop / ImageCropper) from displaying
  /// portrait photos rotated sideways by 90 degrees.
  static Future<File> normalizeImageFile(
    File file, {
    int orientation = 0,
  }) async {
    try {
      final bytes = await file.readAsBytes();
      return await normalizeImageBytes(bytes, orientation: orientation);
    } catch (e) {
      debugPrint('[ImageUtils] Failed to normalize file: $e');
      return file;
    }
  }

  /// Takes image bytes (JPEG, PNG, HEIC, WebP) and returns a File guaranteed to be
  /// physically upright and free of conflicting EXIF orientation tags.
  static Future<File> normalizeImageBytes(
    Uint8List bytes, {
    int orientation = 0,
  }) async {
    ui.Codec? codec;
    ui.Image? decoded;
    ui.Image? rotated;
    try {
      // Decode natively via Flutter's Skia/Impeller engine
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      decoded = image;

      debugPrint(
        '[ImageUtils] Decoded size: ${image.width}x${image.height}, orientation tag: $orientation',
      );

      // Determine required physical rotation:
      // If orientation is 90 or 270 (portrait shot taken on phone), but the decoded image
      // has width > height (sensor landscape orientation), it means the decoder did not apply
      // the hardware orientation, leaving it lying on its side. We must rotate it!
      int rotationDegrees = 0;
      if (orientation == 90 && image.width > image.height) {
        rotationDegrees = 90;
      } else if (orientation == 270 && image.width > image.height) {
        rotationDegrees = 270;
      } else if (orientation == 180) {
        rotationDegrees = 180;
      }

      ui.Image finalImage = image;
      if (rotationDegrees != 0) {
        final isRotated90or270 =
            rotationDegrees == 90 || rotationDegrees == 270;
        final targetW = isRotated90or270
            ? image.height.toDouble()
            : image.width.toDouble();
        final targetH = isRotated90or270
            ? image.width.toDouble()
            : image.height.toDouble();

        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(
          recorder,
          ui.Rect.fromLTWH(0, 0, targetW, targetH),
        );

        if (rotationDegrees == 90) {
          canvas.translate(targetW, 0);
          canvas.rotate(math.pi / 2);
        } else if (rotationDegrees == 270) {
          canvas.translate(0, targetH);
          canvas.rotate(-math.pi / 2);
        } else if (rotationDegrees == 180) {
          canvas.translate(targetW, targetH);
          canvas.rotate(math.pi);
        }

        canvas.drawImage(image, ui.Offset.zero, ui.Paint());
        final picture = recorder.endRecording();
        try {
          finalImage = await picture.toImage(targetW.toInt(), targetH.toInt());
          rotated = finalImage;
        } finally {
          picture.dispose();
        }
        debugPrint(
          '[ImageUtils] Rotated image by $rotationDegrees deg to ${finalImage.width}x${finalImage.height}',
        );
      }

      // Convert to clean PNG format (PNG has no EXIF orientation, preventing uCrop double-rotation)
      final byteData = await finalImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) {
        throw Exception('Failed to encode image to PNG');
      }

      final tempDir = await getTemporaryDirectory();
      final tempFile = File(
        '${tempDir.path}/norm_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await tempFile.writeAsBytes(byteData.buffer.asUint8List());
      return tempFile;
    } catch (e) {
      debugPrint('[ImageUtils] Error normalizing bytes: $e');
      rethrow;
    } finally {
      rotated?.dispose();
      decoded?.dispose();
      codec?.dispose();
    }
  }
}
