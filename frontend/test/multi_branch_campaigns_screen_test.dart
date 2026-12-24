import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:whizz_merchants/screens/multi_branch_campaigns_screen.dart';
import 'package:whizz_merchants/services/api_service.dart';

typedef Data = Map<String, dynamic>;

class RecordingFilePicker extends FilePickerPlatform {
  String? csv;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    csv = utf8.decode(bytes!);
    return '/local-test/budget.csv';
  }
}

class CampaignApi extends ApiService {
  CampaignApi(this.campaign);

  final Data campaign;
  final requests = <Data>[];
  final movementCursors = <String?>[];

  @override
  Future<List<Data>> getUserBusinesses() async => [
        {'businessId': 'k', 'name': 'الكرادة', 'status': 'approved'},
        {'businessId': 'm', 'name': 'المنصور', 'status': 'approved'},
      ];

  @override
  Future<List<Data>> listMultiBranchCampaigns(String businessId) async =>
      [campaign];

  @override
  Future<List<Data>> listCampaignPublishedItems(
          String businessId, String branchId) async =>
      [];

  @override
  Future<void> writeMultiBranchCampaign(String businessId, Data request) async {
    expect(businessId, 'k');
    requests.add(request);
  }

  @override
  Future<Data> readCampaignBudgetMovements({
    required String businessId,
    required String campaignId,
    required String branchId,
    required String from,
    required String to,
    String? cursor,
  }) async {
    expect((businessId, campaignId, branchId), ('k', 'campaign-test', 'k'));
    movementCursors.add(cursor);
    final reversal = cursor == 'second-page';
    return {
      'items': [
        {
          'operation': reversal ? 'REVERSE' : 'RESERVE',
          'at': '${to}T09:10:00Z',
          'orderId': 'order-1',
          'merchantIqd': 1800,
          'platformIqd': 1200,
        },
      ],
      'nextCursor': reversal ? null : 'second-page',
    };
  }
}

const totals = <String, dynamic>{
  'cap': 90000,
  'unallocated': 0,
  'remainingIqd': 88200,
  'availableIqd': 52200,
};

const active = <String, dynamic>{
  'name': 'الكرادة',
  'businessId': 'k',
  'state': 'active',
  'funding': 'APPROVED',
  'merchantIqd': 54000,
  'platformIqd': 36000,
  'review': 'active-review',
  'endReview': 'closure-review',
  'canEnd': true,
  'availableDiscountIqd': 87000,
  'balance': {
    'merchant': <String, dynamic>{'allocatedIqd': 54000, 'availableIqd': 52200},
    'platform': <String, dynamic>{'allocatedIqd': 36000, 'availableIqd': 34800},
  },
};

const waiting = <String, dynamic>{
  'name': 'المنصور',
  'businessId': 'm',
  'state': 'inactive',
  'funding': 'WAITING_FOR_APPROVAL',
  'blocker': 'FUNDING_APPROVAL_REQUIRED',
  'merchantIqd': 36000,
  'platformIqd': 24000,
  'canEnd': true,
  'endReview': 'waiting-end-review',
};

Data campaign(List<Data> branches) => {
      'id': 'campaign-test',
      'title': 'حملة الفرعين',
      'activeBranches': 1,
      'availableDiscountIqd': 87000,
      'merchant': totals,
      'platform': <String, dynamic>{...totals, 'cap': 60000},
      'branches': branches,
    };

