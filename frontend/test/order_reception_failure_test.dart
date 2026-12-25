import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/services/api_service.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';
import 'package:whizz_merchants/widgets/order_reception_failure_sheet.dart';

import 'helpers/merchant_identity_token.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'secure_access_token': merchantIdentityToken('access'),
      'secure_id_token': merchantIdentityToken('id'),
    });
  });

  test('only the enabling readiness conflict gets the readiness explanation',
      () async {
    final readinessCode =
        AppConfig.isProduction ? 'BRANCH_UNAVAILABLE' : 'BRANCH_NOT_READY';
    for (final (enabling, status, code, readiness) in [
      (true, 409, readinessCode, true),
      (true, 409, 'VERSION_OR_STATE_CONFLICT', false),
      (true, 403, readinessCode, false),
      (false, 409, readinessCode, false),
    ]) {
      var writes = 0;
      await http.runWithClient(
        () => expectLater(
          ApiService().updateBusinessOnlineStatus('branch', 'owner', enabling),
          throwsA(readiness
              ? isA<BranchReceptionUnavailable>()
              : allOf(
                  isA<Exception>(), isNot(isA<BranchReceptionUnavailable>()))),
        ),
        () => MockClient((request) async {
          if (AppConfig.isProduction) {
            expect(request.url.pathSegments.last, 'branch-setup');
            if (request.method == 'GET') {
              expect(request.url.queryParameters['businessId'], 'branch');
              return http.Response(
                '{"businessId":"branch","revision":"v1","settings":{},'
                '"acceptingOrders":${!enabling}}',
                200,
              );
            }
            final body = jsonDecode(request.body);
            expect(body['businessId'], 'branch');
            expect(body['action'], 'set_online');
            expect(body['data']['online'], enabling);
          } else {
            expect(request.method, 'PUT');
            expect(request.url.path, endsWith('/businesses/branch/status'));
            expect(jsonDecode(request.body)['status'],
                enabling ? 'online' : 'offline');
          }
          writes++;
          return http.Response(jsonEncode({'code': code}), status);
        }),
      );
      expect(writes, 1);
    }
  });

  testWidgets('Arabic sheet links a readiness rejection to branch readiness',
      (tester) async {
    bool? reviewed;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Builder(builder: (context) {
        return TextButton(
          onPressed: () async {
            reviewed = await showOrderReceptionFailureSheet(
              context,
              enabling: true,
              branchUnavailable: true,
              canReviewReadiness: true,
            );
          },
          child: const Text('فتح'),
        );
      })),
    ));
    await tester.tap(find.text('فتح'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('تعذّر تشغيل استقبال الطلبات'), findsOneWidget);
    expect(find.textContaining('إكمال التجهيز'), findsOneWidget);
    await tester.tap(find.text('مراجعة جاهزية الفرع'));
    await tester.pumpAndSettle();
    expect(reviewed, true);
    expect(find.byType(BottomSheet), findsNothing);
  });
}
