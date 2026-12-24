import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/providers/login_intent_provider.dart';
import 'package:whizz_merchants/screens/auth/auth_screen.dart';
import 'package:whizz_merchants/screens/auth/person_registration_screen.dart';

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

    expect(
        tester.getBottomLeft(logo).dy, lessThan(tester.getTopLeft(company).dy));
    expect(tester.getBottomLeft(company).dy,
        lessThan(tester.getTopLeft(welcome).dy));
    expect(tester.getBottomLeft(welcome).dy,
        lessThan(tester.getTopLeft(subtitle).dy));
    expect(find.byType(SegmentedButton<LoginIntent>), findsNothing);

    await tester.enterText(find.byType(TextFormField), '7701234567');
    final context = tester.element(find.byType(AuthScreen));
    await tester.tap(find.text(AppLocalizations.of(context)!.createAccount));
    await tester.pumpAndSettle();

    expect(find.byType(PersonRegistrationScreen), findsOneWidget);
    expect(find.text('الاسم الأول'), findsOneWidget);
    expect(find.text('اسم العائلة'), findsOneWidget);
    expect(find.text('+9647701234567'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(PersonRegistrationScreen), findsNothing);
    expect(find.text('7701234567'), findsOneWidget);
  });
}
