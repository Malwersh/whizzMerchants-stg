import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/main.dart';
import 'package:whizz_merchants/providers/auth_provider_riverpod.dart';
import 'package:whizz_merchants/providers/login_intent_provider.dart';
import 'package:whizz_merchants/providers/business_provider.dart';
import 'package:whizz_merchants/services/app_auth_service.dart';
import 'package:whizz_merchants/services/merchant_entry_service.dart';
import 'package:whizz_merchants/utils/decimal_digits.dart';

void main() {
  test(
      'Iraqi phone forms and mixed decimal digits preserve the same identity input',
      () {
    expect(
        AppAuthService.normalizeIraqiPhone('٠۷٨٠ ٠٠٠٠ ٠٠٠'), '+9647800000000');
    expect(AppAuthService.normalizeIraqiPhone('+٩۶٤ 7800000000'),
        '+9647800000000');
    expect(AppAuthService.normalizeIraqiPhone('078a0000000'), isNull);
    const pasted = TextEditingValue(
        text: '٠۱٢3٤۵', selection: TextSelection.collapsed(offset: 3));
    final formatted = asciiDecimalInputFormatter.formatEditUpdate(
        TextEditingValue.empty, pasted);
    expect(formatted.text, '012345');
    expect(formatted.selection, pasted.selection);
    expect(
        asciiDecimalInputFormatter
            .formatEditUpdate(formatted, TextEditingValue.empty)
            .text,
        isEmpty);
  });

  test(
      'a verification belonging to an earlier challenge is rejected before SDK entry',
      () async {
    final previous = AppAuthService.personalAuthRevision - 1;
    final result = await AppAuthService.confirmPhoneCode('٠۰۰٠00',
        expectedRevision: previous);
    expect(result.success, isFalse);
    expect(result.message, 'CANCELLED');
  });

  Future<void> show(
      WidgetTester tester,
      List<MerchantAdministrationContext> contexts,
      MerchantEntryRoles roles) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'merchant_login_intent': 'owner'});
    final auth = AuthNotifier()..setAuthenticated();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProviderRiverpod.overrideWith((ref) => auth),
        loginIntentProvider.overrideWith((ref) => LoginIntent.owner),
        merchantAdministrationContextsProvider
            .overrideWith((ref) async => contexts),
        merchantSessionRolesProvider.overrideWith((ref) async => roles),
      ],
      child: const MaterialApp(
        locale: Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthGate(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'one authenticated identity sees both administrative contexts without owner priority',
      (tester) async {
    await show(
        tester,
        const [
          MerchantAdministrationContext('a', 'مطعم A', 'مالك النشاط',
              owner: true),
          MerchantAdministrationContext('b', 'مطعم B', 'إدارة مفوّضة',
              owner: false),
        ],
        const MerchantEntryRoles(
            hasIdentity: true, owner: true, employee: true, invitation: false));
    expect(find.text('اختر النشاط والفرع'), findsOneWidget);
    expect(find.text('مطعم A'), findsOneWidget);
    expect(find.text('مطعم B'), findsOneWidget);
    expect(find.text('مطعم C'), findsNothing);
  });

  testWidgets(
      'an operational-only account is denied administration with a next step',
      (tester) async {
    await show(
        tester,
        [],
        const MerchantEntryRoles(
            hasIdentity: true,
            owner: false,
            employee: true,
            invitation: false));
    expect(find.textContaining('صلاحيات تشغيل فقط'), findsOneWidget);
    expect(find.text('اختر النشاط والفرع'), findsNothing);
  });
  testWidgets('delayed eligibility cannot show the previous account contexts',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final auth = AuthNotifier(signOutAction: () async {})..setAuthenticated();
    final previous = Completer<List<MerchantAdministrationContext>>();
    var requests = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProviderRiverpod.overrideWith((_) => auth),
        merchantSessionRolesProvider.overrideWith((_) async =>
            const MerchantEntryRoles(
                hasIdentity: true,
                owner: true,
                employee: true,
                invitation: false)),
        merchantAdministrationContextsProvider.overrideWith((_) async {
          if (++requests == 1) return previous.future;
          return const [
            MerchantAdministrationContext('b', 'Current branch', 'Owner',
                owner: true),
            MerchantAdministrationContext('c', 'Delegated branch', 'Manager',
                owner: false),
          ];
        }),
      ],
      child: const MaterialApp(
        locale: Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthGate(),
      ),
    ));
    await tester.pump();
    expect(requests, 1);
    await auth.signOut();
    await tester.pump();
    auth.setAuthenticated();
    await tester.pump();
    previous.complete(const [
      MerchantAdministrationContext('a', 'Previous branch', 'Owner',
          owner: true),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Previous branch'), findsNothing);
    expect(find.text('Current branch'), findsOneWidget);
  });
  testWidgets('switching workspace drops the previous branch load',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final auth = AuthNotifier()..setAuthenticated();
    final previous = Completer<List<Map<String, dynamic>>>();
    var loads = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProviderRiverpod.overrideWith((_) => auth),
        businessListLoaderProvider.overrideWithValue(() {
          if (++loads == 1) return previous.future;
          return Future.value([
            {'businessId': 'b', 'name': 'Current restaurant content'},
          ]);
        }),
        merchantAdministrationContextsProvider.overrideWith((_) async => const [
              MerchantAdministrationContext('a', 'First context', 'Owner',
                  owner: true),
              MerchantAdministrationContext('b', 'Second context', 'Owner',
                  owner: true),
            ]),
        merchantSessionRolesProvider.overrideWith((_) async =>
            const MerchantEntryRoles(
                hasIdentity: true,
                owner: true,
                employee: false,
                invitation: false)),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthGate(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('First context'));
    await tester.pump();
    await tester.pump();
    expect(loads, 1);
    await tester.tap(find.text('تبديل النشاط أو الفرع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second context'));
    await tester.pump();
    previous.complete([
      {'businessId': 'a', 'name': 'Stale restaurant content'},
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Stale restaurant content'), findsNothing);
    expect(find.text('Current restaurant content'), findsOneWidget);
  });
}
