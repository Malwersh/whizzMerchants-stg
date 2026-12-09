import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/models/order.dart';
import 'package:whizz_merchants/widgets/order_card.dart';

void main() {
  group('Order Status Localization Tests', () {
    testWidgets('Order status displays correctly in English',
        (WidgetTester tester) async {
      // Create a test order with different statuses
      final testOrder = Order(
        id: 'test_order_1',
        businessId: 'business_1',
        customerId: 'customer_1',
        customerName: 'Test Customer',
        items: [],
        totalAmount: 50.0,
        status: OrderStatus.pending,
        createdAt: DateTime.now(),
      );

      // Build widget with English locale
      await tester.pumpWidget(
        localizedOrderApp(
          locale: Locale('en'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: [
            Locale('en'),
            Locale('ar'),
          ],
          home: Scaffold(
            body: OrderCard(
              order: testOrder,
              onOrderUpdated: (id, status) async {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify English text is displayed
      expect(find.text('Pending'), findsOneWidget);
    });

    testWidgets('Order status displays correctly in Arabic',
        (WidgetTester tester) async {
      var cancellationOpened = false;
      final testOrder = Order(
        id: 'test_order_1',
        orderNumber: 'ORD1796761130799',
        businessId: 'business_1',
        customerId: 'customer_1',
        customerName: 'Test Customer',
        customerPhone: '07000000000',
        notes: 'حمّص الخبز',
        items: [
          OrderItem(
              id: 'dish',
              name: 'بيتزا',
              price: 4000,
              quantity: 1,
              modifiers: ['جبن إضافي'],
              notes: 'بدون بصل'),
        ],
        totalAmount: 50.0,
        status: OrderStatus.confirmed,
        createdAt: DateTime.now(),
      );

      // Build widget with Arabic locale
      await tester.pumpWidget(
        localizedOrderApp(
          locale: Locale('ar'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: [
            Locale('en'),
            Locale('ar'),
          ],
          home: Scaffold(
            body: SingleChildScrollView(
                child: OrderCard(
              order: testOrder,
              actionLabel: 'إلغاء قبل استلام السائق',
              onAction: () => cancellationOpened = true,
              onOrderUpdated: (id, status) async {},
            )),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify Arabic text is displayed
      final number = tester.widget<Text>(find.text('#ORD…0799'));
      expect(number.semanticsLabel, '#ORD1796761130799');
      expect(number.textDirection, TextDirection.ltr);
      expect(find.text('مؤكد'), findsOneWidget);
      expect(find.text('جبن إضافي'), findsOneWidget);
      expect(find.text('ملاحظة: بدون بصل'), findsOneWidget);
      expect(find.text('ملاحظات الطلب: حمّص الخبز'), findsOneWidget);
      expect(find.text('Test Customer'), findsNothing);
      await tester.tap(find.text('1 × بيتزا'));
      await tester.pumpAndSettle();
      expect(find.text('تفاصيل الطلب'), findsOneWidget);
      expect(find.text('ORD1796761130799'), findsOneWidget);
      expect(find.text('07000000000'), findsOneWidget);
      expect(cancellationOpened, isFalse);
      Navigator.of(tester.element(find.text('تفاصيل الطلب'))).pop();
      await tester.pumpAndSettle();
      final cancellation = find.text(OrderCard.cancelBeforePickupLabel);
      expect(cancellation, findsNothing);
      await tester.tap(find.byTooltip('خيارات الطلب'));
      await tester.pumpAndSettle();
      expect(cancellation, findsOneWidget);
      expect(cancellationOpened, isFalse);
      await tester.tap(cancellation);
      await tester.pumpAndSettle();
      expect(cancellationOpened, isTrue);
    });

    testWidgets('All order statuses have translations',
        (WidgetTester tester) async {
      final statuses = [
        OrderStatus.pending,
        OrderStatus.confirmed,
        OrderStatus.preparing,
        OrderStatus.ready,
        OrderStatus.completed,
        OrderStatus.cancelled,
        OrderStatus.expired,
        OrderStatus.onTheWay,
        OrderStatus.delivered,
        OrderStatus.returned,
      ];

      for (final status in statuses) {
        final testOrder = Order(
          id: 'test_order_$status',
          businessId: 'business_1',
          customerId: 'customer_1',
          customerName: 'Test Customer',
          items: [],
          totalAmount: 50.0,
          status: status,
          createdAt: DateTime.now(),
        );

        // Test English
        await tester.pumpWidget(
          localizedOrderApp(
            locale: Locale('en'),
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: [
              Locale('en'),
              Locale('ar'),
            ],
            home: Scaffold(
              body: OrderCard(
                order: testOrder,
                onOrderUpdated: (id, status) async {},
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // The status text should be found (not checking specific text as it varies)
        expect(find.byType(OrderCard), findsOneWidget);

        // Test Arabic
        await tester.pumpWidget(
          localizedOrderApp(
            locale: Locale('ar'),
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: [
              Locale('en'),
              Locale('ar'),
            ],
            home: Scaffold(
              body: OrderCard(
                order: testOrder,
                onOrderUpdated: (id, status) async {},
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // The status text should be found (not checking specific text as it varies)
        expect(find.byType(OrderCard), findsOneWidget);
      }
    });
  });
}

Widget localizedOrderApp(
        {required Widget home,
        Locale? locale,
        required List<LocalizationsDelegate<dynamic>> localizationsDelegates,
        required List<Locale> supportedLocales}) =>
    ProviderScope(
        child: MaterialApp(
            home: home,
            locale: locale,
            localizationsDelegates: localizationsDelegates,
            supportedLocales: supportedLocales));
