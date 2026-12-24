import 'package:whizz_merchants/services/merchant_order_notice_target.dart';
import 'package:whizz_merchants/services/merchant_entry_service.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';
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
import 'package:whizz_merchants/screens/owner_approved_pairing.dart';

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
  testWidgets('administration access failure offers retry and sign-in recovery',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    var requests = 0;
    var signedOut = false;
    final auth = AuthNotifier(signOutAction: () async => signedOut = true)
      ..setAuthenticated();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProviderRiverpod.overrideWith((ref) => auth),
        merchantAdministrationContextsProvider.overrideWith((ref) async {
          requests++;
          throw const MerchantEntryRequestFailure('person-profile', 401);
        }),
      ],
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
    expect(find.text('تعذّر التحقق من جلسة الدخول. سجّل الدخول من جديد.'),
        findsOneWidget);
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(signedOut, isFalse);
    await tester.tap(find.text('تسجيل الدخول من جديد'));
    await tester.pumpAndSettle();
    expect(signedOut, isTrue);
    expect(find.byType(AuthScreen), findsOneWidget);
  });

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

  testWidgets('the root opens separate activation and sign-in routes',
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
    final footer = find.text('تطبيق التاجر');
    expect(tester.getCenter(footer).dy,
        greaterThan(tester.getCenter(find.text('تشغيل النشاط')).dy));
    await tester.tap(find.text('تشغيل النشاط'));
    await tester.pumpAndSettle();
    expect(find.byType(BranchDeviceActivationScreen), findsOneWidget);
    const environment = String.fromEnvironment(
      'ENVIRONMENT',
      defaultValue: 'staging',
    );
    const pairingEnabled = bool.fromEnvironment(
      'MERCHANT_OWNER_APPROVED_PAIRING',
      defaultValue: environment == 'staging',
    );
    expect(
      find.byType(SharedPairingRequestScreen),
      pairingEnabled ? findsOneWidget : findsNothing,
    );
    expect(find.byType(AuthScreen), findsNothing);
    expect(
        ModalRoute.of(tester.element(
          find.byType(BranchDeviceActivationScreen),
        ))?.isFirst,
        isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('إدارة النشاط التجاري'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(MerchantModeEntry), findsNothing);
    expect(ModalRoute.of(tester.element(find.byType(AuthScreen)))?.isFirst,
        isFalse);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in [
      const Size(320, 568),
      const Size(360, 780),
      const Size(390, 844),
      const Size(430, 932),
      const Size(768, 1024),
      const Size(820, 1180),
      const Size(1024, 1366),
      const Size(1366, 1024),
      const Size(852, 393)
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      final logo = tester.getCenter(find.byType(Image));
      final signIn =
          tester.getCenter(find.byKey(const ValueKey('merchant-auth-choices')));
      if (size.width >= 980) {
        expect(logo.dx, greaterThan(signIn.dx));
      } else {
        expect(logo.dy, lessThan(signIn.dy));
      }
      expect(tester.takeException(), isNull, reason: size.toString());
    }
    await tester.tap(find.byKey(const ValueKey('merchant-start-back')));
    await tester.pumpAndSettle();
    expect(find.byType(MerchantModeEntry), findsOneWidget);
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
    await tester.tap(find.byKey(const ValueKey('merchant-start-back')));
    await tester.pumpAndSettle();
    expect(MerchantOrderNoticeTarget.pending.value, isNull);
    expect(find.byType(MerchantModeEntry), findsOneWidget);
  }, skip: !merchantDualModePreview);
}
