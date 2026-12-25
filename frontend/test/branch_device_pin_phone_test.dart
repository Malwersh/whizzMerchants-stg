import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/branch_device_pin_setup_screen.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';
import 'package:whizz_merchants/services/app_auth_service.dart';
import 'package:whizz_merchants/services/branch_device_service.dart';

class PinApi extends PersonOnboardingService {
  String? sent;
  bool fail = false;
  final calls = <Map<String, dynamic>>[];
  @override
  Future<bool> verifyPhoneCode(String code) async => code == '123456';
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    calls.add({'path': path, ...?body});
    throw Exception('INVITATION_UNAVAILABLE');
  }

  @override
  Future<bool> startPhoneSignIn(String phone) async {
    sent = phone;
    if (fail) throw PhoneAuthException(PhoneAuthError.notRegistered);
    return true;
  }
}

class PersonalPinApi extends PinApi {
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    calls.add({'path': path, ...?body});
    return body?['action'] == 'pairing_phone_start'
        ? {'session': 'owner-challenge', 'maskedPhone': '+****4321'}
        : {'success': true};
  }
}

class AssignmentActivationApi extends BranchDeviceService {
  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    expect(token, 'test');
    requests.add({...body});
    switch (body['action']) {
      case 'staff_activation_start':
        expect(body, {
          'action': 'staff_activation_start',
          'requestId': 'invite',
          'assignmentVersion': 2,
        });
        return {'session': 'proof', 'maskedPhone': '*******1111'};
      case 'staff_activation_verify':
        expect(body['session'], 'proof');
        expect(body['code'], '123456');
        return {'verified': true, 'permissions': <String>[]};
      case 'staff_activation_accept':
        expect(body['session'], 'proof');
        return {'accepted': true, 'pinReady': false};
      default:
        throw StateError('Unexpected activation request');
    }
  }
}

void main() {
  testWidgets(
      'personal owner PIN uses the current session and one phone challenge',
      (tester) async {
    final api = PersonalPinApi();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
            builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => BranchDevicePinSetupScreen(
                              businessId: 'b',
                              deviceToken: 'device',
                              ownerSetup: true,
                              preservePersonalSession: true,
                              service: api,
                            )),
                  ),
                  child: const Text('الإدارة'),
                )),
      ),
    ));
    await tester.tap(find.text('الإدارة'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    expect(find.text('+****4321'), findsOneWidget);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '123456');
    await tester.enterText(fields.at(1), '729481');
    await tester.enterText(fields.at(2), '729481');
    final save = find.text('تحقّق واحفظ PIN');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('الإدارة'), findsOneWidget);
    expect(api.sent, isNull);
    expect(api.calls.map((body) => body['action']),
        ['pairing_phone_start', 'pairing_phone_confirm']);
    expect(api.calls.last['purpose'], 'PERSONAL_PIN');
    expect(api.calls.last['session'], 'owner-challenge');
  });
  testWidgets(
      'activation verifies phone before accepting the selected assignment',
      (tester) async {
    final api = AssignmentActivationApi();
    await tester.binding.setSurfaceSize(const Size(540, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: BranchDevicePinSetupScreen(
        businessId: 'b',
        deviceToken: 'test',
        deviceService: api,
        assignment: const {
          'displayName': 'موظف الفرع',
          'requestId': 'invite',
          'version': 2,
        },
      ),
    ));
    expect(find.text('موظف الفرع'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(api.requests, isEmpty);
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    expect(find.text('*******1111'), findsOneWidget);
    expect(find.text('قبول التعيين'), findsNothing);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('تحقق ومتابعة'));
    await tester.pumpAndSettle();
    expect(api.requests.map((body) => body['action']), [
      'staff_activation_start',
      'staff_activation_verify',
    ]);
    await tester.tap(find.text('قبول التعيين'));
    await tester.pumpAndSettle();
    expect(api.requests.last['action'], 'staff_activation_accept');
    expect(find.byType(TextField), findsNWidgets(2));
  });
  for (final input in [
    '7831367435',
    '07831367435',
    '+9647831367435',
    '٧٨٣١٣٦٧٤٣٥'
  ]) {
    testWidgets('PIN normalizes $input before authentication', (tester) async {
      final api = PinApi();
      await tester.pumpWidget(MaterialApp(
          home: BranchDevicePinSetupScreen(
              businessId: 'b', deviceToken: 'test', service: api)));
      await tester.enterText(find.byType(TextField), input);
      await tester.ensureVisible(find.text('إرسال رمز التحقق'));
      await tester.tap(find.text('إرسال رمز التحقق'));
      await tester.pumpAndSettle();
      expect(api.sent, '+9647831367435');
      expect(find.text('رمز التحقق المرسل لهاتفك'), findsOneWidget);
    });
  }
  testWidgets('invalid phone never starts authentication and errors are Arabic',
      (tester) async {
    final api = PinApi();
    await tester.pumpWidget(MaterialApp(
        home: BranchDevicePinSetupScreen(
            businessId: 'b', deviceToken: 'test', service: api)));
    await tester.enterText(find.byType(TextField), '123');
    await tester.ensureVisible(find.text('إرسال رمز التحقق'));
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    expect(api.sent, isNull);
    expect(find.textContaining('أدخل رقم هاتف عراقيًا صحيحًا'), findsOneWidget);
    api.fail = true;
    await tester.enterText(find.byType(TextField), '7831367435');
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    expect(find.textContaining('لم يُعثر على حساب بهذا الرقم'), findsOneWidget);
    expect(find.textContaining('PhoneAuthException'), findsNothing);
  });
}
