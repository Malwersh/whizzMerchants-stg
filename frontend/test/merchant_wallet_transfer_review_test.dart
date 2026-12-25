import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/providers/auth_provider_riverpod.dart';
import 'package:whizz_merchants/screens/wallet_transfer_screen.dart';
import 'package:whizz_merchants/services/merchant_financial_session_state.dart';
import 'package:whizz_merchants/services/wallet_transfer_service.dart';

import 'helpers/merchant_identity_token.dart';

class _OwnerAuth extends AuthNotifier {
  _OwnerAuth() : super(signOutAction: () async {}) {
    state = const AuthState(
      status: AuthStatus.authenticated,
      currentUser: {'sub': 'wallet-owner'},
    );
  }
}

void main() {
  testWidgets(
      'owner wallet loads branch, finds recipient and reviews without sending',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'secure_access_token':
          merchantIdentityToken('access', subject: 'wallet-owner'),
    });
    final session = MerchantFinancialSessionState.instance;
    session.grant(
      owner: 'wallet-owner',
      branch: 'wallet-branch',
      device: 'test-device',
      token: 'test-token',
      expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
    );
    addTearDown(session.clear);
    final endpoint = WalletTransferService.endpoint;
    final seen = <String>[];
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.host, endpoint.host);
      expect(
          request.url.path, startsWith('${endpoint.path}/wallet/transfers/'));
      expect(request.url.queryParameters['businessId'], 'wallet-branch');
      expect(request.headers['x-financial-session'], isNotNull);
      final action = request.url.pathSegments.last;
      seen.add(action);
      if (action == 'recipient') {
        expect(request.url.queryParameters['type'], 'CUSTOMER');
      }
      final data = switch (action) {
        'context' => {
            'isOwner': true,
            'canTransfer': true,
            'walletId': 'wallet',
            'available': 5000,
            'minAmount': 1000,
            'maxAmount': 5000,
            'dailyRemaining': 5000,
            'dailyLimit': 5000,
          },
        'history' => {'transactions': []},
        'recipient' => {
            'walletId': 'receiver',
            'name': 'مستلم تجريبي',
            'phone': request.url.queryParameters['phone'],
          },
        _ => throw StateError('Unexpected action: $action'),
      };
      return http.Response(jsonEncode({'data': data}), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(ProviderScope(
        overrides: [authProviderRiverpod.overrideWith((_) => _OwnerAuth())],
        child: MaterialApp(home: Builder(builder: (context) {
          return TextButton(
            onPressed: () =>
                WalletTransferScreen.open(context, businessId: 'wallet-branch'),
            child: const Text('فتح المحفظة'),
          );
        })),
      ));
      await tester.tap(find.text('فتح المحفظة'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('صلاحيات فريق الفرع'), findsOneWidget);
      expect(find.text('5,000 د.ع'), findsOneWidget);
      await tester.tap(find.text('سائق'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(find.text('زبون'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('زبون'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '٠٧٧٠٠٠٠٠٠٠٠');
      await tester.ensureVisible(find.text('البحث عن المستلم'));
      await tester.tap(find.text('البحث عن المستلم'));
      await tester.pumpAndSettle();
      expect(find.text('مستلم تجريبي'), findsOneWidget);
      expect(find.text('07700000000'), findsOneWidget);
      final amount = find.widgetWithText(TextField, 'المبلغ بالدينار');
      await tester.ensureVisible(amount);
      await tester.enterText(amount, '١٠٠٠');
      final reason = find.widgetWithText(TextField, 'سبب التحويل');
      await tester.ensureVisible(reason);
      await tester.enterText(reason, 'سبب تجريبي');
      await tester.ensureVisible(find.text('مراجعة التحويل'));
      await tester.tap(find.text('مراجعة التحويل'));
      await tester.pumpAndSettle();
      expect(find.text('تأكيد التحويل'), findsOneWidget);
      expect(find.text('1,000 د.ع'), findsOneWidget);
      expect(seen.toSet(), {'context', 'history', 'recipient'});
      await tester.pumpWidget(const SizedBox());
      session.clear();
    }, () => client);
  });
}
