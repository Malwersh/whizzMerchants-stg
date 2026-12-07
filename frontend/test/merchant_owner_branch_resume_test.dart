import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/providers/business_provider.dart';
import 'package:whizz_merchants/providers/session_provider.dart';
import 'package:whizz_merchants/screens/dashboards/business_dashboard.dart';
import 'package:whizz_merchants/screens/merchant_businesses_screen.dart';
import 'package:whizz_merchants/services/branch_session_store.dart';

class _BranchStore extends BranchSessionStore {
  bool cleared = false;

  @override
  Future<StoredBranchSession> read() async => const StoredBranchSession(
        authenticated: true,
        businessId: 'saved-branch',
      );

  @override
  Future<void> save(String id, Map<String, dynamic> data) async {}

  @override
  Future<void> clear() async => cleared = true;
}

void main() {
  const branch = {
    'businessId': 'saved-branch',
    'businessName': 'الفرع المختار سابقًا',
    'status': 'approved',
  };

  Future<SessionNotifier> open(
    WidgetTester tester,
    _BranchStore store,
    Future<List<Map<String, dynamic>>> Function() load,
  ) async {
    final notifier = SessionNotifier(store: store, restoreOnStart: false);
    await notifier.restoreBusinessId();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionProvider.overrideWith((_) => notifier),
        businessListLoaderProvider.overrideWithValue(load),
        businessProvider.overrideWith((_) async => null),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MerchantBusinessesScreen(),
      ),
    ));
    return notifier;
  }

  testWidgets('owner opens the last verified branch and can return to the list',
      (tester) async {
    final store = _BranchStore();
    final notifier = await open(tester, store, () async => [branch]);
    await tester.pumpAndSettle();
    final dashboard = find.byType(BusinessDashboard);
    expect(dashboard, findsOneWidget);
    expect(notifier.state.businessData, branch);

    Navigator.of(tester.element(dashboard)).pop();
    await tester.pumpAndSettle();
    expect(dashboard, findsNothing);
    expect(find.text('مطاعمي وأنشطتي'), findsOneWidget);
    expect(store.cleared, isFalse);
  });

  testWidgets('removed branch is cleared only after a successful list lookup',
      (tester) async {
    final store = _BranchStore();
    var attempt = 0;
    final notifier = await open(tester, store, () async {
      if (++attempt == 1) throw StateError('Temporary lookup failure');
      return [];
    });
    await tester.pumpAndSettle();
    expect(store.cleared, isFalse);
    expect(notifier.state.businessId, 'saved-branch');
    expect(find.byType(BusinessDashboard), findsNothing);

    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(store.cleared, isTrue);
    expect(notifier.state.businessId, isNull);
    expect(find.byType(BusinessDashboard), findsNothing);
  });
}
