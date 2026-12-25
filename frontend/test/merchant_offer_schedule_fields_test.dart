import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/merchant_offers_studio.dart';
import 'package:whizz_merchants/widgets/merchant_offer_schedule_fields.dart';

void main() {
  testWidgets('owner can set an exact cutoff or include the whole final day',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final start = DateTime.utc(2026, 12, 31, 17, 25, 30);
    var end = DateTime.utc(2027, 1, 1, 21);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => Column(
            children: [
              MerchantOfferScheduleFields(
                from: start,
                to: end,
                onStartChanged: (_) {},
                onEndChanged: (value) => setState(() => end = value),
              ),
              Text(offerScheduleLabel(context, start, end)),
            ],
          ),
        ),
      ),
    ));

    expect(find.textContaining('نهاية يوم 01/01/2027'), findsOneWidget);
    await tester.tap(find.text('نهاية اليوم'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), '22');
    await tester.enterText(fields.at(1), '15');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(end, DateTime.utc(2027, 1, 1, 19, 15));
    expect(find.textContaining('01/01/2027، 22:15'), findsOneWidget);

    await tester.tap(find.text('حتى نهاية اليوم'));
    await tester.pumpAndSettle();
    expect(end, DateTime.utc(2027, 1, 1, 21));
    expect(tester.takeException(), isNull);
  });
}
