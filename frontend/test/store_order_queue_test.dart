import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/core/design_system/design_system.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/models/order.dart';
import 'package:whizz_merchants/screens/orders_page.dart';
import 'package:whizz_merchants/services/branch_device_service.dart';
import 'package:whizz_merchants/services/branch_employee_access.dart';
import 'package:whizz_merchants/widgets/order_card.dart';
import 'package:whizz_merchants/widgets/store_order_queue.dart';

final tabs = {
  'pending': ('قيد الانتظار', 0),
  'confirmed': ('مؤكد', 20),
  'preparing': ('قيد التحضير', 0),
  'ready': ('الطلب جاهز', 0),
};

Order order(int n, {String? shortNumber}) => Order(
      id: 'test-order-$n-1234',
      orderNumber: 'ORD${20000 + n}1234',
      storeOrderNumber: shortNumber,
      businessId: 'fixture-branch',
      customerId: 'fixture-customer',
      customerName: 'حساب الاختبار',
      status: OrderStatus.confirmed,
      createdAt: DateTime(2026, 12, 15, 10, n),
      confirmedAt: DateTime(2026, 12, 15, 10, n),
      totalAmount: 8000,
      deliveryFee: 2500,
      receiptAmounts: const {'subtotal': 5000, 'serviceFee_legacy': 500},
      notes: List.filled(12, 'ملاحظة طلب طويلة').join(' '),
      items: List.generate(
          8,
          (i) => OrderItem(
                id: 'item-$i',
                name: [
                  'بيتزا خضار',
                  'برغر',
                  'وجبة دجاج',
                  'بطاطا',
                  'عصير',
                  'سلطة',
                  'مقبلات',
                  'الصنف الأخير'
                ][i],
                price: 500,
                quantity: 1,
                modifiers: const ['بدون بصل'],
              )),
    );

class _ArchiveApi extends BranchDeviceService {
  final requests = <(String, String?)>[];

  @override
  Future<Map<String, dynamic>> operation(String token, String path,
      {String? session, Map<String, dynamic>? body, String? method}) async {
    expect(token, 'device');
    expect(session, 'operator');
    final route = Uri.parse(path);
    expect(route.path, 'merchant/orders/fixture-branch');
    final status = route.queryParameters['status'];
    if (status == null) return {'orders': []};
    final offset = route.queryParameters['offset'];
    requests.add((status, offset));
    final index = switch (status) {
      'delivered' => offset == null ? 4 : 0,
      'cancelled' => 3,
      'returned' => 2,
      'expired' => 1,
      _ => throw StateError('Unexpected filter $status'),
    };
    return {
      'orders': [
        {
          ...order(index).toJson(),
          'storeOrderNumber': '410$index',
          'storeOrderBusinessDate': '2026-12-15',
          'orderId': 'archive-$index',
          'status': status,
        },
      ],
      if (status == 'delivered' && offset == null) 'nextOffset': 1,
    };
  }
}

Future<void> show(
  WidgetTester tester,
  ValueNotifier<List<Order>> orders,
  GlobalKey boundary, {
  List<String>? actions,
  double scale = 1,
}) async {
  await tester.pumpWidget(ProviderScope(
      child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: DesignSystem.lightTheme.copyWith(
                textTheme: DesignSystem.lightTheme.textTheme
                    .apply(fontFamily: 'Tajawal')),
            debugShowCheckedModeBanner: false,
            locale: const Locale('ar'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
                body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: ValueListenableBuilder(
                valueListenable: orders,
                builder: (context, list, _) => StoreOrderQueue(
                  orders: list,
                  tab: 'confirmed',
                  branchName: 'فرع الاختبار',
                  operatorName: 'محمد علي',
                  operatorRole: 'مدير الفرع',
                  tabs: tabs,
                  selectTab: (_) {},
                  archive: const IconButton(
                      onPressed: null, icon: Icon(Icons.history)),
                  onRefresh: () async {},
                  detail: (order, actionsOnly) => OrderCard(
                    key: ValueKey(order.id),
                    order: order,
                    queueDetail: true,
                    actionsOnly: actionsOnly,
                    onOrderUpdated: (id, _) => actions?.add(id),
                  ),
                ),
              ),
            )),
          ))));
  await tester.pump();
}

