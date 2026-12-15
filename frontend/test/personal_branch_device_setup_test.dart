import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/providers/branch_device_provider.dart';
import 'package:whizz_merchants/screens/branch_device_setup_screen.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class PersonalDeviceApi extends PersonOnboardingService {
  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    if (body == null) return {'devices': []};
    requests.add(Map.of(body));
    return switch (body['action']) {
      'pairing_phone_info' => {'maskedPhone': '+****1234'},
      'pairing_phone_start' => {'session': 'otp'},
      'pairing_phone_confirm' => {
          'businessId': 'branch',
          'deviceToken': 'test-device-token',
          'personalOwnerSubject': 'owner',
        },
      _ => throw StateError('Unexpected request'),
    };
  }
}

class BranchDeviceHistoryApi extends PersonOnboardingService {
  bool revoked = false;

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    if (body == null) {
      return {
        'devices': [
          {
            'deviceId': 'counter',
            'version': 1,
            'name': 'جهاز الكاشير الحالي',
            'status': revoked ? 'REVOKED' : 'ACTIVE',
          },
          {'name': 'جهاز قديم', 'status': 'REVOKED'},
        ],
      };
    }
    expect(body['action'], 'revoke_device');
    expect(body['deviceId'], 'counter');
    revoked = true;
    return {'success': true};
  }
}

void main() {
  testWidgets('owner sees active devices and revoked devices in separate lists',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = BranchDeviceHistoryApi();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: BranchDeviceSetupScreen(
            businessId: 'branch', owner: true, service: api),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('جهاز الكاشير الحالي'), findsOneWidget);
    expect(find.text('جهاز قديم'), findsNothing);
    await tester.tap(find.text('إلغاء الاعتماد'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'إلغاء الاعتماد'));
    await tester.pumpAndSettle();
    expect(find.text('جهاز الكاشير الحالي'), findsNothing);
    expect(find.text('لا توجد أجهزة معتمدة لهذا الفرع'), findsOneWidget);
    await tester.tap(find.text('سجل الأجهزة (2)'));
    await tester.pumpAndSettle();
    expect(find.text('جهاز قديم'), findsOneWidget);
    expect(find.text('جهاز الكاشير الحالي'), findsOneWidget);
    expect(find.text('إلغاء الاعتماد'), findsNothing);
  });

  testWidgets(
      'owner binds this phone through OTP without a shared pairing code',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final api = PersonalDeviceApi();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: BranchDeviceSetupScreen(
          businessId: 'branch',
          owner: true,
          service: api,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اعتماد هذا الهاتف للتشغيل'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'رمز التحقق المرسل لهاتف المالك'),
      '123456',
    );
    await tester.tap(find.text('تحقق واعتمد الهاتف'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.requests.last['purpose'], 'PERSONAL_DEVICE');
    expect(api.requests.last['code'], '123456');
    expect(api.requests.where((body) => body['action'] == 'claim_pairing'),
        isEmpty);
    expect(
        container
            .read(branchDeviceProvider)
            .valueOrNull?['personalOwnerSubject'],
        'owner');
    expect(find.text('فتح وضع التشغيل على هذا الهاتف'), findsOneWidget);
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));
}
