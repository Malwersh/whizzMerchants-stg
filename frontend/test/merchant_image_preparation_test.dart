import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:whizz_merchants/services/merchant_image_preparation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a product image near the input limit stays sharp and fits the upload',
      () async {
    final source =
        img.encodePng(img.Image(width: 2000, height: 2500), level: 0);
    expect(source.length, greaterThan(14 * 1024 * 1024));
    expect(source.length, lessThan(MerchantImagePreparation.maxSourceBytes));

    final prepared = await MerchantImagePreparation.prepare(source);
    final decoded = img.decodeJpg(prepared.bytes)!;

    expect(prepared.contentType, 'image/jpeg');
    expect(prepared.bytes.length,
        lessThan(MerchantImagePreparation.maxUploadBytes));
    expect((decoded.width, decoded.height), (1280, 1600));
  });

  test('a detailed logo stays transparent under the upload limit', () async {
    final logo = img.Image(width: 1024, height: 1024, numChannels: 4);
    final random = Random(42);
    for (final pixel in logo) {
      if (pixel.x >= 16) {
        pixel.setRgba(
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
          128 + random.nextInt(128),
        );
      }
    }
    final source = img.encodePng(logo, level: 0);
    expect(source.length, greaterThan(MerchantImagePreparation.maxUploadBytes));

    final prepared = await MerchantImagePreparation.prepare(source, logo: true);
    final decoded = img.decodePng(prepared.bytes)!;

    expect(prepared.contentType, 'image/png');
    expect(prepared.bytes.length,
        lessThan(MerchantImagePreparation.maxUploadBytes));
    expect(decoded.width, inInclusiveRange(820, 1024));
    expect(decoded.height, decoded.width);
    expect(decoded.getPixel(0, 0).a, 0);
    expect(decoded.getPixel(400, 400).a, inExclusiveRange(0, 255));
  });

  test('small logos retain their dimensions and transparency', () async {
    final logo = img.Image(width: 60, height: 40, numChannels: 4);
    logo.setPixelRgba(5, 5, 20, 40, 90, 128);
    final prepared = await MerchantImagePreparation.prepare(
      img.encodePng(logo),
      logo: true,
    );
    final decoded = img.decodePng(prepared.bytes)!;
    expect((decoded.width, decoded.height), (60, 40));
    expect(decoded.getPixel(5, 5).a, 128);
  });

  test('a phone photo keeps its intended rotation', () async {
    final photo = img.Image(width: 40, height: 20);
    photo.exif.imageIfd.orientation = 6;
    final prepared =
        await MerchantImagePreparation.prepare(img.encodeJpg(photo));
    final decoded = img.decodeJpg(prepared.bytes)!;
    expect((decoded.width, decoded.height), (20, 40));
  });

  test('file size and invalid images have separate messages', () async {
    await expectLater(
      MerchantImagePreparation.prepare(
        Uint8List(MerchantImagePreparation.maxSourceBytes + 1),
      ),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('١٥ ميغابايت'))),
    );
    await expectLater(
      MerchantImagePreparation.prepare(Uint8List.fromList([1, 2, 3])),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('قراءة الصورة'))),
    );
  });
}
