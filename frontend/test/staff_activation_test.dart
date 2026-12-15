import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:whizz_merchants/screens/employee_home_screen.dart';
import 'package:whizz_merchants/screens/orders_page.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';
import 'branch_device_home_test.dart' as home;

class ActivationApi extends home.DeviceApi {
  final steps = <String>[];
  bool ready = false;

  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    final action = body['action'] as String;
    if (!action.startsWith('staff_activation_')) {
      final result = await super.call(token, body, session: session);
      if (action != 'reception') return result;
      return {
        ...result,
        'staff': ready
            ? [
                {
                  'displayName': 'علي',
                  'operatorRef': 'operator',
                  'pinReady': true
                }
              ]
            : [],
        'assignments': ready
            ? []
            : [
                {
                  'displayName': 'علي',
                  'role': 'موظف تشغيل',
                  'requestId': 'assignment',
                  'version': 3,
                }
              ],
      };
    }
    steps.add(action);
    expectSync(body.containsKey('phoneNumber'), isFalse);
    switch (action) {
      case 'staff_activation_start':
        expectSync(body['requestId'], 'assignment');
        expectSync(body['assignmentVersion'], 3);
        return {'session': 'opaque', 'maskedPhone': '*******1111'};
      case 'staff_activation_verify':
        expectSync(body['code'], '012345');
        return {
          'verified': true,
          'businessName': 'مطعم الاختبار',
          'branchName': 'النجف',
          'role': 'موظف تشغيل',
          'permissions': ['orders.read'],
        };
      case 'staff_activation_accept':
        return {'accepted': true, 'pinReady': false};
      case 'staff_activation_pin':
        expectSync(body['pin'], '045678');
        ready = true;
        return {'accepted': true, 'pinReady': true};
    }
    throw StateError('Unexpected action');
  }
}

class OwnerSetupApi extends home.DeviceApi {
  final steps = <String>[];
  bool ready = false;

  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    final action = body['action'];
    switch (action) {
      case 'reception':
        return {
          ...await super.call(token, body, session: session),
          'owner': {
            'displayName': 'مالك الاختبار',
            'operatorRef': 'owner',
            'pinReady': ready,
          },
        };
      case 'pin_recovery_owner_start':
      case 'owner_setup_start':
        expect(body, {'action': action, 'operatorRef': 'owner'});
        steps.add('send');
        return {'session': 'owner-proof', 'maskedPhone': '*******1111'};
      case 'pin_recovery_owner_verify':
      case 'owner_setup_verify':
        expect(body['session'], 'owner-proof');
        expect(body['code'], '012345');
        steps.add('verify');
        return {'verified': true, 'branchName': 'النجف'};
      case 'pin_recovery_owner_pin':
      case 'owner_setup_pin':
        expect(body['pin'], '045678');
        steps.add('setup');
        ready = true;
        return {'pinReady': true};
      case 'unlock':
        expect(body['operatorRef'], 'owner');
        expect(body['pin'], '045678');
        steps.add('unlock');
        return super.call(token, body, session: session);
      case 'profile':
        return {
          'staff': {
            'role': 'مالك الفرع',
            'permissions': ['orders.read'],
            'permissionSchema': 2,
          },
          'business': {'businessName': 'مطعم الاختبار'},
          'capabilities': {'readOrders': true},
        };
    }
    return super.call(token, body, session: session);
  }
}

class FinanceInvitationApi extends PersonOnboardingService {
  final writes = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    expectSync(authenticated, isTrue);
    if (body != null) {
      writes.add(body);
      return {
        'membership': {'status': 'ACTIVE', 'role': 'FINANCE'}
      };
    }
    return {
      'items': [
        if (writes.isEmpty)
          {
            'businessId': 'finance-branch',
            'businessName': 'فرع النجف',
            'displayName': 'المحاسب',
            'requestId': 'finance-invite',
            'role': 'FINANCE',
            'status': 'PENDING',
            'version': 4,
            'grant': {
              'roleNameAr': 'موظف مالي',
              'permissions': ['wallet.balance.read'],
            },
          },
      ],
    };
  }
}

