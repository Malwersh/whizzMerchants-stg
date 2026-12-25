import 'dart:convert';
import 'package:http/http.dart' as http;
import '../core/utils/app_logger.dart';
import '../models/order.dart';
import 'package:whizz_merchants/config/app_config.dart';
import '../config/merchant_auth_routes.dart';
import 'app_auth_service.dart';
import '../core/exceptions/auth_exceptions.dart';
import 'token_refresh_service.dart'; // added

class MerchantAnalytics {
  const MerchantAnalytics({
    required this.orderCount,
    required this.orderingCustomerCount,
    required this.orderValueIqd,
    required this.favoriteCustomerCount,
  });

  final int orderCount;
  final int orderingCustomerCount;
  final num orderValueIqd;
  final int favoriteCustomerCount;

  factory MerchantAnalytics.fromJson(Map<String, dynamic> json) {
    return MerchantAnalytics(
      orderCount: json['orderCount'] as int,
      orderingCustomerCount: json['orderingCustomerCount'] as int,
      orderValueIqd: json['orderValueIqd'] as num,
      favoriteCustomerCount: json['favoriteCustomerCount'] as int,
    );
  }
}

class OrderService {
  final String baseUrl = AppConfig.baseUrl;
  String get _ordersBase =>
      AppConfig.isProduction ? MerchantAuthRoutes.merchantOrdersBase : baseUrl;
  final Future<String?> Function() _tokenProvider;
  final Future<String?> Function() _orderTokenProvider;

  OrderService({
    Future<String?> Function()? tokenProvider,
    Future<String?> Function()? orderTokenProvider,
  })  : _tokenProvider = tokenProvider ?? AppAuthService.getAccessToken,
        _orderTokenProvider =
            orderTokenProvider ?? TokenRefreshService.getValidIdToken;

  Future<String?> _getToken({bool orderApi = false}) async {
    try {
      final token = await (AppConfig.isProduction && orderApi
          ? _orderTokenProvider()
          : _tokenProvider());
      if (token == null || token.isEmpty) return null;
      return token;
    } catch (_) {
      return null;
    }
  }

