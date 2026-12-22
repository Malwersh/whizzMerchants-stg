import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/models/business.dart';
import 'package:whizz_merchants/providers/business_provider.dart';
import 'package:whizz_merchants/providers/branch_device_provider.dart';
import 'package:whizz_merchants/providers/session_provider.dart';
import 'package:whizz_merchants/screens/dashboards/business_dashboard.dart';
import 'package:whizz_merchants/screens/orders_page.dart';
import 'package:whizz_merchants/widgets/merchant_order_board.dart';
import 'package:whizz_merchants/widgets/top_app_bar.dart';

class _LayoutSession extends SessionNotifier {
  _LayoutSession() : super(restoreOnStart: false) {
    state = const Session(isAuthenticated: true, isReady: true);
  }
}

void _switchMode() {}

void main() {
  testWidgets('dashboard keeps the branch and order page across window sizes',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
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
        Icons.tune_rounded,
        Icons.support_agent_outlined,
        Icons.settings_outlined,
        Icons.storefront_outlined,
        Icons.swap_horiz,
      ]) {
        expect(find.descendant(of: header, matching: find.widgetWithIcon(IconButton, icon)).hitTestable(),
            findsOneWidget);
      }
      expect(find.descendant(of: header, matching: find.byIcon(Icons.more_horiz_rounded)),
          findsNothing);
    }

    for (final (size, usesRail) in [
      (const Size(852, 393), false),
      (const Size(820, 1180), merchantDualModePreview),
      (const Size(1180, 820), true),
      (const Size(1440, 900), true),
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(
          find.descendant(
              of: find.byType(TopAppBar), matching: find.text('فرع الاختبار')),
          findsOneWidget);
      if (merchantDualModePreview) {
        expectVisibleActions();
        expect(
            find.descendant(of: orderView, matching: find.text('مراقبة الطلبات')),
            findsOneWidget);
      }
      expect(legacyReturnMenu, findsNothing);
      expect(find.byType(NavigationRail),
          usesRail ? findsOneWidget : findsNothing);
      expect(find.byType(merchantDualModePreview ? NavigationBar : BottomNavigationBar),
          usesRail ? findsNothing : findsOneWidget);
      expect(tester.state(orderView), same(orderPage));
      expect(tester.takeException(), isNull);
    }
    if (merchantDualModePreview) {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in [const Size(320, 640), const Size(1180, 820)]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expectVisibleActions();
        expect(find.text('مراقبة الطلبات'), findsOneWidget);
        expect(tester.state(orderView), same(orderPage));
        expect(tester.takeException(), isNull);
      }
    }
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
