import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/branch_categories_screen.dart';

void main() {
  testWidgets('category creation sheet validates and can close while editing',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BranchCategoriesScreen(
        businessId: 'branch-a',
        loadCategories: ({businessId}) async {
          expect(businessId, 'branch-a');
          return {
            'success': true,
            'categories': [
              {'categoryId': 'shared', 'categoryName': 'وجبات', 'sortOrder': 0},
            ],
          };
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('قسم عام'), findsOneWidget);
    expect(find.byTooltip('خيارات القسم'), findsNothing);

    await tester.tap(find.text('قسم جديد'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.text('حفظ القسم'));
    await tester.pumpAndSettle();
    expect(find.text('اكتب اسم القسم'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'اسم القسم'), 'بيتزا');
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
