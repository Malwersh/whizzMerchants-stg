import 'application_legal_344_test.dart' show FakeLegal;
import 'package:whizz_merchants/legal/application_legal_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/auth/person_registration_screen.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';
import 'package:whizz_merchants/services/merchant_entry_service.dart';

class FixtureEntry extends MerchantEntryService {
  final bool owner;
  FixtureEntry({this.owner = false});

  @override
  Future<MerchantEntryRoles> forPhone(String phone) async => MerchantEntryRoles(
        hasIdentity: owner,
        owner: owner,
        employee: false,
        invitation: false,
      );
}

class FixtureApi extends PersonOnboardingService {
  final calls = <String>[];
  final bool alreadyRegistered;
  FixtureApi({this.alreadyRegistered = false});
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    calls.add('$path:${body == null ? 'GET' : 'POST'}');
    if (path == 'person-registration' && body == null)
      return {
        'acknowledgementVersion': 'fixture',
        'acknowledgementText': 'أوافق على إنشاء حساب شخصي'
      };
    return {'success': true};
  }

  @override
  Future<bool> startPhoneSignIn(String phone) async {
    calls.add('SEND_OTP');
    return true;
  }

  @override
  Future<bool> verifyPhoneCode(String code) async {
    calls.add('VERIFY_OTP');
    if (alreadyRegistered) throw const PhoneAlreadyRegisteredException();
    return false;
  }
}

void main() {
  testWidgets(
      'phone-sized registration puts the expandable policies below the fields',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final legal = FakeLegal();
    final documents = (await legal.load()).documents;
    final api = FixtureApi();

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.35)),
          child: child!,
        ),
        home: PersonRegistrationScreen(service: api, legalService: legal),
      ),
    ));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    final consents = find.text('الموافقات والسياسات');
    expect(tester.getTopLeft(consents).dy,
        greaterThan(tester.getBottomLeft(fields.last).dy));
    final toggle = find.text('قراءة السياسات والشروط');
    final firstDocument = find.text(documents.first['title'] as String);
    expect(firstDocument.hitTestable(), findsNothing);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    for (final document in documents) {
      expect(find.text(document['title'] as String), findsOneWidget);
    }
    final documentTile = tester.widget<ListTile>(
      find.ancestor(of: firstDocument, matching: find.byType(ListTile)),
    );
    expect((documentTile.trailing as Icon).icon, Icons.chevron_right);
    await tester.ensureVisible(firstDocument);
    await tester.tap(firstDocument);
    await tester.pumpAndSettle();
    expect(find.byType(ApplicationLegalScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .map((tile) => tile.value),
      [false, false],
    );
    final send = find.ancestor(
      of: find.text('إرسال رمز التحقق'),
      matching: find.bySubtype<FilledButton>(),
    );
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    expect(api.calls, ['person-registration:GET']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'personal details lead to OTP; wrong OTP never creates profile or opens activity entry',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = FixtureApi();
    await tester.pumpWidget(ProviderScope(
        overrides: [
          merchantEntryServiceProvider.overrideWithValue(FixtureEntry())
        ],
        child: MaterialApp(
            home: PersonRegistrationScreen(
                service: api, legalService: FakeLegal()))));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test');
    await tester.enterText(fields.at(1), 'Owner');
    await tester.enterText(fields.at(2), '07800000000');
    for (var i = 0; i < 2; i++) {
      await tester.ensureVisible(find.byType(CheckboxListTile).at(i));
      await tester.tap(find.byType(CheckboxListTile).at(i));
    }
    await tester.ensureVisible(find.text('إرسال رمز التحقق'));
    await tester.pump();
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('تأكيد رقم الهاتف'), findsOneWidget);
    expect(find.text('اسم النشاط'), findsNothing);
    expect(api.calls, contains('SEND_OTP'));
    expect(api.calls, isNot(contains('person-profile:POST')));
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('تأكيد الهاتف ومتابعة'));
    await tester.pump();
    expect(api.calls, contains('VERIFY_OTP'));
    expect(api.calls, isNot(contains('person-profile:POST')));
    expect(find.textContaining('رمز غير صحيح'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('registered phone returns to sign-in with the same number',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = FixtureApi(alreadyRegistered: true);
    String? signInPhone;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        merchantEntryServiceProvider
            .overrideWithValue(FixtureEntry(owner: true))
      ],
      child: MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                  onPressed: () async {
                    signInPhone = await Navigator.push<String>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PersonRegistrationScreen(
                            service: api,
                            legalService: FakeLegal(),
                            initialPhone: '07800000000',
                          ),
                        ));
                  },
                  child: const Text('Open registration'),
                )),
      ),
    ));
    await tester.tap(find.text('Open registration'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test');
    await tester.enterText(fields.at(1), 'Owner');
    for (var i = 0; i < 2; i++) {
      await tester.ensureVisible(find.byType(CheckboxListTile).at(i));
      await tester.tap(find.byType(CheckboxListTile).at(i));
    }
    await tester.ensureVisible(find.text('إرسال رمز التحقق'));
    await tester.pump();
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    expect(find.text('لديك حساب مالك بالفعل'), findsOneWidget);
    expect(api.calls, isNot(contains('SEND_OTP')));
    await tester.tap(find.text('تسجيل الدخول'));
    await tester.pumpAndSettle();
    expect(signInPhone, '+9647800000000');
    expect(api.calls, isNot(contains('person-profile:POST')));
  });
}
