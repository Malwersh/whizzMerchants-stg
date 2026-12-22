import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:jwt_decoder/jwt_decoder.dart';
import 'app_auth_service.dart';
import 'person_onboarding_service.dart';
import 'token_refresh_service.dart';
import '../config/app_config.dart';
import '../models/order.dart';
import 'branch_device_service.dart';
import 'order_returns_service.dart';

/// In-memory employee transport. Never supplies owner credentials or shared caches.
class BranchEmployeeAccess {
  final BranchDeviceService api;
  final String token, session, businessId;
  final Map<String, dynamic> profile;
  final bool storeOnly;
  final int ordersRefreshRevision;
  final Future<void> Function() lock;
  BranchEmployeeAccess(
      {required this.api,
      required this.token,
      required this.session,
      required this.businessId,
      required this.profile,
      required this.lock,
      this.storeOnly = false,
      this.ordersRefreshRevision = 0});
  bool get isAdministration => false;
  bool get canUploadProductImage => true;
  bool get canEditProductOptions => true;
  bool get canOrders => profile['staff']?['permissionSchema'] == 2
      ? capabilities['readOrders'] == true
      : ['MANAGER', 'RECEPTION'].contains(profile['staff']?['role']);
  Map<String, dynamic> get capabilities =>
      Map<String, dynamic>.from(profile['capabilities'] ?? {});
  bool get canHandover =>
      storeOnly &&
      canOrders &&
      (profile['staff']?['permissions'] as List? ?? [])
          .contains('orders.handover');

  bool hasStorePermission(String permission) =>
      storeOnly &&
      canOrders &&
      (profile['staff']?['permissions'] as List? ?? []).contains(permission);

  OrderReturnsService exceptionService() => OrderReturnsService(
        deviceCall: (operation, body) {
          if (!storeOnly || body['branchId'] != businessId) {
            throw BranchDeviceException('PERMISSION_REQUIRED');
          }
          return api.call(
              token,
              {
                'action': 'order_exception',
                'operation': operation,
                'body': body,
              },
              session: session);
        },
      );

  Future<void> confirmHandover(Order order, String requestId) async {
    if (!canHandover ||
        order.businessId != businessId ||
        order.financialAssignment == null) {
      throw BranchDeviceException('PERMISSION_REQUIRED');
    }
    await api.call(
        token,
        {
          'action': 'confirm_order_handover',
          'orderId': order.id,
          'offerId': order.financialAssignment!['offerId'],
          'attempt': order.financialAssignment!['attempt'],
          'idempotencyKey': requestId,
        },
        session: session);
  }

  bool get canPrintOrders => canOrders && capabilities['printOrders'] == true;

  Future<void> verifyPrintAccess(Order order) async {
    if (!canPrintOrders || order.businessId != businessId) {
      throw BranchDeviceException('PERMISSION_REQUIRED');
    }
    final result = await api.call(
        token,
        {
          'action': 'verify_order_print',
          'orderId': order.id,
          if (order.status == OrderStatus.cancelled) 'cancellation': true,
        },
        session: session);
    if (result['verified'] != true ||
        result['businessId'] != businessId ||
        result['orderId'] != order.id) {
      throw BranchDeviceException('PERMISSION_REQUIRED');
    }
  }

  bool get canAccessManagerSettings =>
      !storeOnly &&
      AppConfig.isStaging &&
      profile['staff']?['role'] == 'BRANCH_MANAGER' &&
      capabilities['editStatus'] == true;

  Future<Map<String, dynamic>> managerSettings(Map<String, dynamic> body) =>
      api.call(token, body, session: session);

