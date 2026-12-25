import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/providers/auth_provider_riverpod.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/screens/analytics_page.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';
import 'package:whizz_merchants/services/merchant_financial_session_state.dart';
import 'package:whizz_merchants/screens/merchant_payouts_screen.dart';
import 'package:whizz_merchants/screens/settlement_schedules_screen.dart';
import 'package:whizz_merchants/screens/commercial_agreements_screen.dart';
import 'package:whizz_merchants/widgets/merchant_financial_gate.dart';

class Owner extends AuthNotifier {
  Owner() : super(signOutAction: () async {}) {
    state = const AuthState(
        status: AuthStatus.authenticated, currentUser: {'sub': 'owner'});
  }
}

class NoRead extends PersonOnboardingService {
  int reads = 0;
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    reads++;
    throw StateError('protected data requested before unlock');
  }
}

void main() {
  testWidgets(
      'enabled rollout gates protected owner screens before a data request',
      (tester) async {
    final api = NoRead();
    for (final screen in <Widget>[
      MerchantPayoutsScreen(businessId: 'branch', service: api),
      SettlementSchedulesScreen(businessId: 'branch', service: api),
      if (!AppConfig.isProduction)
        CommercialAgreementsScreen(businessId: 'branch', service: api),
      const AnalyticsPage(businessId: 'branch', businessName: 'Test branch')
    ]) {
      MerchantFinancialSessionState.instance.clear();
      await tester.pumpWidget(ProviderScope(
          overrides: [authProviderRiverpod.overrideWith((_) => Owner())],
          child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: screen)));
      await tester.pump();
      expect(find.byType(MerchantFinancialGate), findsOneWidget);
      expect(api.reads, 0);
      await tester.pumpWidget(const SizedBox());
    }
  }, skip: !merchantFinancialLockEnabled);
  testWidgets(
      'branch analytics keep a back affordance while financially locked',
      (tester) async {
    MerchantFinancialSessionState.instance.clear();
    await tester.pumpWidget(ProviderScope(
      overrides: [authProviderRiverpod.overrideWith((_) => Owner())],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(builder: (context) {
          return TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const AnalyticsPage(
                businessId: 'branch',
                businessName: 'Test branch',
              ),
            )),
            child: const Text('Open analytics'),
          );
        }),
      ),
    ));
    await tester.tap(find.text('Open analytics'));
    await tester.pumpAndSettle();
    expect(find.byType(MerchantFinancialGate), findsOneWidget);
    expect(find.text('Test branch'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Open analytics'), findsOneWidget);
  }, skip: !merchantFinancialLockEnabled);
}