void main() {
  testWidgets('owner sets up from the shared roster then unlocks with PIN',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(540, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = OwnerSetupApi()..operational = true;
    await home.open(tester, api);
    await tester.tap(find.text('مالك الاختبار'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(api.steps, isEmpty);
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '۰١٢۳٤۵');
    await tester.tap(find.text('تحقق ومتابعة'));
    await tester.pumpAndSettle();
    expect(find.text('مالك الفرع · النجف'), findsOneWidget);
    expect(find.text('قبول التعيين'), findsNothing);
    await tester.enterText(find.byType(TextField).at(0), '٠۴٥۶٧٨');
    await tester.enterText(find.byType(TextField).at(1), '045678');
    await tester.tap(find.text('حفظ PIN'));
    await tester.pumpAndSettle();
    expect(api.steps, ['send', 'verify', 'setup']);
    await tester.tap(find.text('مالك الاختبار'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '045678');
    await tester.tap(find.text('فتح المهام'));
    await tester.pumpAndSettle();
    expect(api.steps, ['send', 'verify', 'setup', 'unlock']);
    expect(find.byType(OrdersPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets('forgot PIN uses the scoped recovery flow without personal login',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(540, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = OwnerSetupApi()..ready = true;
    await home.open(tester, api);
    await tester.tap(find.text('مالك الاختبار'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('نسيت PIN'));
    await tester.pumpAndSettle();
    expect(find.text('استعادة PIN'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(api.steps, isEmpty);
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '012345');
    await tester.tap(find.text('تحقق ومتابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '045678');
    await tester.enterText(find.byType(TextField).at(1), '045678');
    await tester.tap(find.text('حفظ PIN'));
    await tester.pumpAndSettle();
    expect(find.text('مالك الاختبار'), findsOneWidget);
    expect(api.steps, ['send', 'verify', 'setup']);
    await tester.pumpWidget(const SizedBox());
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets(
      'existing device roster completes scoped activation and initial PIN',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(540, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = ActivationApi();
    await home.open(tester, api);
    expect(api.steps, isEmpty);
    await tester.tap(find.text('علي'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(api.steps, isEmpty);
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '۰١٢۳٤۵');
    await tester.tap(find.text('تحقق ومتابعة'));
    await tester.pumpAndSettle();
    expect(find.text('مطعم الاختبار · النجف'), findsOneWidget);
    expect(find.text('عرض الطلبات'), findsOneWidget);
    expect(api.steps, ['staff_activation_start', 'staff_activation_verify']);
    await tester.tap(find.text('قبول التعيين'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '٠۴٥۶٧٨٩');
    await tester.enterText(find.byType(TextField).at(1), '045678');
    await tester.tap(find.text('حفظ PIN'));
    await tester.pumpAndSettle();
    expect(api.steps.last, 'staff_activation_accept');
    await tester.enterText(find.byType(TextField).at(0), '٠۴٥۶٧٨');
    await tester.tap(find.text('حفظ PIN'));
    await tester.pumpAndSettle();
    expect(find.text('جاهز لفتح المهام'), findsOneWidget);
    expect(api.steps.last, 'staff_activation_pin');
    await tester.pumpWidget(const SizedBox());
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));

  testWidgets('personal administration accepts finance assignment without PIN',
      (tester) async {
    final api = FinanceInvitationApi();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
          home: EmployeeHomeScreen(
        invitationOnly: true,
        service: api,
      )),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('قبول'));
    await tester.pumpAndSettle();
    expect(find.text('عرض رصيد المحفظة'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(api.writes, isEmpty);
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    expect(api.writes.single, {
      'action': 'accept',
      'businessId': 'finance-branch',
      'requestId': 'finance-invite',
      'baseVersion': 4,
    });
    await tester.pumpWidget(const SizedBox());
  });
}