  bool get canReadMenu =>
      (capabilities['readMenu'] ?? capabilities['editMenu']) == true;
  bool get canEditProductInfo =>
      !storeOnly &&
      (capabilities['editProductInfo'] ?? capabilities['editMenu']) == true;
  bool get canEditProductPrice =>
      !storeOnly &&
      (capabilities['editProductPrice'] ?? capabilities['editMenu']) == true;
  bool get canEditProductAvailability =>
      (capabilities['editProductAvailability'] ?? capabilities['editMenu']) ==
      true;
  bool get canCreateProduct =>
      !storeOnly && capabilities['createProduct'] == true;
  bool get canDeleteProduct =>
      !storeOnly && capabilities['deleteProduct'] == true;
  bool get canEditProduct =>
      canEditProductInfo || canEditProductPrice || canEditProductAvailability;

  Future<Map<String, dynamic>> menuRequest(String path,
      {String? method,
      Map<String, dynamic>? body,
      Map<String, String> query = const {}}) {
    final route = Uri(path: path, queryParameters: {
      if (AppConfig.isProduction && body == null && !path.contains('/'))
        'businessId': businessId,
      ...query,
    });
    return api.operation(
      token,
      route.query.isEmpty ? route.path : route.toString(),
      session: session,
      method: method,
      body: body == null ? null : {...body, 'businessId': businessId},
    );
  }

  bool canUpdate(OrderStatus status) {
    if (profile['staff']?['permissionSchema'] != 2) return true;
    final permission = {
      OrderStatus.confirmed: 'orders.accept',
      OrderStatus.cancelled: 'orders.reject',
      OrderStatus.preparing: 'orders.prepare',
      OrderStatus.ready: 'orders.ready',
      OrderStatus.readyForPickup: 'orders.ready'
    }[status];
    return permission != null &&
        (profile['staff']?['permissions'] as List? ?? []).contains(permission);
  }

  Future<List<Order>> orders() async => (await orderPage()).orders;

  Future<({List<Order> orders, int? nextOffset})> orderPage({
    String? status,
    int? offset,
  }) async {
    final route = Uri(path: 'merchant/orders/$businessId', queryParameters: {
      if (status != null) 'status': status,
      if (offset != null) 'offset': '$offset',
    });
    Future<Map<String, dynamic>> fetchPage() => api.operation(token,
        route.hasQuery && route.query.isEmpty ? route.path : route.toString(),
        session: session);
    Map<String, dynamic> r;
    try {
      r = await fetchPage();
    } on BranchDeviceException catch (error) {
      if (error.code != 'VERSION_OR_STATE_CONFLICT') rethrow;
      // Renewing the operator session can change its version while this read
      // is being authorized. Retry the same read with fresh server checks.
      r = await fetchPage();
    }
    final orders = (r['orders'] as List? ?? [])
        .where((v) => v['businessId'] == null || v['businessId'] == businessId)
        .map((v) => Order.fromJson(
            {...Map<String, dynamic>.from(v), 'businessId': businessId}))
        .toList();
    return (orders: orders, nextOffset: r['nextOffset'] as int?);
  }

  Future<void> update(String id, OrderStatus status,
      {String? reason, int preparationMinutes = 20}) async {
    if (!canUpdate(status)) throw BranchDeviceException('PERMISSION_REQUIRED');
    final action = status == OrderStatus.confirmed
        ? 'confirm'
        : status == OrderStatus.cancelled
            ? 'reject'
            : 'status';
    final value = status == OrderStatus.preparing
        ? 'preparing'
        : [OrderStatus.ready, OrderStatus.readyForPickup].contains(status)
            ? 'ready'
            : null;
    if (action == 'status' && value == null)
      throw BranchDeviceException('PERMISSION_REQUIRED');
    await api.operation(token, 'merchant/order/$id/$action',
        session: session,
        body: {
          'businessId': businessId,
          if (action == 'confirm')
            'estimatedPreparationTime': preparationMinutes,
          if (action == 'reject') 'reason': reason ?? 'رفض موظف الفرع',
          if (value != null) 'status': value,
        });
  }
}

