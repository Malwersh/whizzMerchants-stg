import 'store_order_colors.dart';
import 'package:intl/intl.dart' show DateFormat;
import '../utils/product_numbers.dart';
import 'merchant_handover_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/order.dart';
import '../utils/responsive_helper.dart';
import '../core/design_system/design_system.dart';
import '../l10n/app_localizations.dart';
import 'circular_order_timer.dart';

String formatOrderCardIqd(double amount) => formatProductAmount(amount);

class OrderCard extends ConsumerWidget {
  static const cancelBeforePickupLabel = 'إلغاء قبل استلام السائق';

  final Order order;
  final bool queueDetail;
  final bool actionsOnly;
  final VoidCallback? onAction;
  final VoidCallback? onHandoverRecorded;
  final String? actionLabel;
  final String? statusLabel;
  final String? cancellationUnavailableReason;
  final Widget? printEntry;
  final bool Function(OrderStatus)? canUpdateStatus;
  final Future<void> Function(Order, String)? submitHandover;
  bool allows(OrderStatus status) => canUpdateStatus?.call(status) ?? true;
  final Function(String, OrderStatus) onOrderUpdated;

  const OrderCard({
    super.key,
    required this.order,
    this.queueDetail = false,
    this.actionsOnly = false,
    this.onAction,
    this.onHandoverRecorded,
    this.actionLabel,
    this.statusLabel,
    this.cancellationUnavailableReason,
    this.printEntry,
    this.canUpdateStatus,
    this.submitHandover,
    required this.onOrderUpdated,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isMobile = ResponsiveHelper.isMobile(context);
    final orderNumber = order.displayOrderNumber;
    final prefix = RegExp(r'^[A-Za-z]+').stringMatch(orderNumber) ?? '';
    final suffixStart = orderNumber.length - 4;
    final shortOrderNumber = suffixStart > prefix.length
        ? '$prefix…${orderNumber.substring(suffixStart)}'
        : orderNumber;
    final isCancellationAction = actionLabel == cancelBeforePickupLabel;
    final canCancel = isCancellationAction &&
        onAction != null &&
        order.status != OrderStatus.pending;
    final showCancellationMenu =
        canCancel || cancellationUnavailableReason != null;
    final actionTextStyle = TypographySystem.labelLarge.copyWith(
      fontSize: 17,
      fontFamily: queueDetail
          ? Theme.of(context).textTheme.bodyMedium?.fontFamily
          : null,
      fontWeight: FontWeight.w700,
    );

    if (actionsOnly) {
      final actions = [
        ..._primaryActions(actionTextStyle),
        if (submitHandover != null) _handover(),
      ];
      if (actions.isEmpty) return const SizedBox.shrink();
      return Column(mainAxisSize: MainAxisSize.min, children: actions);
    }
    return GestureDetector(
      onTap: queueDetail ? null : () => _showDetails(context),
      child: Container(
        margin: EdgeInsets.all(
            queueDetail ? 0 : (isMobile ? GoldenRatio.md : GoldenRatio.lg)),
        decoration: queueDetail
            ? null
            : BoxDecoration(
                color: WhizzColors.surface,
                borderRadius: BorderRadius.circular(GoldenRatio.lg),
                border: Border.all(
                  color: WhizzColors.borderPrimary,
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: WhizzColors.shadow,
                    spreadRadius: 2,
                    blurRadius: GoldenRatio.md,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
        child: Padding(
          padding: EdgeInsets.all(queueDetail ? 17 : GoldenRatio.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (showCancellationMenu)
                    PopupMenuButton<bool>(
                      tooltip: 'خيارات الطلب',
                      icon: DecoratedBox(
                        decoration: BoxDecoration(
                          color: WhizzColors.surfaceVariant,
                          border: Border.all(color: WhizzColors.borderPrimary),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.more_vert,
                              size: 20, color: WhizzColors.secondary),
                        ),
                      ),
                      onSelected: (_) => onAction?.call(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: true,
                          enabled: canCancel,
                          child: Row(
                            children: [
                              Icon(Icons.cancel_outlined,
                                  color: canCancel ? WhizzColors.error : null),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(cancelBeforePickupLabel,
                                        style: canCancel
                                            ? const TextStyle(
                                                color: WhizzColors.error)
                                            : null),
                                    if (cancellationUnavailableReason
                                        case final reason?)
                                      Text(reason,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  Expanded(
                      flex: 2,
                      child: Row(
                        children: [
                          Expanded(
                              child: Tooltip(
                                  message: orderNumber,
                                  child: Text(
                                    queueDetail
                                        ? '#${order.queueOrderNumber}'
                                        : '#$shortOrderNumber',
                                    semanticsLabel: queueDetail
                                        ? '#${order.queueOrderNumber}'
                                        : '#$orderNumber',
                                    textDirection: TextDirection.ltr,
                                    textAlign: Directionality.of(context) ==
                                            TextDirection.rtl
                                        ? TextAlign.right
                                        : TextAlign.left,
                                    maxLines: queueDetail ? 2 : 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        TypographySystem.titleMedium.copyWith(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF00296B),
                                    ),
                                  ))),
                          // Add circular timer for pending orders
                          if (!order.scheduled &&
                              order.status == OrderStatus.pending &&
                              (allows(OrderStatus.cancelled) ||
                                  allows(OrderStatus.confirmed))) ...[
                            SizedBox(width: GoldenRatio.md),
                            CircularOrderTimer(
                              orderId: order.id,
                              createdAt: order.createdAt,
                              totalMinutes: 5,
                              deadlineAt: order.merchantAcceptanceDeadlineAt,
                              size: 40.0,
                              onTimeUp: () {
                                // Handle timeout - visual indication
                                debugPrint('⏰ Order ${order.id} timed out!');
                              },
                            ),
                          ],
                        ],
                      )),
                  SizedBox(width: GoldenRatio.sm),
                  Flexible(
                    child: Container(
                      padding: EdgeInsets.symmetric(
                          horizontal: GoldenRatio.lg, vertical: GoldenRatio.xs),
                      decoration: BoxDecoration(
                        color: queueDetail
                            ? const Color(0xffedf3fa)
                            : WhizzColors.primary,
                        borderRadius: BorderRadius.circular(GoldenRatio.xl),
                      ),
                      child: Text(
                        statusLabel ?? _getStatusText(context, order.status),
                        textAlign: TextAlign.center,
                        style: TypographySystem.labelMedium.copyWith(
                          fontSize: 15,
                          color: WhizzColors.secondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: GoldenRatio.lg),

              if ((order.inKitchenAt ?? order.confirmedAt) case final updatedAt?
                  when queueDetail && !order.scheduled)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    [
                      DateFormat.Hm().format(updatedAt.toLocal()),
                      if (order.estimatedPreparationTime case final minutes?)
                        'مدة التحضير ${arabicProductDigits('$minutes')} د',
                    ].join(' · '),
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: WhizzColors.textSecondary),
                  ),
                ),

              if (order.scheduledAt case final scheduledAt?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'موعد التوصيل المطلوب: ${DateFormat('yyyy/MM/dd HH:mm').format(scheduledAt.toUtc().add(const Duration(hours: 3)))} بتوقيت بغداد',
                    style: const TextStyle(color: WhizzColors.secondary),
                  ),
                ),
              if (const ['REQUESTED', 'CANCELLED']
                  .contains(order.exceptionCancellation?['state']))
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                      color: const Color(0xFFEEF2F8),
                      borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    Icon(Icons.info_outline,
                        color: Color(0xFF00296B), size: 20),
                    SizedBox(width: 8),
                    Expanded(
                        child: Text(
                            order.exceptionCancellation?['state'] == 'CANCELLED'
                                ? 'ألغاه الزبون'
                                : 'طلب إلغاء من الزبون قيد المراجعة',
                            style: TextStyle(
                                color: Color(0xFF00296B), fontSize: 13)))
                  ]),
                ),
              if (order.driverSearchUnavailable)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                      'تعذر العثور على سائق. الطلب ما زال قائمًا ويحتاج متابعة من المنصة.'),
                ),
              if (order.driverReplacementSearch &&
                  !order.driverSearchUnavailable)
                const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                        'الطلب جاهز لدى المطعم. نبحث عن سائق بديل بعد اعتذار السائق السابق.')),
              // Items
              Container(
                padding: EdgeInsets.all(queueDetail ? 0 : GoldenRatio.lg),
                decoration: BoxDecoration(
                  color: queueDetail
                      ? Colors.transparent
                      : WhizzColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(GoldenRatio.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (queueDetail)
                      Row(children: [
                        Text(
                          'الأصناف · ${arabicProductDigits('${order.items.fold<int>(0, (sum, item) => sum + item.quantity)}')} قطعة',
                          style: const TextStyle(
                              fontSize: 13, color: Color(0xff506885)),
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                            child: Divider(color: Color(0xffecf0f6))),
                      ])
                    else ...[
                      Text(
                        'الأصناف (${arabicProductDigits(order.items.fold<int>(0, (n, i) => n + i.quantity).toString())} قطعة)',
                        style: TypographySystem.titleSmall.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: WhizzColors.secondary,
                        ),
                      ),
                      SizedBox(height: GoldenRatio.md),
                    ],
                    ...order.items.take(3).map(_itemSummary),
                    if (order.items.length > 3)
                      ExpansionTile(
                        key: queueDetail
                            ? PageStorageKey(('store-items', order.id))
                            : null,
                        tilePadding: EdgeInsets.zero,
                        textColor: WhizzColors.secondary,
                        title: Text(
                            'عرض بقية الأصناف (${arabicProductDigits((order.items.length - 3).toString())})'),
                        children:
                            order.items.skip(3).map(_itemSummary).toList(),
                      ),
                  ],
                ),
              ),
              SizedBox(height: GoldenRatio.lg),

              if (order.notes?.trim().isNotEmpty == true)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: WhizzColors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(GoldenRatio.md),
                  ),
                  child: queueDetail
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                              const Row(children: [
                                Icon(Icons.sticky_note_2_outlined, size: 16),
                                SizedBox(width: 6),
                                Text('ملاحظات الطلب',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w700)),
                              ]),
                              const SizedBox(height: 5),
                              Text(order.notes!.trim()),
                            ])
                      : Text(
                          'ملاحظات الطلب: ${order.notes!.trim()}',
                          style: TypographySystem.bodyMedium.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: WhizzColors.secondary,
                          ),
                        ),
                ),
              const SizedBox(height: 12),

              if (!queueDetail) ...[
                // Total
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'الإجمالي',
                      style: TypographySystem.titleMedium.copyWith(
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF00296B),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        formatOrderCardIqd(order.totalAmount),
                        style: TypographySystem.titleMedium.copyWith(
                          fontWeight: FontWeight.bold,
                          fontSize: 22,
                          color: const Color(0xFF00296B),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              if (queueDetail) ...[
                if (order.deliveryInstructions?.trim().isNotEmpty == true)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.local_shipping_outlined),
                    title: const Text('تعليمات التوصيل'),
                    subtitle: Text(order.deliveryInstructions!),
                  ),
                Material(
                  color: const Color(0xfff1f6fc),
                  borderRadius: BorderRadius.circular(13),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    title: const Text('إجمالي الزبون',
                        style: TextStyle(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w700,
                            fontSize: 14)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(formatOrderCardIqd(order.totalAmount),
                          style: const TextStyle(
                              color: WhizzColors.secondary,
                              fontWeight: FontWeight.w700,
                              fontSize: 16)),
                      const SizedBox(width: 5),
                      const Icon(Icons.chevron_left,
                          size: 18, color: WhizzColors.secondary),
                    ]),
                    onTap: () => _showQueueAmounts(context),
                  ),
                ),
              ],
              Row(children: [
                const Icon(Icons.payments_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ['cash', 'cod'].contains(order.paymentMethod.toLowerCase())
                        ? 'الدفع نقدًا عند الاستلام'
                        : 'طريقة الدفع: ${order.paymentMethod}',
                    style: TypographySystem.bodyMedium.copyWith(fontSize: 16),
                  ),
                ),
              ]),
              if (!queueDetail) ..._primaryActions(actionTextStyle),
              if (order.status == OrderStatus.ready ||
                  order.status == OrderStatus.readyForPickup) ...[
                SizedBox(height: GoldenRatio.xl),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.lg),
                  decoration: BoxDecoration(
                    color: WhizzColors.successContainer,
                    borderRadius: BorderRadius.circular(GoldenRatio.md),
                    border: Border.all(
                      color: WhizzColors.borderPrimary,
                      width: 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // عنوان الحالة
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.delivery_dining,
                              color: WhizzColors.success, size: 20),
                          SizedBox(width: GoldenRatio.md),
                          Text(
                            'جاهز للاستلام',
                            style: TypographySystem.labelLarge.copyWith(
                              color: WhizzColors.success,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              if (printEntry != null) printEntry!,
              if (!isCancellationAction &&
                  actionLabel != null &&
                  onAction != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton(
                    onPressed: onAction,
                    style: OutlinedButton.styleFrom(textStyle: actionTextStyle),
                    child: Text(actionLabel!),
                  ),
                ),

              if (!queueDetail &&
                  (canUpdateStatus == null || submitHandover != null))
                _handover(),

              // 🚗 عرض معلومات السائق في جميع حالات التوصيل (ready → delivered)
              if (order.driverId != null &&
                  order.driverName != null &&
                  _shouldShowDriverInfo(order.status)) ...[
                SizedBox(height: GoldenRatio.lg),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.lg),
                  decoration: BoxDecoration(
                    color: WhizzColors.primary.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(GoldenRatio.md),
                    border: Border.all(
                      color: WhizzColors.primary.withOpacity(0.3),
                      width: 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Badge: تم تعيين سائق
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: GoldenRatio.md,
                          vertical: GoldenRatio.sm,
                        ),
                        decoration: BoxDecoration(
                          color: WhizzColors.primary.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(GoldenRatio.sm),
                          border: Border.all(
                            color: WhizzColors.primary,
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.person_pin_circle,
                              color: WhizzColors.primary,
                              size: 18,
                            ),
                            SizedBox(width: GoldenRatio.sm),
                            Text(
                              'معلومات السائق',
                              style: TypographySystem.labelMedium.copyWith(
                                color: WhizzColors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: GoldenRatio.md),

                      // معلومات السائق
                      Row(
                        children: [
                          if (order.driverPhotoUrl != null) ...[
                            ClipOval(
                              child: Image.network(
                                order.driverPhotoUrl!,
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: _buildDriverInfoRow(
                              icon: Icons.person,
                              label: 'السائق',
                              value: order.driverName!,
                            ),
                          ),
                        ],
                      ),

                      if (order.vehicleType != null)
                        _buildDriverInfoRow(
                          icon: Icons.directions_car,
                          label: 'نوع المركبة',
                          value: order.vehicleType!,
                        ),

                      if (order.vehiclePlate != null)
                        _buildDriverInfoRow(
                          icon: Icons.pin,
                          label: 'رقم اللوحة',
                          value: order.vehiclePlate!,
                        ),

                      if (order.driverPhone != null)
                        _buildDriverInfoRow(
                          icon: Icons.phone,
                          label: 'رقم الهاتف',
                          value: order.driverPhone!,
                        ),

                      // وقت التعيين
                      if (order.driverAssignedAt != null) ...[
                        SizedBox(height: GoldenRatio.sm),
                        Text(
                          'تم التعيين: ${_formatTime(order.driverAssignedAt!)}',
                          style: TypographySystem.bodySmall.copyWith(
                            color: WhizzColors.onSurfaceVariant,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],

              // DELIVERY STATES (onTheWay, delivered) - READ-ONLY for merchant
              if (order.status == OrderStatus.onTheWay) ...[
                SizedBox(height: GoldenRatio.xl),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.lg),
                  decoration: BoxDecoration(
                    color: WhizzColors.primaryContainer,
                    borderRadius: BorderRadius.circular(GoldenRatio.md),
                    border: Border.all(
                      color: WhizzColors.borderPrimary,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.local_shipping,
                          color: WhizzColors.primary, size: 20),
                      SizedBox(width: GoldenRatio.md),
                      Text(
                        'قيد التوصيل',
                        style: TypographySystem.labelLarge.copyWith(
                          color: WhizzColors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: GoldenRatio.md),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.md),
                  child: Text(
                    'السائق في الطريق إلى الزبون',
                    style: TypographySystem.bodySmall.copyWith(
                      color: WhizzColors.onSurfaceVariant,
                      fontStyle: FontStyle.italic,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
              if (order.status == OrderStatus.delivered) ...[
                SizedBox(height: GoldenRatio.xl),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.lg),
                  decoration: BoxDecoration(
                    color: WhizzColors.secondaryContainer,
                    borderRadius: BorderRadius.circular(GoldenRatio.md),
                    border: Border.all(
                      color: WhizzColors.borderPrimary,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.done_all,
                          color: WhizzColors.secondary, size: 20),
                      SizedBox(width: GoldenRatio.md),
                      Text(
                        'Delivered',
                        style: TypographySystem.labelLarge.copyWith(
                          color: WhizzColors.secondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: GoldenRatio.md),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.md),
                  child: Text(
                    'تم تسليم الطلب إلى الزبون',
                    style: TypographySystem.bodySmall.copyWith(
                      color: WhizzColors.onSurfaceVariant,
                      fontStyle: FontStyle.italic,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
              // CANCELLED/EXPIRED STATES - READ-ONLY INFORMATION
              if (order.status == OrderStatus.cancelled) ...[
                SizedBox(height: GoldenRatio.xl),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.lg),
                  decoration: BoxDecoration(
                    color: WhizzColors.errorContainer,
                    borderRadius: BorderRadius.circular(GoldenRatio.md),
                    border: Border.all(
                      color: WhizzColors.borderPrimary,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.cancel, color: WhizzColors.error, size: 20),
                      SizedBox(width: GoldenRatio.md),
                      Text(
                        'أُلغي الطلب',
                        style: TypographySystem.labelLarge.copyWith(
                          color: WhizzColors.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (order.status == OrderStatus.expired) ...[
                SizedBox(height: GoldenRatio.xl),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(GoldenRatio.lg),
                  decoration: BoxDecoration(
                    color: WhizzColors.warningContainer,
                    borderRadius: BorderRadius.circular(GoldenRatio.md),
                    border: Border.all(
                      color: WhizzColors.borderPrimary,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.timer_off,
                          color: WhizzColors.warning, size: 20),
                      SizedBox(width: GoldenRatio.md),
                      Text(
                        'انتهت صلاحية الطلب',
                        style: TypographySystem.labelLarge.copyWith(
                          color: WhizzColors.warning,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _handover() => MerchantHandoverButton(
      key: ValueKey(
          'handover-${order.id}-${order.financialAssignment?['attempt']}'),
      order: order,
      onRecorded: onHandoverRecorded,
      submit: submitHandover);

  List<Widget> _primaryActions(TextStyle actionTextStyle) => [
        // Action Buttons - MERCHANT SCOPE ONLY (pending → confirmed → preparing → ready)
        if (order.status == OrderStatus.pending &&
            (allows(OrderStatus.cancelled) ||
                allows(OrderStatus.confirmed))) ...[
          SizedBox(height: GoldenRatio.xl),
          Row(
            children: [
              if (allows(OrderStatus.cancelled))
                Expanded(
                  child: OutlinedButton(
                    onPressed: () =>
                        onOrderUpdated(order.id, OrderStatus.cancelled),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: queueDetail
                          ? StoreOrderColors.reject
                          : WhizzColors.error,
                      backgroundColor: queueDetail ? Colors.white : null,
                      side: BorderSide(
                          color: queueDetail
                              ? StoreOrderColors.reject
                              : WhizzColors.error),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(GoldenRatio.md),
                      ),
                      padding: EdgeInsets.symmetric(vertical: GoldenRatio.lg),
                    ),
                    child: Text(
                      'رفض',
                      style: actionTextStyle.copyWith(
                        color: queueDetail
                            ? StoreOrderColors.reject
                            : WhizzColors.error,
                      ),
                    ),
                  ),
                ),
              if (allows(OrderStatus.cancelled) &&
                  allows(OrderStatus.confirmed))
                SizedBox(width: GoldenRatio.lg),
              if (allows(OrderStatus.confirmed))
                Expanded(
                  child: ElevatedButton(
                    onPressed: order.shouldAutoReject()
                        ? null
                        : () => onOrderUpdated(order.id, OrderStatus.confirmed),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: queueDetail
                          ? StoreOrderColors.accept
                          : WhizzColors.primary,
                      foregroundColor: WhizzColors.secondary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(GoldenRatio.md),
                      ),
                      padding: EdgeInsets.symmetric(vertical: GoldenRatio.lg),
                    ),
                    child: Text(
                      actionsOnly ? 'قبول #${order.queueOrderNumber}' : 'قبول',
                      style: actionTextStyle.copyWith(
                        color: WhizzColors.secondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ] else if (order.status == OrderStatus.confirmed &&
            allows(OrderStatus.preparing)) ...[
          SizedBox(height: GoldenRatio.xl),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => onOrderUpdated(order.id, OrderStatus.preparing),
              style: ElevatedButton.styleFrom(
                backgroundColor: queueDetail
                    ? StoreOrderColors.prepare
                    : WhizzColors.secondary,
                foregroundColor: WhizzColors.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(GoldenRatio.md),
                ),
                padding: EdgeInsets.symmetric(vertical: GoldenRatio.lg),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.restaurant, size: 18),
                  SizedBox(width: GoldenRatio.md),
                  Flexible(
                    child: Text(
                      actionsOnly
                          ? 'ابدأ التحضير #${order.queueOrderNumber}'
                          : 'ابدأ التحضير',
                      textAlign: TextAlign.center,
                      style: actionTextStyle.copyWith(
                        color: WhizzColors.onPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ] else if (order.status == OrderStatus.preparing &&
            allows(OrderStatus.readyForPickup)) ...[
          SizedBox(height: GoldenRatio.xl),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () =>
                  onOrderUpdated(order.id, OrderStatus.readyForPickup),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    queueDetail ? StoreOrderColors.ready : WhizzColors.success,
                foregroundColor: WhizzColors.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(GoldenRatio.md),
                ),
                padding: EdgeInsets.symmetric(vertical: GoldenRatio.lg),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle, size: 18),
                  SizedBox(width: GoldenRatio.md),
                  Flexible(
                    child: Text(
                      actionsOnly
                          ? 'الطلب جاهز #${order.queueOrderNumber}'
                          : 'الطلب جاهز للاستلام',
                      textAlign: TextAlign.center,
                      style: actionTextStyle.copyWith(
                        color: WhizzColors.onPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ];

  Future<void> _showDetails(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('تفاصيل الطلب',
                    style: Theme.of(context).textTheme.titleLarge),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: const Text('رقم الطلب الكامل'),
                  subtitle: SelectableText(order.displayOrderNumber,
                      textDirection: TextDirection.ltr),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person_outline),
                  title: Text(order.customerName),
                  subtitle: order.customerPhone?.trim().isNotEmpty == true
                      ? SelectableText(order.customerPhone!,
                          textDirection: TextDirection.ltr)
                      : null,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.schedule_outlined),
                  title: Text('وقت الطلب: ${_formatTime(order.createdAt)}'),
                  subtitle: Text(_getStatusText(context, order.status)),
                ),
              ],
            ),
          ),
        ),
      );

  Future<void> _showQueueAmounts(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    final number = order.queueOrderNumber;
    final payment = ['cash', 'cod'].contains(order.paymentMethod.toLowerCase())
        ? 'نقدًا عند الاستلام'
        : order.paymentMethod;
    final amounts = [
      ('قيمة الأصناف', order.receiptAmounts['subtotal']),
      ('الخصم', order.receiptAmounts['discount_legacy']),
      ('رسوم الخدمة', order.receiptAmounts['serviceFee_legacy']),
      ('رسوم التوصيل', order.deliveryFee),
      ('الإكرامية', order.receiptAmounts['tip_legacy']),
      ('التغليف', order.receiptAmounts['packagingFee_legacy']),
      ('الضريبة', order.receiptAmounts['tax_legacy']),
      ('التقريب', order.receiptAmounts['rounding']),
    ];
    Widget amountRow(String label, num amount, {bool total = false}) {
      final textStyle = style?.copyWith(
        color: WhizzColors.secondary,
        fontWeight: total ? FontWeight.w700 : FontWeight.w500,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          Expanded(child: Text(label, style: textStyle)),
          Text(formatProductAmount(amount), style: textStyle),
        ]),
      );
    }

    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 540),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                      child: Text('تفاصيل المبلغ #$number',
                          style: style?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: 17,
                              color: WhizzColors.secondary))),
                  IconButton(
                    tooltip: MaterialLocalizations.of(sheetContext)
                        .closeButtonTooltip,
                    style: IconButton.styleFrom(
                        backgroundColor: const Color(0xffeef4fa)),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    icon: const Icon(Icons.close,
                        size: 20, color: WhizzColors.secondary),
                  ),
                ]),
                const SizedBox(height: 8),
                for (final (label, amount) in amounts)
                  if (amount != null) amountRow(label, amount),
                const Divider(color: Color(0xffd6e0ed)),
                amountRow('إجمالي الزبون', order.totalAmount, total: true),
                Text(payment, style: style),
                if (order.paymentStatus case final status?
                    when status.isNotEmpty)
                  Text(
                      switch (status.toLowerCase()) {
                        'paid' || 'captured' => 'تم الدفع',
                        'pending' => 'الدفع قيد الانتظار',
                        'authorized' => 'الدفع مصرح به',
                        'failed' => 'فشل الدفع',
                        'refunded' => 'تم رد الدفع',
                        'voided' => 'أُلغي الدفع',
                        _ => 'حالة الدفع: $status',
                      },
                      style: style),
              ]),
        ),
      ),
    );
  }

  Widget _itemSummary(OrderItem item) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (queueDetail) ...[
              Container(
                constraints: const BoxConstraints(minWidth: 32, minHeight: 31),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: const Color(0xffedf3fa),
                    borderRadius: BorderRadius.circular(9)),
                child: Text(arabicProductDigits('${item.quantity}'),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: WhizzColors.secondary)),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      queueDetail
                          ? item.name
                          : '${arabicProductDigits(item.quantity.toString())} × ${item.name}',
                      style: TypographySystem.bodyMedium.copyWith(
                        fontSize: queueDetail ? 16 : 18,
                        fontWeight: FontWeight.w700,
                      )),
                  for (final modifier in item.modifiers)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        arabicProductDigits(modifier),
                        style: TypographySystem.bodyMedium.copyWith(
                          color: WhizzColors.secondary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  if (item.notes?.trim().isNotEmpty == true)
                    Text('ملاحظة: ${item.notes!.trim()}',
                        style: const TextStyle(
                          color: WhizzColors.secondary,
                          fontWeight: FontWeight.w600,
                        )),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatOrderCardIqd(item.price * item.quantity),
                  style: TypographySystem.bodyMedium.copyWith(
                    fontSize: queueDetail ? 14 : 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  String _getStatusText(BuildContext context, OrderStatus status) {
    final loc = AppLocalizations.of(context)!;
    switch (status) {
      case OrderStatus.pending:
        return loc.orderStatusPending;
      case OrderStatus.confirmed:
        return loc.orderStatusConfirmed;
      case OrderStatus.preparing:
        return loc.orderStatusPreparing;
      case OrderStatus.ready:
        return loc.orderStatusReady;
      case OrderStatus.readyForPickup: // ✅ الحالة الجديدة
        return 'جاهز للاستلام'; // أو loc.orderStatusReadyForPickup إذا أضفته في الترجمة
      case OrderStatus.reassigning: // 🔄 جاري البحث عن سائق بديل
        return 'جاري البحث عن سائق...';
      // 🚗 حالات السائق - Driver states text
      case OrderStatus.assigned:
        return 'تم تعيين سائق';
      case OrderStatus.headingToStore:
        return 'السائق في الطريق للمطعم';
      case OrderStatus.arrivedAtStore:
        return 'السائق وصل للمطعم';
      case OrderStatus.pickedUp:
        return 'تم استلام الطلب';
      case OrderStatus.headingToCustomer:
        return 'في الطريق للزبون';
      case OrderStatus.arrivedAtCustomer:
        return 'وصل إلى الزبون';
      case OrderStatus.completed:
        return loc.orderStatusCompleted;
      case OrderStatus.cancelled:
        return loc.orderStatusCancelled;
      case OrderStatus.expired:
        return loc.orderStatusExpired;
      case OrderStatus.onTheWay:
        return loc.orderStatusOnTheWay;
      case OrderStatus.delivered:
        return loc.orderStatusDelivered;
      case OrderStatus.returning:
        return 'جاري إرجاع الطلب';
      case OrderStatus.returnArrived:
        return 'بانتظار تأكيد استلام المرتجع';
      case OrderStatus.returned:
        return loc.orderStatusReturned;
    }
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inMinutes < 1) {
      return 'الآن';
    } else if (difference.inHours < 1) {
      return 'منذ ${arabicProductDigits(difference.inMinutes.toString())} د';
    } else if (difference.inDays < 1) {
      return 'منذ ${arabicProductDigits(difference.inHours.toString())} س';
    } else {
      return 'منذ ${arabicProductDigits(difference.inDays.toString())} يوم';
    }
  }

  /// تحديد متى يجب عرض معلومات السائق
  /// ✅ يظهر من readyForPickup حتى delivered
  /// ❌ لا يظهر عند reassigning (البحث عن سائق بديل)
  bool _shouldShowDriverInfo(OrderStatus status) {
    // إخفاء معلومات السائق عند reassigning
    if (status == OrderStatus.reassigning) {
      return false;
    }

    return status == OrderStatus.readyForPickup ||
        status == OrderStatus.ready ||
        status == OrderStatus.assigned ||
        status == OrderStatus.headingToStore ||
        status == OrderStatus.arrivedAtStore ||
        status == OrderStatus.pickedUp ||
        status == OrderStatus.headingToCustomer ||
        status == OrderStatus.arrivedAtCustomer ||
        status == OrderStatus.delivered ||
        status == OrderStatus.completed;
  }

  /// Helper method لعرض صف معلومات السائق
  Widget _buildDriverInfoRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Padding(
      padding: EdgeInsets.only(bottom: GoldenRatio.sm),
      child: Row(
        children: [
          Icon(icon, size: 16, color: WhizzColors.onSurfaceVariant),
          SizedBox(width: GoldenRatio.sm),
          Text(
            '$label: ',
            style: TypographySystem.bodySmall.copyWith(
              color: WhizzColors.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TypographySystem.bodyMedium.copyWith(
                color: WhizzColors.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
