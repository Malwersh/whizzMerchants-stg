import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/screens/merchant_cancellation_screen.dart';
import 'package:whizz_merchants/screens/orders_page.dart';
import 'package:whizz_merchants/services/branch_device_service.dart';
import 'package:whizz_merchants/services/branch_employee_access.dart';
import 'package:whizz_merchants/widgets/order_card.dart';

class _BranchApi extends BranchDeviceService {
  String status = 'pending';
  final actions = <String>[];
  bool delivered = false;
  bool hasCancellationPolicy = false;

  @override
  Future<Map<String, dynamic>> operation(String token, String path,
      {String? session, Map<String, dynamic>? body, String? method}) async {
    expect(token, 'device');
    expect(session, 'operator');
    if (path.startsWith('merchant/orders/branch')) {
      return {
        'orders': [
          {
            'orderId': 'order1',
            'businessId': 'branch',
            'status': status,
            if (hasCancellationPolicy) 'exceptionPolicyVersion': 'v1',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
            if (status == 'arrived_at_store') ...{
              'driverId': 'driver1',
              'financialAssignment': {'offerId': 'offer1', 'attempt': 1},
            },
            if (delivered) 'merchantHandover': {'state': 'HANDED_TO_DRIVER'},
          },
        ]
      };
    }
    final action = path.split('/').last;
    actions.add(action);
    expect(body?['businessId'], 'branch');
    status = switch (action) {
      'confirm' => 'confirmed',
      'status' when body?['status'] == 'preparing' => 'preparing',
      'status' when body?['status'] == 'ready' => 'arrived_at_store',
      _ => throw StateError('Unexpected action $action'),
    };
    return {'success': true};
  }

  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    expect(token, 'device');
    expect(session, 'operator');
    expect(body['action'], 'confirm_order_handover');
    expect(body['orderId'], 'order1');
    expect(body['offerId'], 'offer1');
    expect(body['attempt'], 1);
    expect(body['idempotencyKey'], isNotEmpty);
    actions.add('handover');
    delivered = true;
    return {'success': true};
  }
}

void main() {
  Future<void> open(WidgetTester t, _BranchApi api,
      {required bool grant,
      bool canCancel = false,
      bool focused = true,
      String role = 'BRANCH_MANAGER'}) async {
    SharedPreferences.setMockInitialValues({});
    final access = BranchEmployeeAccess(
      api: api,
      token: 'device',
      session: 'operator',
      businessId: 'branch',
      storeOnly: true,
      lock: () async {},
      profile: {
        'capabilities': {'readOrders': true},
        'staff': {
          'role': role,
          'permissionSchema': 2,
          'permissions': [
            'orders.read',
            'orders.accept',
            'orders.prepare',
            'orders.ready',
            if (grant) 'orders.handover',
            if (canCancel) 'orders.cancel_after_acceptance',
          ],
        },
      },
    );
    await t.pumpWidget(ProviderScope(
        child: MaterialApp(
      locale: const Locale('ar'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: OrdersPage(
              businessId: 'branch',
              focusOrderId: focused ? 'order1' : null,
              employeeAccess: access)),
    )));
    await t.pumpAndSettle();
  }

  testWidgets(
      'Store Mode processes the order and records handover with the same operator session',
      (t) async {
    final api = _BranchApi();
    await open(t, api, grant: true);
    for (final caption in [
      'قبول',
      'قبول الطلب • 20 دقيقة',
      'ابدأ التحضير',
      'الطلب جاهز للاستلام',
      'تم تسليم الطلب للسائق',
      'نعم، سلّمته للسائق'
    ]) {
      final button = find.text(caption);
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
    }
    expect(api.actions, ['confirm', 'status', 'status', 'handover']);
    expect(find.text('✓ أكّد المطعم تسليم الطلب للسائق'), findsOneWidget);
    expect(find.byTooltip('خيارات الطلب'), findsNothing);
  });

  testWidgets('Store Mode denies handover UI for a read-only order grant',
      (t) async {
    final api = _BranchApi()..status = 'arrived_at_store';
    await open(t, api, grant: false);
    expect(find.text('تم تسليم الطلب للسائق'), findsNothing);
    expect(api.actions, isEmpty);
  });

  for (final role in ['BRANCH_MANAGER', 'RECEPTION']) {
    testWidgets('$role can see the cancellation option without executing it',
        (t) async {
      final api = _BranchApi()..status = 'confirmed';
      final focused = role == 'RECEPTION';
      await open(t, api, grant: false, role: role, focused: focused);
      if (!focused) {
        await t.tap(find.text('مؤكد'));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('order1')));
        await t.pumpAndSettle();
      }
      await t.tap(find.byTooltip('خيارات الطلب'));
      await t.pumpAndSettle();
      final option = find.widgetWithText(
          PopupMenuItem<bool>, OrderCard.cancelBeforePickupLabel);
      expect(t.widget<PopupMenuItem<bool>>(option).enabled, isFalse);
      expect(find.text('يتطلب صلاحية إلغاء الطلب بعد القبول.'), findsOneWidget);
      await t.tap(option);
      await t.pumpAndSettle();
      expect(find.byType(MerchantCancellationScreen), findsNothing);
      expect(api.actions, isEmpty);
    });
  }

  testWidgets('an authorized operator opens the current cancellation flow',
      (t) async {
    final api = _BranchApi()
      ..status = 'confirmed'
      ..hasCancellationPolicy = true;
    await open(t, api, grant: false, canCancel: true);
    await t.tap(find.byTooltip('خيارات الطلب'));
    await t.pumpAndSettle();
    await t.tap(find.text(OrderCard.cancelBeforePickupLabel));
    await t.pumpAndSettle();
    expect(find.byType(MerchantCancellationScreen), findsOneWidget);
    expect(api.actions, isEmpty);
  });
}