Future<void> showCampaign(
  WidgetTester tester,
  CampaignApi api, {
  required Size size,
  GlobalKey? boundary,
  double textScale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(
        fontFamily: 'Tajawal',
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0D2A4C))),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: RepaintBoundary(
      key: boundary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: MultiBranchCampaignsScreen(api: api, businessId: 'k'),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text(api.campaign['title'] as String));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('opens a versioned campaign with the fixed template value',
      (tester) async {
    final api = CampaignApi(campaign([]));
    await tester.pumpWidget(MaterialApp(
      home: MultiBranchCampaignsScreen(
        api: api,
        businessId: 'k',
        startDraft: true,
        centralTemplate: {
          'template': {
            'schemaVersion': 1,
            'templateId': 'test-percentage',
            'version': 3,
            'title': 'عرض مركزي',
            'benefitKind': 'percentage',
            'fields': {
              'value': {'mode': 'fixed', 'default': 15},
            },
          },
          'editor': {
            'defaults': {'value': 15},
          },
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('عرض مركزي'), findsOneWidget);
    final value = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'نسبة الخصم'));
    expect(value.controller!.text, '15');
    expect(tester.widget<TextField>(find.descendant(
      of: find.widgetWithText(TextFormField, "نسبة الخصم"),
      matching: find.byType(TextField),
    )).readOnly, isTrue);
    expect(api.requests, isEmpty);
  });


  testWidgets('uses the versioned per-unit template in the campaign editor',
      (tester) async {
    final api = CampaignApi(campaign([]));
    await tester.pumpWidget(MaterialApp(
      home: MultiBranchCampaignsScreen(
        api: api,
        businessId: 'k',
        startDraft: true,
        centralTemplate: {
          'template': {
            'schemaVersion': 1,
            'templateId': 'test-capped',
            'version': 3,
            'title': 'خصم مركزي للقطعة',
            'benefitKind': 'cappedUnit',
            'fields': {
              'repetitions': {'mode': 'fixed', 'default': 4},
              'discountCap': {'mode': 'bounded', 'min': 250, 'max': 5000},
            },
          },
          'editor': {
            'defaults': {'value': 1000, 'repetitions': 4, 'discountCap': 3000},
          },
        },
      ),
    ));
    await tester.pumpAndSettle();

    final units = find.widgetWithText(TextFormField, 'حد القطع لكل طلب');
    expect(tester.widget<TextFormField>(units).controller!.text, '4');
    expect(tester.widget<TextField>(find.descendant(
      of: units,
      matching: find.byType(TextField),
    )).readOnly, isTrue);
    final cap = find.widgetWithText(TextFormField, 'أقصى خصم للطلب');
    expect(tester.widget<TextFormField>(cap).controller!.text, '3000');
    expect(api.requests, isEmpty);
  });

  testWidgets('saves an edited campaign as a draft before publication',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = CampaignApi({
      ...campaign([active, waiting]),
      'type': 'percentage',
      'value': 15,
      'validTo': '2026-12-31T21:00:00.000Z',
      'canRevise': true,
      'revisionReview': 'current-review',
    });
    await showCampaign(tester, api, size: const Size(390, 844));
    await tester.tap(find.text('تعديل الشروط'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'اسم الحملة'), 'حملة محدّثة');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'نسبة الخصم (٪)'), '١٠');
    await tester.tap(find.text('حفظ مسودة'));
    await tester.pumpAndSettle();

    expect(api.requests.single['action'], 'SAVE_REVISION');
    expect(api.requests.single['review'], 'current-review');
    expect(api.requests.single['terms'], containsPair('value', 10));
    expect(find.text('حملة الفرعين'), findsOneWidget);
    expect(find.text('حملة محدّثة'), findsNothing);
  });

  testWidgets(
      'waits for each branch funding approval before showing revision publication',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final pendingMansour = {...waiting, 'fundingStep': 'WAITING_FOR_PLATFORM'};
    final funding = [active, pendingMansour];
    final api = CampaignApi({
      ...campaign([active, waiting]),
      'type': 'percentage',
      'value': 15,
      'validTo': '2026-12-31T21:00:00.000Z',
      'canRevise': true,
      'revisionReview': 'current-review',
      'pendingRevision': {
        'id': 'terms-v2',
        'terms': {
          'title': 'حملة الفرعين',
          'value': 10,
          'validTo': '2026-12-31T21:00:00.000Z'
        },
      },
      'revisionFunding': funding,
    });
    await showCampaign(tester, api, size: const Size(390, 844));
    expect(find.textContaining('المنصور ·'), findsOneWidget);
    expect(find.text('مراجعة النشر'), findsNothing);
    funding[1] = {...pendingMansour, 'funding': 'APPROVED'};
    final refresh = find.byIcon(Icons.refresh);
    await tester.tap(refresh.first);
    await tester.pumpAndSettle();
    final publish = find.text('مراجعة النشر');
    await tester.ensureVisible(publish);
    await tester.tap(publish);
    await tester.pumpAndSettle();
    expect(api.requests, isEmpty);
    await tester.tap(find.text('نشر الشروط'));
    await tester.pumpAndSettle();
    expect(api.requests.single, containsPair('pendingId', 'terms-v2'));
    expect(api.requests.single, containsPair('action', 'PUBLISH_REVISION'));
  });

  testWidgets('restores a saved campaign draft after closing the editor',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'secure_user_id': 'draft-owner'});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final api = CampaignApi(campaign([]));
    await showCampaign(tester, api, size: const Size(390, 844));

    final create = find.text('إنشاء حملة للفروع');
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    final editorScroll = find
        .descendant(
          of: find.byKey(const ValueKey('campaign-editor-steps')),
          matching: find.byType(Scrollable),
        )
        .first;
    final title = find.widgetWithText(TextFormField, 'اسم الحملة');
    await tester.enterText(title, 'مسودة الفرعين');
    const buyGetEnabled = bool.fromEnvironment('OFFERS_BUY_GET_ENABLED');
    final buyGet =
        find.widgetWithText(SwitchListTile, 'اشترِ اثنين والثالث مجانًا');
    final groups =
        find.widgetWithText(TextFormField, 'أقصى تكرار للعرض لكل طلب');
    final code = find.widgetWithText(TextField, 'كود خصم المطعم (مطلوب)');
    if (buyGetEnabled) {
      await tester.ensureVisible(buyGet);
      await tester.tap(buyGet);
      await tester.pumpAndSettle();
      await tester.enterText(groups, '٣');
      await tester.enterText(code, 'THIRD-FOR-TWO');
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(find.text('متابعة'), 120,
        scrollable: editorScroll);
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    final mansour = find.widgetWithText(CheckboxListTile, 'المنصور');
    await tester.ensureVisible(mansour);
    if (!tester.widget<CheckboxListTile>(mansour).value!) {
      await tester.tap(mansour);
      await tester.pumpAndSettle();
    }
    final cover = find.byKey(const ValueKey('campaign-cover-m'));
    await tester.scrollUntilVisible(cover, 100, scrollable: editorScroll);
    await tester.tap(cover);
    await tester.pumpAndSettle();
    expect(find.text('صورة عرض المنصور'), findsOneWidget);
    await tester.tap(find.text('إضافة صورة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تلقائي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ الصورة'));
    await tester.pumpAndSettle();
    final save = find.byTooltip('حفظ المدخلات على الجهاز');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextFormField>(title).controller!.text, 'مسودة الفرعين');
    if (buyGetEnabled) {
      expect(tester.widget<SwitchListTile>(buyGet).value, isTrue);
      expect(tester.widget<TextFormField>(groups).controller!.text, '٣');
      expect(tester.widget<TextField>(code).controller!.text, 'THIRD-FOR-TWO');
      expect(find.text('قيمة الخصم بالدينار'), findsNothing);
    }
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('متابعة'), 120,
        scrollable: editorScroll);
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'المنصور'))
            .value,
        isTrue);
    expect(find.descendant(of: cover, matching: find.text('تعديل صورة العرض')),
        findsOneWidget);
    expect(api.requests, isEmpty);
  });

  testWidgets('restores the capped unit terms from a branch campaign draft',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'secure_user_id': 'unit-draft-owner'});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final api = CampaignApi(campaign([]));
    await showCampaign(tester, api, size: const Size(390, 844));

    final create = find.text('إنشاء حملة للفروع');
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, 'خصم على كل قطعة');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    final units = find.widgetWithText(TextFormField, 'حد القطع لكل طلب');
    final cap = find.widgetWithText(TextFormField, 'أقصى خصم للطلب');
    await tester.enterText(units, '٢');
    await tester.enterText(cap, '١٥٠٠');
    await tester.pumpAndSettle();
    final save = find.byTooltip('حفظ المدخلات على الجهاز');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(tester.widget<TextFormField>(units).controller!.text, '٢');
    expect(tester.widget<TextFormField>(cap).controller!.text, '١٥٠٠');
    expect(
        find.widgetWithText(SwitchListTile, 'خصم بنسبة مئوية'), findsNothing);
    expect(api.requests, isEmpty);
  });

  testWidgets('shows the funding stop next to the affected branch',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final stopped = <String, dynamic>{
      ...active,
      'blocker': 'BUDGET_EXHAUSTED',
      'availabilityReason': 'PLATFORM_SHARE_EXHAUSTED',
      'availableDiscountIqd': 0,
    };
    await showCampaign(tester, CampaignApi(campaign([stopped, waiting])),
        size: const Size(390, 844));
    expect(find.text('متوقف حاليًا'), findsOneWidget);
    expect(find.text('توقّف الخصم في الكرادة لنفاد حصة وزز.'), findsOneWidget);
    expect(find.text('المنصور'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow screens preserve explicit branch selection and resize',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final available = <String, dynamic>{
      ...active,
      'state': 'inactive',
      'review': 'ready-review',
    };
    final api = CampaignApi(campaign([available, waiting]));
    await showCampaign(tester, api, size: const Size(390, 844));
    expect(find.byType(Table), findsNothing);
    final review = find.text('مراجعة النشر').hitTestable();
    await tester.dragUntilVisible(
        review, find.byType(ListView), const Offset(0, -200));
    await tester.tap(review);
    await tester.pumpAndSettle();
    final checkboxes = tester
        .widgetList<CheckboxListTile>(
          find.byType(CheckboxListTile),
        )
        .toList();
    expect(checkboxes, hasLength(2));
    expect(checkboxes.first.value, isFalse);
    expect(checkboxes.last.onChanged, isNull);
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('نشر الفروع المحددة (1) فقط'));
    await tester.pumpAndSettle();
    expect(api.requests.single['partialConfirmed'], isTrue);
    expect(api.requests.single['branches'], [
      {'businessId': 'k', 'review': 'ready-review'},
    ]);
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone with larger text keeps end confirmation available',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = CampaignApi(campaign([active, waiting]));
    await showCampaign(tester, api,
        size: const Size(320, 720), textScale: 1.45);
    await tester.tap(find.byTooltip('إجراءات الحملة'));
    await tester.pumpAndSettle();
    final end = find.text('إنهاء الحملة بالكامل').hitTestable();
    await tester.tap(end);
    await tester.pumpAndSettle();
    expect(find.text('تأكيد الإنهاء'), findsOneWidget);
    await tester.tap(find.text('تأكيد الإنهاء'));
    await tester.pumpAndSettle();
    expect(api.requests.single['action'], 'END_ALL');
    expect(api.requests.single['branches'], hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'shows branch budget movements and exports all pages of the period',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = CampaignApi(campaign([active, waiting]));
    await showCampaign(tester, api, size: const Size(390, 900));
    await tester.tap(find.text('الكرادة'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('حركات الميزانية'));
    await tester.tap(find.text('حركات الميزانية'));
    await tester.pumpAndSettle();
    expect(find.text('حجز المخصص'), findsOneWidget);
    expect(find.textContaining('الطلب order-1'), findsOneWidget);
    final previousPicker = FilePickerPlatform.instance;
    final picker = RecordingFilePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    await tester.tap(find.text('تصدير حركات الفترة CSV'));
    await tester.pumpAndSettle();
    expect(picker.csv, contains('تاريخ الحركة (بغداد)'));
    expect(picker.csv, contains('"حجز المخصص","order-1"'));
    expect(picker.csv, contains('"عكس التمويل","order-1"'));
    expect(api.movementCursors, [null, null, 'second-page']);
    expect(find.text('عكس التمويل'), findsNothing);
    await tester.tap(find.text('تحميل المزيد'));
    await tester.pumpAndSettle();
    expect(find.text('حجز المخصص'), findsOneWidget);
    expect(find.text('عكس التمويل'), findsOneWidget);
    expect(find.text('تحميل المزيد'), findsNothing);
  });

  for (final width in [320.0, 390.0, 820.0, 1280.0]) {
    testWidgets('supports branch details and budget tabs at $width',
        (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = CampaignApi(campaign([active, waiting]));
      await showCampaign(tester, api, size: Size(width, 900), textScale: 1.25);
      expect(find.text('الكرادة'), findsOneWidget);
      if (width >= 820) {
        expect(find.byType(Table), findsOneWidget);
        await tester.tap(find.text('التفاصيل').first);
      } else {
        expect(find.byType(Table), findsNothing);
        await tester.tap(find.text('الكرادة'));
      }
      await tester.pumpAndSettle();
      expect(find.text('عرض اتفاقية المساهمة'), findsOneWidget);
      expect(api.requests, isEmpty);
      Navigator.of(tester.element(find.text('عرض اتفاقية المساهمة'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('الميزانية'));
      await tester.pumpAndSettle();
      expect(find.textContaining('رصيد الممول المتبقي'), findsNWidgets(2));
      expect(find.text('الكرادة'), findsNothing);
      await tester.ensureVisible(find.text('السجل'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('السجل'));
      await tester.pumpAndSettle();
      expect(find.text('لا توجد أحداث مؤكدة للعرض.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  const evidenceDir = String.fromEnvironment('WIZZ_MULTI_BRANCH_EVIDENCE_DIR');
  if (evidenceDir.isNotEmpty) {
    for (final (label, size) in [
      ('phone', const Size(390, 844)),
      ('tablet', const Size(820, 1180)),
      ('wide', const Size(1280, 900)),
    ]) {
      testWidgets('captures the campaign returned by local services on $label',
          (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final response = jsonDecode(
          File('$evidenceDir/campaign-fixture.json').readAsStringSync(),
        ) as Data;
        await tester.runAsync(() async {
          await (FontLoader('Tajawal')
                ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'))
                ..addFont(rootBundle.load('assets/fonts/Tajawal-Bold.ttf')))
              .load();
          const icons = String.fromEnvironment('WIZZ_MATERIAL_ICONS_PATH');
          if (icons.isNotEmpty) {
            await (FontLoader('MaterialIcons')
                  ..addFont(Future.value(
                      ByteData.sublistView(File(icons).readAsBytesSync()))))
                .load();
          }
        });
        final boundary = GlobalKey();
        final api = CampaignApi((response['campaigns'] as List).single as Data);
        await showCampaign(tester, api, size: size, boundary: boundary);
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final raster = boundary.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          final image = await raster.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$evidenceDir/campaign-$label.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }
}
