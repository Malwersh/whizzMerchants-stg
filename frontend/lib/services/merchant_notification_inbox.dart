import 'merchant_financial_notice_privacy.dart';
import 'person_onboarding_service.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:jwt_decoder/jwt_decoder.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification.dart';
import '../models/order.dart';
import 'secure_token_storage.dart';
import 'order_service.dart';
import 'merchant_order_notice_target.dart';

/// Device inbox, scoped to both the signed-in account and restaurant.
class MerchantNotificationInbox extends ChangeNotifier {
  static final _changes = StreamController<String>.broadcast();
  static Stream<String> get changes => _changes.stream;

  static final instance = MerchantNotificationInbox();
  MerchantNotificationInbox(
      {Future<String?> Function()? subjectLoader,
      Future<List<Order>> Function(String)? orderLoader,
      Future<List<dynamic>> Function(String)? sharingLoader})
      : _subjectLoader = subjectLoader ?? _currentSubject,
        _sharingLoader = sharingLoader,
        _orderLoader =
            orderLoader ?? ((id) => OrderService().getMerchantOrders(id));
  Future<({List<dynamic> items, bool sharingAvailable})>
      _pendingCommercialRequests(String id) async {
    final customLoader = _sharingLoader;
    if (customLoader != null) {
      return (items: await customLoader(id), sharingAvailable: true);
    }
    final api = PersonOnboardingService();
    final path = commercialAgreementsPath(id, agreementOnly: false);
    final results = await Future.wait<Map<String, dynamic>?>([
      api.call(commercialAgreementsPath(id)),
      api
          .call('$path&view=pending-sharing')
          .then<Map<String, dynamic>?>((result) => result)
          .onError<MerchantFinancialUnlockRequired>((_, __) => null),
    ]);
    final agreement = results[0]!;
    final sharing = results[1];
    final items = [
      ...List<dynamic>.from(sharing?['items'] ?? []),
      ...List<dynamic>.from(agreement['items'] ?? []).where((item) =>
          item['draft']?['kind'] == 'AGREEMENT' &&
          item['ownerAccepted'] != true &&
          item['draft']?['publishedVersion'] == null),
    ];
    return (items: items, sharingAvailable: sharing != null);
  }

  final Future<String?> Function() _subjectLoader;
  final Future<List<dynamic>> Function(String)? _sharingLoader;
  final Future<List<Order>> Function(String) _orderLoader;
  String? _scope;
  List<NotificationModel> items = [];
  String? error;
  static Future<void> _writes = Future.value();
  static Future<String?> _currentSubject() async {
    final token = await SecureTokenStorage.getAccessToken();
    if (token == null) return null;
    try {
      return JwtDecoder.decode(token)['sub']?.toString();
    } catch (_) {
      return null;
    }
  }

