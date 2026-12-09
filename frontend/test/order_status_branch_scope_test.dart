import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/config/app_config.dart';
import '../lib/config/merchant_auth_routes.dart';
import '../lib/services/order_service.dart';
import '../lib/core/exceptions/auth_exceptions.dart';

void main() {
  test('focused cancelled order uses the branch archive after active lookup',
      () async {
    final statuses = <String?>[];
    final service = OrderService(
      tokenProvider: () async => 'test-token',
      orderTokenProvider: () async => 'test-token',
    );
    await http.runWithClient(() async {
      final orders = await service.getFocusedMerchantOrders('branch-a', 'o1');
      expect(orders.map((order) => order.id), ['o1']);
    }, () => MockClient((request) async {
      final status = request.url.queryParameters['status'];
      statuses.add(status);
      expect(request.url.path, endsWith('/merchant/orders/branch-a'));
      return http.Response(jsonEncode({
        'orders': [
          {'orderId': 'o1', 'businessId': status == null ? 'other-branch' : 'branch-a',
           'items': [], 'status': 'cancelled'},
        ],
      }), 200);
    }));
    expect(statuses, [null, 'cancelled']);
  });

  test('preparation and ready updates carry the selected branch', () async {
    final requests = <http.Request>[];
    final service = OrderService(
      tokenProvider: () async => 'test-access-token',
      orderTokenProvider: () async => 'test-id-token',
    );
    await http.runWithClient(() async {
      for (final branch in ['first', 'second']) {
        for (final status in ['preparing', 'readyForPickup']) {
          await service.updateMerchantOrderStatus('order', status,
              businessId: branch);
        }
      }
    },
        () => MockClient((r) async {
              requests.add(r);
              return http.Response('{}', 200);
            }));
    final expectedBase = AppConfig.isProduction
        ? MerchantAuthRoutes.merchantOrdersBase
        : AppConfig.baseUrl;
    for (final request in requests) {
      expect(
          request.url.toString(), '$expectedBase/merchant/order/order/status');
      expect(
          request.headers['authorization'],
          AppConfig.isProduction
              ? 'Bearer test-id-token'
              : 'Bearer test-access-token');
    }
    expect(requests.map((r) => jsonDecode(r.body)), [
      {'status': 'preparing', 'businessId': 'first'},
      {'status': 'ready_for_pickup', 'businessId': 'first'},
      {'status': 'preparing', 'businessId': 'second'},
      {'status': 'ready_for_pickup', 'businessId': 'second'},
    ]);
  });
  test('missing branch fails before authentication or network', () async {
    final service =
        OrderService(tokenProvider: () async => throw StateError('unexpected'));
    await expectLater(
        service.updateMerchantOrderStatus('order', 'preparing', businessId: ''),
        throwsArgumentError);
  });
  test('permission denial is not reported as expired authentication', () async {
    final service = OrderService(
      tokenProvider: () async => 'test-access-token',
      orderTokenProvider: () async => 'test-id-token',
    );
    for (final code in [401, 403]) {
      await http.runWithClient(() async {
        await expectLater(
            service.updateMerchantOrderStatus('order', 'preparing',
                businessId: 'branch'),
            throwsA(code == 401
                ? isA<AuthTokenExpiredException>()
                : predicate((e) =>
                    e is Exception &&
                    e is! AuthTokenExpiredException &&
                    e.toString().contains('صلاحية'))));
      }, () => MockClient((_) async => http.Response('{}', code)));
    }
  });
}
