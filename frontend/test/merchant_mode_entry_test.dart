import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/screens/auth/auth_screen.dart';
import 'package:whizz_merchants/screens/merchant_mode_entry.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:whizz_merchants/screens/branch_device_activation_screen.dart';
import 'package:whizz_merchants/providers/branch_device_provider.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class ActivationApi extends PersonOnboardingService {
  Map<String, dynamic>? sent;

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    expect(path, 'device-activation');
    expect(authenticated, false);
    sent = body;
    return {
      'businessId': 'branch-from-server',
      'businessName': 'مطعم الفرع',
      'deviceToken': 'synthetic-device',
      'device': {'deviceId': 'device', 'name': 'الكاشير'},
    };
  }
}

void main() {
  testWidgets('mode choices remain usable at phone and tablet text scales',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var administrationTaps = 0;
    var storeTaps = 0;
    for (final size in [
      const Size(320, 568),
      const Size(820, 1180),
      const Size(1024, 600),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(size),
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(1.5)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: MerchantModeEntry(
              onAdministration: () => administrationTaps++,
              onStore: () => storeTaps++,
            ),
          ),
        ),
      ));
      for (final label in ['إدارة النشاط التجاري', 'تشغيل النشاط']) {
        final choice = find.text(label);
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    }
    expect(administrationTaps, 3);
    expect(storeTaps, 3);
  });

  testWidgets('management back control shares the white sign-in scaffold',
      (tester) async {
    var wentBack = false;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthScreen(onBack: () => wentBack = true),
      ),
    ));
    final appBar = find.byType(AppBar);
    expect(appBar, findsOneWidget);
    final scaffold = find.ancestor(of: appBar, matching: find.byType(Scaffold));
    expect(tester.widget<Scaffold>(scaffold).backgroundColor, Colors.white);
    await tester.tap(find.descendant(
        of: appBar,
        matching: find.byKey(const ValueKey('merchant-start-back'))));
    expect(wentBack, true);
  });

  testWidgets(
      'management preview opens phone sign-in with deferred role resolution',
      (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MerchantModeEntry(),
      ),
    ));
    await tester.tap(find.text('إدارة النشاط التجاري'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<AuthScreen>(find.byType(AuthScreen))
            .resolveRoleAfterSignIn,
        true);
  });

  testWidgets('unpaired Store Mode opens the pairing code field directly',
      (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: MerchantModeEntry()),
    ));
    await tester.tap(find.text('تشغيل النشاط'));
    await tester.pumpAndSettle();
    expect(find.byType(BranchDeviceActivationScreen), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
    expect(find.text('رمز الربط من ٨ أرقام'), findsOneWidget);
  });

  testWidgets('activation sends only the code and saves the device response',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = ActivationApi();
    addTearDown(api.client.close);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: BranchDeviceActivationScreen(service: api)),
    ));
    await tester.enterText(find.byType(TextField), '12345678');
    await tester.pump();
    await tester.tap(find.text('تفعيل الجهاز'));
    await tester.pumpAndSettle();
    expect(api.sent, {'pairingCode': '12345678'});
    expect(container.read(branchDeviceProvider).valueOrNull?['businessId'],
        'branch-from-server');
  });
  testWidgets('pairing normalizes mixed and pasted digits before filtering',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = ActivationApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: BranchDeviceActivationScreen(service: api)),
    ));
    final input = find.byType(TextField);
    for (final (raw, expected) in [
      ('٠١٢٣٤٥٦٧', '01234567'),
      ('۰۱۲۳۴۵۶۷', '01234567'),
      ('٠۱23 ۴٥6۷xyz89', '01234567'),
      ('٠۱2', '012'),
      ('٠۱234 ٥۶۷', '01234567'),
    ]) {
      await tester.enterText(input, raw);
      await tester.pump();
      expect(tester.widget<TextField>(input).controller!.text, expected);
      expect(find.text('${expected.length}/8'), findsOneWidget);
    }
    await tester.tap(find.text('تفعيل الجهاز'));
    await tester.pumpAndSettle();
    expect(api.sent, {'pairingCode': '01234567'});
  });
}
