import 'package:flutter/foundation.dart';

import 'merchant_order_alerts.dart';

class MerchantOrderNoticeTarget {
  const MerchantOrderNoticeTarget._(
      this.businessId, this.orderId, this.ownerSubject, this.isBranchDevice);

  final String businessId, orderId;
  final String? ownerSubject;
  final bool isBranchDevice;

  static final pending = ValueNotifier<MerchantOrderNoticeTarget?>(null);
  static final devicePending = ValueNotifier<MerchantOrderNoticeTarget?>(null);
  static int navigationRevision = 0;
  static const accessDenied = 'هذا الطلب غير متاح لحسابك أو لهذا الجهاز.';
  static final feedback = ValueNotifier<String?>(null);

  static void clearDeviceTap() {
    navigationRevision++;
    devicePending.value = null;
  }

  static void clearPersonalTaps() {
    navigationRevision++;
    pending.value = null;
    if (devicePending.value?.ownerSubject != null) clearDeviceTap();
  }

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
    final device = data['audience'] == 'branch_device';
    if (business is! String ||
        !_identifier.hasMatch(business) ||
        order is! String ||
        !_identifier.hasMatch(order) ||
        (subject != null && subject is! String) ||
        (device && subject is String && subject.isNotEmpty)) {
      return null;
    }
    return MerchantOrderNoticeTarget._(
        business, order, subject == '' ? null : subject as String?, device);
  }

  static void enqueue(MerchantOrderNoticeTarget target,
      {required bool paired, bool useStoreMode = false}) {
    if (useStoreMode && target.isBranchDevice && !paired) {
      feedback.value = accessDenied;
      return;
    }
    final destination = target.isBranchDevice ||
            (paired && (target.ownerSubject == null || useStoreMode))
        ? devicePending
        : pending;
    final queued = destination.value;
    if (queued?.businessId == target.businessId &&
        queued?.orderId == target.orderId &&
        queued?.ownerSubject == target.ownerSubject &&
        queued?.isBranchDevice == target.isBranchDevice) return;
    destination.value = target;
  }

  bool allowsOwner(String subject) =>
      !isBranchDevice && (ownerSubject == null || ownerSubject == subject);

  bool allowsDevice(String business, {String? personalOwner}) =>
      (ownerSubject == null || ownerSubject == personalOwner) &&
      businessId == business;

  void reject([String message = accessDenied]) {
    consume();
    feedback.value = message;
  }

  void consume() {
    if (identical(pending.value, this)) pending.value = null;
    if (identical(devicePending.value, this)) devicePending.value = null;
  }
}
