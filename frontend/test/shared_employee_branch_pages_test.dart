import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/screens/dashboards/business_dashboard.dart';
import 'package:whizz_merchants/screens/discount_management_page.dart';
import 'package:whizz_merchants/screens/product_form_screen.dart';
import 'package:whizz_merchants/screens/products_management_screen.dart';
import 'package:whizz_merchants/services/branch_device_service.dart';
import 'package:whizz_merchants/services/branch_employee_access.dart';
import 'package:whizz_merchants/widgets/product_sheet.dart';

class _ScopedApi extends BranchDeviceService {
  final operations = <Map<String, dynamic>>[];
  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> operation(String token, String path,
      {String? session, Map<String, dynamic>? body, String? method}) async {
    operations.add({
      'token': token,
      'session': session,
      'path': path,
      'method': method,
      'body': body,
    });
    if (Uri.parse(path).queryParameters['upload'] == 'product-image') {
      return {
        'success': true,
        'imageUrl': 'https://example.invalid/product.jpg'
      };
    }
    if (Uri.parse(path).path == 'categories') {
      return {
        'categories': [
          {'categoryId': 'c', 'categoryName': 'وجبات'}
        ],
      };
    }
    return {
      'products': [
        {'productId': 'p', 'name': 'وجبة', 'price': 3500, 'isAvailable': true}
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    requests.add({'token': token, 'session': session, ...body});
    return {
      'discounts': [
        {
          'discountId': 'd',
          'title': 'عرض الفرع',
          'type': 'percentage',
          'value': 15,
          'editable': true,
          'status': 'inactive',
          'revision': 'r1',
          'valid_from': '2099-01-01T00:00:00Z',
          'valid_to': '2099-01-31T23:59:59Z',
        },
      ]
    };
  }
}

Widget _app(_ScopedApi api, Map<String, dynamic> capabilities) => ProviderScope(
      child: MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BusinessDashboard(
          employeeAccess: BranchEmployeeAccess(
            api: api,
            token: 'device',
            session: 'employee',
            businessId: 'b',
            profile: {
              'business': {'businessName': 'فرع الاختبار'},
              'staff': {'permissionSchema': 2},
              'capabilities': capabilities,
            },
            lock: () async {},
          ),
        ),
      ),
    );

void main() {
  testWidgets('shared product form submits only the permitted price field',
      (tester) async {
    final api = _ScopedApi();
    await tester
        .pumpWidget(_app(api, {'readMenu': true, 'editProductPrice': true}));
    await tester.pumpAndSettle();

    expect(find.byType(ProductsManagementScreen), findsOneWidget);
    expect(find.text('إضافة منتج'), findsNothing);
    await tester.tap(find.text('وجبة'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductFormScreen), findsOneWidget);
    expect(find.text('اسم المنتج *'), findsNothing);
    expect(find.text('متاح للبيع'), findsNothing);

    await tester.enterText(find.byType(TextFormField), '4200');
    await tester.tap(find.byKey(const ValueKey('product-save')));
    await tester.pumpAndSettle();

    final write =
        api.operations.singleWhere((request) => request['body'] != null);
    expect(write['path'], 'products/p');
    expect(write['session'], 'employee');
    expect(write['token'], 'device');
    expect(write['method'], 'PUT');
    final body = write['body'] as Map;
    expect(body.keys, unorderedEquals(['price', 'requestId', 'businessId']));
    expect(body['price'], 4200);
    expect(body['businessId'], 'b');
  });

  testWidgets('shared product creation sends the authorized branch fields',
      (tester) async {
    final api = _ScopedApi();
    await tester
        .pumpWidget(_app(api, {'readMenu': true, 'createProduct': true}));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة منتج'));
    await tester.pumpAndSettle();
    expect(find.byType(ProductFormScreen), findsOneWidget);
    expect(find.text('اختيار صورة'), findsOneWidget);
    final form = tester.state(find.byType(ProductFormScreen)) as dynamic;
    form.imageBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9ioAAAAASUVORK5CYII=');

    await tester.enterText(
        find.widgetWithText(TextFormField, 'اسم المنتج *'), 'وجبة جديدة');
    final category = find.byType(ProductSheetField);
    await tester.ensureVisible(category);
    await tester.pumpAndSettle();
    await tester.tap(category);
    await tester.pumpAndSettle();
    await tester.tap(find.text('وجبات').last);
    await tester.pumpAndSettle();

    final price =
        find.widgetWithText(TextFormField, 'السعر بالدينار العراقي *');
    await tester.ensureVisible(price);
    await tester.pumpAndSettle();
    await tester.enterText(price, '4200');
    await tester.tap(find.byKey(const ValueKey('product-save')));
    await tester.pumpAndSettle();

    final upload = api.operations.singleWhere(
      (request) => request['path'] == 'products?upload=product-image',
    );
    expect(upload['session'], 'employee');
    expect(upload['body'], containsPair('businessId', 'b'));
    final write = api.operations.singleWhere(
      (request) => request['method'] == 'POST' && request['path'] == 'products',
    );
    expect(write['body'],
        containsPair('imageUrl', 'https://example.invalid/product.jpg'));
    expect(write['session'], 'employee');
    expect(write['path'], 'products');
    expect(write['body'], containsPair('categoryId', 'c'));
    expect(write['body'], containsPair('price', 4200));
    expect(write['body'], containsPair('businessId', 'b'));
  });

  testWidgets(
      'shared discount page hides unauthorized actions and activates via employee session',
      (tester) async {
    final api = _ScopedApi();
    await tester.pumpWidget(
        _app(api, {'readDiscounts': true, 'activateDiscounts': true}));
    await tester.pumpAndSettle();

    expect(find.byType(DiscountManagementPage), findsOneWidget);
    expect(find.text('عرض الفرع'), findsOneWidget);
    expect(find.text('إنشاء خصم'), findsNothing);
    expect(find.byTooltip('تعديل الخصم'), findsNothing);
    expect(find.byTooltip('حذف الخصم'), findsNothing);
    final action = find.byTooltip('تفعيل الخصم');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();

    final write = api.requests
        .singleWhere((request) => request['action'] == 'discounts_status');
    expect(write['session'], 'employee');
    expect(write['token'], 'device');
    expect(write['discountId'], 'd');
    expect(write['baseRevision'], 'r1');
    expect(write['active'], true);
  });
  testWidgets(
      'shared discount editor sends only supported terms and creates an inactive offer',
      (tester) async {
    final api = _ScopedApi();
    await tester.pumpWidget(
        _app(api, {'readDiscounts': true, 'createDiscounts': true}));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إنشاء خصم'));
    await tester.pumpAndSettle();
    expect(find.text('خصم على وجبات محددة'), findsNothing);
    expect(find.text('مراجعة الاتفاقيات التجارية'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'اسم العرض'), 'عرض جديد');
    final submit = find.byKey(const ValueKey('discount-save'));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();

    final write = api.requests
        .singleWhere((request) => request['action'] == 'discounts_create');
    expect(write['session'], 'employee');
    final data = write['data'] as Map;
    expect(data['title'], 'عرض جديد');
    expect(data['type'], 'percentage');
    expect(
        data.keys,
        unorderedEquals([
          'title',
          'description',
          'type',
          'value',
          'minimumOrderAmount',
          'validFrom',
          'validTo'
        ]));
  });
}
