import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/merchant_owner_branches_screen.dart';
import 'package:whizz_merchants/screens/merchant_payouts_screen.dart';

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
}
