import 'package:whizz_merchants/services/merchant_order_notice_target.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/main.dart';
import 'package:whizz_merchants/providers/auth_provider_riverpod.dart';
import 'package:whizz_merchants/providers/branch_device_provider.dart';
import 'package:whizz_merchants/screens/auth/auth_screen.dart';
import 'package:whizz_merchants/screens/branch_device_activation_screen.dart';
import 'package:whizz_merchants/screens/merchant_mode_entry.dart';

class _SlowStorage extends FlutterSecureStorage {
  final result = Completer<String?>();

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) =>
      result.future;
}

void main() {
  testWidgets(
      'the router waits for secure device restoration before showing choices',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = _SlowStorage();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProviderRiverpod.overrideWith((ref) => AuthNotifier()),
        branchDeviceProvider
            .overrideWith((ref) => BranchDeviceNotifier(storage: storage)),
      ],
      child: const MaterialApp(home: AuthGate()),
    ));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(MerchantModeEntry), findsNothing);
    storage.result.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(MerchantModeEntry), findsOneWidget);
  }, skip: !merchantDualModePreview);

  testWidgets('the root selects activation or personal sign-in on a new device',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final auth = AuthNotifier();
    await tester.pumpWidget(ProviderScope(
      overrides: [authProviderRiverpod.overrideWith((ref) => auth)],
      child: const MaterialApp(
        locale: Locale('ar'),
        supportedLocales: [Locale('ar'), Locale('en')],
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: AuthGate(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(MerchantModeEntry), findsOneWidget);
    await tester.tap(find.text('تشغيل النشاط'));
    await tester.pumpAndSettle();
    expect(find.byType(BranchDeviceActivationScreen), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إدارة النشاط التجاري'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(MerchantModeEntry), findsNothing);
  }, skip: !merchantDualModePreview);

  testWidgets(
      'a personal order tap opens sign-in and a rejected device tap explains why',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    addTearDown(MerchantOrderNoticeTarget.clearPersonalTaps);
    await tester.pumpWidget(ProviderScope(
      overrides: [authProviderRiverpod.overrideWith((ref) => AuthNotifier())],
      child: const MaterialApp(
        locale: Locale('ar'),
        supportedLocales: [Locale('ar'), Locale('en')],
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: AuthGate(),
      ),
    ));
    await tester.pumpAndSettle();

    final payload = {
      'type': 'merchant_order',
      'action': 'new_order',
      'businessId': 'branch',
      'orderId': 'order',
    };
    MerchantOrderNoticeTarget.enqueue(
      MerchantOrderNoticeTarget.parse(
          {...payload, 'audience': 'branch_device'})!,
      paired: false,
      useStoreMode: true,
    );
    await tester.pumpAndSettle();
    expect(find.text(MerchantOrderNoticeTarget.accessDenied), findsOneWidget);
    expect(find.byType(MerchantModeEntry), findsOneWidget);

    MerchantOrderNoticeTarget.enqueue(
      MerchantOrderNoticeTarget.parse({...payload, 'subjectId': 'owner'})!,
      paired: false,
      useStoreMode: true,
    );
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(BranchDeviceActivationScreen), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(MerchantOrderNoticeTarget.pending.value, isNull);
    expect(find.byType(MerchantModeEntry), findsOneWidget);
  }, skip: !merchantDualModePreview);
}
