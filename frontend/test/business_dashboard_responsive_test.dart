import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/core/design_system/merchant_management_theme.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/models/business.dart';
import 'package:whizz_merchants/providers/business_provider.dart';
import 'package:whizz_merchants/providers/branch_device_provider.dart';
import 'package:whizz_merchants/providers/session_provider.dart';
import 'package:whizz_merchants/screens/dashboards/business_dashboard.dart';
import 'package:whizz_merchants/screens/orders_page.dart';
import 'package:whizz_merchants/widgets/merchant_order_board.dart';
import 'package:whizz_merchants/widgets/top_app_bar.dart';

import 'package:whizz_merchants/models/order.dart';
import 'package:whizz_merchants/services/order_service.dart';
import 'helpers/merchant_identity_token.dart';

class _MonitorOrders extends OrderService {
  Order order(String reference, OrderStatus status,
          {String branch = 'test-branch'}) =>
      Order(
        id: 'order-$reference',
        businessId: branch,
        customerId: 'customer',
        customerName: 'زبون الاختبار',
        items: [],
        totalAmount: 8000,
        status: status,
        createdAt: DateTime(2026, 12, 21),
        storeOrderNumber: reference,
      );

  @override
  Future<({List<Order> orders, int? nextOffset})> getMerchantOrdersPage(
    String? businessId, {
    String? status,
    int? offset,
    bool reportFailure = false,
    bool administration = false,
  }) async {
    expect(administration, isTrue);
    expect(businessId, 'test-branch');
    return (
      nextOffset: null,
      orders: switch (status) {
        'delivered' => [order('0003', OrderStatus.delivered)],
        'cancelled' || 'reassigning' => <Order>[],
        _ => [
            order('0001', OrderStatus.pending),
            order('0002', OrderStatus.preparing),
            order('0099', OrderStatus.pending, branch: 'another-branch'),
          ],
      }
    );
  }
}

class _LayoutSession extends SessionNotifier {
  _LayoutSession() : super(restoreOnStart: false) {
    state = const Session(isAuthenticated: true, isReady: true);
  }

  @override
  Future<void> onAppResumed() async {}
}

void _switchMode() {}

