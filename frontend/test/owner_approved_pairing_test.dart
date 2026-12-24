import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:whizz_merchants/providers/branch_device_provider.dart';
import 'package:whizz_merchants/screens/owner_approved_pairing.dart';
import 'package:whizz_merchants/screens/kitchen_screens_screen.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class PairingFixture extends PersonOnboardingService {
  final operations = <String>[];
  Duration? retryAfter;
  Completer<Map<String, dynamic>>? pendingStatus;
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    expectSync(authenticated, isFalse);
    final operation = path.split('/').last;
    operations.add(operation);
    bodies.add(body!);
    if (operation == 'status' && pendingStatus != null) {
      return pendingStatus!.future;
    }
    if (operation == 'status' && retryAfter != null) {
      final delay = retryAfter;
      retryAfter = null;
      throw DevicePairingFailure('PAIRING_RATE_LIMIT', delay);
    }
    return switch (operation) {
      'create' => {
          'requestId': 'fixture-request',
          'requestSecret': 'fixture-secret',
          'manual': '012345',
          'qr': 'fixture-qr',
          'expiresAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
          'state': 'PENDING',
        },
      'status' => {
          'state': 'APPROVED_AWAITING_DEVICE',
          'approvalVersion': 2,
          'businessName': 'مطعم الاختبار',
          'branchName': 'فرع النجف',
          'name': 'جهاز الكاشير',
        },
      'claim' => {
          'device': {'deviceId': 'fixture-device'},
          'deviceToken': 'fixture-device-token',
          'businessId': 'test-branch',
        },
      'cancel' => {'state': 'CANCELLED'},
      _ => throw StateError('Unexpected request'),
    };
  }
}

class OwnerFixture extends PersonOnboardingService {
  String approvalStatus = 'APPROVED_AWAITING_DEVICE';
  bool requireOwnerOtp = false;
  final requests = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    expect(authenticated, isTrue);
    expect(path, 'branch-devices');
    requests.add(body!);
    if (requireOwnerOtp) {
      switch (body['action']) {
        case 'approve_pairing_v2':
          throw const DevicePairingFailure('RECENT_SIGN_IN_REQUIRED', null);
        case 'pairing_phone_start':
          return {'session': 'challenge', 'maskedPhone': '+******1234'};
        case 'pairing_phone_confirm':
          if (body['code'] == '123456') {
            return {'state': 'APPROVED_AWAITING_DEVICE'};
          }
          return {'session': 'retry-challenge'};
      }
    }
    return body['action'] == 'review_pairing_v2'
        ? {
            'requestId': 'fixture',
            'review': 'proof',
            'version': 1,
            'manual': '012345',
            'platform': 'android',
            'branchName': 'فرع النجف',
            'businessName': 'مطعم الاختبار'
          }
        : {
            'state': body['action'] == 'pairing_approval_status_v2'
                ? approvalStatus
                : 'APPROVED_AWAITING_DEVICE',
          };
  }
}

class PairingCameraFixture extends MobileScannerPlatform {
  final frames = StreamController<BarcodeCapture?>.broadcast(sync: true);
  final torch = StreamController<TorchState>.broadcast(sync: true);
  var torchEnabled = false;
  var disposals = 0;

  @override
  Stream<BarcodeCapture?> get barcodesStream => frames.stream;
  @override
  Stream<TorchState> get torchStateStream => torch.stream;
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async =>
      const MobileScannerViewAttributes(
        cameraDirection: CameraFacing.back,
        currentTorchMode: TorchState.off,
        size: Size(1280, 720),
      );

  @override
  Widget buildCameraView() => const SizedBox(width: 1280, height: 720);
  @override
  Future<void> updateScanWindow(Rect? window) async {}
  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    disposals++;
  }

  @override
  Future<void> toggleTorch() async {
    torchEnabled = !torchEnabled;
    torch.add(torchEnabled ? TorchState.on : TorchState.off);
  }
}

class KitchenPairingFixture extends PersonOnboardingService {
  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    expect(path, 'kitchen-screens');
    expect(authenticated, true);
    requests.add(body!);
    return switch (body['action']) {
      'list' => {'businessName': 'فرع المناذرة', 'screens': []},
      'review' => {'businessName': 'فرع المناذرة', 'expiresAt': 9999999999},
      'approve' => {
          'screen': {'name': body['name']}
        },
      _ => throw StateError('Unexpected KDS request'),
    };
  }
}

