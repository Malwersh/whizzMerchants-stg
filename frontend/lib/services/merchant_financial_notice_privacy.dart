import '../models/notification.dart';

/// Inbox storage is never a source of financial detail or authority.
NotificationModel privateFinancialNotice(NotificationModel row) {
  final financial = row.data['action'] == 'open_wallet' ||
      row.type.contains('wallet') ||
      row.type.contains('transfer') ||
      row.type == 'merchant_payout_updated' ||
      row.type == 'merchant_exception_financial_updated';
  if (!financial) return row;
  final (title, body) = switch (row.data['type'] ?? row.type) {
    'merchant_payout_updated' => (
        'تحديث على مستحقات الفرع',
        'راجع حالة طلب الصرف بعد التحقق المالي.'
      ),
    'wallet_transfer_completed' => (
        'اكتمل تحويل المحفظة',
        'راجع حركة التحويل بعد التحقق المالي.'
      ),
    _ => ('تحديث على حساب المتجر', 'راجع التفاصيل بعد التحقق المالي.'),
  };
  return row.copyWith(title: title, body: body, data: {
    for (final key in [
      'type',
      'action',
      'eventId',
      'driverId',
      'subjectId',
      'businessId',
      'branchId',
      'payoutId'
    ])
      if (row.data[key] is String) key: row.data[key]
  });
}
