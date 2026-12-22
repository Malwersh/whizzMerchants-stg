import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:flutter/foundation.dart';
import '../models/order.dart';
import 'kitchen_dispatch_service.dart';

/// Device-local durable journal. A TCP write acknowledges sending, never paper output.
/// No automatic retry after sending starts: a lost connection may have printed.
class OrderPrintService {
  static final changes = ValueNotifier<int>(0);
  static Future<void> _tail = Future.value();
  static String key(String branch) => 'order_print_jobs_v1_$branch';
  static Future<T> serial<T>(Future<T> Function() action) {
    final future = _tail.then((_) => action());
    _tail = future.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return future;
  }

  static Future<List<Map<String, dynamic>>> journal(String branch) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key(branch));
    return raw == null
        ? []
        : (jsonDecode(raw) as List)
            .map((v) => Map<String, dynamic>.from(v as Map))
            .toList();
  }

  static Future<void> _save(
      String branch, List<Map<String, dynamic>> jobs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key(branch), jsonEncode(jobs));
    changes.value++;
  }

  static List<String> lines(Order order, String type,
      {bool reprint = false, String businessName = ''}) {
    String arabicDigits(String value) => value.replaceAllMapped(
        RegExp(r'[0-9]'), (m) => '٠١٢٣٤٥٦٧٨٩'[int.parse(m[0]!)]);
    String money(num value) =>
        '${arabicDigits(NumberFormat('#,##0.###', 'en').format(value).replaceAll(',', '٬').replaceAll('.', '٫'))} د.ع';
    String baghdadTime(DateTime date) =>
        arabicDigits(DateFormat('yyyy-MM-dd HH:mm')
            .format(date.toUtc().add(const Duration(hours: 3))));
    final address = order.deliveryAddress;
    final addressText = address == null
        ? order.customerAddress?.trim() ?? ''
        : <String>[
            address.city,
            address.district,
            address.street,
            if (address.building?.trim().isNotEmpty == true)
              'البناية ${address.building}',
            if (address.floor?.trim().isNotEmpty == true)
              'الطابق ${address.floor}',
            if (address.apartment?.trim().isNotEmpty == true)
              'الشقة ${address.apartment}',
            if (address.landmark?.trim().isNotEmpty == true)
              'قرب ${address.landmark}',
          ].where((v) => v.trim().isNotEmpty).toSet().join('، ');
    if (type == 'customer') {
      final method = order.paymentMethod.trim().toLowerCase();
      final cash = method == 'cash' || method == 'cod';
      final paymentStatus = order.paymentStatus?.trim().toLowerCase();
      final paymentLabel = switch (paymentStatus) {
        'paid' || 'captured' => cash ? 'تم التحصيل' : 'مدفوع',
        'pending' => cash ? 'بانتظار التحصيل' : 'الدفع قيد الانتظار',
        'authorized' => 'مصرّح به وبانتظار تأكيد الدفع',
        'failed' => 'فشل الدفع',
        'refunded' => 'مسترجع',
        'voided' => 'أُلغي الدفع',
        _ => 'حالة الدفع غير متوفرة',
      };
      final amounts = order.receiptAmounts;
      final cashCollected = amounts['cashCollectedAmount'];
      final recordedCash = cash &&
              paymentStatus != 'refunded' &&
              paymentStatus != 'voided' &&
              cashCollected != null &&
              cashCollected >= 0 &&
              cashCollected <= order.totalAmount
          ? cashCollected
          : null;
      final cashDue = cash && paymentStatus == 'pending'
          ? order.totalAmount - (recordedCash ?? 0)
          : null;
      final subtotal = amounts['subtotal'] ??
          order.items.fold<num>(0, (sum, item) => sum + item.totalPrice);
      final discount = (amounts['discount_legacy'] ?? 0).abs();
      final rounding = amounts['rounding'] ?? 0;
      final computed = subtotal +
          order.deliveryFee +
          (amounts['serviceFee_legacy'] ?? 0) +
          (amounts['tip_legacy'] ?? 0) +
          (amounts['packagingFee_legacy'] ?? 0) +
          (amounts['tax_legacy'] ?? 0) +
          rounding -
          discount;
      if ((computed - order.totalAmount).abs() > .001) {
        throw StateError(
            'تفاصيل مبالغ الطلب غير مكتملة أو لا تطابق الإجمالي. حدّث الطلب قبل طباعة وصل الزبون.');
      }
      return [
        'وصل الزبون', // Rendering marker; the printed header starts with the logo.
        'شركة الانطلاق الخاطف',
        'توصيل',
        order.customerName,
        if (reprint) 'إعادة طباعة',
        'تاريخ الطلب: ${baghdadTime(order.createdAt)} · بغداد',
        if (addressText.isNotEmpty) addressText,
        'طلب #${order.storeOrderNumber ?? order.orderNumber ?? order.id}',
        if (businessName.trim().isNotEmpty) businessName.trim(),
        '────────────────────────',
        for (final item in order.items) ...[
          '${arabicDigits(item.quantity.toString())} × ${item.fulfillmentName.replaceAll('\t', ' ')}\t${money(item.totalPrice)}',
          for (final modifier in item.modifiers)
            if (item.optionChargesMinor[modifier] case final charge?
                when charge > 0)
              '  + $modifier (ضمن السعر)\t${money(charge * item.quantity / 1000)}'
            else
              '  + $modifier',
          if (item.notes?.trim().isNotEmpty == true)
            'ملاحظة الصنف: ${item.notes}',
          if (item.quantity > 1) 'سعر الوحدة: ${money(item.price)}',
          '────────────────────────',
        ],
        if (order.notes?.trim().isNotEmpty == true)
          'ملاحظات للمطعم: ${order.notes}',
        if (order.deliveryInstructions?.trim().isNotEmpty == true)
          'ملاحظات للسائق: ${order.deliveryInstructions}',
        'المجموع الفرعي\t${money(subtotal)}',
        if (discount > 0) 'الخصم\t−${money(discount)}',
        if ((amounts['serviceFee_legacy'] ?? 0) != 0)
          'رسوم الخدمة\t${money(amounts['serviceFee_legacy']!)}',
        if ((amounts['tip_legacy'] ?? 0) != 0)
          'إكرامية السائق\t${money(amounts['tip_legacy']!)}',
        if ((amounts['packagingFee_legacy'] ?? 0) != 0)
          'رسوم التغليف\t${money(amounts['packagingFee_legacy']!)}',
        if ((amounts['tax_legacy'] ?? 0) != 0)
          'الضريبة\t${money(amounts['tax_legacy']!)}',
        'رسوم التوصيل\t${money(order.deliveryFee)}',
        if (rounding != 0) 'فرق التقريب\t${money(rounding)}',
        cash
            ? 'الدفع نقدًا عند الاستلام'
            : 'طريقة الدفع: ${order.paymentMethod}',
        paymentLabel,
        if (recordedCash != null)
          'المبلغ المحصّل نقدًا\t${money(recordedCash)}',
        if (cashDue != null) 'المبلغ المطلوب تحصيله\t${money(cashDue)}',
        '────────────────────────',
        'الإجمالي\t${money(order.totalAmount)}',
        if (order.storeOrderNumber != null && order.orderNumber != null)
          'مرجع الدعم: ${order.orderNumber}',
      ];
    }
    return [
      if (reprint) 'إعادة طباعة',
      type == 'cancel' ? 'إلغاء الطلب — أوقف التجهيز' : 'وصل المطبخ',
      if (businessName.isNotEmpty) businessName,
      'طلب #${order.storeOrderNumber ?? order.orderNumber ?? order.id}',
      'وقت الطلب بتوقيت بغداد: ${baghdadTime(order.createdAt)}',
      if (order.confirmedAt case final accepted?)
        'وقت القبول: ${baghdadTime(accepted)}',
      if (order.estimatedReadyAt case final ready?)
        'وقت الجاهزية المتوقع: ${baghdadTime(ready)}',
      '────────────────────────',
      for (final item in order.items) ...[
        '${arabicDigits(item.quantity.toString())} × ${item.fulfillmentName}',
        ...item.modifiers.map((m) => '  + $m'),
        if (item.notes?.trim().isNotEmpty == true) 'تحضير: ${item.notes}',
      ],
      if (order.notes?.trim().isNotEmpty == true)
        'ملاحظات التحضير: ${order.notes}',
    ];
  }

  static Future<void> observe(List<Order> orders, String branch,
      {Future<void> Function(Order)? verifyAccess,
      bool printersEnabled = true,
      DateTime? acceptedAfter}) async {
    for (final order in orders.where((o) => o.businessId == branch)) {
      final check = verifyAccess == null ? null : () => verifyAccess(order);
      if (order.scheduled
          ? order.status == OrderStatus.preparing && order.inKitchenAt != null
          : order.status == OrderStatus.confirmed) {
        await printOrder(order,
            automatic: true,
            verifyAccess: check,
            printersEnabled: printersEnabled,
            acceptedAfter: acceptedAfter);
      } else if (printersEnabled && order.status == OrderStatus.cancelled) {
        final jobs = await journal(branch);
        if (jobs
            .any((j) => j['orderId'] == order.id && j['type'] != 'cancel')) {
          await printOrder(order,
              automatic: true,
              cancellation: true,
              verifyAccess: check,
              acceptedAfter: acceptedAfter);
        }
      }
    }
  }

  static Future<void> printOrder(Order order,
          {bool automatic = false,
          bool reprint = false,
          bool cancellation = false,
          bool printersEnabled = true,
          DateTime? acceptedAfter,
          String? receiptType,
          Future<void> Function()? verifyAccess}) =>
      serial(() async {
        if (order.businessId.isEmpty) throw StateError('اختر الفرع أولًا');
        final printEventAt =
            order.scheduled ? order.inKitchenAt : order.confirmedAt;
        if (automatic &&
            !cancellation &&
            order.scheduled &&
            (order.status != OrderStatus.preparing || printEventAt == null))
          return;
        if (!cancellation &&
            [OrderStatus.pending, OrderStatus.cancelled, OrderStatus.expired]
                .contains(order.status)) {
          throw StateError('لا يمكن طباعة تجهيز طلب غير مقبول أو ملغى');
        }
        final settings =
            await KitchenDispatchService.load(businessId: order.businessId);
        if (automatic && !settings.autoDispatchOnAccept) return;
        if (automatic &&
            !cancellation &&
            settings.automaticFrom != null &&
            (order.scheduled
                    ? printEventAt!
                    : order.updatedAt ?? order.createdAt)
                .isBefore(settings.automaticFrom!)) return;
        if (receiptType != null &&
            !['kitchen', 'customer'].contains(receiptType)) {
          throw ArgumentError.value(receiptType, 'receiptType');
        }
        final afterCutover = !automatic ||
            acceptedAfter == null ||
            printEventAt?.isAfter(acceptedAfter) == true;
        final printers = settings.printers
            .where((p) =>
                printersEnabled &&
                afterCutover &&
                p.enabled &&
                (receiptType == null ||
                    p.ticketType == 'both' ||
                    p.ticketType == receiptType))
            .toList();
        final sendKds = !cancellation &&
            receiptType != 'customer' &&
            settings.kdsUrl.trim().isNotEmpty;
        if (printers.isEmpty && !sendKds) {
          if (automatic) return;
          throw StateError(
              'لا توجد طابعة مفعّلة لهذا الفرع. أضفها في إعدادات POS ← الطابعات.');
        }
        final jobs = await journal(order.businessId);
        await verifyAccess?.call();
        if (!cancellation &&
            jobs.any((j) => j['orderId'] == order.id && j['type'] == 'cancel'))
          return;
        if (sendKds) {
          final id = jsonEncode([order.id, settings.kdsUrl, 'kds']);
          if (reprint || !jobs.any((j) => j['id'] == id)) {
            final job = <String, dynamic>{
              'id': id,
              'orderId': order.id,
              'type': 'kds',
              'printer': 'شاشة المطبخ',
              'status': 'sending',
              'reprint': reprint,
              'at': DateTime.now().toIso8601String()
            };
            jobs.add(job);
            await _save(order.businessId, jobs);
            try {
              await KitchenDispatchService.sendToKds(order, settings);
              job['status'] = 'sent';
            } catch (_) {
              job['status'] = 'uncertain';
            }
            await _save(order.businessId, jobs);
          }
        }
        for (final printer in printers) {
          final types = cancellation
              ? ['cancel']
              : printer.ticketType == 'both'
                  ? ['kitchen', 'customer']
                  : [printer.ticketType];
          for (final type in types
              .where((type) => receiptType == null || type == receiptType)) {
            final id = jsonEncode([order.id, printer.ip, printer.port, type]);
            if (!reprint && jobs.any((j) => j['id'] == id)) continue;
            final job = <String, dynamic>{
              'id': id,
              'orderId': order.id,
              'type': type,
              'printer': printer.name,
              'status': 'queued',
              'reprint': reprint,
              'at': DateTime.now().toIso8601String()
            };
            jobs.add(job);
            await _save(order.businessId, jobs);
            try {
              final bytes = await KitchenDispatchService.ticketBytes(
                  order,
                  printer.dotsWidth,
                  lines(order, type,
                      reprint: reprint, businessName: settings.businessName));
              job['status'] = 'sending';
              await _save(order.businessId, jobs);
              for (var i = 0; i < printer.copies.clamp(1, 5); i++) {
                await KitchenDispatchService.sendRaw(
                    printer.ip, printer.port, bytes);
              }
              job['status'] = 'sent';
            } catch (_) {
              job['status'] =
                  job['status'] == 'sending' ? 'uncertain' : 'failed';
            }
            await _save(order.businessId, jobs);
          }
        }
      });
}
