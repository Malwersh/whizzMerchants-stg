import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/models/product.dart';
import 'package:whizz_merchants/widgets/owner_offer_preview.dart';

void main() {
  testWidgets('gift picker requires a valid size and restores the selection',
      (tester) async {
    final pizza = Product(
      id: 'pizza',
      name: 'بيتزا',
      description: '',
      price: 10000,
      categoryId: 'food',
      businessId: 'branch',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      optionGroups: const [
        {
          'id': 'size',
          'title': 'الحجم',
          'required': true,
          'options': [
            {'id': 'large', 'name': 'كبير', 'isAvailable': true},
            {'id': 'small', 'name': 'صغير', 'isAvailable': false},
          ],
        },
      ],
    );
    ({String productId, Map<String, List<String>> options})? gift;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              gift = await pickOwnerOfferGift(
                context,
                products: [pizza],
                productId: gift?.productId ?? pizza.id,
                options: gift?.options ?? {},
              );
            },
            child: const Text('افتح منتقي الهدية'),
          ),
        ),
      ),
    ));

    final open = find.text('افتح منتقي الهدية');
    final choose = find.widgetWithText(FilledButton, 'اختيار الهدية');
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(choose).onPressed, isNull);
    expect(find.text('صغير'), findsNothing);
    await tester.tap(find.text('كبير'));
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(gift?.productId, 'pizza');
    expect(gift?.options, {'size': ['large']});

    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(choose).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  for (final mode in ['self', 'gift', 'shared']) {
    final gift = mode == 'gift';
    final shared = mode == 'shared';
    testWidgets(
        'prices Arabic quantities and selected catalog options (mode: $mode)',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(390, shared ? 900 : 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final product = Product(
        id: 'pizza',
        name: 'بيتزا',
        description: '',
        price: 10000,
        categoryId: 'food',
        businessId: 'branch',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        optionGroups: const [
          {
            'id': 'size',
            'title': 'الحجم',
            'required': true,
            'maxSelections': 1,
            'options': [
              {'id': 'large', 'name': 'كبير', 'isAvailable': true},
            ],
          },
        ],
      );
      List<Map<String, dynamic>>? selection;
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: OwnerOfferPreview(
              products: [product],
              plannedSelfFundedBudgetIqd: mode == 'self' ? 1000 : null,
              proposedSharedBudgetIqd:
                  shared ? (merchant: 600, platform: 400) : null,
              price: (items) async {
                selection = items;
                return {
                  'goodsGrossMinor': 20000000,
                  'discountMinor': 1250000,
                  'customerGoodsMinor': 18750000,
                  if (gift)
                    'giftPreview': {
                      'eligible': true,
                      'productId': product.id,
                      'paidBaseMinor': 18000000,
                      'minimumMinor': 15000000,
                    },
                };
              },
            ),
          ),
        ),
      ));
      await tester.tap(find.text('أضف صنفًا'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<Product>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('بيتزا').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '٢');
      await tester.tap(find.text('كبير'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إضافة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('احسب الخصم'));
      await tester.pumpAndSettle();

      expect(selection, [
        {
          'productId': 'pizza',
          'quantity': 2,
          'selectedOptions': {
            'size': ['large']
          },
        }
      ]);
      expect(find.text('ما يدفعه الزبون للأصناف'), findsOneWidget);
      if (gift) {
        expect(find.textContaining('قيمة الأصناف المؤهلة'), findsOneWidget);
        expect(find.text('هدية واحدة · بيتزا'), findsOneWidget);
        expect(find.text('القيمة المرجعية للهدية'), findsOneWidget);
      } else if (shared) {
        expect(find.text('مخصصات الفرع المقترحة'), findsOneWidget);
        expect(find.textContaining('مساهمة وزز المطلوبة:'), findsOneWidget);
        expect(find.textContaining('عند صدور اتفاقية تمويل معتمدة'),
            findsOneWidget);
        expect(
            find.text(
                'قيمة خصم هذه السلة تتجاوز مجموع المخصصات المقترحة للفرع.'),
            findsOneWidget);
      } else {
        expect(find.textContaining('مخصص الفرع المخطّط:'), findsOneWidget);
        expect(find.text('قيمة خصم هذه السلة تتجاوز مخصص الفرع المخطّط.'),
            findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
