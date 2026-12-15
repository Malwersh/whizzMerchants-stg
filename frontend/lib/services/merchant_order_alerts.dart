import '../models/order.dart';
import 'dart:async';
import 'dart:convert';

class MerchantOrdersSnapshot {
  final String businessId;
  final List<Order> orders;
  MerchantOrdersSnapshot(this.businessId, List<Order> orders)
      : orders = List.unmodifiable(orders);
}

class MerchantOrderAlerts {
  static final _deviceApprovalHints =
      StreamController<({String businessId, String deviceId})>.broadcast();
  static Stream<({String businessId, String deviceId})>
      get deviceApprovalHints => _deviceApprovalHints.stream;

  static bool receiveDeviceApprovalHint(Map<String, dynamic> data) {
    if (data['action'] != 'device_revoked') return false;
    final branch = data['businessId'];
    final device = data['deviceId'];
    if (branch is String &&
        branch.isNotEmpty &&
        device is String &&
        device.isNotEmpty) {
      _deviceApprovalHints.add((businessId: branch, deviceId: device));
    }
    return true;
  }

  static final _snapshots =
      StreamController<MerchantOrdersSnapshot>.broadcast(sync: true);
  static Stream<MerchantOrdersSnapshot> get snapshots => _snapshots.stream;
  static void publishSnapshot(String businessId, List<Order> orders) =>
      _snapshots.add(MerchantOrdersSnapshot(businessId, orders));
  static final _events = StreamController<Map<String, dynamic>>.broadcast();
  static Stream<Map<String, dynamic>> get events => _events.stream;
  static final _changes = <String>{};
  static bool isCancellation(Map<String, dynamic> d) => const {
        'customer_cancellation_requested',
        'order_cancellation_confirmed',
        'order_cancellation_updated'
      }.contains(d['action']);
  static String? eventIdentity(Map<String, dynamic> data) {
    final branch = data['businessId'] ?? data['storeId'];
    final order = data['orderId'];
    final action = data['action'];
    if (branch is! String ||
        branch.isEmpty ||
        order is! String ||
        order.isEmpty ||
        action is! String) return null;
    if (action == 'new_order') return jsonEncode([branch, order, action]);
    final version = data['cancellationVersion'] ?? data['version'];
    final event = data['eventId'];
    if (version == null && (event is! String || event.isEmpty)) return null;
    return jsonEncode([
      branch,
      order,
      action,
      data['cancellationRequestId'],
      version?.toString() ?? event
    ]);
  }

  static bool receive(Map<String, dynamic> data) {
    final id = data['orderId']?.toString(),
        branch = data['businessId']?.toString() ?? data['storeId']?.toString();
    if (id == null || id.isEmpty || branch == null || branch.isEmpty)
      return false;
    final identity = eventIdentity(data);
    if (isCancellation(data) && identity == null) return false;
    if (identity != null && !_changes.add(identity)) return false;
    if (_changes.length > 500) _changes.remove(_changes.first);
    _events.add({...data, 'orderId': id, 'businessId': branch});
    return true;
  }
}
