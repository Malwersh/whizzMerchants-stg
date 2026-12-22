import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whizz_merchants/screens/branch_device_revoked_screen.dart';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/screens/merchant_payouts_screen.dart';
import 'package:whizz_merchants/screens/orders_page.dart';
import 'package:whizz_merchants/screens/dashboards/business_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/branch_device_home_screen.dart';
import 'package:whizz_merchants/screens/owner_approved_pairing.dart';
import 'package:whizz_merchants/services/branch_device_service.dart';
import 'package:whizz_merchants/services/merchant_order_notice_target.dart';

class DeviceApi extends BranchDeviceService {
  final calls = <String>[];
  final requests = <Map<String, dynamic>>[];
  bool revoked = false;
  int? deviceExpiry;
  int? renewedExpiry;
  String? receptionError;
  bool operational = false;
  final orderSessions = <String?>[];
  Completer<Map<String, dynamic>>? pendingProfile;
  int unlockCount = 0;
  int idleSeconds = 120;
  String role = 'MANAGER';
  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    calls.add(body['action']);
    requests.add(Map.of(body));
    if (revoked) throw BranchDeviceException('MEMBERSHIP_REVOKED');
    switch (body['action']) {
      case 'reception':
        if (receptionError case final code?) throw BranchDeviceException(code);
        return {
          'businessName': 'فتوش',
          if (operational) 'ordersEnabled': true,
          'device': {
            'name': 'جهاز المطبخ',
            if (deviceExpiry != null) 'expiresAt': deviceExpiry,
          },
          'staff': [
            {
              'subjectId': 'employee',
              'displayName': 'أحمد',
              'role': 'MANAGER',
              'pinReady': true
            }
          ]
        };
      case 'renew_device':
        return {'expiresAt': renewedExpiry};
      case 'unlock':
        return {
          'staffSession': 'individual-${++unlockCount}',
          'expiresAt':
              DateTime.now().millisecondsSinceEpoch ~/ 1000 + idleSeconds
        };
      case 'profile':
        if (pendingProfile != null) return pendingProfile!.future;
        if (AppConfig.isProduction) {
          return {
            'staff': {
              'displayName': 'أحمد',
              'role':
                  operational ? 'OPERATIONAL_EMPLOYEE' : 'FINANCIAL_EMPLOYEE',
              'permissions':
                  operational ? ['orders.read', 'orders.accept'] : [],
              'permissionSchema': 2,
            },
            'business': {'businessName': 'فتوش'},
            'capabilities':
                operational ? {'readOrders': true} : {'readSettlements': true},
          };
        }
        return {
          'staff': {'displayName': 'أحمد', 'role': role},
          'business': {'description': 'الوصف التشغيلي'},
          'capabilities': {
            'editHours': role == 'MANAGER',
            'editMenu': role == 'MANAGER'
          }
        };
      case 'lock':
        return {'success': true};
      case 'settlements':
        expect(session, 'individual-1');
        expect((body['input'] as Map)['branchId'], 'b');
        return switch ((body['input'] as Map)['view']) {
          'payout-context' => {
              'actor': {'name': 'أحمد', 'roleLabel': 'موظف مالي'},
              'can': {'request': true, 'receive': true},
              'methods': ['CASH'],
            },
          _ => {'items': []},
        };
    }
    throw StateError('Unexpected action');
  }

  @override
  Future<Map<String, dynamic>> operation(String token, String path,
      {String? session, Map<String, dynamic>? body, String? method}) async {
    calls.add(path);
    if (path.startsWith('merchant/orders/')) orderSessions.add(session);
    return {'orders': [], 'products': []};
  }
}

class FullRosterDeviceApi extends DeviceApi {
  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    final result = await super.call(token, body, session: session);
    if (body['action'] != 'reception') return result;
    return {
      ...result,
      'ordersEnabled': true,
      'pushRegistered': true,
      'staff': [
        for (var i = 0; i < 12; i++)
          {
            'displayName': i == 0 ? 'أحمد' : 'موظف $i',
            'operatorRef': 'operator-$i',
            'role': 'OPERATIONAL_EMPLOYEE',
            'pinReady': true,
          },
      ],
    };
  }
}

