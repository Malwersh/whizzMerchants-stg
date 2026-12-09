import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import 'package:whizz_merchants/config/app_config.dart';
import '../core/utils/app_logger.dart';
import '../utils/token_validator.dart';
import 'app_auth_service.dart';
import 'merchant_branch_scope.dart';
import 'merchant_image_preparation.dart';
import 'secure_token_storage.dart';
import 'token_refresh_service.dart';

import 'auth_header_builder.dart';
import 'product_service.dart';

class ImageUploadService {
  static String get baseUrl => AppConfig.baseUrl;
  static const uuid = Uuid();
  static const maxUploadBytes = MerchantImagePreparation.maxUploadBytes;
  static const sizeError =
      'حجم الصورة يتجاوز الحد الأقصى للرفع (٣ ميغابايت). اختر صورة أصغر.';
  static const uploadError = 'تعذّر رفع الصورة حاليًا. أعد المحاولة.';
  static const _sessionError =
      'انتهت جلسة الدخول. سجّل الدخول ثم أعد رفع الصورة.';

  static Map<String, dynamic> _failure(String message) =>
      {'success': false, 'message': message};

  static Map<String, dynamic> _uploadResponse(http.Response response) {
    Map<String, dynamic>? data;
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) data = body;
    } on FormatException {
      // The gateway can return a response without JSON.
    }
    final url = data?['imageUrl'];
    if (response.statusCode == 200 &&
        data?['success'] == true &&
        url is String &&
        url.trim().isNotEmpty) {
      return data!;
    }
    final reason = data?['code'] ?? data?['message'];
    return _failure(switch ((response.statusCode, reason)) {
      (413, _) ||
      (_, 'PAYLOAD_TOO_LARGE') ||
      (_, 'ASSET_SIZE_LIMIT') =>
        sizeError,
      (_, 'INVALID_PRODUCT_IMAGE') =>
        'تعذّر قبول الصورة. اختر ملف JPEG أو PNG صالحًا وبأبعاد مناسبة.',
      (_, 'ACCOUNT_CLOSING') =>
        'رفع الصور غير متاح أثناء إغلاق الحساب أو الفرع.',
      (401, _) => _sessionError,
      (403, _) => 'لا تملك صلاحية رفع الصور لهذا الفرع.',
      (
        _,
        'BRANCH_UNAVAILABLE' ||
            'INVALID_BRANCH_SCOPE' ||
            'BRANCH_SCOPE_CONFLICT'
      ) =>
        'تعذّر رفع الصورة لهذا الفرع. أعد فتح الفرع وحاول مجددًا.',
      _ => uploadError,
    });
  }

  /// Returns a valid Cognito ACCESS token. The upload endpoint verifies the
  /// token via Cognito GetUser, which rejects ID tokens, so the shared
  /// AppAuthService.getAccessToken() (ID-token-first) cannot be used here.
  static Future<String?> _getCognitoAccessToken() async {
    var accessToken = await SecureTokenStorage.getAccessToken();
    if (accessToken != null &&
        accessToken.isNotEmpty &&
        !TokenValidator.isTokenExpired(accessToken)) {
      return accessToken;
    }
    await TokenRefreshService.refreshTokens();
    accessToken = await SecureTokenStorage.getAccessToken();
    if (accessToken != null &&
        accessToken.isNotEmpty &&
        !TokenValidator.isTokenExpired(accessToken)) {
      return accessToken;
    }
    return null;
  }

  /// Upload business photo and return the URL
  static Future<Map<String, dynamic>> uploadBusinessPhoto(File imageFile,
      {bool isRegistration = false, String? businessId}) async {
    try {
      final prepared = isRegistration
          ? null
          : await MerchantImagePreparation.fromFile(
              XFile(imageFile.path),
              logo: true,
            );
      if (AppConfig.isProduction && prepared != null) {
        return uploadProductImageFromBytes(
          imageBytes: prepared.bytes,
          fileName: prepared.fileName,
          businessId: businessId,
        );
      }
      String? token;
      Map<String, String> headers = {
        'Content-Type': 'application/json',
      };

      if (isRegistration) {
        // For registration uploads, don't require a token but add registration header
        headers['X-Registration-Upload'] = 'true';
        AppLogger.info(
            '🔓 Uploading business photo for registration (no auth required)');
      } else {
        // For regular uploads, require authentication
        token = await _getCognitoAccessToken();
        if (token == null) {
          return _failure(_sessionError);
        }
        headers['Authorization'] = 'Bearer $token';
        AppLogger.info('🔐 Uploading business photo with authentication');
      }

      // Read image file as bytes
      final imageBytes = prepared?.bytes ?? await imageFile.readAsBytes();

      // Convert to base64
      final base64Image = base64Encode(imageBytes);

      // Determine file extension from original file
      final originalPath = prepared?.fileName ?? imageFile.path.toLowerCase();
      final fileExtension = originalPath.endsWith('.png') ? 'png' : 'jpg';
      final fileName = 'business_${uuid.v4()}.$fileExtension';

      // Create JSON request body
      final requestBody = {
        'image': prepared == null
            ? base64Image
            : 'data:${prepared.contentType};base64,$base64Image',
        if (businessId != null) 'businessId': businessId,
        'filename': fileName,
      };

      // Make HTTP POST request with JSON body
      final response = await http
          .post(
            Uri.parse('$baseUrl/upload/business-photo'),
            headers: headers,
            body: json.encode(requestBody),
          )
          .timeout(const Duration(seconds: 30));

      AppLogger.api(
          'Business photo upload response status: ${response.statusCode}');

      if (!isRegistration) return _uploadResponse(response);
      if (response.statusCode == 200) {
        final responseData = json.decode(response.body);
        if (responseData['success'] == true) {
          return {
            'success': true,
            'imageUrl': responseData['imageUrl'],
            'message': responseData['message'] ??
                'Business photo uploaded successfully',
          };
        } else {
          return {
            'success': false,
            'message': responseData['message'] ?? 'Upload failed',
          };
        }
      } else {
        try {
          final errorData = json.decode(response.body);
          return {
            'success': false,
            'message': errorData['message'] ?? 'Upload failed',
          };
        } catch (e) {
          return {
            'success': false,
            'message': 'Upload failed with status: ${response.statusCode}',
          };
        }
      }
    } on FormatException catch (e) {
      return _failure(isRegistration ? uploadError : e.message);
    } on FileSystemException {
      return _failure('تعذّرت قراءة الصورة. اخترها من جديد ثم أعد المحاولة.');
    } on TimeoutException {
      return _failure('استغرق رفع الصورة وقتًا طويلًا. أعد المحاولة.');
    } on http.ClientException {
      return _failure('تعذّر الاتصال أثناء رفع الصورة. تحقق من الإنترنت.');
    } catch (e) {
      AppLogger.error('Error uploading business photo: $e');

      return _failure(uploadError);
    }
  }

  /// Upload image file and return the URL
  static Future<Map<String, dynamic>> uploadProductImage(File imageFile) async {
    try {
      if (AppConfig.isProduction) {
        return uploadProductImageFromBytes(
          imageBytes: await imageFile.readAsBytes(),
          fileName: imageFile.path,
        );
      }
      final token = await AppAuthService.getAccessToken();
      if (token == null) {
        return {
          'success': false,
          'message': 'No access token found',
        };
      }

      // Read image file as bytes
      final imageBytes = await imageFile.readAsBytes();

      // Convert to base64
      final base64Image = base64Encode(imageBytes);

      // Determine file extension from original file
      final originalPath = imageFile.path.toLowerCase();
      final fileExtension = originalPath.endsWith('.png') ? 'png' : 'jpg';
      final fileName = '${uuid.v4()}.$fileExtension';

      // Create JSON request body
      final requestBody = {
        'image': base64Image,
        'filename': fileName,
      };

      // Make HTTP POST request with JSON body
      final response = await http.post(
        Uri.parse('$baseUrl/upload/product-image'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode(requestBody),
      );

      AppLogger.api(
          'Product image upload response status: ${response.statusCode}');

      AppLogger.api('Product image upload response body: ${response.body}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return {
            'success': true,
            'imageUrl': data['imageUrl'],
            'message': data['message'] ?? 'Image uploaded successfully',
          };
        } else {
          return {
            'success': false,
            'message': data['message'] ?? 'Failed to upload image',
          };
        }
      } else {
        try {
          final errorData = jsonDecode(response.body);
          return {
            'success': false,
            'message': errorData['message'] ?? 'Failed to upload image',
          };
        } catch (e) {
          return {
            'success': false,
            'message': 'Failed to upload image: ${response.statusCode}',
          };
        }
      }
    } catch (e) {
      AppLogger.error('Error uploading product image: $e');

      return {
        'success': false,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  /// Campaign artwork keeps animated GIF bytes and uses the verified branch upload.
  static Future<Map<String, dynamic>> uploadDiscountImage(File file,
      {required String businessId}) async {
    final bytes = await file.readAsBytes();
    if (bytes.length > 3 * 1024 * 1024)
      return {
        'success': false,
        'message': 'يجب أن يكون حجم الصورة أو GIF أقل من 3 MB.'
      };
    return uploadProductImageFromBytes(
        imageBytes: bytes,
        fileName: file.path,
        businessId: businessId,
        purpose: 'discount');
  }

  /// Upload image from bytes (for web compatibility)
  static Future<Map<String, dynamic>> uploadProductImageFromBytes({
    required Uint8List imageBytes,
    required String fileName,
    String? businessId,
    String purpose = 'product',
  }) async {
    if (imageBytes.length > maxUploadBytes) return _failure(sizeError);
    try {
      final scope = await MerchantBranchScope.capture(businessId: businessId);
      await scope.assertCurrent();
      final token =
          AppConfig.isProduction ? null : await _getCognitoAccessToken();
      if (!AppConfig.isProduction && token == null) {
        return _failure(_sessionError);
      }

      // Convert to base64
      final base64Image = base64Encode(imageBytes);

      // Determine file extension from file name
      final fileNameLower = fileName.toLowerCase();
      final isGif = purpose == 'discount' &&
          imageBytes.length >= 6 &&
          ['GIF87a', 'GIF89a'].contains(
              ascii.decode(imageBytes.take(6).toList(), allowInvalid: true));
      final fileExtension = isGif
          ? 'gif'
          : fileNameLower.endsWith('.png')
              ? 'png'
              : 'jpg';
      final uniqueFileName = '${uuid.v4()}.$fileExtension';

      // Create JSON request body
      final requestBody = {
        'image':
            'data:image/${isGif ? "gif" : fileExtension == "png" ? "png" : "jpeg"};base64,$base64Image',
        'businessId': scope.businessId,
        if (purpose == 'discount') 'purpose': 'discount',
        'filename': uniqueFileName,
      };

      // Make HTTP POST request with JSON body
      final response = await http
          .post(
            scope.uri('${ProductService.baseUrl}/upload/product-image'),
            headers: AppConfig.isProduction
                ? await AuthHeaderBuilder.build()
                : {
                    'Content-Type': 'application/json',
                    'Authorization': 'Bearer $token',
                  },
            body: json.encode(requestBody),
          )
          .timeout(const Duration(seconds: 30));

      AppLogger.api(
          'Product image upload response status: ${response.statusCode}');

      await scope.assertCurrent();
      return _uploadResponse(response);
    } on StateError catch (e) {
      return _failure(e.message.toString());
    } on TimeoutException {
      return _failure('استغرق رفع الصورة وقتًا طويلًا. أعد المحاولة.');
    } on http.ClientException {
      return _failure('تعذّر الاتصال أثناء رفع الصورة. تحقق من الإنترنت.');
    } catch (e) {
      AppLogger.error('Error uploading product image from bytes: $e');
      return _failure(e.toString() == 'Exception: Missing authentication token'
          ? _sessionError
          : uploadError);
    }
  }

  /// Delete uploaded image
  static Future<Map<String, dynamic>> deleteProductImage(
      String imageUrl) async {
    try {
      final token = await AppAuthService.getAccessToken();
      if (token == null) {
        return {
          'success': false,
          'message': 'No access token found',
        };
      }

      final response = await http.delete(
        Uri.parse('$baseUrl/upload/product-image'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'imageUrl': imageUrl}),
      );

      if (response.statusCode == 200) {
        return {
          'success': true,
          'message': 'Image deleted successfully',
        };
      } else {
        final errorData = jsonDecode(response.body);
        return {
          'success': false,
          'message': errorData['message'] ?? 'Failed to delete image',
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }
}
