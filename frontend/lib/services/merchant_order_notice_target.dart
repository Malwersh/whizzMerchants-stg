import 'package:flutter/foundation.dart';

import 'merchant_order_alerts.dart';

class MerchantOrderNoticeTarget {
  const MerchantOrderNoticeTarget._(
      this.businessId, this.orderId, this.ownerSubject);

  final String businessId, orderId;
  final String? ownerSubject;

  static final pending = ValueNotifier<MerchantOrderNoticeTarget?>(null);
  static final _identifier = RegExp(r'^[a-zA-Z0-9_-]{1,150}$');

  static MerchantOrderNoticeTarget? parse(Map<String, dynamic> data) {
    if (data['type'] != 'merchant_order' ||
        (data['action'] != 'new_order' &&
            !MerchantOrderAlerts.isCancellation(data))) {
      return null;
    }
    final business = data['businessId'];
    final order = data['orderId'];
    final subject = data['subjectId'];
    if (business is! String ||
        !_identifier.hasMatch(business) ||
        order is! String ||
        !_identifier.hasMatch(order) ||
        (subject != null && subject is! String)) {
      return null;
    }
    return MerchantOrderNoticeTarget._(
        business, order, subject == '' ? null : subject as String?);
  }

  bool allowsOwner(String subject) =>
      ownerSubject == null || ownerSubject == subject;

  bool allowsDevice(String business) =>
      ownerSubject == null && businessId == business;

  void consume() {
    if (identical(pending.value, this)) pending.value = null;
  }
}