class SwitchingDeviceApi extends DeviceApi {
  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    final action = body['action'];
    final result = await super.call(token, body, session: session);
    if (action == 'reception') {
      return {
        ...result,
        'staff': [
          {'displayName': 'علي', 'operatorRef': 'ali', 'pinReady': true},
          {'displayName': 'حسن', 'operatorRef': 'hassan', 'pinReady': true},
        ],
      };
    }
    if (action == 'profile') {
      return {
        ...result,
        'staff': {
          'displayName': session == 'individual-1' ? 'علي' : 'حسن',
          'role': 'MANAGER',
        },
      };
    }
    return result;
  }
}

class SynchronizationApi extends DeviceApi {
  final Map<String, String> serverOrder;
  bool offline = false;

  SynchronizationApi(this.serverOrder);

  @override
  Future<Map<String, dynamic>> operation(String token, String path,
      {String? session, Map<String, dynamic>? body, String? method}) async {
    await super
        .operation(token, path, session: session, body: body, method: method);
    if (offline) throw TimeoutException('Disconnected');
    if (path == 'merchant/order/o/confirm') {
      if (serverOrder['status'] != 'pending') {
        throw BranchDeviceException('ORDER_STATE_CONFLICT');
      }
      serverOrder['status'] = 'confirmed';
      return {'success': true};
    }
    return {
      'orders': [Map<String, String>.of(serverOrder)]
    };
  }
}

Future<void> open(WidgetTester t, DeviceApi api,
    {VoidCallback? onOpenAdministration}) async {
  await t.pumpWidget(ProviderScope(
      child: MaterialApp(
          locale: const Locale('ar'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: BranchDeviceHomeScreen(
              device: const {'businessId': 'b', 'deviceToken': 'scoped-device'},
              service: api,
              onOpenAdministration: onOpenAdministration))));
  await t.pumpAndSettle();
}

Future<void> unlock(WidgetTester t, {bool settle = true}) async {
  await t.tap(find.text('أحمد'));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField), '147258');
  await t.pump();
  await t.ensureVisible(find.text('فتح المهام'));
  await t.tap(find.text('فتح المهام'));
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  }
}

