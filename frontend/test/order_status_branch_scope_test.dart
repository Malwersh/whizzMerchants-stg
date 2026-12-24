import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/config/app_config.dart';
import '../lib/config/merchant_auth_routes.dart';
import '../lib/services/order_service.dart';
import '../lib/core/exceptions/auth_exceptions.dart';

void main() {
  test('active monitoring uses one request on the updated server', () async {
    final service = OrderService(
      tokenProvider: () async => 'test-access',
      orderTokenProvider: () async => 'test-id',
    );
    var requests = 0;
    await http.runWithClient(() async {
      final page = await service.getMerchantOrdersPage(
        'branch',
        status: OrderService.activeMonitorOverview,
        reportFailure: true,
        administration: true,
      );
      expect(page.orders.single.status.name, 'reassigning');
      expect(page.nextOffset, isNull);
    }, () => MockClient((request) async {
      requests++;
      expect(request.url.queryParameters, {
        'businessId': 'branch',
        'administration': 'true',
        'view': 'monitor-active',
      });
      return http.Response(
        '{"view":"monitor-active","orders":[{"orderId":"o","businessId":"branch","status":"reassigning"}]}',
        200,
      );
    }));
    expect(requests, 1);
  });

  test('active monitoring retains the older server reassigning fallback',
      () async {
    final service = OrderService(
      tokenProvider: () async => 'test-access',
      orderTokenProvider: () async => 'test-id',
    );
    final queries = <Map<String, String>>[];
    await http.runWithClient(() async {
      final page = await service.getMerchantOrdersPage(
        'branch',
        status: OrderService.activeMonitorOverview,
        reportFailure: true,
        administration: true,
      );
      expect(page.orders, isEmpty);
    }, () => MockClient((request) async {
      queries.add(request.url.queryParameters);
      return http.Response('{"orders":[]}', 200);
    }));
    expect(queries, [
      {
        'businessId': 'branch',
        'administration': 'true',
        'view': 'monitor-active',
      },
      {
        'businessId': 'branch',
        'administration': 'true',
        'status': 'reassigning',
      },
    ]);
  });

  test('archive sends the selected branch, status and page offset', () async {
    final service = OrderService(
      tokenProvider: () async => 'test-access',
      orderTokenProvider: () async => 'test-id',
    );
    await http.runWithClient(() async {
      final page = await service.getMerchantOrdersPage(
        'archive-branch',
        status: 'returned',
        offset: 50,
        reportFailure: true,
      );
      expect(page.orders, isEmpty);
      expect(page.nextOffset, 100);
    },
        () => MockClient((request) async {
              expect(request.url.pathSegments.last, 'archive-branch');
              expect(request.url.queryParameters,
                  {'status': 'returned', 'offset': '50'});
              return http.Response('{"orders":[],"nextOffset":100}', 200);
            }));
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
