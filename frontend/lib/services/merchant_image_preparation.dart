import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

class PreparedMerchantImage {
  const PreparedMerchantImage(this.bytes, {required this.isPng});

  final Uint8List bytes;
  final bool isPng;

  String get contentType => isPng ? 'image/png' : 'image/jpeg';
  String get fileName => isPng ? 'image.png' : 'image.jpg';
}

abstract final class MerchantImagePreparation {
  static const maxSourceBytes = 15 * 1024 * 1024;
  static const maxUploadBytes = 3 * 1024 * 1024;
  static const _jpegTargetBytes = 900 * 1024;
  static const _maxSourcePixels = 50000000;
  static const _sizeError = FormatException(
    'ملف الصورة أكبر من ١٥ ميغابايت. اختر صورة أصغر.',
  );
  static const _invalidImage = FormatException(
    'تعذّرت قراءة الصورة. اختر صورة JPEG أو PNG صالحة.',
  );

  static Future<PreparedMerchantImage> fromFile(
    XFile file, {
    bool logo = false,
  }) async {
    if (await file.length() > maxSourceBytes) throw _sizeError;
    return prepare(await file.readAsBytes(), logo: logo);
  }

  static Future<PreparedMerchantImage> prepare(
    Uint8List source, {
    bool logo = false,
  }) async {
    if (source.length > maxSourceBytes) throw _sizeError;
    if (source.isEmpty) throw _invalidImage;

    final buffer = await ui.ImmutableBuffer.fromUint8List(source);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? frame;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width * height > _maxSourcePixels) {
        throw const FormatException(
          'دقة الصورة أعلى من ٥٠ ميغابكسل. صغّر أبعادها ثم أعد اختيارها.',
        );
      }
      final edge = logo ? 1024 : 1600;
      codec = await descriptor.instantiateCodec(
        targetWidth: width >= height && width > edge ? edge : null,
        targetHeight: height > width && height > edge ? edge : null,
      );
      frame = (await codec.getNextFrame()).image;
      final pixels =
          await frame.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (pixels == null) throw _invalidImage;
      return compute(_encode, (
        pixels: pixels,
        width: frame.width,
        height: frame.height,
        logo: logo,
      ));
    } on FormatException {
      rethrow;
    } catch (_) {
      throw _invalidImage;
    } finally {
      frame?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  static PreparedMerchantImage _encode(
    ({ByteData pixels, int width, int height, bool logo}) input,
  ) {
    final pixels = input.pixels;
    final image = img.Image.fromBytes(
      width: input.width,
      height: input.height,
      bytes: pixels.buffer,
      bytesOffset: pixels.offsetInBytes,
      numChannels: 4,
      order: img.ChannelOrder.rgba,
    );
    final hasTransparency = image.any((pixel) => pixel.a < 255);
    if (input.logo && hasTransparency) {
      final png = img.encodePng(image);
      if (png.length <= maxUploadBytes) {
        return PreparedMerchantImage(png, isPng: true);
      }
      // 820 × 820 RGBA fits within the upload limit even before compression.
      final smaller = img.encodePng(_resize(image, 820));
      return _withinUploadLimit(smaller, isPng: true);
    }

    final rgb = hasTransparency
        ? img.compositeImage(
            img.Image(width: image.width, height: image.height)
              ..clear(img.ColorRgb8(255, 255, 255)),
            image,
          )
        : image;
    var jpeg = img.encodeJpg(rgb, quality: 88);
    for (final quality in [84, 80]) {
      if (jpeg.length <= _jpegTargetBytes) break;
      jpeg = img.encodeJpg(rgb, quality: quality);
    }
    if (jpeg.length > maxUploadBytes) {
      jpeg = img.encodeJpg(_resize(rgb, 1280), quality: 80);
    }
    return _withinUploadLimit(jpeg, isPng: false);
  }

  static img.Image _resize(
          img.Image image, int edge) =>
      image.width >= image.height
          ? img.copyResize(image,
              width: edge, interpolation: img.Interpolation.average)
          : img.copyResize(image,
              height: edge, interpolation: img.Interpolation.average);

  static PreparedMerchantImage _withinUploadLimit(
    Uint8List bytes, {
    required bool isPng,
  }) {
    if (bytes.length > maxUploadBytes) {
      throw const FormatException(
        'تعذّر تجهيز صورة بالحجم المسموح للرفع. اختر صورة أخرى.',
      );
    }
    return PreparedMerchantImage(bytes, isPng: isPng);
  }
}
