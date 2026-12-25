import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/core/design_system/design_system.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/providers/login_intent_provider.dart';
import 'package:whizz_merchants/screens/auth/auth_screen.dart';
import 'package:whizz_merchants/services/merchant_entry_service.dart';

class EmployeeEntry extends MerchantEntryService {
  final checked = <String>[];

  @override
  Future<MerchantEntryRoles> forPhone(String phone) async {
    checked.add(phone);
    return const MerchantEntryRoles(
      hasIdentity: true,
      owner: false,
      employee: true,
      invitation: false,
    );
  }
}

void main() {
  testWidgets('merchant welcome shows the configured branding around the form',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        locale: Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    final logo = find.byWidgetPredicate((widget) =>
        widget is Image &&
        widget.image is AssetImage &&
        (widget.image as AssetImage).assetName ==
            'assets/images/wizz-wordmark-blue.png');
    final company = find.text('شركة الانطلاق الخاطف');
    final welcome = find.text('مرحبًا بك');
    final subtitle = find.text('ادخل إلى حسابك أو ابدأ بتسجيل نشاطك');
    final footer = find.text('تطبيق التاجر');

    expect(
        tester.getBottomLeft(logo).dy, lessThan(tester.getTopLeft(company).dy));
    expect(tester.getBottomLeft(company).dy,
        lessThan(tester.getTopLeft(welcome).dy));
    expect(tester.getBottomLeft(welcome).dy,
        lessThan(tester.getTopLeft(subtitle).dy));
    expect(tester.getBottomLeft(find.byType(TextFormField)).dy,
        lessThan(tester.getTopLeft(footer).dy));
    final tabs = tester.widget<TabBar>(find.byType(TabBar));
    final indicator = tabs.indicator! as BoxDecoration;
    expect(indicator.borderRadius, AppDimensions.borderRadiusFullValue);
    final roles = tester.widget<SegmentedButton<LoginIntent>>(
      find.byType(SegmentedButton<LoginIntent>),
    );
    expect(roles.style?.side?.resolve({}), BorderSide.none);
    expect(roles.style?.side?.resolve({WidgetState.selected}), BorderSide.none);

    void expectRoundedAction(String label) {
      final action = find.ancestor(
        of: find.text(label),
        matching: find.byType(InkWell),
      );
      expect(tester.widget<InkWell>(action).borderRadius,
          AppDimensions.borderRadiusFullValue);
    }

    expectRoundedAction('إرسال الرمز');
    final indicatorPill = find.descendant(
      of: find.byWidgetPredicate(
        (widget) =>
            widget is AnimatedAlign && widget.child is FractionallySizedBox,
      ),
      matching: find.byType(FractionallySizedBox),
    );
    final phoneField = find.byType(TextFormField);
    final ownerPillX = tester.getCenter(indicatorPill).dx;
    final ownerPhoneY = tester.getTopLeft(phoneField).dy;
    await tester.tap(find.text('موظف'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 125));
    final movingPillX = tester.getCenter(indicatorPill).dx;
    final movingPhoneY = tester.getTopLeft(phoneField).dy;
    expect(movingPillX, lessThan(ownerPillX));
    expect(movingPhoneY, greaterThan(ownerPhoneY));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(phoneField).dy, greaterThan(movingPhoneY));
    expect(tester.getCenter(indicatorPill).dx, lessThan(movingPillX));
    final employeeSignup =
        find.widgetWithText(OutlinedButton, 'إنشاء حساب موظف');
    expect(employeeSignup.hitTestable(), findsOneWidget);
    await tester.tap(find.text('مالك النشاط'));
    await tester.pumpAndSettle();
    expect(employeeSignup.hitTestable(), findsNothing);
    expect(tester.getTopLeft(phoneField).dy, ownerPhoneY);
    await tester.tap(find.text('إنشاء حساب'));
    await tester.pumpAndSettle();
    expect(footer, findsOneWidget);
    expectRoundedAction('إنشاء حساب وتسجيل نشاط جديد');
    final localizations =
        AppLocalizations.of(tester.element(find.byType(AuthScreen)))!;
    for (final feature in [
      localizations.completeBusinessRegistration,
      localizations.secureAndVerified,
      localizations.fullDashboardAccess,
    ]) {
      expect(tester.widget<Text>(find.text(feature)).style?.color,
          WhizzColors.secondary);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('employee selecting owner is redirected before an OTP is sent',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final entry = EmployeeEntry();
    await tester.pumpWidget(ProviderScope(
      overrides: [merchantEntryServiceProvider.overrideWithValue(entry)],
      child: const MaterialApp(
        locale: Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthScreen(initialPhone: '07800000000'),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال الرمز'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(entry.checked, ['+9647800000000']);
    expect(find.text('هذا الرقم مسجّل كموظف'), findsOneWidget);
    await tester.tap(find.text('الدخول كموظف'));
    await tester.pumpAndSettle();
    final container =
        ProviderScope.containerOf(tester.element(find.byType(AuthScreen)));
    expect(container.read(loginIntentProvider), LoginIntent.employee);
    expect(find.text('إرسال الرمز'), findsOneWidget);
  });
}
