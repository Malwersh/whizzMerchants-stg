import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/models/order.dart';
import 'package:whizz_merchants/services/kitchen_dispatch_service.dart';
import 'package:whizz_merchants/services/order_print_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Order order(
          {String branch = 'a',
          OrderStatus status = OrderStatus.confirmed,
          String method = 'cod',
          String? paymentStatus = 'pending'}) =>
      Order(
          id: 'o1',
          businessId: branch,
          customerId: 'c1',
          customerName: 'زبون',
          items: [
            OrderItem(
                id: 'p',
                name: 'بيتزا',
                price: 8000,
                quantity: 2,
                modifiers: ['حجم كبير', 'جبن إضافي'],
                notes: 'بدون بصل')
          ],
          totalAmount: 17500,
          paymentMethod: method,
          paymentStatus: paymentStatus,
          confirmedAt: DateTime.utc(2026, 11, 10, 10),
          estimatedReadyAt: DateTime.utc(2026, 11, 10, 10, 20),
          deliveryFee: 1500,
          status: status,
          updatedAt: DateTime.now().add(const Duration(minutes: 1)),
          createdAt: DateTime(2026, 11, 10));
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('a saved gift appears once on each receipt without raising the total',
      () {
    final original = order();
    final gifted = Order.fromJson({
      ...original.toJson(),
      'items': [
        ...original.items.map((item) => item.toJson()),
        {
          'itemId': 'p',
          'name': 'بيتزا',
          'quantity': 1,
          'unitPrice': 0,
          'benefitKind': 'MERCHANT_GIFT',
        },
      ],
    });
    final restored = Order.fromJson(gifted.toJson());
    expect(restored.totalAmount, original.totalAmount);
    expect(restored.items.last.totalPrice, 0);
    for (final type in ['kitchen', 'customer']) {
      final lines = OrderPrintService.lines(restored, type);
      expect(lines.where((line) => line.contains('بيتزا · هدية')), hasLength(1));
    }
  });
  test('the saved short number prints on both receipts and survives reprint',
      () {
    final saved = Order.fromJson({
      'orderId': 'o1',
      'businessId': 'a',
      'orderNumber': 'ORD1797313506576',
      'storeOrderNumber': '0427',
      'storeOrderBusinessDate': '2026-12-15',
    }).copyWith(status: OrderStatus.confirmed);
    final kitchen = OrderPrintService.lines(saved, 'kitchen');
    final customer = OrderPrintService.lines(saved, 'customer', reprint: true);
    expect(kitchen, contains('طلب #0427'));
    expect(customer, contains('طلب #0427'));
    expect(customer.last, 'مرجع الدعم: ORD1797313506576');
    expect(saved.displayOrderNumber, 'ORD1797313506576');
    expect(saved.queueOrderNumber, '0427');
    expect(OrderPrintService.lines(order(), 'kitchen'), contains('طلب #o1'));
  });
  test(
      'rollback ignores orders accepted before the cutoff even if later updated',
      () async {
    await KitchenDispatchService.save(
      const KitchenSettings(printers: [
        KitchenPrinter(name: 'Blocked', ip: '127.0.0.1'),
      ]),
      businessId: 'a',
    );
    final old = order()
        .copyWith(updatedAt: DateTime.now().add(const Duration(days: 1)));
    await OrderPrintService.observe([old], 'a', acceptedAfter: old.confirmedAt);
    expect(await OrderPrintService.journal('a'), isEmpty);
  });
  test('revoked print access stops dispatch before a journal write', () async {
    await KitchenDispatchService.save(
      const KitchenSettings(printers: [
        KitchenPrinter(name: 'Disabled by access', ip: '127.0.0.1'),
      ]),
      businessId: 'a',
    );
    await expectLater(
      OrderPrintService.printOrder(order(), verifyAccess: () async {
        throw StateError('SESSION_REVOKED');
      }),
      throwsA(isA<StateError>()
          .having((e) => e.message, 'message', 'SESSION_REVOKED')),
    );
    expect(await OrderPrintService.journal('a'), isEmpty);
  });
  test(
      'branch printer settings are isolated and legacy settings are not adopted',
      () async {
    const settings = KitchenSettings(printers: [
      KitchenPrinter(name: 'A', ip: '127.0.0.1', ticketType: 'both')
    ]);
    await KitchenDispatchService.save(settings);
    expect(
        (await KitchenDispatchService.load(businessId: 'a')).printers, isEmpty);
    await KitchenDispatchService.save(settings, businessId: 'a');
    expect(
        (await KitchenDispatchService.load(businessId: 'a'))
            .printers
            .single
            .ticketType,
        'both');
    expect(
        (await KitchenDispatchService.load(businessId: 'b')).printers, isEmpty);
  });
  test('customer thermal receipt has item totals and separate amount columns',
      () {
    final lines = OrderPrintService.lines(order(), 'customer');
    expect(lines, contains('زبون'));
    expect(
        lines.take(4), ['وصل الزبون', 'شركة الانطلاق الخاطف', 'توصيل', 'زبون']);

    expect(lines, contains('٢ × بيتزا\t١٦٬٠٠٠ د.ع'));
    expect(lines, contains('الإجمالي\t١٧٬٥٠٠ د.ع'));
    expect(OrderPrintService.lines(order(), 'kitchen').join(''),
        isNot(contains('سعر الوحدة')));
  });
  test('customer header omits driver and preserves address and both note types',
      () {
    final o = order().copyWith(
        driverName: 'اسم السائق الخاص',
        customerAddress: 'حي الجمعية، قرب المدرسة',
        notes: 'بدون ملح');
    final ticket = OrderPrintService.lines(o, 'customer');
    expect(ticket.join('\n'), isNot(contains('اسم السائق الخاص')));
    expect(ticket, contains('حي الجمعية، قرب المدرسة'));
    expect(ticket, contains('ملاحظات للمطعم: بدون ملح'));
    expect(ticket.last, 'الإجمالي\t١٧٬٥٠٠ د.ع');
  });
  test(
      'receipt itemizes fees discount and tip and rejects unexplained difference',
      () {
    final o = Order.fromJson({
      ...order().toJson(),
      'totalAmount': 18000,
      'receiptAmounts': {},
      'pricing': {
        'goodsSubtotal': 16000000,
        'serviceFee': 500000,
        'discount': 1000000,
        'tip': 1000000
      }
    });
    final text = OrderPrintService.lines(o, 'customer').join('\n');
    expect(text, contains('رسوم الخدمة\t٥٠٠ د.ع'));
    expect(text, contains('الخصم\t−١٬٠٠٠ د.ع'));
    expect(text, contains('إكرامية السائق\t١٬٠٠٠ د.ع'));
    expect(text, contains('الإجمالي\t١٨٬٠٠٠ د.ع'));
    expect(
        () =>
            OrderPrintService.lines(o.copyWith(totalAmount: 18500), 'customer'),
        throwsStateError);
  });
  test('the customer receipt preserves signed rounding from canonical pricing',
      () {
    for (final minor in [-250, 500]) {
      final initial = Order.fromJson({
        ...order().toJson(),
        'totalAmount': 17500 + minor / 1000,
        'pricing': {'rounding': minor},
      });
      final restored = Order.fromJson(initial.toJson()).copyWith();
      final customer = OrderPrintService.lines(restored, 'customer').join('\n');
      expect(
          customer,
          contains(
              minor < 0 ? 'فرق التقريب\t-٠٫٢٥ د.ع' : 'فرق التقريب\t٠٫٥ د.ع'));
      expect(OrderPrintService.lines(restored, 'kitchen').join('\n'),
          isNot(contains('فرق التقريب')));
    }
  });

  test(
      'Arabic numeric display preserves exact order identifier and input values',
      () {
    final o = order().copyWith(orderNumber: 'ORD123456');
    final text = OrderPrintService.lines(o, 'customer').join('\n');
    expect(text, contains('طلب #ORD123456'));
    expect(text, contains('٢٠٢٦-١١-١٠'));
    expect(text, contains('٢ × بيتزا'));
    expect(o.totalAmount, 17500);
    expect(o.items.single.quantity, 2);
  });
  test('kitchen contains options and instructions but no prices', () {
    final ticket = OrderPrintService.lines(order(), 'kitchen').join('\n');
    expect(ticket, contains('حجم كبير'));
    expect(ticket, contains('بدون بصل'));
    expect(ticket, contains('وقت القبول: ٢٠٢٦-١١-١٠ ١٣:٠٠'));
    expect(ticket, contains('وقت الجاهزية المتوقع: ٢٠٢٦-١١-١٠ ١٣:٢٠'));
    expect(ticket, isNot(contains('د.ع')));
    expect(ticket, isNot(contains('بانتظار التحصيل')));
  });
  test('customer receipt retains authoritative total and unpaid cash wording',
      () {
    final ticket = OrderPrintService.lines(order(), 'customer').join('\n');
    expect(ticket, contains('١٧٬٥٠٠'));
    expect(ticket, contains('بانتظار التحصيل'));
    expect(ticket, contains('المبلغ المطلوب تحصيله'));
    expect(OrderPrintService.lines(order(), 'customer', reprint: true).first,
        'وصل الزبون');
  });
  test(
      'receipt reads confirmed collection and never infers payment from method',
      () {
    String receipt(String method, String? status) {
      final original = order(method: method, paymentStatus: status);
      final replay = Order.fromJson(original.toJson()).copyWith();
      return OrderPrintService.lines(replay, 'customer').join('\n');
    }

    expect(receipt('cod', 'captured'), contains('تم التحصيل'));
    expect(
        receipt('cod', 'captured'), isNot(contains('المبلغ المطلوب تحصيله')));
    expect(receipt('cash', null), contains('حالة الدفع غير متوفرة'));
    expect(receipt('card', 'pending'), contains('الدفع قيد الانتظار'));
    expect(receipt('card', 'paid'), contains('مدفوع'));
    expect(receipt('card', 'refunded'), contains('مسترجع'));
  });
  test('priced options are itemized on the customer receipt within the total',
      () {
    final json = order().toJson();
    final items = json['items'] as List;
    final item = items.first as Map<String, dynamic>;
    item['optionSummary'] = ['إضافة صوص'];
    item['optionPrices'] = [
      {'label': 'إضافة صوص', 'unitChargeMinor': 500000},
    ];
    final withOption = Order.fromJson(json);
    final restored = Order.fromJson(withOption.toJson());
    final customer = OrderPrintService.lines(restored, 'customer').join('\n');
    expect(customer, contains('إضافة صوص (ضمن السعر)\t١٬٠٠٠ د.ع'));
    expect(customer, contains('١٧٬٥٠٠'));
    final kitchen = OrderPrintService.lines(restored, 'kitchen').join('\n');
    expect(kitchen, contains('إضافة صوص'));
    expect(kitchen, isNot(contains('ضمن السعر')));
  });

  test('only the customer receipt prints recorded cash and pending cash due',
      () {
    final pending = Order.fromJson({
      ...order().toJson(),
      'cashCollectedAmount': 5000,
    });
    final restored = Order.fromJson(pending.toJson()).copyWith();
    final ticket = OrderPrintService.lines(restored, 'customer').join('\n');
    expect(ticket, contains('المبلغ المحصّل نقدًا\t٥٬٠٠٠'));
    expect(ticket, contains('المبلغ المطلوب تحصيله\t١٢٬٥٠٠'));
    expect(OrderPrintService.lines(restored, 'kitchen').join('\n'),
        isNot(contains('المبلغ المحصّل')));
    final settled = Order.fromJson({
      ...pending.toJson(),
      'paymentStatus': 'captured',
    });
    expect(OrderPrintService.lines(settled, 'customer').join('\n'),
        isNot(contains('المبلغ المطلوب تحصيله')));
  });

  test(
      'no configured printer gives actionable error, automatic observation does not fail',
      () async {
    await expectLater(OrderPrintService.printOrder(order()), throwsStateError);
    await OrderPrintService.observe([order()], 'a');
    expect(await OrderPrintService.journal('a'), isEmpty);
  });
  test('pending order cannot create a preparation job', () async {
    await expectLater(
        OrderPrintService.printOrder(order(status: OrderStatus.pending)),
        throwsStateError);
  });
  test('PNG preview and ESC/POS use Arabic ticket content without printer',
      () async {
    final o = order();
    final lines = OrderPrintService.lines(o, 'kitchen');
    final png = await KitchenDispatchService.previewBytes(o, 384, lines);
    expect(png.take(4), [137, 80, 78, 71]);
    final bytes = await KitchenDispatchService.ticketBytes(o, 384, lines);
    expect(bytes.take(2), [27, 64]);
    expect(bytes.length, greaterThan(100));
  });
  test(
      'virtual TCP printer: concurrent observations send both receipts once, reprint explicit, cancellation once',
      () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final received = <Uint8List>[];
    final subscription = server.listen((socket) async {
      final b = BytesBuilder();
      await for (final chunk in socket) {
        b.add(chunk);
      }
      received.add(b.toBytes());
      await socket.close();
    });
    try {
      await KitchenDispatchService.save(
          KitchenSettings(printers: [
            KitchenPrinter(
                name: 'Virtual',
                ip: '127.0.0.1',
                port: server.port,
                ticketType: 'both')
          ]),
          businessId: 'a');
      await Future.wait([
        OrderPrintService.observe([order()], 'a'),
        OrderPrintService.observe([order()], 'a')
      ]);
      expect((await OrderPrintService.journal('a')).length, 2);
      expect(
          (await OrderPrintService.journal('a'))
              .every((j) => j['status'] == 'sent'),
          isTrue);
      await OrderPrintService.printOrder(order(), reprint: true);
      expect((await OrderPrintService.journal('a')).length, 4);
      await OrderPrintService.observe(
          [order(status: OrderStatus.cancelled)], 'a');
      await OrderPrintService.observe(
          [order(status: OrderStatus.cancelled)], 'a');
      expect((await OrderPrintService.journal('a')).length, 5);
      await OrderPrintService.observe([order()], 'a');
      expect((await OrderPrintService.journal('a')).length, 5);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(received.length, 5);
    } finally {
      await subscription.cancel();
      await server.close();
    }
  });
  test('local automatic printing waits for scheduled preparation', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((socket) async {
      await socket.drain<void>();
      await socket.close();
    });
    try {
      await KitchenDispatchService.save(
        KitchenSettings(printers: [
          KitchenPrinter(
              name: 'Virtual',
              ip: '127.0.0.1',
              port: server.port,
              ticketType: 'both'),
        ]),
        businessId: 'a',
      );
      final json = {...order().toJson(), 'scheduled': true};
      final accepted = Order.fromJson(json);
      await OrderPrintService.printOrder(accepted, automatic: true);
      await OrderPrintService.observe([accepted], 'a');
      expect(await OrderPrintService.journal('a'), isEmpty);
      final preparing = Order.fromJson({
        ...json,
        'status': 'in_kitchen',
        'inKitchenAt': DateTime.now().toUtc().toIso8601String(),
      });
      await OrderPrintService.observe([preparing], 'a');
      await OrderPrintService.observe([preparing], 'a');
      expect((await OrderPrintService.journal('a')).length, 2);
    } finally {
      await subscription.cancel();
      await server.close();
    }
  });

  test(
      'receipt display uses canonical minor amounts and preserves them through copy and cache',
      () {
    final o = Order.fromJson({
      ...order().toJson(),
      'receiptAmounts': null,
      'pricing': {
        'goodsSubtotal': 16000000,
        'serviceFee': 500000,
        'discount': 1000000,
        'tip': 0
      },
      'serviceFee_legacy': 999,
    });
    expect(o.receiptAmounts['serviceFee_legacy'], 500);
    expect(o.receiptAmounts['discount_legacy'], 1000);
    expect(o.copyWith(status: OrderStatus.preparing).receiptAmounts,
        o.receiptAmounts);
    expect(Order.fromJson(o.toJson()).receiptAmounts, o.receiptAmounts);
  });
  test(
      'old accepted orders are not printed automatically when enabling a printer',
      () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      await KitchenDispatchService.save(
          KitchenSettings(printers: [
            KitchenPrinter(name: 'Virtual', ip: '127.0.0.1', port: server.port)
          ]),
          businessId: 'a');
      final old = order().copyWith(updatedAt: DateTime(2020));
      await OrderPrintService.observe([old], 'a');
      expect(await OrderPrintService.journal('a'), isEmpty);
    } finally {
      await server.close();
    }
  });
  test('a selected receipt is sent without the other configured receipt',
      () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final connections = server.listen((socket) {
      socket.listen((_) {}, onDone: socket.destroy);
    });
    try {
      await KitchenDispatchService.save(
        KitchenSettings(printers: [
          KitchenPrinter(
            name: 'Virtual',
            ip: '127.0.0.1',
            port: server.port,
            ticketType: 'both',
          ),
        ]),
        businessId: 'a',
      );
      await OrderPrintService.printOrder(order(), receiptType: 'customer');
      final job = (await OrderPrintService.journal('a')).single;
      expect(job['type'], 'customer');
      expect(job['status'], 'sent');
    } finally {
      await connections.cancel();
      await server.close();
    }
  });
  test('failed connection is uncertain and never silently retried on refresh',
      () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    await KitchenDispatchService.save(
        KitchenSettings(printers: [
          KitchenPrinter(name: 'Disconnected', ip: '127.0.0.1', port: port)
        ]),
        businessId: 'a');
    await OrderPrintService.observe([order()], 'a');
    expect(
        (await OrderPrintService.journal('a')).single['status'], 'uncertain');
    await OrderPrintService.observe([order()], 'a');
    expect((await OrderPrintService.journal('a')).length, 1);
  });
  test('disabled automatic printing does not produce jobs', () async {
    await KitchenDispatchService.save(
        const KitchenSettings(
            autoDispatchOnAccept: false,
            printers: [KitchenPrinter(name: 'Disabled auto', ip: '127.0.0.1')]),
        businessId: 'a');
    await OrderPrintService.observe([order()], 'a');
    expect(await OrderPrintService.journal('a'), isEmpty);
  });
}
