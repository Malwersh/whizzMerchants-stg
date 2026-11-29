import 'merchant_financial_session_state.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'secure_token_storage.dart';
import 'token_refresh_service.dart';
import '../utils/token_validator.dart';
import '../config/app_config.dart';

class WalletTransferException implements Exception {
  final String message;
  final String? code;
  WalletTransferException(this.message, [this.code]);
  @override
  String toString() => message;
}

class WalletTransferService {
  final String businessId;
  WalletTransferService({required this.businessId});
  Future<Map<String, dynamic>> call(String path,
      {Map<String, String>? query, Map<String, dynamic>? body}) async {
    if (!AppConfig.isStaging) {
      throw WalletTransferException(
          'تحويلات المحفظة غير متاحة في هذه البيئة حاليًا.',
          'WALLET_TRANSFERS_UNAVAILABLE');
    }
    var token = await SecureTokenStorage.getAccessToken();
    if (token == null || TokenValidator.isTokenExpired(token)) {
      token = (await TokenRefreshService.refreshTokens())?['accessToken'];
    }
    if (token == null) {
      throw WalletTransferException(
          'يرجى تسجيل الدخول مجددًا', 'REAUTH_REQUIRED');
    }
    final uri = Uri.parse(
            'https://z14s5f8oxh.execute-api.us-east-1.amazonaws.com/staging/wallet/transfers/$path')
        .replace(queryParameters: {...?query, 'businessId': businessId});
    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json'
    };
    final financialAccess =
        MerchantFinancialSessionState.instance.access(businessId);
    if (financialAccess != null) {
      headers['X-Financial-Session'] = jsonEncode(financialAccess);
    }
    final response = await (body == null
            ? http.get(uri, headers: headers)
            : http.post(uri,
                headers: headers,
                body: jsonEncode({...body, 'businessId': businessId})))
        .timeout(const Duration(seconds: 20));
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode >= 400) {
      final error = json['error'];
      final code = error is Map ? error['code'] : json['code'];
      if (code == 'PAYOUT_FINANCIAL_UNLOCK_REQUIRED') {
        MerchantFinancialSessionState.instance.clear();
      }
      throw WalletTransferException(
          (error is Map ? error['message'] : json['message'])?.toString() ??
              'تعذر إكمال العملية',
          error is Map ? error['code']?.toString() : json['code']?.toString());
    }
    return (json['data'] ?? json) as Map<String, dynamic>;
  }
}
