import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../config/merchant_auth_routes.dart';
import 'token_refresh_service.dart';

class OrderReturnsService {
  final Future<Map<String, dynamic>> Function(
      String operation, Map<String, dynamic> body)? deviceCall;
  final http.Client client;
  final Future<String?> Function() token;
  OrderReturnsService(
      {http.Client? client, Future<String?> Function()? token, this.deviceCall})
      : client = client ?? http.Client(),
        token = token ?? TokenRefreshService.getValidUserAccessToken;
  Future<Map<String, dynamic>> postDelivery({
    required String branchId,
    String? orderId,
    String? after,
    Map<String, dynamic>? receipt,
  }) async {
    final invoke = deviceCall;
    if (invoke == null ||
        (receipt != null && orderId == null) ||
        (after != null && orderId != null)) {
      throw StateError('PERMISSION_REQUIRED');
    }
    final operation = orderId == null
        ? 'list_post_delivery_returns'
        : receipt == null
            ? 'read_post_delivery_return'
            : 'record_post_delivery_receipt';
    final result = await invoke(operation, {
      ...?receipt,
      'branchId': branchId,
      if (orderId != null) 'orderId': orderId,
      if (after != null) 'after': after,
    });
    if (result['success'] != true ||
        (orderId != null && result['orderId'] != orderId)) {
      throw StateError('POST_DELIVERY_RETURN_UNAVAILABLE');
    }
    return result;
  }

  Future<Map<String, dynamic>> call(Map<String, dynamic> selectors,
      {Map<String, dynamic>? receipt, bool cancel = false}) async {
    if (deviceCall != null) {
      final fields = {...selectors, ...?receipt};
      final branch = fields.remove('businessId');
      final String operation;
      if (cancel && fields.remove('merchantCancellation') == true) {
        operation = 'merchant_cancel_before_pickup';
      } else if (cancel) {
        operation = receipt == null
            ? 'read_merchant_cancellation'
            : fields.containsKey('requestId')
                ? fields.containsKey('goodsRetainedByBranch')
                    ? 'record_merchant_cancellation_retention'
                    : 'confirm_customer_cancellation'
                : 'cancel_before_pickup';
      } else if (receipt == null) {
        operation = 'read_return';
      } else if (fields.containsKey('custodyAction')) {
        final custodyAction = fields.remove('custodyAction');
        switch (custodyAction) {
          case 'READ_RETURN_CONTINUATION':
            operation = 'read_return_continuation';
          case 'RECEIVE_RETURN_REMAINDER':
            operation = 'receive_return_remainder';
          default:
            throw Exception('PERMISSION_REQUIRED');
        }
        final attempt = fields.remove('attempt');
        fields.remove('offerId');
        if (fields['caseKey'] != 'RETURN#$attempt') {
          throw Exception('PERMISSION_REQUIRED');
        }
      } else if (receipt.containsKey('branchCanReceive')) {
        operation = 'consent_return';
      } else if (receipt.containsKey('allItemsReceived')) {
        operation = 'confirm_return';
      } else {
        throw Exception('PERMISSION_REQUIRED');
      }
      final result =
          await deviceCall!(operation, {...fields, 'branchId': branch});
      if (result['success'] != true ||
          result['orderId'] != selectors['orderId']) {
        throw Exception('لم يؤكد الخادم العملية');
      }
      return result;
    }
    final credential = await token();
    if (credential == null || credential.isEmpty) {
      throw Exception('أعد تسجيل الدخول');
    }
    final uri = MerchantAuthRoutes.resolve(
      environment: AppConfig.environment,
      baseUrl: AppConfig.baseUrl,
      path: cancel ? 'order-cancellation' : 'order-returns',
    );
    final headers = {
      'Authorization': 'Bearer $credential',
      'Content-Type': 'application/json'
    };
    final response = receipt == null
        ? await client
            .get(
                uri.replace(
                    queryParameters:
                        selectors.map((k, v) => MapEntry(k, '$v'))),
                headers: headers)
            .timeout(const Duration(seconds: 20))
        : await client
            .post(uri,
                headers: headers, body: jsonEncode({...selectors, ...receipt}))
            .timeout(const Duration(seconds: 20));
    if (await token() != credential) {
      throw Exception('تغيرت الجلسة؛ أعد فتح الصفحة');
    }
    if (response.statusCode != 200) {
      final error = jsonDecode(response.body);
      throw Exception(error is Map
          ? error['code'] ?? error['error'] ?? 'RETURN_CONTINUATION_UNAVAILABLE'
          : 'RETURN_CONTINUATION_UNAVAILABLE');
    }
    final value = jsonDecode(response.body);
    if (value is! Map<String, dynamic> ||
        value['success'] != true ||
        value['orderId'] != selectors['orderId']) {
      throw Exception('لم يؤكد الخادم العملية');
    }
    return value;
  }
}
