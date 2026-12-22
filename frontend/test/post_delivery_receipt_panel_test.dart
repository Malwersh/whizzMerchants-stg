import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:whizz_merchants/core/design_system/design_system.dart';
import 'package:whizz_merchants/screens/post_delivery_receipt_panel.dart';
import 'package:whizz_merchants/services/order_returns_service.dart';

class _ReceiptTestNetwork extends HttpOverrides {}

void _connectedReceiptTest() {
  const port = int.fromEnvironment('WIZZ_RECEIPT_LOCAL_PORT');
  const orderId = String.fromEnvironment('WIZZ_RECEIPT_ORDER_ID');
  const branchId = String.fromEnvironment('WIZZ_RECEIPT_BRANCH_ID');
  const token = String.fromEnvironment('WIZZ_RECEIPT_LOCAL_TOKEN');
  testWidgets('records the checkout order return through the branch UI',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final completedReads = Zone.root.run(Completer<void>.new);
    final completedWrite = Zone.root.run(Completer<void>.new);
    final service = OrderReturnsService(deviceCall: (operation, body) async {
      final response = await Zone.root.run(
        () => HttpOverrides.runWithHttpOverrides(() async {
          final client = HttpClient();
          try {
            final request = await client.postUrl(Uri(
              scheme: 'http',
              host: '127.0.0.1',
              port: port,
              path: '/$operation',
            ));
            request.headers
                .set(HttpHeaders.authorizationHeader, 'Bearer $token');
            request.headers.contentType = ContentType.json;
            request.write(jsonEncode(body));
            final response = await request.close();
            return jsonDecode(await response.transform(utf8.decoder).join())
                as Map<String, dynamic>;
          } finally {
            client.close(force: true);
          }
        }, _ReceiptTestNetwork()),
      );
      if (operation == 'read_post_delivery_return' &&
          !completedReads.isCompleted) {
        completedReads.complete();
      }
      if (operation == 'record_post_delivery_receipt') {
        completedWrite.complete();
      }
      return response;
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: SingleChildScrollView(
            child: PostDeliveryReceiptPanel(
              orderId: orderId,
              branchId: branchId,
              service: service,
            ),
          ),
        ),
      ),
    ));
    await tester.runAsync(
        () => completedReads.future.timeout(const Duration(seconds: 10)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(RegExp(r'^زد كمية')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تالفة'));
    await tester.pumpAndSettle();
    final confirm = find.text('تأكيد استلام المرتجع');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ المحضر'));
    await tester.pump();
    await tester.runAsync(
        () => completedWrite.future.timeout(const Duration(seconds: 10)));
    await tester.pumpAndSettle();
    expect(find.text('سُجّل الاستلام'), findsOneWidget);
  }, skip: port == 0);
}

