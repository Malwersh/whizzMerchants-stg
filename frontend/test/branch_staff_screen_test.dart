import '../lib/services/merchant_order_alerts.dart';
import 'dart:convert';
import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../lib/screens/branch_staff_screen.dart';
import '../lib/screens/staff_grant_editor.dart';
import '../lib/services/person_onboarding_service.dart';

class FakeStaffApi extends PersonOnboardingService {
  final requests = <Map<String, dynamic>>[];
  final bool owner;
  final List<Map<String, dynamic>> memberships;
  final bool central;
  bool denyAdministration = false;
  final invitations = <Map<String, dynamic>>[];
  FakeStaffApi(this.owner,
      {this.central = false, this.memberships = const [], super.client});
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    if (body != null) {
      requests.add(body);
      if (body['action'] == 'read_print_policy') {
        return {
          'policy': {
            'version': 2,
            'automatic': false,
            'receipts': {'kitchen': 1, 'customer': 0},
          },
          'devices': [],
        };
      }
      if (body['action'] == 'invite') {
        invitations.add({
          ...body,
          'status': 'PENDING',
          'version': 1,
          'grant': {
            ...body['grant'] as Map,
            'roleNameAr': 'نوع مركزي تجريبي',
            'permissions': (body['grant'] as Map)['selectedPermissions']
          }
        });
      }
      return {'success': true};
    }
    if (Uri.parse(path).queryParameters['view'] == 'administrative-access') {
      if (denyAdministration) throw StateError('PERMISSION_REQUIRED');
      final branch = Uri.parse(path).queryParameters['businessId'];
      return {
        'business': {'businessId': branch, 'businessName': 'فرع الاختبار'},
        'subjectId': 'manager',
        'role': 'BRANCH_MANAGER',
        'manager': true,
        'permissions': [
          'branch.read',
          'orders.read',
          'menu.read',
          'menu.price.write'
        ],
      };
    }
    if (path.contains('view=policy'))
      return {
        'policy': {
          'version': 4,
          'enabledPermissions': ['branch.read', 'menu.read', 'menu.create'],
          'roles': [
            {
              'id': 'custom_type',
              'enabled': true,
              'nameAr': 'نوع مركزي تجريبي',
              'permissions': ['branch.read', 'menu.read', 'menu.create']
            },
          ],
          'capabilities': [
            {
              'id': 'branch.read',
              'group': 'branch',
              'implemented': true,
              'delegable': true,
              'requires': []
            },
            for (final id in ['menu.read', 'menu.create'])
              {
                'id': id,
                'implemented': true,
                'delegable': true,
                'requires': [
                  'branch.read',
                  if (id == 'menu.create') 'menu.read'
                ]
              },
          ]
        }
      };
    if (owner)
      return {
        'permissionMode': central ? 'CENTRAL' : 'LEGACY',
        'invitations': invitations
            .where((row) =>
                row['businessId'] ==
                Uri.parse(path).queryParameters['businessId'])
            .toList(),
        'members': []
      };
    if (path.contains('view=memberships')) return {'items': memberships};
    return {
      'items': [
        {
          'businessId': 'b',
          'businessName': 'الفرع المدعو',
          'requestId': 'invitation-id',
          'version': 2,
          'role': 'MANAGER',
          'status': 'PENDING',
          'extraPermissions': []
        }
      ]
    };
  }
}

