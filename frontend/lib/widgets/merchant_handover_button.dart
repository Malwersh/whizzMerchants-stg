import 'store_order_colors.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../models/order.dart';
import '../services/order_returns_service.dart';

class MerchantHandoverButton extends StatefulWidget {
  final Order order;
  final VoidCallback? onRecorded;
  final Future<void> Function(Order, String)? submit;
  final bool compact;
  final bool enabled;
  final Widget? confirmationSummary;
  const MerchantHandoverButton(
      {super.key,
      required this.order,
      this.onRecorded,
      this.submit,
      this.compact = false,
      this.enabled = true,
      this.confirmationSummary});

  static bool canRecord(Order order) =>
      order.financialAssignment != null &&
      order.driverId != null &&
      order.pickedUpAt == null &&
      order.merchantHandover?['state'] != 'HANDED_TO_DRIVER' &&
      const [
        OrderStatus.readyForPickup,
        OrderStatus.assigned,
        OrderStatus.headingToStore,
        OrderStatus.arrivedAtStore,
      ].contains(order.status);
  @override
  State<MerchantHandoverButton> createState() => _MerchantHandoverButtonState();
}

class _MerchantHandoverButtonState extends State<MerchantHandoverButton> {
  final _requestId = const Uuid().v4();
  bool _busy = false, _recorded = false;
  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final recorded =
        _recorded || order.merchantHandover?['state'] == 'HANDED_TO_DRIVER';
    if (recorded) {
      if (widget.compact) return const SizedBox.shrink();
      return const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('✓ أكّد المطعم تسليم الطلب للسائق',
              style: TextStyle(
                  color: Color(0xFF155724), fontWeight: FontWeight.w700)));
    }
    if (!MerchantHandoverButton.canRecord(order))
      return const SizedBox.shrink();
    final compact = widget.compact;
    return Padding(
        padding: EdgeInsets.only(top: compact ? 0 : 12),
        child: SizedBox(
            width: compact ? null : double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: StoreOrderColors.navy,
                  foregroundColor: Colors.white,
                  minimumSize: compact ? const Size(0, 44) : null,
                  shape: compact
                      ? RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: Color(0xFFCFDEF2)))
                      : null,
                  padding: compact
                      ? const EdgeInsets.symmetric(horizontal: 10)
                      : const EdgeInsets.all(14)),
              onPressed: _busy || !widget.enabled
                  ? null
                  : () async {
                      final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                                  scrollable: true,
                                  title: Text(compact
                                      ? 'إثبات التسليم #${order.queueOrderNumber}'
                                      : 'تأكيد التسليم للسائق'),
                                  content: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                          'هل سلّمت الأصناف فعليًا إلى ${order.driverName ?? 'السائق المسند'}؟ سيُسجل خروج الطلب من عهدة المطعم.'),
                                      if (widget.confirmationSummary
                                          case final summary?) ...[
                                        const SizedBox(height: 12),
                                        summary,
                                        const SizedBox(height: 12),
                                        const Text(
                                            'الإثبات اختياري. يسجّل السائق استلامه من تطبيقه.'),
                                      ],
                                    ],
                                  ),
                                  actions: [
                                    TextButton(
                                        onPressed: () =>
                                            Navigator.pop(context, false),
                                        child: const Text('رجوع')),
                                    FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(context, true),
                                        style: FilledButton.styleFrom(
                                            backgroundColor:
                                                StoreOrderColors.navy),
                                        child: const Text('نعم، سلّمته للسائق'))
                                  ]));
                      if (confirmed != true || !mounted) return;
                      setState(() => _busy = true);
                      try {
                        final submit = widget.submit;
                        if (submit != null) {
                          await submit(order, _requestId);
                        } else {
                          await OrderReturnsService().call(
                              {
                                'businessId': order.businessId,
                                'orderId': order.id
                              },
                              cancel: true,
                              receipt: {
                                'handover': true,
                                'offerId':
                                    order.financialAssignment!['offerId'],
                                'attempt':
                                    order.financialAssignment!['attempt'],
                                'idempotencyKey': _requestId
                              });
                        }
                        if (!mounted) return;
                        setState(() => _recorded = true);
                        widget.onRecorded?.call();
                      } catch (_) {
                        if (mounted)
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                              content: Text(
                                  'لم يتأكد تسجيل التسليم. حدّث الطلب أو أعد المحاولة.')));
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.handshake_outlined, size: compact ? 17 : null),
              label: Text(
                _busy
                    ? (compact ? 'جارٍ التسجيل…' : 'جارٍ تسجيل التسليم…')
                    : compact
                        ? 'إثبات التسليم'
                        : 'تم تسليم الطلب للسائق',
                maxLines: compact ? 1 : null,
                overflow: compact ? TextOverflow.ellipsis : null,
                semanticsLabel: compact
                    ? 'إثبات التسليم للطلب #${order.queueOrderNumber}'
                    : null,
              ),
            )));
  }
}
