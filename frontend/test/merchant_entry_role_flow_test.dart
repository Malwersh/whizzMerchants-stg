import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
