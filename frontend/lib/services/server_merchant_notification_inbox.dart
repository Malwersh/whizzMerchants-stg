import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/notification.dart';
import 'auth_header_builder.dart';
import 'branch_employee_access.dart';
import 'merchant_notification_inbox.dart';

class ServerMerchantNotificationInbox extends MerchantNotificationInbox {
  ServerMerchantNotificationInbox(this.endpoint, this.businessId, this.access);

  final Uri endpoint;
  final String businessId;
  final BranchEmployeeAccess? access;
  String? _cursor;
  bool _disposed = false;
  bool _busy = false;
  bool _refreshPending = false;
  bool get hasMore => _cursor != null;
  bool get busy => _busy;

  Future<http.Response> _request(
      {String? cursor, Map<String, String>? read}) async {
    final employee = access;
    final headers = employee == null
        ? await AuthHeaderBuilder.build()
        : {
            'Authorization': 'Bearer ${employee.token}',
            'X-Staff-Session': employee.session,
            'Content-Type': 'application/json',
          };
    final url = endpoint.replace(queryParameters: {
      'businessId': businessId,
      if (cursor != null) 'cursor': cursor,
    });
    return (read == null
            ? http.get(url, headers: headers)
            : http.post(url, headers: headers, body: jsonEncode(read)))
        .timeout(const Duration(seconds: 15));
  }

  void _failure(http.Response response) {
    if (response.statusCode == 200) return;
    if ([401, 403, 409].contains(response.statusCode)) {
      items = [];
      _cursor = null;
      throw const _InboxAccessChanged();
    }
    throw const FormatException('Inbox unavailable');
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_disposed || _busy) return;
    _busy = true;
    notifyListeners();
    try {
      await operation();
      error = null;
    } on _InboxAccessChanged {
      error = access == null
          ? 'تعذر التحقق من صلاحية عرض إشعارات هذا الفرع.'
          : 'أعد فتح مهامك لعرض إشعارات الفرع.';
    } catch (_) {
      error = 'تعذر تحديث الإشعارات. أعد المحاولة.';
    } finally {
      _busy = false;
      if (!_disposed) {
        notifyListeners();
        if (_refreshPending) {
          _refreshPending = false;
          await load(businessId);
        }
      }
    }
  }

  @override
  Future<void> load(String business) async {
    if (business != businessId || _disposed) return;
    if (_busy) {
      _refreshPending = true;
      return;
    }
    await _readPage();
  }

  Future<void> loadMore() async {
    if (_cursor case final cursor?) await _readPage(cursor: cursor);
  }

  Future<void> _readPage({String? cursor}) => _run(() async {
        final response = await _request(cursor: cursor);
        if (_disposed) return;
        _failure(response);
        final result =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        final received = (result['items'] as List)
            .map((row) =>
                NotificationModel.fromJson(row as Map<String, dynamic>))
            .where((row) => row.businessId == businessId);
        items = {
          if (cursor != null)
            for (final row in items) row.id: row,
          for (final row in received) row.id: row,
        }.values.toList(growable: false);
        _cursor = result['cursor'] as String?;
      });

  @override
  Future<void> markRead({String? id}) async {
    if (items.isEmpty) return;
    final through = items.first.id;
    await _run(() async {
      final response =
          await _request(read: id == null ? {'through': through} : {'id': id});
      if (_disposed) return;
      _failure(response);
      items = [
        for (final row in items)
          if (id == null ? row.id.compareTo(through) <= 0 : row.id == id)
            row.copyWith(isRead: true)
          else
            row,
      ];
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _InboxAccessChanged implements Exception {
  const _InboxAccessChanged();
}
