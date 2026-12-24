import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/screens/order_reception_settings_page.dart';
import 'package:whizz_merchants/services/app_state.dart';

import 'helpers/merchant_identity_token.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'secure_access_token': merchantIdentityToken('access'),
      'secure_id_token': merchantIdentityToken('id'),
    });
  });

  const branch = 'reception-test-branch';

  Widget screen() => const MaterialApp(
        locale: Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: OrderReceptionSettingsPage(businessId: branch),
      );

  Map<String, dynamic> response({
    required bool accepting,
    String revision = 'v1',
    bool withPolicy = true,
    String? pausedUntil,
    Map<String, dynamic>? settings,
  }) =>
      {
        'businessId': branch,
        'revision': revision,
        'enabled': true,
        'canEdit': true,
        'acceptingOrders': accepting,
        'pausedUntil': pausedUntil,
        'settings': {
          'acceptanceSeconds': 300,
          'defaultPreparationMinutes': 20,
          'autoAccept': false,
          ...?settings,
        },
        'minimumOrderAmountIqd': settings?['minimumOrderAmountIqd'],
        if (withPolicy)
          'notificationPolicy': {
            'version': 1,
            'catalog': <Object>[],
            'values': {'merchantAcceptanceSeconds': 90},
          },
      };

  void checkRoute(http.Request request) {
    if (AppConfig.isProduction) {
      expect(request.url.path, endsWith('/auth/branch-setup'));
      if (request.method == 'GET') {
        expect(request.url.queryParameters['businessId'], branch);
      }
    } else {
      expect(request.url.path, endsWith('/businesses/$branch/status'));
    }
    if (request.method == 'GET' || !AppConfig.isProduction) {
      expect(request.url.queryParameters['view'], 'order-reception');
    }
  }

  testWidgets('offline branch explains why a pause is unavailable',
      (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(find.text('استقبال الطلبات متوقف'), findsOneWidget);
      expect(
          find.textContaining(
              RegExp(r'مهلة قبول الطلب · دقيقة و(?:30|٣٠) ثانية')),
          findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('شغّل استقبال الطلبات من شاشة الفرع أولًا.'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final pause = find.ancestor(
        of: find.text('إيقاف الاستقبال'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      expect(pause, findsOneWidget);
      expect(tester.widget<FilledButton>(pause).onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
        () => MockClient((request) async {
              expect(request.method, 'GET');
              checkRoute(request);
              return http.Response(jsonEncode(response(accepting: false)), 200);
            }));
  });

  testWidgets('saves branch settings and then pauses with the new revision',
      (tester) async {
    AppState().selectBranch(branch);
    addTearDown(AppState().logout);
    final writes = <String>[];

    await http.runWithClient(() async {
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(AppState().isOnline, isTrue);
      expect(
          find.textContaining(
              RegExp(r'مهلة قبول الطلب · دقيقة و(?:30|٣٠) ثانية')),
          findsOneWidget);

      final scrollable = find.byType(Scrollable).first;
      final preparation = find.text('متوسط وقت التحضير');
      await tester.scrollUntilVisible(preparation, 160, scrollable: scrollable);
      await tester.tap(preparation);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('اختيار وقت التحضير'), findsOneWidget);
      final thirty = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining(RegExp(r'^(30|٣٠) دقيقة$')),
      );
      await tester.tap(thirty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('اختيار الوقت'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(writes, isEmpty);
      final minimum = find.byType(TextField);
      await tester.scrollUntilVisible(minimum, 180, scrollable: scrollable);
      await tester.enterText(minimum, '٥٠٠٠');
      final save = find.text('حفظ الإعدادات');
      await tester.scrollUntilVisible(save, 140, scrollable: scrollable);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(writes, ['set_order_reception']);

      final pause = find.text('إيقاف الاستقبال');
      await tester.scrollUntilVisible(pause, 160, scrollable: scrollable);
      await tester.tap(pause);
      await tester.pumpAndSettle();
      expect(writes, ['set_order_reception', 'pause_orders']);
      expect(AppState().isOnline, isFalse);
      await tester.fling(scrollable, const Offset(0, 1200), 1800);
      await tester.pumpAndSettle();
      expect(find.text('الاستقبال متوقف مؤقتًا'), findsOneWidget);
      expect(
          find.textContaining(
              RegExp(r'مهلة قبول الطلب · دقيقة و(?:30|٣٠) ثانية')),
          findsOneWidget);
      final resume = find.text('استئناف الاستقبال الآن');
      await tester.ensureVisible(resume);
      await tester.pumpAndSettle();
      await tester.tap(resume);
      await tester.pumpAndSettle();
      expect(writes, ['set_order_reception', 'pause_orders', 'set_online']);
      expect(AppState().isOnline, isTrue);
      expect(resume, findsNothing);
      expect(tester.takeException(), isNull);
    },
        () => MockClient((request) async {
              final body = request.method == 'GET'
                  ? <String, dynamic>{}
                  : jsonDecode(request.body) as Map<String, dynamic>;
              if (!AppConfig.isProduction && body['status'] == 'online') {
                expect(request.method, 'PUT');
                expect(
                    request.url.path, endsWith('/businesses/$branch/status'));
                writes.add('set_online');
                return http.Response('{}', 200);
              }
              checkRoute(request);
              if (request.method == 'GET') {
                return http.Response(
                    jsonEncode(response(
                      accepting: true,
                      revision: writes.contains('set_online') ? 'v4' : 'v1',
                    )),
                    200);
              }
              final action = body['action'] as String;
              final revision = AppConfig.isProduction
                  ? body['version']
                  : body['baseRevision'];
              final data = AppConfig.isProduction ? body['data'] as Map : body;
              expect(request.method, AppConfig.isProduction ? 'POST' : 'PUT');
              if (AppConfig.isProduction) {
                expect(body['businessId'], branch);
                expect(body['requestId'], isNotEmpty);
              }
              writes.add(action);
              if (action == 'set_order_reception') {
                expect(revision, 'v1');
                expect(data['settings']['minimumOrderAmountIqd'], 5000);
                expect(data['settings']['defaultPreparationMinutes'], 30);
                return http.Response(
                  jsonEncode(response(
                    accepting: true,
                    revision: 'v2',
                    withPolicy: false,
                    settings:
                        Map<String, dynamic>.from(data['settings'] as Map),
                  )),
                  200,
                );
              }
              if (action == 'set_online') {
                expect(revision, 'v3');
                expect(data['online'], isTrue);
                return http.Response(
                    jsonEncode(response(accepting: true, revision: 'v4')), 200);
              }
              expect(action, 'pause_orders');
              expect(revision, 'v2');
              expect(data['minutes'], 15);
              return http.Response(
                jsonEncode(response(
                  accepting: false,
                  revision: 'v3',
                  withPolicy: false,
                  pausedUntil: DateTime.now()
                      .add(const Duration(minutes: 15))
                      .toIso8601String(),
                )),
                200,
              );
            }));
  });
}