/// Uses the personal Cognito identity against the existing branch endpoints.
class BranchAdministrativeAccess extends BranchEmployeeAccess {
  final String subjectId;
  final Set<String> grants;
  final bool manager;
  final int _identityRevision = AppAuthService.personalAuthRevision;
  final PersonOnboardingService onboarding;

  BranchAdministrativeAccess({
    required String businessId,
    required this.subjectId,
    required List<dynamic> permissions,
    required this.manager,
    required String role,
    required this.onboarding,
    required Future<void> Function() leave,
  })  : grants = Set<String>.unmodifiable(permissions.cast<String>()),
        super(
            api: BranchDeviceService(client: onboarding.client),
            token: '',
            session: '',
            businessId: businessId,
            profile: {
              'staff': {'role': role, 'permissionSchema': 2}
            },
            lock: leave);

  @override
  bool get isAdministration => true;
  bool allows(String permission) => grants.contains(permission);

  @override
  Map<String, dynamic> get capabilities => {
        'readOrders': manager && allows('orders.read'),
        'readMenu': manager && allows('menu.read'),
        'editProductInfo': allows('menu.edit'),
        'editProductPrice': allows('menu.price.write'),
        'createProduct': allows('menu.create'),
        'deleteProduct': allows('menu.delete'),
        'readHours': allows('hours.read'),
        'editHours': allows('hours.write'),
        'readDiscounts': allows('discounts.read'),
        'createDiscounts': allows('discounts.create'),
        'editDiscounts': allows('discounts.edit'),
        'activateDiscounts': allows('discounts.activate'),
        'deleteDiscounts': allows('discounts.delete'),
        'readSalesReports': allows('reports.sales.read'),
      };

  @override
  bool get canAccessManagerSettings =>
      manager &&
      profile['staff']['role'] == 'BRANCH_MANAGER' &&
      allows('branch.status.write');

  @override
  bool get canUploadProductImage => allows('menu.images.write');

  @override
  bool get canEditProductOptions => allows('menu.options.write');

  @override
  bool canUpdate(OrderStatus status) => false;

  Future<String> verifiedPersonalToken() async {
    final token = await TokenRefreshService.getValidUserAccessToken();
    if (token == null ||
        AppAuthService.personalAuthRevision != _identityRevision ||
        JwtDecoder.decode(token)['sub'] != subjectId) {
      throw BranchDeviceException('SESSION_REVOKED');
    }
    return token;
  }

  @override
  Future<Map<String, dynamic>> managerSettings(
      Map<String, dynamic> body) async {
    await verifiedPersonalToken();
    final result = await onboarding.call('branch-staff', body: {
      'action': 'administrative-operation',
      'businessId': businessId,
      'operation': body,
    });
    await verifiedPersonalToken();
    return result;
  }

  @override
  Future<Map<String, dynamic>> menuRequest(String path,
      {String? method,
      Map<String, dynamic>? body,
      Map<String, String> query = const {}}) async {
    final token = await verifiedPersonalToken();
    final uri =
        Uri.parse('${AppConfig.baseUrl}/$path').replace(queryParameters: {
      ...query,
      'businessId': businessId,
      'administration': 'true',
    });
    final request = http.Request(method ?? (body == null ? 'GET' : 'PUT'), uri)
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token'
      });
    if (body != null)
      request.body = jsonEncode({...body, 'businessId': businessId});
    final response = await api.client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
    await verifiedPersonalToken();
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BranchDeviceException(
          data['code']?.toString() ?? 'PERMISSION_REQUIRED');
    }
    return data;
  }

  @override
  Future<({List<Order> orders, int? nextOffset})> orderPage({
    String? status,
    int? offset,
  }) async {
    final data = await menuRequest('merchant/orders/$businessId', query: {
      if (status != null) 'status': status,
      if (offset != null) 'offset': '$offset',
    });
    return (
      orders: (data['orders'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .where((row) => row['businessId'] == businessId)
          .map(Order.fromJson)
          .toList(),
      nextOffset: data['nextOffset'] as int?
    );
  }
}