void main() {
  _connectedReceiptTest();
  for (final width in [320.0, 390.0, 820.0, 840.0, 1024.0, 1366.0]) {
    testWidgets('receipt fits $width with enlarged text and a large quantity',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = OrderReturnsService(deviceCall: (operation, body) async {
        expect(operation, 'read_post_delivery_return');
        return {
          'success': true,
          'orderId': 'order-test',
          'orderNumber': '#0042',
          'caseId': 'complaint-1',
          'version': 4,
          'status': 'PARTIALLY_RECEIVED',
          'lines': [
            {
              'lineId': 'small',
              'name': 'بيتزا خضار',
              'options': ['حجم صغير'],
              'expectedQty': 2,
              'receivedQty': 1
            },
            {
              'lineId': 'large',
              'name': 'بيتزا خضار',
              'options': ['حجم كبير'],
              'expectedQty': 100,
              'receivedQty': 0
            },
          ],
        };
      });
      await tester.pumpWidget(MaterialApp(
        theme: DesignSystem.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
            body: Directionality(
          textDirection: TextDirection.rtl,
          child: SingleChildScrollView(
              child: PostDeliveryReceiptPanel(
            orderId: 'order-test',
            branchId: 'branch-original',
            service: service,
          )),
        )),
      ));
      await tester.pumpAndSettle();
      Finder increment(String variant) => find.byWidgetPredicate(
            (widget) =>
                widget is IconButton &&
                widget.tooltip == 'زد كمية بيتزا خضار · $variant',
          );
      final small = increment('حجم صغير');
      final large = increment('حجم كبير');
      await tester.ensureVisible(small);
      await tester.tap(small);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(small).onPressed, isNull);
      await tester.ensureVisible(large);
      await tester.tap(large);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(large).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'closed complaint keeps receipt figures and removes intake actions',
      (tester) async {
    final service = OrderReturnsService(deviceCall: (operation, body) async {
      expect(operation, 'read_post_delivery_return');
      return {
        'success': true,
        'orderId': 'order-test',
        'orderNumber': '#0042',
        'status': 'PARTIALLY_RECEIVED',
        'receivingClosed': true,
        'lines': [
          {
            'lineId': 'line',
            'name': 'بيتزا',
            'expectedQty': 2,
            'receivedQty': 1,
          }
        ],
      };
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PostDeliveryReceiptPanel(
            orderId: 'order-test',
            branchId: 'branch-original',
            service: service,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('أُغلقت معالجة المرتجع'), findsOneWidget);
    expect(find.text('استُلم سابقًا'), findsOneWidget);
    expect(find.byTooltip('زد كمية بيتزا'), findsNothing);
    expect(find.text('تأكيد استلام المرتجع'), findsNothing);
    expect(find.text('تسجيل اختلاف'), findsNothing);
  });

  testWidgets('records partial receipt and reconciles a lost response',
      (tester) async {
    const evidence = String.fromEnvironment('OFFERS_NEXT_BATCH_EVIDENCE');
    if (evidence.isNotEmpty) {
      await tester.runAsync(() async {
        final font = FontLoader('Tajawal')
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Bold.ttf'));
        await font.load();
        await (FontLoader('MaterialIcons')
              ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
            .load();
      });
    }
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final boundary = GlobalKey();
    int writes = 0;
    Map<String, dynamic>? submission;
    final service = OrderReturnsService(deviceCall: (operation, body) async {
      expect(body['branchId'], 'branch-original');
      expect(body['orderId'], 'order-test');
      if (operation == 'record_post_delivery_receipt') {
        writes++;
        submission = body;
        throw Exception('response lost after commit');
      }
      expect(operation, 'read_post_delivery_return');
      return {
        'success': true,
        'orderId': 'order-test',
        'orderNumber': '#0042',
        'caseId': 'complaint-1',
        'version': submission == null ? 1 : 2,
        'status':
            submission == null ? 'AWAITING_RECEIPT' : 'PARTIALLY_RECEIVED',
        if (submission != null)
          'lastReceipt': {'receiptId': submission!['requestId']},
        'lines': [
          {
            'lineId': 'item-large',
            'name': 'بيتزا خضار',
            'options': ['حجم كبير'],
            'expectedQty': 2,
            'receivedQty': submission == null ? 0 : 1,
          },
        ],
      };
    });
    final theme = DesignSystem.lightTheme;
    await tester.pumpWidget(MaterialApp(
      theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'Tajawal')),
      home: RepaintBoundary(
        key: boundary,
        child: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: SingleChildScrollView(
              child: PostDeliveryReceiptPanel(
                orderId: 'order-test',
                branchId: 'branch-original',
                service: service,
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final action = find.ancestor(
      of: find.text('تأكيد استلام المرتجع'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    expect(tester.widget<FilledButton>(action).onPressed, isNull);
    expect(find.text('تم التوصيل'), findsOneWidget);
    expect(find.text('استُلم سابقًا'), findsOneWidget);
    final increment = find.byTooltip('زد كمية بيتزا خضار · حجم كبير');
    await tester.tap(increment);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(action).onPressed, isNull);
    await tester.tap(find.text('تالفة'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(writes, 0);
    expect(find.textContaining('المتبقي بعد الحفظ'), findsOneWidget);
    await tester.tap(find.text('حفظ المحضر'));
    await tester.pumpAndSettle();

    expect(writes, 1);
    expect(submission?['caseId'], 'complaint-1');
    expect(submission?['expectedVersion'], 1);
    expect(submission?['items'], [
      {
        'lineId': 'item-large',
        'receivedQty': 1,
        'condition': 'DAMAGED',
        'unitConditions': ['DAMAGED']
      },
    ]);
    expect(find.text('استلام جزئي'), findsOneWidget);
    expect(find.text('سُجّل الاستلام'), findsOneWidget);
    expect(find.text('استُلم سابقًا'), findsOneWidget);
    expect(tester.widget<FilledButton>(action).onPressed, isNull);
    if (evidence.isNotEmpty) {
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$evidence/postdelivery-partial.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
  });
}