void main() {
  testWidgets('dashboard keeps the branch and order page across window sizes',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    tester.view.padding = const FakeViewPadding(top: 54);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final branch = Business.fromJson({
      'businessId': 'test-branch',
      'businessName': 'فرع الاختبار',
      'name': 'فرع الاختبار',
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionProvider.overrideWith((ref) => _LayoutSession()),
        businessProvider.overrideWith((ref) async => branch),
      ],
      child: const MaterialApp(
        locale: Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BusinessDashboard(onSwitchMode: _switchMode),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final orderView = find
        .byType(merchantDualModePreview ? MerchantOrderMonitor : OrdersPage);
    if (merchantDualModePreview) {
      expect(find.byType(OrdersPage), findsNothing);
    }
    final orderPage = tester.state(orderView);
    final legacyReturnMenu = find.descendant(
      of: find.byType(TopAppBar),
      matching: find.byIcon(Icons.more_vert),
    );
    expect(legacyReturnMenu, findsNothing);

    void expectVisibleActions() {
      final header = find.byType(TopAppBar);
      for (final icon in [
        Icons.notifications_none_rounded,
        Icons.account_balance_wallet_outlined,
        Icons.support_agent_outlined,
        Icons.storefront_outlined,
        Icons.swap_horiz,
      ]) {
        expect(
            find
                .descendant(
                    of: header, matching: find.widgetWithIcon(IconButton, icon))
                .hitTestable(),
            findsOneWidget);
      }
      final logo = find.byKey(const ValueKey('management-wordmark'));
      final tools = find.descendant(
        of: header,
        matching: find.widgetWithText(TextButton, 'استقبال الطلبات'),
      );
      expect(tester.getTopLeft(logo).dy,
          greaterThanOrEqualTo(tester.view.padding.top));
      expect(tester.getBottomRight(logo).dy,
          lessThan(tester.getTopLeft(tools).dy));
      expect(tools.hitTestable(), findsOneWidget);
      expect(tester.getCenter(logo).dx,
          closeTo(tester.view.physicalSize.width / 2, 1));
      final surface = find.byKey(const ValueKey('management-branch-surface'));
      expect(tester.getTopLeft(surface).dx, 0);
      expect(tester.getSize(surface).width, tester.view.physicalSize.width);
      expect(tester.widget<Image>(logo).color, isNull);
      expect(
        (tester.widget<Image>(logo).image as AssetImage).assetName,
        MerchantManagementTheme.whiteWordmarkAsset,
      );
      expect(
        find.descendant(
          of: header,
          matching: find.widgetWithIcon(IconButton, Icons.settings_outlined),
        ),
        findsNothing,
      );
      expect(
          tester
              .widget<AppBar>(
                  find.descendant(of: header, matching: find.byType(AppBar)))
              .backgroundColor,
          MerchantManagementTheme.navy);
      expect(
          find.descendant(
              of: header, matching: find.byIcon(Icons.more_horiz_rounded)),
          findsNothing);
    }

    if (merchantDualModePreview) expectVisibleActions();

    for (final (size, usesRail) in [
      (const Size(320, 700), false),
      (const Size(390, 844), false),
      (const Size(430, 932), false),
      (const Size(600, 900), false),
      (const Size(768, 1024), false),
      (const Size(1024, 768), !merchantDualModePreview),
      (const Size(1280, 900), !merchantDualModePreview),
      (const Size(852, 393), false),
      (const Size(820, 1180), false),
      (const Size(1180, 820), !merchantDualModePreview),
      (const Size(1440, 900), !merchantDualModePreview),
      if (merchantDualModePreview)
        for (final width in [
          320.0,
          390.0,
          430.0,
          600.0,
          768.0,
          820.0,
          1024.0,
          1280.0,
          1440.0
        ]) ...[
          (Size(width, width * 1.2), false),
          (Size(width, width * .8), false)
        ],
    ]) {
      tester.view.physicalSize = size;
      // Simulate a phone rotated with the camera cutout on one side.
      tester.view.padding = size.height < 500 && size.width >= 600
          ? const FakeViewPadding(top: 0, left: 62, right: 21, bottom: 21)
          : const FakeViewPadding(top: 54);
      await tester.pump();
      expect(
          find.descendant(
              of: find.byType(TopAppBar), matching: find.text('فرع الاختبار')),
          findsOneWidget);
      if (merchantDualModePreview) {
        expectVisibleActions();
        expect(
            find.descendant(
                of: orderView, matching: find.text('مراقبة الطلبات')),
            findsOneWidget);
      }
      expect(legacyReturnMenu, findsNothing);
      expect(find.byType(NavigationRail),
          usesRail ? findsOneWidget : findsNothing);
      expect(
          find.byType(
              merchantDualModePreview ? NavigationBar : BottomNavigationBar),
          usesRail ? findsNothing : findsOneWidget);
      expect(tester.state(orderView), same(orderPage));
      expect(tester.takeException(), isNull, reason: 'Viewport: $size');
    }
    if (merchantDualModePreview) {
      tester.view.physicalSize = const Size(820, 1180);
      await tester.pump();
      final bottom = find.byType(NavigationBar);
      final bottomPosition = tester.getTopLeft(bottom);
      final bottomSize = tester.getSize(bottom);
      for (final (index, label) in [
        (1, 'المنتجات'),
        (2, 'العروض'),
        (3, 'الإعدادات'),
        (0, 'الطلبات')
      ]) {
        await tester
            .tap(find.descendant(of: bottom, matching: find.text(label)));
        await tester.pump();
        expect(tester.widget<NavigationBar>(bottom).selectedIndex, index);
        expect(tester.getTopLeft(bottom), bottomPosition);
        expect(tester.getSize(bottom), bottomSize);
        expect(find.byType(NavigationRail), findsNothing);
        expect(tester.takeException(), isNull);
      }
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final scale in [1.3, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        for (final size in [const Size(320, 700), const Size(1180, 820)]) {
          tester.view.physicalSize = size;
          await tester.pump();
          expectVisibleActions();
          expect(find.text('مراقبة الطلبات'), findsOneWidget);
          expect(tester.state(orderView), same(orderPage));
          expect(tester.takeException(), isNull);
        }
      }
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      tester.view.physicalSize = const Size(393, 852);
      await tester.pump();
      final navigation =
          tester.widget<NavigationBar>(find.byType(NavigationBar));
      navigation.onDestinationSelected!(3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(orderView, findsNothing);
      final hiddenMonitor =
          find.byType(MerchantOrderMonitor, skipOffstage: false);
      expect(tester.state(hiddenMonitor), same(orderPage));
      navigation.onDestinationSelected!(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.state(orderView), same(orderPage));
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'management monitor filters on the page and opens read-only details by width',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'secure_access_token': merchantIdentityToken('access'),
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        merchantOrderMonitorServiceProvider.overrideWithValue(_MonitorOrders()),
        sessionProvider.overrideWith((ref) => _LayoutSession()),
      ],
      child: MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            body: MerchantOrderMonitor(
          businessId: 'test-branch',
          dashboardDesign: true,
        )),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('٠'), findsWidgets);
    expect(find.text('الاستقبال متاح'), findsNothing);
    expect(find.text('#0001'), findsOneWidget);
    expect(find.text('#0099'), findsNothing);
    await tester.tap(find.text('قيد الانتظار'));
    await tester.pumpAndSettle();
    expect(find.text('#0002'), findsNothing);

    await tester.ensureVisible(find.text('#0001'));
    await tester.tap(find.text('#0001'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('تفاصيل الطلب'), findsOneWidget);
    expect(find.text('إلغاء الطلب'), findsNothing);
    await tester.tap(find.byTooltip('إغلاق التفاصيل'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(820, 1180);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('٠').first).style?.fontSize, 28);

    tester.view.physicalSize = const Size(1180, 820);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('٠').first).style?.fontSize, 30);
    await tester.tap(find.text('#0001'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('تفاصيل الطلب'), findsOneWidget);

    await tester.tap(find.text('سجل الطلبات'));
    await tester.pumpAndSettle();
    expect(find.text('#0003'), findsOneWidget);
    expect(find.text('#0001'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('order cards fill each row and retain their natural height',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Finder card(int index) => find.byKey(ValueKey(index));

    for (final (width, columns) in [
      (393.0, 1),
      (768.0, 2),
      (1280.0, 3),
      (1600.0, 4)
    ]) {
      tester.view.physicalSize = Size(width, 970);
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MerchantOrderBoard(
            itemCount: 7,
            itemBuilder: (_, index) => SizedBox(
              key: ValueKey(index),
              height: index == 0 ? 270 : 100,
            ),
          ),
        ),
      ));
      await tester.pump();
      final first = tester.getRect(card(0));
      expect(first.height, 270);
      for (var i = 1; i < columns; i++) {
        final sibling = tester.getRect(card(i));
        expect(sibling.top, first.top);
        expect(sibling.right, lessThan(first.left));
        expect(sibling.height, 100);
      }
      final next = tester.getRect(card(columns));
      expect(next.top, greaterThan(first.bottom));
      expect(next.right, first.right);
      expect(tester.takeException(), isNull);
    }
  });
}