void main() {
  test(
      'Staging Gateway explicit deny differs from a generic forbidden response',
      () async {
    var response =
        '{"Message":"User is not authorized to access this resource with an explicit deny in an identity-based policy"}';
    final api = BranchDeviceService(
        client: MockClient((_) async => http.Response(response, 403)));
    final action = {'action': 'verify_device_approval'};
    await expectLater(
        api.call('test-token', action),
        throwsA(isA<BranchDeviceException>()
            .having((e) => e.code, 'code', 'DEVICE_REVOKED')));
    response = '{"Message":"Forbidden"}';
    await expectLater(
        api.call('test-token', action),
        throwsA(isA<BranchDeviceException>()
            .having((e) => e.code, 'code', 'UNAVAILABLE')));
  });

  testWidgets('confirmed device revocation returns once after four seconds',
      (tester) async {
    var returned = 0;
    await tester.pumpWidget(MaterialApp(
      home: BranchDeviceRevokedScreen(onReturn: () async {
        returned++;
        return true;
      }),
    ));
    expect(find.text('تم إلغاء اعتماد هذا الجهاز'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(returned, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(returned, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('second locked reception converges after connectivity returns',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    Future<void> paint() async {
      for (var frame = 0; frame < 6; frame++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    final order = {'orderId': 'o', 'businessId': 'b', 'status': 'pending'};
    final first = SynchronizationApi(order);
    final second = SynchronizationApi(order);
    final active = ValueNotifier<int>(0);
    addTearDown(active.dispose);
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ValueListenableBuilder<int>(
          valueListenable: active,
          builder: (_, index, child) => IndexedStack(index: index, children: [
            BranchDeviceHomeScreen(
              device: const {'businessId': 'b', 'deviceToken': 'first-device'},
              service: first,
            ),
            BranchDeviceHomeScreen(
              device: const {'businessId': 'b', 'deviceToken': 'second-device'},
              service: second,
            ),
          ]),
        ),
      ),
    ));
    await paint();
    expect(find.text('طلب جديد واحد'), findsOneWidget);
    active.value = 1;
    second.offline = true;
    await first.operation('first-device', 'merchant/order/o/confirm',
        session: 'first-operator', method: 'PUT');
    await t.pump(const Duration(seconds: 15));
    await paint();
    expect(
        find.text('انتهت مهلة استجابة الخادم. أعد المحاولة.'), findsOneWidget);
    expect(find.text('تعذّر تحديث الطلبات'), findsOneWidget);
    second.offline = false;
    await t.pump(const Duration(seconds: 15));
    await paint();
    expect(find.text('لا توجد طلبات جديدة'), findsOneWidget);
    expect(second.orderSessions.every((session) => session == null), true);
    await expectLater(
        second.operation('second-device', 'merchant/order/o/confirm',
            session: 'second-operator', method: 'PUT'),
        throwsA(isA<BranchDeviceException>()));
    await t.pumpWidget(const SizedBox());
  }, skip: AppConfig.isProduction);

  testWidgets(
      'existing branch screen renews a near-expiry device and renders its roster',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final api = DeviceApi()
      ..deviceExpiry = now + 7 * 86400
      ..renewedExpiry = now + 30 * 86400;
    await open(tester, api);
    expect(api.calls.take(2), ['reception', 'renew_device']);
    expect(find.text('أحمد'), findsOneWidget);
    expect(api.calls.where((action) => action == 'renew_device'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  }, skip: !ownerApprovedPairing);

  testWidgets(
      'store preview asks the server for operating staff and scoped unlock',
      (t) async {
    final api = DeviceApi();
    await open(t, api);
    expect(api.requests.first['storeOnly'], true);
    await unlock(t);
    expect(
        api.requests.firstWhere(
            (request) => request['action'] == 'unlock')['storeOnly'],
        true);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  },
      skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW') ||
          AppConfig.isProduction);
  testWidgets('device order tap waits for a permitted operator session',
      (t) async {
    MerchantOrderNoticeTarget.devicePending.value = null;
    addTearDown(() => MerchantOrderNoticeTarget.devicePending.value = null);
    final api = DeviceApi()..operational = true;
    await open(t, api);
    final notice = MerchantOrderNoticeTarget.parse({
      'type': 'merchant_order',
      'action': 'new_order',
      'audience': 'branch_device',
      'businessId': 'b',
      'orderId': 'order',
    })!;
    MerchantOrderNoticeTarget.enqueue(notice, paired: true);
    await t.pumpAndSettle();
    expect(find.text('تفاصيل الطلب'), findsNothing);
    expect(MerchantOrderNoticeTarget.devicePending.value, same(notice));
    await unlock(t);
    expect(
        find.byWidgetPredicate(
            (widget) => widget is OrdersPage && widget.focusOrderId == 'order'),
        findsOneWidget);
    expect(api.orderSessions, contains('individual-1'));
    expect(MerchantOrderNoticeTarget.devicePending.value, isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
  testWidgets('only a matching order tap requests a switch from administration',
      (t) async {
    final api = DeviceApi()..operational = true;
    var switches = 0;
    addTearDown(() => MerchantOrderNoticeTarget.devicePending.value = null);
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: BranchDeviceHomeScreen(
          device: const {'businessId': 'b', 'deviceToken': 'device-secret'},
          service: api,
          activeMode: false,
          onStoreNotice: () => switches++,
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(switches, 0);
    for (final branch in ['other-branch', 'b']) {
      final target = MerchantOrderNoticeTarget.parse({
        'type': 'merchant_order',
        'action': 'new_order',
        'audience': 'branch_device',
        'businessId': branch,
        'orderId': 'order',
      })!;
      MerchantOrderNoticeTarget.enqueue(target, paired: true);
      await t.pumpAndSettle();
      expect(switches, branch == 'b' ? 1 : 0);
      expect(find.text('تفاصيل الطلب'), findsNothing);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'temporary failures preserve binding and confirmed revocation requests reactivation',
      (t) async {
    final api = DeviceApi()..receptionError = 'UNAVAILABLE';
    var reactivations = 0;
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: BranchDeviceHomeScreen(
          device: const {'businessId': 'b', 'deviceToken': 'device-secret'},
          service: api,
          onApprovalRevoked: () async {
            reactivations++;
          },
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(reactivations, 0);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    api.receptionError = null;
    await t.tap(find.text('إعادة المحاولة'));
    await t.pumpAndSettle();
    expect(find.text('فتوش'), findsOneWidget);
    api.receptionError = 'DEVICE_REVOKED';
    await t.pump(const Duration(seconds: 16));
    await t.pumpAndSettle();
    expect(reactivations, 1);
    expect(api.calls, isNot(contains('disconnect')));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('shared administration entry leaves device reception available',
      (t) async {
    final api = DeviceApi()..operational = true;
    var entries = 0;
    await open(t, api, onOpenAdministration: () => entries++);
    await t.tap(find.byTooltip('الدخول إلى وضع الإدارة'));
    await t.pumpAndSettle();
    expect(entries, 1);
    expect(api.calls, isNot(contains('disconnect')));
    await t.pump(const Duration(seconds: 15));
    await t.pumpAndSettle();
    expect(api.orderSessions, [null, null]);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('device sheet opens details, refreshes and enters administration',
      (tester) async {
    final api = DeviceApi()..operational = true;
    var administrationEntries = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: BranchDeviceHomeScreen(
          device: const {'businessId': 'b', 'deviceToken': 'scoped-device'},
          service: api,
          onApprovalRevoked: () async {},
          onSwitchToAdministration: (_) => administrationEntries++,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('مدير الفرع', findRichText: true), findsOneWidget);
    Future<void> openSheet() async {
      await tester.tap(find.byTooltip('خيارات جهاز التشغيل'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('إعادة محاولة ربط التنبيهات'), findsOneWidget);
    }

    await openSheet();
    await tester.tap(find.text('معلومات جهاز التشغيل'));
    await tester.pumpAndSettle();
    expect(find.textContaining('آخر مزامنة'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    await openSheet();
    final before = api.calls.where((call) => call == 'reception').length;
    await tester.tap(find.text('تحديث بيانات الفرع'));
    await tester.pumpAndSettle();
    expect(
        api.calls.where((call) => call == 'reception'), hasLength(before + 1));

    await openSheet();
    await tester.tap(find.text('الانتقال إلى إدارة النشاط التجاري'));
    await tester.pumpAndSettle();
    expect(administrationEntries, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('open Store Mode orders reload with the operator session on poll',
      (t) async {
    final api = DeviceApi()..operational = true;
    await open(t, api);
    await unlock(t);
    expect(find.byType(OrdersPage), findsOneWidget);
    api.orderSessions.clear();
    await t.pump(const Duration(seconds: 15));
    await t.pumpAndSettle();
    expect(api.orderSessions, [null, 'individual-1']);
    await t.pumpWidget(const SizedBox());
  },
      skip: AppConfig.isProduction ||
          !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets('production paired reception opens scoped order tasks after PIN',
      (t) async {
    final api = DeviceApi()..operational = true;
    await open(t, api);
    expect(find.text('لا توجد طلبات جديدة'), findsOneWidget);
    expect(api.orderSessions, [null]);
    await unlock(t);
    expect(find.byType(OrdersPage), findsOneWidget);
    expect(api.orderSessions, contains('individual-1'));
    expect(find.byType(MerchantPayoutsScreen), findsNothing);
    expect(find.text('المنتجات'), findsNothing);
    await t.tap(find.byTooltip('قفل مهامي'));
    await t.pumpAndSettle();
    expect(find.byType(OrdersPage), findsNothing);
    expect(find.text('لا توجد طلبات جديدة'), findsOneWidget);
    expect(api.calls, contains('lock'));
    await t.pump(const Duration(seconds: 15));
    await t.pumpAndSettle();
    expect(api.orderSessions.last, isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }, skip: !AppConfig.isProduction);

  testWidgets('production opens employee settlements on the paired device',
      (t) async {
    final api = DeviceApi();
    await open(t, api);
    await unlock(t);
    await t.tap(find.text('المستحقات والتسويات'));
    await t.pumpAndSettle();
    expect(find.byType(MerchantPayoutsScreen), findsOneWidget);
    expect(find.text('طلبات الصرف'), findsOneWidget);
    expect(api.calls, contains('settlements'));
    expect(api.calls.any((call) => call.startsWith('merchant/orders/')), false);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }, skip: !AppConfig.isProduction);

  testWidgets('old profile cannot unlock a later employee session', (t) async {
    final api = DeviceApi()..pendingProfile = Completer();
    await open(t, api);
    await unlock(t, settle: false);
    expect(find.byType(BusinessDashboard), findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    final oldProfile = api.pendingProfile!;
    api.pendingProfile = Completer();
    await unlock(t, settle: false);
    oldProfile.complete({
      'staff': {'displayName': 'OLD EMPLOYEE', 'role': 'MANAGER'},
      'business': {},
      'capabilities': {}
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    expect(find.byType(BusinessDashboard), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  });

  testWidgets('operator selection adapts its grid and searches only the roster',
      (t) async {
    addTearDown(() => t.binding.setSurfaceSize(null));
    final api = FullRosterDeviceApi();
    await t.binding.setSurfaceSize(const Size(320, 640));
    await open(t, api);
    final first = find.text('أحمد');
    final second = find.text('موظف 1');
    expect(t.getTopLeft(second).dy, greaterThan(t.getTopLeft(first).dy));
    for (final size in const [
      Size(844, 390),
      Size(820, 1060),
      Size(1280, 800),
      Size(1920, 1080)
    ]) {
      await t.binding.setSurfaceSize(size);
      await t.pumpAndSettle();
      expect(t.getTopLeft(second).dy, t.getTopLeft(first).dy);
      expect(t.takeException(), isNull, reason: 'layout at $size');
    }
    await t.enterText(find.byType(TextField), 'احمد');
    await t.pumpAndSettle();
    expect(first, findsOneWidget);
    expect(second, findsNothing);
    expect(find.text('موظف تشغيلي', findRichText: true), findsOneWidget);
    await t.tap(find.byTooltip('مسح البحث'));
    await t.pumpAndSettle();
    expect(second, findsOneWidget);
    expect(api.calls, isNot(contains('unlock')));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pull to refresh keeps the rounded operator panel in place',
      (t) async {
    final api = DeviceApi();
    await open(t, api);
    final refresh = find.byType(RefreshIndicator);
    final frame = find.ancestor(of: refresh, matching: find.byType(ClipRRect));
    final branch = find.text('فتوش');
    final frameTop = t.getTopLeft(frame);
    final branchTop = t.getTopLeft(branch);
    final before = api.calls.where((call) => call == 'reception').length;

    final gesture = await t.startGesture(t.getCenter(refresh));
    await gesture.moveBy(const Offset(0, 60));
    await t.pump();
    await gesture.moveBy(const Offset(0, 200));
    await t.pump();
    expect(t.getTopLeft(branch).dy, greaterThan(branchTop.dy));
    expect(t.getTopLeft(frame), frameTop);

    await gesture.up();
    await t.pumpAndSettle();
    expect(
        api.calls.where((call) => call == 'reception'), hasLength(before + 1));
    expect(t.getTopLeft(branch), branchTop);
    await t.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('PIN keypad deletes a digit and unlocks only after confirmation',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = DeviceApi();
    await open(t, api);
    await t.tap(find.text('أحمد'));
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    final submit = find.widgetWithText(FilledButton, 'فتح المهام');
    expect(t.widget<FilledButton>(submit).onPressed, isNull);
    for (final digit in ['1', '4', '7', '2', '5', '9']) {
      await t.tap(find.widgetWithText(TextButton, digit));
      await t.pump();
    }
    final pinField =
        t.getRect(find.byKey(const ValueKey('operator-pin-field')));
    for (var i = 0; i < 6; i++) {
      final dot = t.getRect(find.byKey(ValueKey(('operator-pin-dot', i))));
      expect(pinField.contains(dot.topLeft), isTrue);
      expect(pinField.contains(dot.bottomRight), isTrue);
      expect(dot.center.dy, pinField.center.dy);
    }
    await t.tap(find.byTooltip('حذف رقم'));
    await t.pump();
    expect(t.widget<FilledButton>(submit).onPressed, isNull);
    await t.tap(find.widgetWithText(TextButton, '8'));
    await t.pump();
    expect(api.calls, isNot(contains('unlock')));
    await t.tap(submit);
    await t.pumpAndSettle();
    expect(api.requests.singleWhere((r) => r['action'] == 'unlock')['pin'],
        '147258');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('two operators switch with separate PIN prompts and sessions',
      (t) async {
    await t.binding.setSurfaceSize(const Size(540, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final api = SwitchingDeviceApi();
    await open(t, api);
    for (final name in ['علي', 'حسن']) {
      await t.tap(find.text(name));
      await t.pumpAndSettle();
      expect(find.text('فتح مهام $name'), findsOneWidget);
      await t.enterText(find.byType(TextField), '147258');
      await t.pump();
      await t.ensureVisible(find.text('فتح المهام'));
      await t.tap(find.text('فتح المهام'));
      await t.pumpAndSettle();
      expect(find.byType(OrdersPage), findsOneWidget);
      if (name == 'علي') {
        if (const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')) {
          await t.tap(find.byTooltip('قفل الجلسة'));
          await t.pumpAndSettle();
          await t.tap(find.text('تأكيد القفل'));
        } else {
          await t.tap(find.byTooltip('قفل مهامي'));
        }
        await t.pumpAndSettle();
        expect(find.byType(OrdersPage), findsNothing);
        expect(api.calls, contains('lock'));
        expect(find.text('فتوش'), findsOneWidget);
      }
    }
    expect(
        api.requests
            .where((r) => r['action'] == 'unlock')
            .map((r) => r['operatorRef']),
        ['ali', 'hassan']);
    expect(api.orderSessions,
        containsAllInOrder(['individual-1', 'individual-2']));
    expect(api.calls, isNot(contains('disconnect')));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }, skip: AppConfig.isProduction);

  testWidgets('lock keeps device reception and hides individual tasks',
      (t) async {
    final api = DeviceApi();
    await open(t, api);
    expect(find.text('القائمة'), findsNothing);
    await unlock(t);
    expect(
        find.byTooltip(const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')
            ? 'قفل الجلسة'
            : 'قفل مهامي'),
        findsOneWidget);
    expect(find.byType(BusinessDashboard), findsOneWidget);
    expect(find.byType(OrdersPage), findsOneWidget);
    expect(find.text('المنتجات'), findsOneWidget);
    await t.tap(find.text('الإعدادات'));
    await t.pumpAndSettle();
    expect(
        find.text('إعدادات ساعات العمل'),
        const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')
            ? findsNothing
            : findsOneWidget);
    expect(find.text('الموظفون والصلاحيات'), findsNothing);
    expect(find.text('بياناتي الشخصية'), findsNothing);
    await t.tap(find.text('قفل مهامي'));
    await t.pumpAndSettle();
    expect(find.text('من سيبدأ العمل؟'), findsOneWidget);
    expect(find.text('القائمة'), findsNothing);
    expect(find.text('فتوش'), findsOneWidget);
    expect(api.calls.contains('lock'), true);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  }, skip: AppConfig.isProduction);
  testWidgets('reception uses original orders with no menu or hours settings',
      (t) async {
    final api = DeviceApi()..role = 'RECEPTION';
    await open(t, api);
    await unlock(t);
    expect(find.byType(OrdersPage), findsOneWidget);
    expect(find.text('المنتجات'), findsNothing);
    await t.tap(find.text('الإعدادات'));
    await t.pumpAndSettle();
    expect(find.text('إعدادات ساعات العمل'), findsNothing);
    expect(find.text('قفل مهامي'), findsOneWidget);
    expect(find.text('المحفظة'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  }, skip: AppConfig.isProduction);
  testWidgets('two-hour timeout hides tasks while device stays available',
      (t) async {
    final api = DeviceApi()..idleSeconds = 7200;
    await open(t, api);
    await unlock(t);
    await t.pump(const Duration(seconds: 121));
    await t.pumpAndSettle();
    expect(find.byType(OrdersPage), findsOneWidget);
    await t.pump(const Duration(seconds: 7080));
    await t.pumpAndSettle();
    expect(find.byType(OrdersPage), findsNothing);
    expect(find.text('فتوش'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  });
  testWidgets('revocation clears employee tasks during synchronization',
      (t) async {
    final api = DeviceApi();
    await open(t, api);
    await unlock(t);
    api.revoked = true;
    await t.pump(const Duration(seconds: 16));
    await t.pumpAndSettle();
    expect(find.text('القائمة'), findsNothing);
    expect(find.textContaining('سُحبت'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  });
}
