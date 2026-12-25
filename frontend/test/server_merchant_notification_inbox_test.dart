import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/services/branch_device_service.dart';
import 'package:whizz_merchants/services/branch_employee_access.dart';
import 'package:whizz_merchants/services/server_merchant_notification_inbox.dart';

void main() {
  test('uses the branch session, pages, and reloads shared read state',
      () async {
    final endpoint = Uri.parse(AppConfig.merchantInboxUrl);
    expect(endpoint.path,
        '/${AppConfig.isProduction ? 'production' : 'staging'}/merchant-notifications');

    var read = false;
    var revoked = false;
    Map<String, dynamic> notice(String id, String branch,
            {bool isRead = false}) =>
        {
          'id': id,
          'title': 'طلب جديد للفرع',
          'businessId': branch,
          'createdAt': '2026-12-07T12:00:00Z',
          'isRead': isRead,
        };
    final client = MockClient((request) async {
      expect(request.url.queryParameters['businessId'], 'branch');
      expect(request.headers['Authorization'], 'Bearer branch:device');
      expect(request.headers['X-Staff-Session'], 'staff-session');
      if (revoked) return http.Response('{}', 403);
      if (request.method == 'POST') {
        expect(jsonDecode(request.body), {'id': 'newer'});
        read = true;
        return http.Response('{}', 200);
      }
      final cursor = request.url.queryParameters['cursor'];
      expect(cursor, isIn([null, 'next']));
      return http.Response.bytes(
        utf8.encode(jsonEncode({
          'items': cursor == null
              ? [
                  notice('newer', 'branch', isRead: read),
                  notice('other', 'else')
                ]
              : [notice('older', 'branch')],
          'cursor': cursor == null ? 'next' : null,
        })),
        200,
      );
    });
    final access = BranchEmployeeAccess(
      api: BranchDeviceService(client: client),
      token: 'branch:device',
      session: 'staff-session',
      businessId: 'branch',
      profile: {},
      lock: () async {},
    );
    final first = ServerMerchantNotificationInbox(endpoint, 'branch', access);
    final second = ServerMerchantNotificationInbox(endpoint, 'branch', access);
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    await http.runWithClient(() async {
      await first.load('branch');
      expect(first.items.single.title, 'طلب جديد للفرع');
      expect(first.items.single.isRead, isFalse);
      expect(first.hasMore, isTrue);
      await first.loadMore();
      expect(first.items.map((row) => row.id), ['newer', 'older']);
      expect(first.hasMore, isFalse);

      await first.markRead(id: 'newer');
      await second.load('branch');
      expect(second.items.single.isRead, isTrue);
      revoked = true;
      await second.load('branch');
      expect(second.items, isEmpty);
      expect(second.hasMore, isFalse);
      expect(second.error, 'أعد فتح مهامك لعرض إشعارات الفرع.');
    }, () => client);
  });
}