  Future<MerchantAnalytics> getMerchantAnalytics(
    String businessId, {
    required DateTime from,
    required DateTime to,
  }) async {
    final uri = Uri.parse(
      '$_ordersBase/merchant/orders/${Uri.encodeComponent(businessId)}',
    ).replace(queryParameters: {
      'view': 'analytics',
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
    });
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await _getToken(orderApi: true);
      if (token == null) throw AuthTokenExpiredException('Auth token missing');
      final response = await http.get(uri, headers: {
        'Authorization': 'Bearer $token'
      }).timeout(const Duration(seconds: 18));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (data['success'] == true && data['analytics'] is Map) {
          return MerchantAnalytics.fromJson(
            data['analytics'] as Map<String, dynamic>,
          );
        }
      }
      if (response.statusCode == 401 && attempt == 0) {
        await TokenRefreshService.refreshTokens();
        continue;
      }
      throw ServerException('Merchant analytics: ${response.statusCode}');
    }
    throw AuthTokenExpiredException('Could not refresh merchant session');
  }

  Future<Map<String, dynamic>> getOfferAnalytics(
    String businessId,
    String offerId, {
    required DateTime from,
    required DateTime to,
    String? orderDay,
  }) async {
    final uri = Uri.parse(
      '$_ordersBase/merchant/orders/${Uri.encodeComponent(businessId)}',
    ).replace(queryParameters: {
      'administration': 'true',
      'view': 'analytics',
      'offerId': offerId,
      if (orderDay != null) 'orderDay': orderDay,
      'businessId': businessId,
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
    });
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await _getToken(orderApi: true);
      if (token == null) throw AuthTokenExpiredException('Auth token missing');
      final response = await http.get(uri, headers: {
        'Authorization': 'Bearer $token',
      }).timeout(const Duration(seconds: 18));
      if (response.statusCode == 401 && attempt == 0) {
        await TokenRefreshService.refreshTokens();
        continue;
      }
      if (response.statusCode == 422) {
        throw StateError('الفترة تحتوي على طلبات كثيرة. اختر فترة أقصر.');
      }
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (data['offerAnalytics'] is Map<String, dynamic>) {
          return data['offerAnalytics'] as Map<String, dynamic>;
        }
      }
      throw StateError('تعذر تحميل نتائج العرض.');
    }
    throw AuthTokenExpiredException('Could not refresh merchant session');
  }

  Future<List<Order>> getMerchantOrders(String? businessId,
          {String? status}) async =>
      (await getMerchantOrdersPage(businessId, status: status)).orders;

  static const activeMonitorOverview = 'monitor-active';

  Future<({List<Order> orders, int? nextOffset})> getMerchantOrdersPage(
    String? businessId, {
    String? status,
    int? offset,
    bool reportFailure = false,
    bool administration = false,
  }) async {
    AppLogger.api('OrderService.getMerchantOrders called');

    AppLogger.api('businessId: $businessId');

    AppLogger.api('status filter: $status');

    final activeOverview = administration && status == activeMonitorOverview;
    int attempt = 0;
    final maxAttempts = activeOverview ? 1 : 2;
    while (true) {
      attempt++;
      try {
        final token = await _getToken(orderApi: true);
        if (token == null) {
          AppLogger.error('Token not found - throwing auth exception');
          throw AuthTokenExpiredException('Auth token missing');
        }

        if (businessId == null || businessId.isEmpty) {
          AppLogger.error('Business ID not provided - throwing exception');

          throw Exception('Business ID not provided');
        }

        final uri = Uri.parse(
          '$_ordersBase/merchant/orders/${Uri.encodeComponent(businessId)}',
        ).replace(queryParameters: {
          if (administration) ...{
            'administration': 'true',
            'businessId': businessId,
          },
          if (activeOverview)
            'view': activeMonitorOverview
          else if (status != null && status.isNotEmpty)
            'status': status,
          if (offset != null) 'offset': '$offset',
        });

        AppLogger.debug('🔗 DEBUG: Base URL: $baseUrl');

        AppLogger.debug('📡 DEBUG: Making HTTP GET request...');

        final request = http.get(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
        );
        final response = await (activeOverview
            ? request.timeout(const Duration(seconds: 15))
            : request);

        // Authorization / auth-related status checks
        if (response.statusCode == 401 || response.statusCode == 403) {
          if (administration)
            throw AuthTokenExpiredException('Order access denied');
          if (attempt == 1) {
            // Try refresh then retry once
            await TokenRefreshService.refreshTokens();
            continue; // retry
          }
          AppLogger.warning(
              '[OrderService] Auth error - user needs to re-login (wizzuser approach)');
          if (reportFailure) throw ServerException('تعذّر تحميل الطلبات');
          return (orders: <Order>[], nextOffset: null);
        }

        if (response.statusCode >= 500 && response.statusCode <= 599) {
          AppLogger.error(
              'Server error ${response.statusCode} while loading orders');
          if (attempt < maxAttempts) {
            await Future.delayed(const Duration(milliseconds: 400));
            continue; // retry once
          }
          throw ServerException(
              'Server error ${response.statusCode} while loading orders');
        }

        AppLogger.debug('Response status: ${response.statusCode}');

        AppLogger.debug('Response headers: ${response.headers}');

        if (response.statusCode == 200) {
          AppLogger.success('Successful response, parsing JSON...');

          final data = jsonDecode(response.body);
          AppLogger.debug('📄 DEBUG: Response data keys: ${data.keys}');

          AppLogger.debug('📄 DEBUG: Response success: ${data['success']}');

          AppLogger.debug('📄 DEBUG: Response count: ${data['count']}');

          final List<dynamic> ordersJson = data['orders'];
          AppLogger.info('Orders JSON array length: ${ordersJson.length}');

          // Log sample orders for verification
          for (int i = 0; i < ordersJson.length && i < 3; i++) {
            final orderJson = ordersJson[i];
            AppLogger.debug(
                'Order ${i + 1} JSON keys: ${orderJson.keys.join(', ')}');

            AppLogger.debug(
                'Order ${i + 1} - id: ${orderJson['id']}, orderId: ${orderJson['orderId']}, status: ${orderJson['status']}');

            AppLogger.debug('Order ${i + 1} - Full JSON: $orderJson');
          }

          AppLogger.info('Converting JSON to Order objects...');

          final orders =
              ordersJson.map((json) => Order.fromJson(json)).toList();
          AppLogger.success('Successfully converted ${orders.length} orders');

          if (activeOverview && data['view'] != activeMonitorOverview) {
            // During rollout, an older server ignores the view parameter.
            final reassigning = await getMerchantOrdersPage(
              businessId,
              status: 'reassigning',
              reportFailure: true,
              administration: true,
            ).timeout(const Duration(seconds: 10));
            return (
              orders: [...orders, ...reassigning.orders],
              nextOffset: data['nextOffset'] as int?
            );
          }
          return (orders: orders, nextOffset: data['nextOffset'] as int?);
        } else if (response.statusCode >= 500 && response.statusCode <= 599) {
          AppLogger.error(
            'Server error ${response.statusCode} while loading orders',
          );
          throw ServerException(
            'Server error ${response.statusCode} while loading orders',
          );
        } else {
          AppLogger.error('Unexpected error status: ${response.statusCode}');
          throw Exception(
              'Failed to load orders - HTTP ${response.statusCode}: ${response.body}');
        }
      } catch (e) {
        AppLogger.error('HTTP request failed: $e');

        AppLogger.error('Error type: ${e.runtimeType}');

        if (attempt >= maxAttempts) {
          if (reportFailure || AppConfig.isProduction) rethrow;
          AppLogger.warning(
              '[OrderService] Max attempts reached, returning empty list (wizzuser approach)');
          return (orders: <Order>[], nextOffset: null);
        }
        // For network errors we can break early
        if (e is AuthTokenExpiredException) {
          await TokenRefreshService.refreshTokens();
          continue; // retry
        } else {
          await Future.delayed(const Duration(milliseconds: 300));
          continue;
        }
      }
    }
  }

  Future<void> acceptMerchantOrder(String orderId,
      {int preparationMinutes = 20, String? businessId}) async {
    final token = await _getToken(orderApi: true);
    if (token == null) {
      throw AuthTokenExpiredException('Auth token missing');
    }

    final response = await http.put(
      Uri.parse('$_ordersBase/merchant/order/$orderId/confirm'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'estimatedPreparationTime': preparationMinutes,
        if (businessId != null) 'businessId': businessId
      }),
    );

    if (response.statusCode == 401 || response.statusCode == 403) {
      AppLogger.warning(
          '[OrderService] Auth error confirming order - user needs to re-login (wizzuser approach)');
      throw Exception('Authentication required - please re-login');
    }
    if (response.statusCode != 200) {
      if (AppConfig.isProduction) {
        final error = jsonDecode(response.body) as Map<String, dynamic>;
        throw Exception(error['message'] ?? 'تعذر قبول الطلب.');
      }
      throw Exception('Failed to confirm order');
    }
  }

  Future<void> rejectMerchantOrder(String orderId, String businessId,
      {String? reason}) async {
    final token = await _getToken(orderApi: true);
    if (token == null) {
      throw AuthTokenExpiredException('Auth token missing');
    }

    final response = await http.put(
      Uri.parse('$_ordersBase/merchant/order/$orderId/reject'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json'
      },
      body: jsonEncode({
        'businessId': businessId,
        'reason': reason ?? 'تم رفض الطلب من المطعم'
      }),
    );

    AppLogger.debug('Response status: ${response.statusCode}');
    AppLogger.debug('Response body: ${response.body}');

    if (response.statusCode == 401 || response.statusCode == 403) {
      AppLogger.warning(
          '[OrderService] Auth error rejecting order - user needs to re-login');
      throw Exception('Authentication required - please re-login');
    }
    if (response.statusCode != 200) {
      final errorData = jsonDecode(response.body);
      final errorMessage = errorData['message'] ?? 'Failed to reject order';
      AppLogger.error('❌ Failed to reject order: $errorMessage');
      throw Exception(errorMessage);
    }

    final data = jsonDecode(response.body);
    AppLogger.success('✅ Order rejected successfully: ${data['message']}');
  }

  Future<void> expireMerchantOrder(String orderId, {String? reason}) async {
    final token = await _getToken();
    if (token == null) {
      throw AuthTokenExpiredException('Auth token missing');
    }

    final response = await http.put(
      Uri.parse('$baseUrl/merchant/order/$orderId/status'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'status': 'expired',
        'notes': reason ?? 'Order expired due to timeout'
      }),
    );

    if (response.statusCode == 401 || response.statusCode == 403) {
      AppLogger.warning(
          '[OrderService] Auth error expiring order - user needs to re-login (wizzuser approach)');
      throw Exception('Authentication required - please re-login');
    }
    if (response.statusCode != 200) {
      throw Exception('Failed to expire order');
    }
  }

  Future<void> updateMerchantOrderStatus(String orderId, String status,
      {required String businessId}) async {
    if (businessId.trim().isEmpty) {
      throw ArgumentError.value(businessId, 'businessId', 'Branch is required');
    }
    final backendStatus = _convertStatusToBackend(status);
    final useOrderApi = AppConfig.isProduction &&
        (backendStatus == 'preparing' || backendStatus == 'ready_for_pickup');
    final token = await _getToken(orderApi: useOrderApi);
    if (token == null) {
      throw AuthTokenExpiredException('Auth token missing');
    }
    final endpoint = useOrderApi ? _ordersBase : baseUrl;
    final response = await http.put(
      Uri.parse('$endpoint/merchant/order/$orderId/status'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'status': backendStatus, 'businessId': businessId}),
    );

    if (response.statusCode == 401) {
      throw AuthTokenExpiredException('يرجى تسجيل الدخول مجددًا');
    }
    if (response.statusCode == 403) {
      throw Exception(
          'لا تملك صلاحية تحديث الطلب في هذا الفرع. حدّث قائمة أفرعك.');
    }
    if (response.statusCode != 200) {
      throw Exception('Failed to update order status');
    }
  }

  String _convertStatusToBackend(String status) {
    switch (status.toLowerCase()) {
      case 'pending':
        return 'pending';
      case 'confirmed':
        return 'confirmed';
      case 'preparing':
        return 'preparing';
      case 'ready':
        return 'ready'; // backward compatibility
      case 'readyforpickup': // ✅ الحالة الجديدة من enum
        return 'ready_for_pickup'; // ✅ Backend format
      case 'ontheway':
      case 'on_the_way':
        return 'on_the_way';
      case 'delivered':
        return 'delivered';
      case 'completed':
        return 'completed';
      case 'cancelled':
        return 'rejected'; // Backend expects 'rejected' for cancelled orders
      case 'canceled_by_user':
        return 'canceled_by_user';
      case 'canceled_by_store':
        return 'canceled_by_store';
      case 'canceled_by_system':
        return 'canceled_by_system';
      case 'returned':
        return 'returned';
      case 'expired':
        return 'expired';
      default:
        return status;
    }
  }

  // Cancellation methods
  Future<void> cancelOrderByUser(String orderId, {String? reason}) async {
    final token = await _getToken();
    if (token == null) {
      throw AuthTokenExpiredException('Auth token missing');
    }

    final response = await http.put(
      Uri.parse('$baseUrl/merchant/order/$orderId/cancel-by-user'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: json.encode({
        'reason': reason ?? 'Customer cancellation',
      }),
    );

    if (response.statusCode == 401 || response.statusCode == 403) {
      AppLogger.warning(
          '[OrderService] Auth error cancel by user - user needs to re-login (wizzuser approach)');
      throw Exception('Authentication required - please re-login');
    }
    if (response.statusCode != 200) {
      throw Exception('Failed to cancel order by user');
    }
  }

  Future<void> cancelOrderByStore(String orderId, {String? reason}) async {
    final token = await _getToken();
    if (token == null) {
      throw AuthTokenExpiredException('Auth token missing');
    }

    final response = await http.put(
      Uri.parse('$baseUrl/merchant/order/$orderId/cancel-by-store'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: json.encode({
        'reason': reason ?? 'Store cancellation',
      }),
    );

    if (response.statusCode == 401 || response.statusCode == 403) {
      AppLogger.warning(
          '[OrderService] Auth error cancel by store - user needs to re-login (wizzuser approach)');
      throw Exception('Authentication required - please re-login');
    }
    if (response.statusCode != 200) {
      throw Exception('Failed to cancel order by store');
    }
  }

  Future<void> cancelOrderBySystem(String orderId, {String? reason}) async {
    final token = await _getToken();
    if (token == null) {
      throw AuthTokenExpiredException('Auth token missing');
    }

    final response = await http.put(
      Uri.parse('$baseUrl/merchant/order/$orderId/cancel-by-system'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: json.encode({
        'reason': reason ?? 'System timeout',
      }),
    );

    if (response.statusCode == 401 || response.statusCode == 403) {
      AppLogger.warning(
          '[OrderService] Auth error cancel by system - user needs to re-login (wizzuser approach)');
      throw Exception('Authentication required - please re-login');
    }
    if (response.statusCode != 200) {
      throw Exception('Failed to cancel order by system');
    }
  }
}
