import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/merchant_branch_draft_screen.dart';
import 'package:whizz_merchants/services/onboarding_config_service.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class _Config extends OnboardingConfigService {
  _Config({this.certificateRequired = false});

  final bool certificateRequired;

  @override
  Future<OnboardingConfig> load({String? regionId}) async =>
      OnboardingConfig.fromJson({
        'configVersion': 'v1',
        'version': 1,
        'termsVersion': 'terms-1',
        'termsTextAr': 'شروط النشاط للتجربة',
        'types': [
          {
            'id': 'restaurant',
            'labelAr': 'مطعم',
            'labelEn': 'Restaurant',
            'model': 'FOOD',
            'fields': [
              {
                'id': 'registrationCertificateAssetId',
                'required': certificateRequired,
              },
            ],
          },
        ],
      });
}

class _DraftService extends PersonOnboardingService {
  _DraftService({
    this.terms = 'اتفاقية الشراكة للتجربة',
    this.requiresUpdate = false,
    this.submitFailure,
  });

  final BranchDraftFailure? submitFailure;
  final String terms;
  final bool requiresUpdate;
  Map<String, dynamic>? rebased;
  Map<String, dynamic>? saved;
  Map<String, dynamic>? submitted;

  @override
  Future<Map<String, dynamic>> call(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) async {
    if (path == 'branch-drafts' && body != null) {
      saved = body;
      return {
        'draft': {
          ...body,
          'draftId': 'draft',
          'version': 2,
          'reviewStatus': 'DRAFT'
        },
      };
    }
    if (path == 'branch-drafts') return {'items': []};
    if (path.startsWith('branch-drafts/config')) {
      return {
        'partnershipReady': true,
        'updateAvailable': requiresUpdate && rebased == null,
        'currentConfigVersion': 'settings-2',
        'agreementVersion': rebased == null ? 'agreement-1' : 'agreement-2',
        'agreementTextAr': terms,
      };
    }
    if (path == 'branch-drafts/rebase') {
      rebased = body;
      return {
        'draft': {
          ...saved!,
          'draftId': 'draft',
          'version': 3,
          'reviewStatus': 'DRAFT',
        },
      };
    }
    if (path == 'branch-drafts/submit') {
      submitted = body;
      if (submitFailure case final failure?) throw failure;
      return {};
    }
    return {
      'items': [
        {'id': 'iq', 'level': 0, 'labelAr': 'العراق'},
        {'id': 'najaf', 'level': 1, 'parentId': 'iq', 'labelAr': 'النجف'},
        {
          'id': 'district',
          'level': 2,
          'parentId': 'najaf',
          'labelAr': 'المناذرة'
        },
        {'id': 'town', 'level': 3, 'parentId': 'district', 'labelAr': 'المركز'},
      ],
    };
  }
}

Map<String, dynamic> _readyDraft() => {
      'draftId': 'draft',
      'version': 1,
      'reviewStatus': 'DRAFT',
      'name': 'فرع الاختبار',
      'businessTypeId': 'restaurant',
      'regionPath': ['iq', 'najaf', 'district', 'town'],
      'address': 'شارع تجريبي',
      'latitude': 31.9,
      'longitude': 44.5,
      'openingHours': List.generate(
          7,
          (day) => {
                'day': day,
                'closed': day != 0,
                'periods': day == 0
                    ? [
                        {'open': '09:00', 'close': '23:00'}
                      ]
                    : [],
              }),
    };

