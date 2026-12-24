import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/widgets/merchant_offer_cover.dart';

void main() {
  test('keeps stable media URLs and restores explicit deletion', () {
    expect(merchantOfferImageUrl('https://menu.example/photo.jpg'),
        'https://menu.example/photo.jpg');
    expect(
        merchantOfferImageUrl(
            'https://menu.example/photo.jpg?X-Amz-Expires=60'),
        isNull);
    expect(
        MerchantOfferCoverChoice.restore(
          const MerchantOfferCoverChoice('none').toJson(),
          null,
          'https://menu.example/previous.jpg',
        ).source,
        'none');
  });

  for (final width in [
    320,
    360,
    390,
    430,
    600,
    768,
    820,
    940,
    1024,
    1280,
    1366
  ]) {
    testWidgets('cover picker fits width $width with large Arabic text',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var choice = const MerchantOfferCoverChoice('automatic');
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: StatefulBuilder(
              builder: (context, setState) => MerchantOfferCover(
                choice: choice,
                automaticPhoto: null,
                menu: const [],
                enabled: true,
                onChanged: (value) => setState(() => choice = value),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.widgetWithText(FilledButton, 'اختيار صورة'));
      await tester.pumpAndSettle();
      expect(find.text('رفع صورة من الجهاز'), findsOneWidget);
      expect(find.byType(width >= 600 ? Dialog : BottomSheet), findsOneWidget);
      await tester.tap(find.text('اختيار من المنيو'));
      await tester.pumpAndSettle();
      expect(find.text('لا توجد صور أصناف متاحة لهذا الفرع.'), findsOneWidget);
      expect(choice.source, 'automatic');
      expect(tester.takeException(), isNull);
    });
  }
}
