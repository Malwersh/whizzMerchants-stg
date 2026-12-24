import 'application_legal_344_test.dart' show FakeLegal;
import 'package:whizz_merchants/legal/application_legal_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/auth/person_registration_screen.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class FixtureApi extends PersonOnboardingService {
  final calls = <String>[];
  final bool alreadyRegistered;
  final bool validCode;
  Object? registrationRole;
  FixtureApi({this.alreadyRegistered = false, this.validCode = false});
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    calls.add('$path:${body == null ? 'GET' : 'POST'}');
    if (path == 'person-profile') {
      if (body == null && alreadyRegistered)
        return {
          'profile': {'subjectId': 'existing'}
        };
      registrationRole = body?['registrationRole'];
    }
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

    return validCode;
  }
}

void main() {
  testWidgets('branch registration returns a verified employee after one OTP',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1150));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FixtureApi(validCode: true);
    Object? result;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PersonRegistrationScreen(
                        service: api,
                        legalService: FakeLegal(),
                        initialPhone: '07800000000',
                        forBranchActivation: true,
                      ),
                    ));
                  },
                  child: const Text('ابدأ'),
                )),
      ),
    ));
    await tester.tap(find.text('ابدأ'));
    await tester.pumpAndSettle();
    expect(find.text('إنشاء حساب موظف'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test');
    await tester.enterText(fields.at(1), 'Employee');
    for (var i = 0; i < 2; i++) {
      final consent = find.byType(CheckboxListTile).at(i);
      await tester.ensureVisible(consent);
      await tester.tap(consent);
    }
    await tester.ensureVisible(find.text('إرسال رمز التحقق'));
    await tester.pump();
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('تأكيد الهاتف ومتابعة'));
    await tester.pumpAndSettle();
    expect(result, true);
    expect(api.registrationRole, 'employee');
    expect(api.calls.where((call) => call == 'SEND_OTP'), hasLength(1));
    expect(api.calls.where((call) => call == 'VERIFY_OTP'), hasLength(1));
    expect(find.text('ابدأ'), findsOneWidget);
  });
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
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: PersonRegistrationScreen(service: api, legalService: legal),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    final consents = find.text('الموافقات');
    expect(tester.getTopLeft(consents).dy,
        greaterThan(tester.getBottomLeft(fields.last).dy));
    final toggle = find.text('قراءة السياسات');
    expect(tester.getTopLeft(toggle).dy,
        lessThan(tester.getTopLeft(find.byType(CheckboxListTile).first).dy));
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
    expect((documentTile.trailing as Icon).icon, Icons.chevron_left);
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
    await tester.ensureVisible(find.text('Send verification code'));
    await tester.pump();
    await tester.tap(find.text('Send verification code'));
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

  testWidgets(
      'a verified existing account is reused without changing its profile',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = FixtureApi(alreadyRegistered: true, validCode: true);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                  onPressed: () async {
                    await Navigator.push<void>(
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
    await tester.ensureVisible(find.text('Send verification code'));
    await tester.pump();
    await tester.tap(find.text('Send verification code'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('SEND_OTP'));
    expect(api.calls, isNot(contains('person-profile:GET')));
    await tester.enterText(find.byType(TextField), '٠۱۲٣45');
    await tester.tap(find.text('تأكيد الهاتف ومتابعة'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('person-profile:GET'));
    expect(api.calls, isNot(contains('person-profile:POST')));
  });
}