void main() {
  testWidgets(
      'P08-17 opens the authorized branch, edits price and monitors orders',
      (t) async {
    String segment(Map<String, dynamic> data) =>
        base64Url.encode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
    final claims = segment({
      'sub': 'manager',
      'token_use': 'access',
      'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 600,
    });
    final token = '${segment({'alg': 'none'})}.$claims.signature';
    FlutterSecureStorage.setMockInitialValues({'secure_access_token': token});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));

    int price = 1000;
    var orderStatus = 'pending';
    final writes = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer $token');
      expect(request.url.queryParameters['businessId'], 'allowed');
      expect(request.url.queryParameters['administration'], 'true');
      if (request.method == 'PUT') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        writes.add(body);
        price = body['price'] as int;
        return http.Response('{"success":true}', 200);
      }
      expect(request.method, 'GET');
      final path = request.url.path;
      final data = path.endsWith('/products')
          ? {
              'products': [
                {'productId': 'p1', 'name': 'وجبة الاختبار', 'price': price}
              ]
            }
          : path.endsWith('/categories')
              ? {'categories': []}
              : {
                  'orders': [
                    {
                      'orderId': 'o1',
                      'orderNumber': 'ORD1797281849931',
                      'businessId': 'allowed',
                      'status': orderStatus,
                      'createdAt': '2026-12-14T12:20:00Z',
                      if (orderStatus == 'confirmed')
                        'confirmedAt': '2026-12-14T12:21:00Z'
                    },
                    {
                      'orderId': 'o2',
                      'orderNumber': 'ORD1797281888888',
                      'businessId': 'allowed',
                      'status': 'preparing',
                      'createdAt': '2026-12-14T12:19:00Z',
                    }
                  ]
                };
      return http.Response(jsonEncode(data), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final api = FakeStaffApi(false, client: client, memberships: [
      {
        'businessId': 'allowed',
        'businessName': 'فرع الاختبار',
        'status': 'ACTIVE',
        'role': 'BRANCH_MANAGER',
        'administrativeEligible': true,
      },
    ]);
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BranchStaffScreen(service: api, employeeHome: true),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('إدارة الفرع'));
    await t.pumpAndSettle();
    expect(find.text('ساعات العمل'), findsNothing);
    expect(find.text('الخصومات'), findsNothing);
    expect(find.text('نقاط البيع'), findsNothing);

    await t.tap(find.text('المنتجات والتصنيفات'));
    await t.pumpAndSettle();
    await t.tap(find.text('وجبة الاختبار'));
    await t.pumpAndSettle();
    expect(find.text('اسم المنتج *'), findsNothing);
    expect(find.text('اختيار صورة'), findsNothing);
    await t.enterText(
        find.widgetWithText(TextFormField, 'السعر بالدينار العراقي *'), '1500');
    await t.tap(find.byKey(const ValueKey('product-save')));
    await t.pumpAndSettle();
    expect(writes.single.keys,
        unorderedEquals(['businessId', 'price', 'requestId']));
    expect(price, 1500);

    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await t.tap(find.text('مراقبة الطلبات'));
    await t.pumpAndSettle();
    expect(find.text('قيد الانتظار'), findsOneWidget);
    expect(find.text('قيد التحضير'), findsOneWidget);
    expect(find.text('١'), findsNWidgets(2));
    await t.tap(find.text('سجل الطلبات'));
    await t.pumpAndSettle();
    await t.tap(find.text('ملغاة'));
    await t.pumpAndSettle();
    expect(find.text('السجل فارغ لهذه الحالة'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await t.tap(find.text('الطلبات النشطة'));
    await t.pumpAndSettle();
    await t.tap(find.text('قيد الانتظار'));
    await t.pumpAndSettle();
    expect(find.text('#81849931'), findsOneWidget);
    expect(find.text('…81888888'), findsNothing);
    await t.tap(find.text('بحث برقم الطلب'));
    await t.pumpAndSettle();
    expect(find.text('ضمن الطلبات المحمّلة لهذه الحالة'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'unknown-order');
    await t.pumpAndSettle();
    expect(find.text('لا توجد نتائج مطابقة'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'o1');
    await t.pumpAndSettle();
    expect(find.text('بانتظار القبول'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('o1')));
    await t.pumpAndSettle();
    expect(find.text('تفاصيل الطلب'), findsOneWidget);
    expect(find.text('ORD1797281849931'), findsOneWidget);
    expect(find.text('المبالغ والدفع'), findsOneWidget);
    expect(find.text('التأكيد'), findsOneWidget);
    await t.ensureVisible(find.text('سجل المراحل'));
    await t.tap(find.text('سجل المراحل'));
    await t.pumpAndSettle();
    expect(find.text('تم إنشاء الطلب'), findsOneWidget);
    expect(find.text('تم قبول الطلب'), findsNothing);
    orderStatus = 'confirmed';
    MerchantOrderAlerts.receive({
      'action': 'order_update',
      'businessId': 'other',
      'orderId': 'o1',
    });
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('تم قبول الطلب'), findsNothing);
    MerchantOrderAlerts.receive({
      'action': 'order_update',
      'businessId': 'allowed',
      'orderId': 'o1',
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    expect(find.text('تم قبول الطلب'), findsOneWidget);

    expect(find.byType(FilledButton), findsNothing);
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets(
      'revoked grant closes the branch page before a late result renders',
      (t) async {
    final pending = Completer<http.Response>();
    final started = Completer<void>();
    final token = base64Url
        .encode(utf8.encode(jsonEncode({
          'sub': 'manager',
          'token_use': 'access',
          'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 600,
        })))
        .replaceAll('=', '');
    FlutterSecureStorage.setMockInitialValues(
        {'secure_access_token': 'e30.$token.signature'});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final api = FakeStaffApi(
      false,
      client: MockClient((request) {
        if (!started.isCompleted) started.complete();
        return pending.future;
      }),
      memberships: [
        {
          'businessId': 'allowed',
          'businessName': 'فرع الاختبار',
          'status': 'ACTIVE',
          'role': 'BRANCH_MANAGER',
          'administrativeEligible': true,
        }
      ],
    );
    await t.pumpWidget(ProviderScope(
        child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: BranchStaffScreen(service: api, employeeHome: true),
    )));
    await t.pumpAndSettle();
    await t.tap(find.text('إدارة الفرع'));
    await t.pumpAndSettle();
    await t.tap(find.text('المنتجات والتصنيفات'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(started.isCompleted, isTrue);
    api.denyAdministration = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    pending.complete(http.Response(
        '{"products":[{"productId":"late","name":"رد الفرع السابق","price":1000}]}',
        200,
        headers: {'content-type': 'application/json; charset=utf-8'}));
    await t.pumpAndSettle();
    expect(find.text('رد الفرع السابق'), findsNothing);
    expect(find.text('تعذر التحقق من تخويل إدارة الفرع.'), findsOneWidget);
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  for (final eligible in [false, true]) {
    testWidgets('preview shows branch device setup when eligible: $eligible',
        (tester) async {
      final api = FakeStaffApi(false, memberships: [
        {
          'businessId': 'b',
          'businessName': 'فرع الاختبار',
          'role': eligible ? 'RECEPTION' : 'FINANCE',
          'status': 'ACTIVE',
          'storeEligible': eligible,
        }
      ]);
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        home: BranchStaffScreen(employeeHome: true, service: api),
      ));
      await tester.pumpAndSettle();
      expect(find.text('فرع الاختبار'), findsOneWidget);
      expect(find.text('تجهيز جهاز الفرع للعمل'),
          eligible ? findsOneWidget : findsNothing);
    }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));
  }

  testWidgets('preview hides discount approvals for a manager without access',
      (tester) async {
    final api = FakeStaffApi(false, memberships: [
      {
        'businessId': 'b',
        'businessName': 'فرع الاختبار',
        'role': 'BRANCH_MANAGER',
        'status': 'ACTIVE',
        'canReviewDiscountSharing': false,
      }
    ]);
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: BranchStaffScreen(employeeHome: true, service: api),
    ));
    await tester.pumpAndSettle();
    expect(find.text('فرع الاختبار'), findsOneWidget);
    expect(find.text('موافقات الخصومات'), findsNothing);
    expect(find.text('إعدادات الإشعارات'), findsOneWidget);
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets('preview offers personal wallet only for a financial grant',
      (tester) async {
    final api = FakeStaffApi(false, memberships: [
      {
        'businessId': 'finance-branch',
        'businessName': 'فرع المالية',
        'role': 'FINANCIAL_EMPLOYEE',
        'status': 'ACTIVE',
        'financialReadPermissions': ['wallet.balance.read'],
      },
      {
        'businessId': 'store-branch',
        'businessName': 'فرع التشغيل',
        'role': 'RECEPTION',
        'status': 'ACTIVE',
        'storeEligible': true,
      },
    ]);
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: BranchStaffScreen(employeeHome: true, service: api),
    ));
    await tester.pumpAndSettle();
    expect(find.text('المحفظة والتقارير'), findsOneWidget);
    expect(find.text('تجهيز جهاز الفرع للعمل'), findsOneWidget);
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets('preview opens only the delegated branch print policy',
      (tester) async {
    final api = FakeStaffApi(false, memberships: [
      {
        'businessId': 'allowed',
        'businessName': 'الفرع المخوّل',
        'role': 'BRANCH_MANAGER',
        'status': 'ACTIVE',
        'canManagePrintSettings': true,
      },
      {
        'businessId': 'restricted',
        'businessName': 'الفرع الآخر',
        'role': 'BRANCH_MANAGER',
        'status': 'ACTIVE',
        'canManagePrintSettings': false,
      },
    ]);
    tester.view.physicalSize = const Size(800, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: BranchStaffScreen(employeeHome: true, service: api),
    ));
    await tester.pumpAndSettle();
    final button = find.text('سياسة طباعة الفرع');
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(api.requests, [
      {'action': 'read_print_policy', 'businessId': 'allowed'},
    ]);
    expect(find.text('جهاز الطباعة الرئيسي'), findsOneWidget);
  },
      skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW') ||
          !const bool.fromEnvironment('MERCHANT_CENTRAL_PRINT_PREVIEW'));

  testWidgets('preview asks the owner for a branch display name',
      (tester) async {
    final api = FakeStaffApi(true, central: true);
    await tester.binding.setSurfaceSize(const Size(820, 1150));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: BranchStaffScreen(
          businessId: 'b',
          service: api,
          ownedBranches: const {'b': 'فرع النجف', 'other': 'فرع الكوفة'}),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('فرع الكوفة').last);
    await tester.pumpAndSettle();
    final name = find.widgetWithText(TextField, 'اسم الموظف داخل الفرع');
    expect(name, findsOneWidget);
    await tester.enterText(name, 'موظف الفرع');
    final phone = find.widgetWithText(TextField, 'هاتف الموظف');
    await tester.enterText(phone, '۰٧٨۱۱۱۱۱۱۱۱');
    final choose = find.text('اختيار الدور والصلاحيات');
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(StaffGrantEditor),
        matching: find.byType(DropdownButtonFormField<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('نوع مركزي تجريبي').last);
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, 'البحث في الصلاحيات');
    await tester.ensureVisible(search);
    await tester.enterText(search, 'غير موجودة');
    await tester.pumpAndSettle();
    expect(find.text('لا توجد صلاحيات مطابقة.'), findsOneWidget);
    await tester.enterText(search, 'الفرع');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, 'عرض الفرع'), findsOneWidget);
    await tester.enterText(search, 'عرض المنتجات');
    await tester.pumpAndSettle();
    final menuRead = find.widgetWithText(CheckboxListTile, 'عرض المنتجات');
    await tester.ensureVisible(menuRead);
    await tester.tap(menuRead);
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة الموظف'));
    await tester.pumpAndSettle();
    expect(api.requests.single['displayName'], 'موظف الفرع');
    expect(
        api.requests.single['grant']['selectedPermissions'], ['branch.read']);
    expect(api.requests.single['businessId'], 'other');
    expect(api.requests.single['phoneNumber'], '+9647811111111');
    expect(find.text('نوع مركزي تجريبي — بانتظار التفعيل'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('إدارة التعيين'));
    await tester.tap(find.byTooltip('إدارة التعيين'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعديل التعيين'));
    await tester.pumpAndSettle();
    final editor = find.byType(StaffGrantEditor);
    final editName =
        find.descendant(of: editor, matching: find.byType(TextFormField));
    await tester.enterText(editName, 'اسم العرض المحدث');
    final editPermission =
        find.widgetWithText(CheckboxListTile, 'عرض المنتجات');
    await tester.ensureVisible(editPermission);
    await tester.tap(editPermission);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ التغييرات'));
    await tester.pumpAndSettle();
    expect(api.requests.last['action'], 'update_invitation');
    expect(api.requests.last['businessId'], 'other');
    expect(api.requests.last['baseVersion'], 1);
    expect(api.requests.last['requestId'], api.requests.first['requestId']);
    expect(api.requests.last['displayName'], 'اسم العرض المحدث');
    expect(api.requests.last['grant']['selectedPermissions'],
        ['branch.read', 'menu.read']);
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets('central mode removes fixed role and legacy invitation actions',
      (t) async {
    final api = FakeStaffApi(true, central: true);
    await t.pumpWidget(
        MaterialApp(home: BranchStaffScreen(businessId: 'b', service: api)));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
        find.text(const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')
            ? 'اختيار الدور والصلاحيات'
            : 'اختيار نوع الموظف وإرسال الدعوة'),
        200,
        scrollable: find
            .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable))
            .first);
    expect(find.text('إنشاء الدعوة'), findsNothing);
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.text('أذونات إضافية'), findsNothing);
    expect(api.requests, isEmpty);
  });

  testWidgets(
      'owner custom invitation uses server type and explicit grant only',
      (t) async {
    final api = FakeStaffApi(true);
    await t.pumpWidget(
        MaterialApp(home: BranchStaffScreen(businessId: 'b', service: api)));
    await t.pumpAndSettle();
    await t.enterText(
        find.widgetWithText(TextField, 'هاتف الموظف'), '٠٧٨١١١١١١١١');
    await t.scrollUntilVisible(
        find.text(const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')
            ? 'اختيار الدور والصلاحيات'
            : 'اختيار نوع الموظف وإرسال الدعوة'),
        200,
        scrollable: find
            .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable))
            .first);
    await t.tap(find.text(
        const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')
            ? 'اختيار الدور والصلاحيات'
            : 'اختيار نوع الموظف وإرسال الدعوة'));
    await t.pumpAndSettle();
    await t.tap(find.byType(DropdownButtonFormField<String>));
    await t.pumpAndSettle();
    await t.tap(find.text('نوع مركزي تجريبي').last);
    await t.pumpAndSettle();
    await t.tap(find.text('اعتماد النوع'));
    await t.pumpAndSettle();
    expect(api.requests.single['grant'],
        {'roleId': 'custom_type', 'expectedPolicyVersion': 4});
    expect(api.requests.single.containsKey('role'), false);
    expect(api.requests.single.containsKey('extraPermissions'), false);
  }, skip: const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets(
      'owner creates phone invitation with explicit branch and no guessed recipient identity',
      (t) async {
    final api = FakeStaffApi(true);
    await t.pumpWidget(
        MaterialApp(home: BranchStaffScreen(businessId: 'b', service: api)));
    await t.pumpAndSettle();
    await t.enterText(
        find.widgetWithText(TextField, 'هاتف الموظف'), '٠٧٨١١١١١١١١');
    await t.scrollUntilVisible(
        find.text(const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')
            ? 'اختيار الدور والصلاحيات'
            : 'اختيار نوع الموظف وإرسال الدعوة'),
        200,
        scrollable: find
            .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable))
            .first);
    await t.tap(find.text(
        const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW')
            ? 'اختيار الدور والصلاحيات'
            : 'اختيار نوع الموظف وإرسال الدعوة'));
    await t.pumpAndSettle();
    await t.tap(find.byType(DropdownButtonFormField<String>));
    await t.pumpAndSettle();
    await t.tap(find.text('نوع مركزي تجريبي').last);
    await t.pumpAndSettle();
    await t.tap(find.text('اعتماد النوع'));
    await t.pumpAndSettle();
    expect(api.requests.single['action'], 'invite');
    expect(api.requests.single['businessId'], 'b');
    expect(api.requests.single['phoneNumber'], '+9647811111111');
    expect(api.requests.single.containsKey('subjectId'), false);
    expect(api.requests.single['requestId'], isNotEmpty);
  }, skip: const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));
  testWidgets(
      'employee accepts only server-returned invitation and version after confirmation',
      (t) async {
    final api = FakeStaffApi(false);
    await t.pumpWidget(MaterialApp(home: BranchStaffScreen(service: api)));
    await t.pumpAndSettle();
    expect(find.text('الفرع المدعو'), findsOneWidget);
    expect(find.text('إنشاء الدعوة'), findsNothing);
    await t.tap(find.text('قبول'));
    await t.pumpAndSettle();
    await t.tap(find.text('تأكيد'));
    await t.pumpAndSettle();
    expect(api.requests.single['action'], 'accept');
    expect(api.requests.single['requestId'], 'invitation-id');
    expect(api.requests.single['baseVersion'], 2);
    expect(find.byIcon(Icons.dashboard), findsNothing);
  });
  testWidgets('cancelled acceptance confirmation writes nothing', (t) async {
    final api = FakeStaffApi(false);
    await t.pumpWidget(MaterialApp(home: BranchStaffScreen(service: api)));
    await t.pumpAndSettle();
    await t.tap(find.text('قبول'));
    await t.pumpAndSettle();
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    expect(api.requests, isEmpty);
  });
}
