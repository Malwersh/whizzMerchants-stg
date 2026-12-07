import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/providers/auth_provider_riverpod.dart';
import 'package:whizz_merchants/screens/merchant_owner_branches_screen.dart';
import 'package:whizz_merchants/screens/merchant_payouts_screen.dart';
import 'package:whizz_merchants/screens/wallet_transfer_screen.dart';
import 'package:whizz_merchants/services/merchant_financial_session_state.dart';

class _OwnerAuth extends AuthNotifier {
  _OwnerAuth() : super(signOutAction: () async {}) {
    state = const AuthState(
      status: AuthStatus.authenticated,
      currentUser: {'sub': 'test-owner'},
    );
  }
}

void main() {
  const branches = [
    {
      'businessId': 'approved-branch',
      'businessName': 'الفرع المعتمد',
      'status': 'approved'
    },
    {
      'businessId': 'pending-branch',
      'businessName': 'الفرع قيد المراجعة',
      'status': 'pending'
    },
  ];

  testWidgets(
      'owner finance retries branch lookup before opening the financial gate',
      (tester) async {
    var attempts = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: MerchantOwnerBranchesScreen.finance(loadBranches: () async {
          if (++attempts == 1) throw StateError('branch lookup unavailable');
          return branches;
        }),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('تعذر تحميل فروعك المعتمدة.'), findsOneWidget);
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('الفرع المعتمد'), findsOneWidget);
    expect(find.text('الفرع قيد المراجعة'), findsNothing);
    expect(find.text('تحويل رصيد المحفظة'), findsOneWidget);
    await tester.tap(find.text('المستحقات والتسويات'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<MerchantPayoutsScreen>(find.byType(MerchantPayoutsScreen))
            .businessId,
        'approved-branch');
    expect(find.text('التحقق المالي'), findsOneWidget);
  });

  testWidgets(
      'owner team page displays branch selection without employee instructions',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home:
          MerchantOwnerBranchesScreen.staff(loadBranches: () async => branches),
    ));
    await tester.pumpAndSettle();
    expect(find.text('فرق الفروع والدعوات'), findsOneWidget);
    expect(find.text('الفرع المعتمد'), findsOneWidget);
    expect(find.text('الفرع قيد المراجعة'), findsNothing);
    expect(find.textContaining('PIN'), findsNothing);
  });
  testWidgets(
      'locked branch explains verification in a sheet before opening transfer',
      (tester) async {
    final session = MerchantFinancialSessionState.instance;
    session.clear();
    // Verification for another branch cannot open this wallet.
    session.grant(
      owner: 'test-owner',
      branch: 'another-branch',
      device: 'test-device',
      token: 'test-token',
      expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [authProviderRiverpod.overrideWith((_) => _OwnerAuth())],
      child: MaterialApp(
        home: MerchantOwnerBranchesScreen.finance(
            loadBranches: () async => branches),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحويل رصيد المحفظة'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('التحقق المالي مطلوب'), findsOneWidget);
    expect(find.text('إرسال رمز للمالك'), findsOneWidget);
    expect(find.byType(WalletTransferScreen), findsNothing);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(WalletTransferScreen), findsNothing);
    expect(find.text('الفرع المعتمد'), findsOneWidget);
    session.clear();
  });

  testWidgets(
      'transfer opens directly with valid verification for the same branch',
      (tester) async {
    final session = MerchantFinancialSessionState.instance;
    session.grant(
      owner: 'test-owner',
      branch: 'approved-branch',
      device: 'test-device',
      token: 'test-token',
      expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [authProviderRiverpod.overrideWith((_) => _OwnerAuth())],
      child: MaterialApp(
        home: MerchantOwnerBranchesScreen.finance(
            loadBranches: () async => branches),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحويل رصيد المحفظة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(WalletTransferScreen), findsOneWidget);
    expect(find.text('محفظة المطعم'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    session.clear();
  });
}