void main() {
  Future<void> open(
    WidgetTester tester,
    _DraftService service, {
    Map<String, dynamic>? draft,
    bool certificateRequired = false,
  }) async {
    tester.view.physicalSize = const Size(390, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final config = _Config(certificateRequired: certificateRequired);
    addTearDown(config.close);
    await tester.pumpWidget(MaterialApp(
      home: MerchantBranchDraftScreen(
        draft: draft,
        service: service,
        configService: config,
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('keyboard follows the active field and closes on tap or drag',
      (tester) async {
    await open(tester, _DraftService());
    final name = find.widgetWithText(TextFormField, 'اسم النشاط أو الفرع');
    final phone = find.widgetWithText(TextFormField, 'هاتف الفرع (اختياري)');
    FocusNode focusOf(Finder field) => tester
        .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)))
        .focusNode;

    await tester.enterText(name, 'فرع الاختبار');
    expect(focusOf(name).hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(focusOf(phone).hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.text('بيانات النشاط'));
    await tester.pumpAndSettle();
    expect(focusOf(phone).hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.text('فرع الاختبار'), findsOneWidget);

    await tester.tap(name);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.drag(
        find.byType(SingleChildScrollView).first, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets(
      'agreement expands and scrolls with fixed actions before submission',
      (tester) async {
    const introduction = 'اتفاقية عامة لأصحاب الأنشطة';
    const hiddenVersion = 'الإصدار: agreement-1';
    const firstHeading = '١. الأطراف ونطاق الخدمة';
    const firstParagraph = 'هذا النص محفوظ كما عُرض عند قبول الاتفاقية.';
    final terms = [
      introduction,
      hiddenVersion,
      '',
      firstHeading,
      firstParagraph,
      for (var index = 2; index <= 40; index++)
        '\n$index. شروط الشراكة\nهذه فقرة من اتفاقية الشراكة للتجربة.',
    ].join('\n');
    final service = _DraftService(terms: terms);
    await open(tester, service, draft: _readyDraft());
    final save = find.widgetWithText(OutlinedButton, 'حفظ المسودة');
    final submit = find.widgetWithText(
        FilledButton, 'متابعة إلى الاتفاقية وتقديم للمراجعة');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(
      OutlinedButtonTheme.of(tester.element(save)).style?.shape?.resolve({}),
      isA<StadiumBorder>(),
    );
    expect(
      FilledButtonTheme.of(tester.element(submit)).style?.shape?.resolve({}),
      isA<StadiumBorder>(),
    );

    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(service.saved?['name'], 'فرع الاختبار');
    expect(service.saved?['regionPath'], ['iq', 'najaf', 'district', 'town']);
    expect(service.saved?['latitude'], 31.9);
    expect(service.saved?['longitude'], 44.5);
    expect(find.text('تم تحديد موقع الفرع'), findsOneWidget);
    expect(find.text('خط العرض'), findsNothing);
    expect(find.text('خط الطول'), findsNothing);
    expect(service.submitted, isNull);

    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final sheet = find.byType(DraggableScrollableSheet);
    final scrollView = find.descendant(
      of: sheet,
      matching: find.byType(SingleChildScrollView),
    );
    final confirm = find.widgetWithText(FilledButton, 'أوافق وأقدّم للمراجعة');
    final cancel = find.widgetWithText(TextButton, 'إلغاء');
    expect(find.text('شركة الانطلاق الخاطف'), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.byType(Image)),
        findsOneWidget);
    final document = tester.widget<Text>(find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          (widget.textSpan?.toPlainText().startsWith(introduction) ?? false),
    ));
    final rendered = document.textSpan! as TextSpan;
    expect(rendered.toPlainText(), isNot(contains('agreement-1')));
    expect(rendered.toPlainText(), contains(firstParagraph));
    final headingSpan = rendered.children!.whereType<TextSpan>().singleWhere(
          (span) => span.text?.trim() == firstHeading,
        );
    expect(headingSpan.style?.fontWeight, FontWeight.w700);
    final initialHeight = tester.getSize(scrollView).height;
    final actionTop = tester.getTopLeft(confirm).dy;
    final cancelTop = tester.getTopLeft(cancel).dy;

    await tester.drag(scrollView, const Offset(0, -360));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getSize(scrollView).height, greaterThan(initialHeight));
    final scrollable = find.descendant(
      of: scrollView,
      matching: find.byType(Scrollable),
    );
    await tester.drag(scrollView, const Offset(0, -300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0));
    expect(tester.getTopLeft(confirm).dy, actionTop);
    expect(tester.getTopLeft(cancel).dy, cancelTop);
    expect(service.submitted, isNull);

    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(service.submitted, isNull);

    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(service.submitted?['agreementVersion'], 'agreement-1');
    expect(service.saved, containsPair('registrationCertificateAssetId', null));
    expect(service.saved, containsPair('businessPhotoAssetId', null));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an outdated draft can be refreshed from a separate bottom sheet',
      (tester) async {
    final service = _DraftService(requiresUpdate: true);
    await open(tester, service, draft: _readyDraft());
    final submit = find.widgetWithText(
        FilledButton, 'متابعة إلى الاتفاقية وتقديم للمراجعة');
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();

    Future<void> openUpdate() async {
      await tester.tap(submit);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await openUpdate();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('تحديث المسودة قبل التقديم'), findsOneWidget);
    expect(find.text('اتفاقية الشراكة'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'رجوع'));
    await tester.pumpAndSettle();
    expect(service.rebased, isNull);
    expect(service.submitted, isNull);

    await openUpdate();
    await tester
        .tap(find.widgetWithText(FilledButton, 'تحديث ومراجعة الاتفاقية'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(service.rebased, {
      'draftId': 'draft',
      'baseVersion': 2,
      'targetConfigVersion': 'settings-2',
    });
    expect(find.text('اتفاقية الشراكة'), findsOneWidget);
    expect(service.submitted, isNull);

    await tester
        .tap(find.widgetWithText(FilledButton, 'أوافق وأقدّم للمراجعة'));
    await tester.pumpAndSettle();
    expect(service.submitted, {
      'draftId': 'draft',
      'baseVersion': 3,
      'agreementVersion': 'agreement-2',
    });
  });

  testWidgets('required certificate is labeled and blocks only submission',
      (tester) async {
    final service = _DraftService();
    await open(tester, service,
        draft: _readyDraft(), certificateRequired: true);
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('شهادة التسجيل (مطلوبة)'), 180,
        scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(find.text('شهادة التسجيل (مطلوبة)'), findsOneWidget);
    expect(find.text('صورة النشاط (اختياري)'), findsOneWidget);

    final submit = find.widgetWithText(
        FilledButton, 'متابعة إلى الاتفاقية وتقديم للمراجعة');
    await tester.scrollUntilVisible(submit, 180, scrollable: scrollable);
    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.textContaining('أرفق شهادة التسجيل المطلوبة'), findsOneWidget);
    expect(service.saved, isNotNull);
    expect(service.submitted, isNull);
    expect(find.text('اتفاقية الشراكة'), findsNothing);
  });

  testWidgets('submission errors explain the problem in a bottom sheet',
      (tester) async {
    const message = 'موقع الدبوس خارج المنطقة المختارة.';
    final service =
        _DraftService(submitFailure: const BranchDraftFailure(message));
    await open(tester, service, draft: _readyDraft());

    final submit = find.widgetWithText(
        FilledButton, 'متابعة إلى الاتفاقية وتقديم للمراجعة');
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester
        .tap(find.widgetWithText(FilledButton, 'أوافق وأقدّم للمراجعة'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text(message), findsOneWidget);
    await tester.tap(find.text('العودة إلى النموذج'));
    await tester.pumpAndSettle();
    expect(find.byType(MerchantBranchDraftScreen), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('an unconfigured iOS map can be closed without creating a map',
      (tester) async {
    const maps = MethodChannel('com.whizz.merchants/maps');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(maps, (call) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(maps, null));

    await open(tester, _DraftService());
    final map = find.text('تحديد الموقع على الخريطة');
    await tester.ensureVisible(map);
    await tester.pumpAndSettle();
    await tester.tap(map);
    await tester.pumpAndSettle();

    expect(find.textContaining('الخريطة غير متاحة'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('إعداد النشاط والفرع'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
}