Future<void> snapshot(GlobalKey key, String label) async {
  const output = String.fromEnvironment('WIZZ_QUEUE_CAPTURE_DIR');
  if (output.isEmpty) return;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  File('$output/$label.png').writeAsBytesSync(bytes.buffer.asUint8List());
  image.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Tajawal');
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      fonts.addFont(Future.value(ByteData.sublistView(
          File('assets/fonts/Tajawal-$weight.ttf').readAsBytesSync())));
    }
    await fonts.load();
    const iconFile = String.fromEnvironment('WIZZ_QUEUE_ICON_FONT');
    if (iconFile.isNotEmpty) {
      final icons = FontLoader('MaterialIcons');
      icons.addFont(
          Future.value(ByteData.sublistView(File(iconFile).readAsBytesSync())));
      await icons.load();
    }
  });

  testWidgets(
      '20 orders at supported widths and boundaries with selection open',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final orders = ValueNotifier(List.generate(20, order));
    addTearDown(orders.dispose);
    final boundary = GlobalKey();
    tester.view.physicalSize = const Size(390, 844);
    await show(tester, orders, boundary);
    await tester.runAsync(() => snapshot(boundary, 'flutter-phone-390'));
    await tester.tap(find.byKey(ValueKey(order(0).id)));
    await tester.pump();
    await tester.runAsync(() => snapshot(boundary, 'flutter-phone-detail'));
    for (final size in const [
      Size(320, 600),
      Size(844, 390),
      Size(719, 844),
      Size(720, 844),
      Size(820, 1060),
      Size(1024, 768),
      Size(1099, 800),
      Size(1100, 800),
      Size(1280, 800),
      Size(1459, 800),
      Size(1460, 800),
      Size(1600, 900),
      Size(1779, 900),
      Size(1780, 900),
      Size(1920, 1080),
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$size');
      final grid =
          tester.widget<GridView>(find.byType(GridView, skipOffstage: false));
      final count =
          (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount;
      expect(
          count,
          size.width >= 1780
              ? 4
              : size.width >= 1460
                  ? 3
                  : size.width >= 1100
                      ? 2
                      : 1);
      final label =
          {820: 'tablet', 1280: 'cashier', 1920: 'large'}[size.width.toInt()];
      if (label != null)
        await tester.runAsync(() => snapshot(boundary, 'flutter-$label'));
    }
    await show(tester, orders, boundary, scale: 1.6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('archive opens in the queue with mixed statuses and pagination',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _ArchiveApi();
    final boundary = GlobalKey();
    final access = BranchEmployeeAccess(
      api: api,
      token: 'device',
      session: 'operator',
      businessId: 'fixture-branch',
      storeOnly: true,
      lock: () async {},
      profile: {
        'capabilities': {'readOrders': true}
      },
    );
    await tester.pumpWidget(ProviderScope(
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          theme: DesignSystem.lightTheme.copyWith(
            textTheme:
                DesignSystem.lightTheme.textTheme.apply(fontFamily: 'Tajawal'),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                  textStyle: const TextStyle(fontFamily: 'Tajawal')),
            ),
          ),
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: OrdersPage(employeeAccess: access)),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.inventory_2_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('الأحدث أولًا'), findsOneWidget);
    expect(
        api.requests,
        unorderedEquals([
          ('delivered', null),
          ('cancelled', null),
          ('returned', null),
          ('expired', null),
        ]));
    for (final size in const [
      Size(320, 570),
      Size(390, 844),
      Size(844, 390),
      Size(820, 1060),
      Size(1280, 800),
      Size(1920, 1080),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
      if (size.width == 390 || size.width == 1280) {
        await tester.runAsync(
            () => snapshot(boundary, 'archive-${size.width.toInt()}'));
      }
    }
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('archive-4'));
    expect(
        tester.getTopLeft(first).dy,
        lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('archive-3'))).dy));
    await tester.tap(find.text('تحميل طلبات أقدم'));
    await tester.pumpAndSettle();
    expect(api.requests.last, ('delivered', '1'));
    expect(api.requests, hasLength(5));

    await tester.enterText(find.byType(TextField), '٤١٠٠');
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    await tester.tap(find.byKey(const ValueKey('archive-0')));
    await tester.pumpAndSettle();
    expect(find.text('القائمة'), findsOneWidget);
    await tester.tap(find.text('القائمة'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('archive-0')), findsOneWidget);
    await tester.tap(find.byTooltip('مسح البحث'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تصفية الأرشيف'));
    await tester.pumpAndSettle();
    final loc = AppLocalizations.of(tester.element(find.byType(OrdersPage)))!;
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, loc.cancelled));
    await tester.pumpAndSettle();
    expect(api.requests.last, ('cancelled', null));
    expect(first, findsNothing);
    expect(find.byKey(const ValueKey('archive-3')), findsOneWidget);

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    expect(find.text('تفاصيل الطلب'), findsOneWidget);
    expect(find.byType(OrderCard), findsOneWidget);
  });

  testWidgets('empty tab recovers when the first order arrives',
      (tester) async {
    final orders = ValueNotifier<List<Order>>([]);
    addTearDown(orders.dispose);
    await show(tester, orders, GlobalKey());
    expect(find.text('لا توجد طلبات في هذا التبويب'), findsOneWidget);
    expect(find.text('محمد علي · مدير الفرع'), findsOneWidget);
    orders.value = [order(0)];
    await tester.pump();
    expect(find.byKey(ValueKey(order(0).id)), findsOneWidget);
    expect(find.textContaining('ابدأ التحضير'), findsNothing);
  });

  testWidgets(
      'a saved short number is searchable and the action retains its order ID',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final target = order(1, shortNumber: '0427');
    final orders = ValueNotifier([order(0, shortNumber: '0455'), target]);
    addTearDown(orders.dispose);
    await show(tester, orders, GlobalKey());
    await tester.enterText(find.byType(TextField).first, '۰٤۲٧');
    await tester.pump();
    expect(find.byKey(ValueKey(orders.value.first.id)), findsNothing);
    await tester.tap(find.byKey(ValueKey(target.id)));
    await tester.pump();
    expect(find.text('#0427'), findsOneWidget);
    expect(find.text('ابدأ التحضير #0427'), findsOneWidget);
  });

  testWidgets(
      '50 orders, last item, localized search, and stable action target',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final orders = ValueNotifier(List.generate(50, order));
    addTearDown(orders.dispose);
    final actions = <String>[];
    final boundary = GlobalKey();
    await show(tester, orders, boundary, actions: actions);
    final listController =
        tester.widget<GridView>(find.byType(GridView)).controller!;
    listController.jumpTo(listController.position.maxScrollExtent);
    await tester.pump();
    await tester.tap(find.byKey(ValueKey(order(49).id)));
    await tester.pump();
    expect(find.text('#00491234'), findsOneWidget);
    expect(find.text('ابدأ التحضير #00491234'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('عرض بقية الأصناف'),
      180,
      scrollable: find
          .descendant(
              of: find.byType(SingleChildScrollView),
              matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(find.textContaining('عرض بقية الأصناف'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.textContaining('الصنف الأخير'), 220,
        scrollable: find
            .descendant(
                of: find.byType(SingleChildScrollView),
                matching: find.byType(Scrollable))
            .first);
    // Both panels store bool flags while the detail scroll stores a double.
    // Reopen after scrolling and verify those storage entries stay independent.
    final detailScroll = find
        .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('إجمالي الزبون'), 180,
        scrollable: detailScroll);
    await tester.tap(find.text('إجمالي الزبون'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('رسوم الخدمة'), findsOneWidget);
    expect(find.text('رسوم التوصيل'), findsOneWidget);
    await tester.runAsync(() => snapshot(boundary, 'flutter-phone-amount'));
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(order(49).id)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    orders.value = [order(60), ...orders.value];
    await tester.pump();
    await tester.tap(find.textContaining('ابدأ التحضير'));
    expect(actions, [order(49).id]);
    orders.value = orders.value.where((o) => o.id != order(49).id).toList();
    await tester.pump();
    expect(find.textContaining('ابدأ التحضير'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '۲۰۰۰۱۱۲۳۴');
    await tester.pump();
    expect(find.byKey(ValueKey(order(1).id)), findsOneWidget);
    expect(find.byKey(ValueKey(order(2).id)), findsNothing);
    await tester.enterText(find.byType(TextField), '9999');
    await tester.pump();
    expect(find.text('لا توجد نتائج مطابقة'), findsOneWidget);
  });
}