void main() {
  testWidgets('kitchen QR is reviewed once and requires owner confirmation',
      (tester) async {
    final previous = MobileScannerPlatform.instance;
    final camera = PairingCameraFixture();
    final service = KitchenPairingFixture();
    MobileScannerPlatform.instance = camera;
    addTearDown(() async {
      MobileScannerPlatform.instance = previous;
      await camera.frames.close();
      await camera.torch.close();
    });
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: KitchenScreensScreen(businessId: 'branch', service: service),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ربط شاشة مطبخ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مسح رمز QR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    await tester.pump();
    final reference = 'wizz-kds-v1:s:${'b' * 43}';
    final capture = BarcodeCapture(barcodes: [Barcode(rawValue: reference)]);
    camera.frames.add(capture);
    camera.frames.add(capture);
    await tester.pump();
    expect(find.text('تمت قراءة الرمز بنجاح'), findsOneWidget);
    expect(service.requests.map((body) => body['action']), ['list', 'review']);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('فرع المناذرة'), findsOneWidget);
    expect(find.text('عرض فقط'), findsOneWidget);
    await tester.tap(find.text('مطبخ تفاعلي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد ربط الشاشة بالفرع'));
    await tester.pumpAndSettle();
    expect(service.requests.map((body) => body['action']),
        ['list', 'review', 'approve', 'list']);
    expect(service.requests[2]['qrReference'], reference);
    expect(service.requests[2]['mode'], 'interactive');
    expect(service.requests[2]['businessId'], 'branch');
    expect(camera.disposals, greaterThan(0));
  });

  testWidgets('kitchen manual review normalizes Arabic and Persian digits',
      (tester) async {
    final service = KitchenPairingFixture();
    await tester.pumpWidget(MaterialApp(
      home: KitchenScreensScreen(businessId: 'branch', service: service),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ربط شاشة مطبخ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إدخال الرمز يدويًا'));
    await tester.pumpAndSettle();
    final review = find.widgetWithText(FilledButton, 'مراجعة طلب الربط');
    expect(tester.widget<FilledButton>(review).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '٠۷۰٠١2٣۴');
    await tester.pump();
    expect(tester.widget<FilledButton>(review).onPressed, isNotNull);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(service.requests[1]['pairingCode'], '07001234');
    expect(service.requests.map((body) => body['action']), ['list', 'review']);
    expect(find.text('تأكيد ربط الشاشة بالفرع'), findsOneWidget);
  });

  for (final (size, direction) in [
    (const Size(390, 844), TextDirection.rtl),
    (const Size(1024, 768), TextDirection.ltr),
    (const Size(740, 360), TextDirection.rtl),
  ]) {
    testWidgets(
        'camera fills $size in $direction and manual entry returns to the field',
        (tester) async {
      final previous = MobileScannerPlatform.instance;
      final camera = PairingCameraFixture();
      MobileScannerPlatform.instance = camera;
      addTearDown(() async {
        MobileScannerPlatform.instance = previous;
        await camera.frames.close();
        await camera.torch.close();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: OwnerPairingApprovalScreen(
              businessId: 'branch', service: OwnerFixture()),
        ),
      ));
      await tester.tap(find.text('مسح رمز QR'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 380));
      await tester.pump();
      final preview = find.byType(MobileScanner);
      expect(tester.getSize(preview), size);
      final window = tester.widget<MobileScanner>(preview).scanWindow!;
      expect(window.width, window.height);
      final header =
          tester.getRect(find.byKey(const ValueKey('pairing-scanner-header')));
      final controls = tester
          .getRect(find.byKey(const ValueKey('pairing-scanner-controls')));
      expect(window.center.dx, size.width / 2);
      expect(window.top, greaterThan(header.bottom));
      expect(window.bottom, lessThan(controls.top));
      expect(window.center.dy, closeTo((header.bottom + controls.top) / 2, 16));
      expect(tester.widget<MobileScanner>(preview).fit, BoxFit.cover);
      await tester.tap(find.byTooltip('تشغيل الفلاش'));
      await tester.pump();
      expect(find.byTooltip('إطفاء الفلاش'), findsOneWidget);
      await tester.tap(find.text('إدخال الرمز يدويًا'));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue);
      expect(camera.disposals, greaterThan(0));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'camera accepts one QR and opens review after server confirmation',
      (tester) async {
    final previous = MobileScannerPlatform.instance;
    final camera = PairingCameraFixture();
    final service = OwnerFixture();
    MobileScannerPlatform.instance = camera;
    addTearDown(() async {
      MobileScannerPlatform.instance = previous;
      await camera.frames.close();
      await camera.torch.close();
    });
    await tester.pumpWidget(MaterialApp(
      home: OwnerPairingApprovalScreen(businessId: 'branch', service: service),
    ));
    await tester.tap(find.text('مسح رمز QR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    await tester.pump();
    final capture = BarcodeCapture(
        barcodes: [Barcode(rawValue: 'wizz-pair-v2.${'a' * 43}')]);
    camera.frames.add(capture);
    camera.frames.add(capture);
    await tester.pump();
    expect(service.requests, hasLength(1));
    expect(service.requests.single['method'], 'QR');
    expect(find.text('تمت قراءة الرمز بنجاح'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('فرع النجف'), findsOneWidget);
    expect(camera.disposals, greaterThan(0));
  });

  testWidgets('pairing status waits for Retry-After before its next request',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final service = PairingFixture()..retryAfter = const Duration(seconds: 30);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: SharedPairingRequestScreen(service: service)),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(service.operations, ['create', 'status']);
    await tester.pump(const Duration(seconds: 29));
    expect(service.operations, ['create', 'status']);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(service.operations, ['create', 'status', 'status']);
    expect(find.text('فرع النجف'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'pairing pauses in background and resumes without overlapping status requests',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final response = Completer<Map<String, dynamic>>();
    final service = PairingFixture()..pendingStatus = response;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: SharedPairingRequestScreen(service: service)),
    ));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(service.operations, ['create']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(service.operations, ['create', 'status']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 15));
    expect(service.operations, ['create', 'status']);
    service.pendingStatus = null;
    response.complete({'state': 'PENDING'});
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(service.operations, ['create', 'status', 'status']);
    expect(find.text('فرع النجف'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('only the first valid QR frame can open owner review', () {
    final gate = PairingScanGate();
    final qr = 'wizz-pair-v2.${'a' * 43}';
    expect(
        gate.firstValid([null, 'https://invalid.example', '123456']), isNull);
    expect(gate.firstValid([null, qr, qr]), qr);
    expect(gate.firstValid([qr]), isNull);
    expect(gate.firstValid(['wizz-pair-v2.${'b' * 43}']), isNull);
  });

  testWidgets('tablet RTL shows pairing code and both confirmation actions',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: SharedPairingRequestScreen(service: PairingFixture()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('012 345'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('تأكيد اعتماد هذا الجهاز'), findsOneWidget);
    expect(find.text('هذا ليس فرعي'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('expired pairing stays readable on phone and tablet',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 568));
    FlutterSecureStorage.setMockInitialValues({});
    final service = PairingFixture()
      ..pendingStatus =
          (Completer<Map<String, dynamic>>()..complete({'state': 'EXPIRED'}));
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: SharedPairingRequestScreen(service: service),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    final status = find.text('انتهت صلاحية الرمز.');
    final action = find.widgetWithText(FilledButton, 'إنشاء رمز جديد');
    expect(tester.widget<Text>(status).style?.fontSize, 17);
    expect(action.hitTestable(), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(1032, 1376));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(status).style?.fontSize, 22);
    expect(tester.getSize(action).width, lessThanOrEqualTo(440));
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(service.operations, ['create', 'status', 'create']);
    expect(find.text('012 345'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pending pairing can keep waiting or explicitly cancel',
      (tester) async {
    final service = PairingFixture();
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: SharedPairingRequestScreen(service: service)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء طلب الربط'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('متابعة الانتظار'));
    await tester.pumpAndSettle();
    expect(service.operations, ['create']);
    await tester.tap(find.text('إلغاء طلب الربط'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء الطلب'));
    await tester.pumpAndSettle();
    expect(service.operations, ['create', 'cancel']);
    expect(find.text('بدء طلب الربط'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> show(WidgetTester tester, PairingFixture service) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: SharedPairingRequestScreen(service: service)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('012 345'), findsOneWidget);
    expect(service.operations, ['create']);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('مطعم الاختبار'), findsOneWidget);
    expect(find.text('فرع النجف'), findsOneWidget);
    expect(find.text('جهاز الكاشير'), findsOneWidget);
    expect(service.operations, ['create', 'status']);
  }

  testWidgets(
      'only explicit branch confirmation requests the device credential',
      (tester) async {
    final service = PairingFixture();
    await show(tester, service);
    expect(
        await const FlutterSecureStorage().read(key: BranchDeviceNotifier.key),
        isNull);
    await tester.tap(find.text('تأكيد اعتماد هذا الجهاز'));
    await tester.pumpAndSettle();
    expect(service.operations.last, 'claim');
    expect(service.bodies.last, containsPair('confirmed', true));
    expect(service.bodies.last, containsPair('approvalVersion', 2));
    expect(
        await const FlutterSecureStorage().read(key: BranchDeviceNotifier.key),
        contains('fixture-device'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'wrong branch cancels the request and does not issue a credential',
      (tester) async {
    final service = PairingFixture();
    await show(tester, service);
    await tester.tap(find.text('هذا ليس فرعي'));
    await tester.pumpAndSettle();
    expect(service.operations, ['create', 'status', 'cancel']);
    expect(find.text('بدء طلب الربط'), findsOneWidget);
    expect(
        await const FlutterSecureStorage().read(key: BranchDeviceNotifier.key),
        isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'owner review with mixed digits requires a separate explicit approval',
      (tester) async {
    final service = OwnerFixture();
    await tester.pumpWidget(MaterialApp(
        home: OwnerPairingApprovalScreen(
      businessId: 'branch-a',
      service: service,
    )));
    await tester.enterText(find.byType(TextField), '٠۱٢ 3٤۵');
    await tester.pumpAndSettle();
    await tester.tap(find.text('مراجعة طلب الربط'));
    await tester.pumpAndSettle();
    expect(service.requests.single, containsPair('value', '012345'));
    expect(find.textContaining('فرع النجف'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Cashier');
    await tester.tap(find.text('اعتماد الجهاز'));
    await tester.pumpAndSettle();
    expect(service.requests.last, containsPair('confirmed', true));
    expect(service.requests.last, containsPair('businessId', 'branch-a'));
    expect(find.text('بانتظار تأكيد جهاز التشغيل'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(service.requests.last,
        containsPair('action', 'pairing_approval_status_v2'));
    service.approvalStatus = 'ACTIVATED';
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('تم اعتماد الجهاز'), findsOneWidget);
    expect(find.text('العودة إلى أجهزة الفرع'), findsOneWidget);
    final requestCount = service.requests.length;
    await tester.pump(const Duration(seconds: 6));
    expect(service.requests.length, requestCount);
  });
  testWidgets('owner confirms OTP in a bottom sheet and can retry',
      (tester) async {
    final service = OwnerFixture()..requireOwnerOtp = true;
    await tester.pumpWidget(MaterialApp(
        home: OwnerPairingApprovalScreen(
            businessId: 'branch-a', service: service)));
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pumpAndSettle();
    await tester.tap(find.text('مراجعة طلب الربط'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اعتماد الجهاز'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('رجوع'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.text('اعتماد الجهاز'));
    await tester.pumpAndSettle();
    expect(service.requests.where((r) => r['action'] == 'pairing_phone_start'),
        hasLength(1));
    final sheet = find.byType(BottomSheet);
    final input = find.descendant(of: sheet, matching: find.byType(TextField));
    final confirm = find.widgetWithText(FilledButton, 'تأكيد الموافقة');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(input, '111111');
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('رمز التحقق غير صالح.'), findsOneWidget);
    await tester.enterText(input, '١۲٣٤۵٦');
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(service.requests.last, containsPair('session', 'retry-challenge'));
    expect(service.requests.last, containsPair('code', '123456'));
    expect(sheet, findsNothing);
    expect(find.text('بانتظار تأكيد جهاز التشغيل'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('an older response cannot restore an approval after forget', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    final notifier = BranchDeviceNotifier();
    final revision = notifier.approvalRevision;
    await notifier.forget();
    await expectLater(
        notifier.activate({'businessId': 'older'}, expectedRevision: revision),
        throwsStateError);
    expect(
        await const FlutterSecureStorage().read(key: BranchDeviceNotifier.key),
        isNull);
    notifier.dispose();
  });
  testWidgets('eight digits pasted into the new owner flow are rejected intact',
      (tester) async {
    final service = OwnerFixture();
    await tester.pumpWidget(MaterialApp(
        home: OwnerPairingApprovalScreen(
      businessId: 'branch-a',
      service: service,
    )));
    final input = find.byType(TextField);
    final reviewButton =
        find.widgetWithText(OutlinedButton, 'مراجعة طلب الربط');
    expect(tester.widget<OutlinedButton>(reviewButton).onPressed, isNull);
    await tester.enterText(input, '٠١٢٣٤٥٦٧');
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(reviewButton).onPressed, isNull);
    expect(service.requests, isEmpty);
    await tester.enterText(input, '٠۱۲ ٣4۵');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '012345');
    expect(tester.widget<OutlinedButton>(reviewButton).onPressed, isNotNull);
    await tester.enterText(input, '01234');
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(reviewButton).onPressed, isNull);
    await tester.enterText(input, '012345');
    await tester.pumpAndSettle();
    await tester.tap(reviewButton);
    await tester.pumpAndSettle();
    expect(service.requests.single, containsPair('value', '012345'));
    expect(service.requests.single, containsPair('method', 'MANUAL'));
  });

  testWidgets(
      'reopening pending setup restores the same request before polling',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = PairingFixture();
    final second = PairingFixture();
    Future<void> mount(PairingFixture service) =>
        tester.pumpWidget(ProviderScope(
          child:
              MaterialApp(home: SharedPairingRequestScreen(service: service)),
        ));
    await mount(first);
    await tester.pumpAndSettle();
    expect(first.operations, ['create']);
    await tester.pumpWidget(const SizedBox.shrink());
    await mount(second);
    await tester.pumpAndSettle();
    expect(find.text('012 345'), findsOneWidget);
    expect(second.operations, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(second.operations, ['status']);
    expect(second.bodies.single, containsPair('requestId', 'fixture-request'));
    expect(find.text('فرع النجف'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