  static String _key(String subject, String business) =>
      'merchant_inbox_${Uri.encodeComponent(subject)}_${Uri.encodeComponent(business)}';
  static List<NotificationModel> _read(SharedPreferences prefs, String key) {
    try {
      return (jsonDecode(prefs.getString(key) ?? '[]') as List)
          .map((x) => privateFinancialNotice(
              NotificationModel.fromJson(Map<String, dynamic>.from(x))))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _write(
      String key, Future<void> Function(SharedPreferences) operation) {
    final next = _writes.catchError((Object _) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      await operation(prefs);
    });
    _writes = next;
    return next;
  }

  static Future<void> _save(SharedPreferences prefs, String key,
      Iterable<NotificationModel> rows) async {
    final sorted = rows.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await prefs.setString(
        key,
        jsonEncode(sorted
            .take(200)
            .map((x) => privateFinancialNotice(x).toJson())
            .toList()));
  }

  static Future<void> recordPush(Map<String, dynamic> data,
      {String? title, String? body, String? messageId}) async {
    if (data['audience'] == 'branch_device') return;
    final target = MerchantOrderNoticeTarget.parse(data);
    if (target != null && target.ownerSubject == null &&
        await SecureTokenStorage.branchDeviceStorage.read(key: SecureTokenStorage.pairedBranchDeviceKey) != null) {
      return;
    }
    final business = (data['businessId'] ?? data['branchId'])?.toString();
    if (business != null && business.isNotEmpty) _changes.add(business);
    if (data['orderMonitoringOnly'] == 'true') return;
    final subject = await _currentSubject();
    if (subject == null || business == null || business.isEmpty) return;
    final recipient = (data['subjectId'] ?? data['driverId'])?.toString();
    if (recipient != null && recipient.isNotEmpty && recipient != subject) {
      return;
    }
    final order = data['orderId']?.toString();
    final action =
        data['action']?.toString() ?? data['type']?.toString() ?? 'general';
    final requestId = data['cancellationRequestId']?.toString();
    final id = switch (action) {
      'new_order' when order != null => 'order:$order:created',
      'customer_cancellation_requested'
          when order != null && requestId != null && requestId.isNotEmpty =>
        'order:$order:cancellation:$requestId',
      'order_cancellation_confirmed' when order != null =>
        'order:$order:cancelled',
      _ => data['eventId']?.toString() ?? messageId,
    };
    if (id == null || id.isEmpty) return;
    final cancellation = switch (action) {
      'customer_cancellation_requested' => (
          'طلب إلغاء بانتظار المراجعة',
          'راجع الطلب وسجّل حالة الأصناف إذا كانت ما تزال لدى الفرع.',
        ),
      'order_cancellation_confirmed' => (
          'أُلغي الطلب',
          'أوقف تجهيز الطلب أو تسليمه وراجع تفاصيل الإلغاء.',
        ),
      'order_cancellation_updated' => (
          'تحديث مراجعة الإلغاء',
          'راجع الحالة الجديدة لطلب الإلغاء.',
        ),
      _ => null,
    };
    final key = _key(subject, business);
    await _write(key, (prefs) async {
      final rows = _read(prefs, key);
      final existing = rows.indexWhere((x) => x.id == id);
      if (existing >= 0 && rows[existing].type != 'order_history') return;
      if (existing >= 0) rows.removeAt(existing);
      rows.add(NotificationModel(
          id: id,
          title: cancellation?.$1 ?? title ?? 'إشعار جديد',
          body: cancellation?.$2 ?? body ?? '',
          type: action == 'open_wallet'
              ? data['type']?.toString() ?? action
              : action,
          data: data,
          orderId: order,
          businessId: business,
          createdAt: DateTime.tryParse(data['updatedAt']?.toString() ?? '') ??
              DateTime.now()));
      await _save(prefs, key, rows);
    });
    if (instance._scope == key) await instance._reload(key);
  }

  Future<void> _reload(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (_scope != key) return;
    items = _read(prefs, key);
    notifyListeners();
  }

  Future<void> loadArchive(String business) async {
    final subject = await _subjectLoader();
    error = subject == null ? 'يرجى تسجيل الدخول لعرض الإشعارات' : null;
    if (subject == null) {
      _scope = null;
      items = [];
      notifyListeners();
      return;
    }
    final key = _key(subject, business);
    if (_scope != key) items = [];
    _scope = key;
    await _reload(key);
  }

  Future<void> load(String business) async {
    final subject = await _subjectLoader();
    if (subject == null) {
      _scope = null;
      items = [];
      error = 'يرجى تسجيل الدخول لعرض الإشعارات';
      notifyListeners();
      return;
    }
    final key = _key(subject, business);
    if (_scope != key) items = [];
    _scope = key;
    await _write(key, (prefs) async {
      final stored = prefs.getString(key);
      if (stored == null) return;
      final rows = _read(prefs, key);
      final sanitized = jsonEncode(rows.map((row) => row.toJson()).toList());
      if (stored != sanitized) await _save(prefs, key, rows);
    });
    await _reload(key);
    try {
      final pending = await _pendingCommercialRequests(business);
      if (_scope != key || await _subjectLoader() != subject) return;
      await _write(key, (prefs) async {
        final rows = _read(prefs, key), ids = <String>{};
        for (final item in pending.items) {
          final draft = Map<String, dynamic>.from(item['draft'] as Map);
          final delivery = draft['kind'] == 'DELIVERY';
          final agreement = draft['kind'] == 'AGREEMENT';
          final id =
              '${agreement ? 'agreement' : delivery ? 'delivery' : 'sharing'}:${draft['id']}:${draft['version']}';
          ids.add(id);
          if (rows.any((x) => x.id == id)) continue;
          rows.add(NotificationModel(
              id: id,
              title: agreement
                  ? 'اتفاقية تجارية بانتظار موافقتك'
                  : delivery
                      ? 'عرض توصيل بانتظار موافقتك'
                      : 'طلب مشاركة في خصم',
              body:
                  '${agreement ? 'اتفاقية تجارية' : delivery ? 'عرض توصيل' : item['campaignLabel'] ?? 'خصم'} — بانتظار مراجعتك وموافقتك',
              type: 'commercial_sharing_requested',
              data: {
                'subjectId': subject,
                'businessId': business,
                'sharingId': draft['id'],
                'requestKind': draft['kind'],
                'eventId': id
              },
              businessId: business,
              createdAt:
                  DateTime.tryParse(draft['createdAt']?.toString() ?? '') ??
                      DateTime.now()));
        }
        rows.removeWhere((x) =>
            x.type == 'commercial_sharing_requested' &&
            (pending.sharingAvailable ||
                x.data['requestKind'] == 'AGREEMENT') &&
            !ids.contains(x.id));
        await _save(prefs, key, rows);
      });
      await _reload(key);
    } catch (_) {/* Preserve existing entries on a failed owner-only read. */}
    try {
      final orders = await _orderLoader(business);
      if (_scope != key || await _subjectLoader() != subject) return;
      await _write(key, (prefs) async {
        final rows = _read(prefs, key);
        final known = rows.map((x) => x.id).toSet();
        for (final order in orders.where((x) => x.businessId == business)) {
          final id = 'order:${order.id}:created';
          if (!known.add(id)) continue;
          // Actual order history, not a fabricated push receipt. Historical
          // entries start read so opening the screen does not create alerts.
          rows.add(NotificationModel(
              id: id,
              title: 'طلب #${order.orderNumber ?? order.id}',
              body: 'من سجل طلبات الفرع',
              type: 'order_history',
              data: {},
              businessId: business,
              orderId: order.id,
              createdAt: order.createdAt,
              isRead: true));
        }
        await _save(prefs, key, rows);
      });
      error = null;
      await _reload(key);
    } catch (_) {
      if (_scope == key) {
        error = 'تعذر تحديث الإشعارات. اسحب لإعادة المحاولة.';
        notifyListeners();
      }
    }
  }

  Future<void> markRead({String? id}) async {
    final key = _scope;
    if (key == null) return;
    await _write(key, (prefs) async {
      await _save(
          prefs,
          key,
          _read(prefs, key).map(
              (x) => id == null || x.id == id ? x.copyWith(isRead: true) : x));
    });
    await _reload(key);
  }
}
