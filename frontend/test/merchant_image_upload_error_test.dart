import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/services/image_upload_service.dart';

import 'helpers/merchant_identity_token.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'business_id': 'branch'});
    FlutterSecureStorage.setMockInitialValues({
      'secure_id_token': merchantIdentityToken('id'),
      'secure_access_token': merchantIdentityToken('access'),
    });
  });

  Future<Map<String, dynamic>> upload(Uint8List bytes) =>
      ImageUploadService.uploadProductImageFromBytes(
        imageBytes: bytes,
        fileName: 'product.jpg',
      );

  test('oversized image reports the actual limit before any request', () async {
    final result = await http.runWithClient(
      () => upload(Uint8List(ImageUploadService.maxUploadBytes + 1)),
      () =>
          MockClient((_) async => fail('An oversized image should stay local')),
    );
    expect(result['success'], false);
    expect(result['message'], ImageUploadService.sizeError);
  });

  test('server failures explain size, invalid images, and session separately',
      () async {
    for (final (status, body, expected) in [
      (413, '<html>too large</html>', '٣ ميغابايت'),
      (400, '{"message":"INVALID_PRODUCT_IMAGE"}', 'JPEG أو PNG'),
      (401, '{"code":"UNAUTHORIZED"}', 'سجّل الدخول'),
      (503, '{"message":"Internal service detail"}', 'أعد المحاولة'),
    ]) {
      final result = await http.runWithClient(
        () => upload(Uint8List(24)),
        () => MockClient((request) async {
          expect(request.url.path, endsWith('/upload/product-image'));
          return http.Response(body, status);
        }),
      );
      expect(result['success'], false);
      expect(result['message'], contains(expected));
      expect(result['message'], isNot(contains(body)));
    }
  });

  test('the branch logo also reports a size rejection from its upload route',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('merchant-logo-test-');
    addTearDown(() => directory.delete(recursive: true));
    final logo = await File('${directory.path}/logo.png')
        .writeAsBytes(img.encodePng(img.Image(width: 32, height: 32)));
    final response = await http.runWithClient(
      () => ImageUploadService.uploadBusinessPhoto(logo, businessId: 'branch'),
      () => MockClient((request) async {
        expect(request.url.path, contains('/upload/'));
        return http.Response('{"code":"PAYLOAD_TOO_LARGE"}', 413);
      }),
    );
    expect(response['success'], false);
    expect(response['message'], ImageUploadService.sizeError);
  });

  test('a large branch logo uploads as a correctly labeled transparent PNG',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('merchant-logo-test-');
    addTearDown(() => directory.delete(recursive: true));
    final logo = img.Image(width: 1200, height: 1000, numChannels: 4);
    final source = img.encodePng(logo, level: 0);
    expect(source.length, greaterThan(ImageUploadService.maxUploadBytes));
    final file = await File('${directory.path}/logo.png').writeAsBytes(source);
    final response = await http.runWithClient(
      () => ImageUploadService.uploadBusinessPhoto(file, businessId: 'branch'),
      () => MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final encoded = body['image'] as String;
        expect(encoded, startsWith('data:image/png;base64,'));
        expect(body['filename'], endsWith('.png'));
        final bytes = base64Decode(encoded.split(',').last);
        expect(bytes.length, lessThan(ImageUploadService.maxUploadBytes));
        final uploaded = img.decodePng(bytes)!;
        expect(uploaded.width, 1024);
        expect(uploaded.getPixel(0, 0).a, 0);
        return http.Response(
          '{"success":true,"imageUrl":"https://example.invalid/logo.png"}',
          200,
        );
      }),
    );
    expect(response['success'], true);
    expect(response['imageUrl'], 'https://example.invalid/logo.png');
  });
}
