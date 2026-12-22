import 'dart:async' show Zone;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/commercial_agreements_screen.dart';
import 'package:whizz_merchants/screens/multi_branch_campaigns_screen.dart';
import 'package:whizz_merchants/services/api_service.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

typedef Data = Map<String, dynamic>;

const _port = int.fromEnvironment('WIZZ_CAMPAIGN_OWNER_LOCAL_PORT');
const _token = String.fromEnvironment('WIZZ_CAMPAIGN_OWNER_LOCAL_TOKEN');
const _branch = String.fromEnvironment('WIZZ_CAMPAIGN_OWNER_BRANCH');
const _offer = String.fromEnvironment('WIZZ_CAMPAIGN_OWNER_OFFER');
const _policy = String.fromEnvironment('WIZZ_CAMPAIGN_OWNER_POLICY');
const _publishBranch = String.fromEnvironment('WIZZ_CAMPAIGN_PUBLISH_BRANCH');
const _activeBranches = int.fromEnvironment('WIZZ_CAMPAIGN_ACTIVE_BRANCHES');
const _revisionCampaign = String.fromEnvironment('WIZZ_CAMPAIGN_REVISION_ID');
const _revisionAction = String.fromEnvironment('WIZZ_CAMPAIGN_REVISION_ACTION');

class _LocalNetwork extends HttpOverrides {}

class _ConnectedApi extends ApiService {
  _ConnectedApi(this.tester);

  final WidgetTester tester;

  Future<Data> _send(String path,
      [Data? body, Map<String, String>? query]) async {
    final (status, result) =
        await Zone.root.run(() => HttpOverrides.runWithHttpOverrides(() async {
              final client = HttpClient();
              try {
                final uri = Uri(
                    scheme: 'http',
                    host: '127.0.0.1',
                    port: _port,
                    path: path,
                    queryParameters: query);
                final outgoing =
                    await client.openUrl(body == null ? 'GET' : 'POST', uri);
                outgoing.headers
                    .set(HttpHeaders.authorizationHeader, 'Bearer $_token');
                if (body != null) {
                  outgoing.headers.contentType = ContentType.json;
                  outgoing.add(utf8.encode(jsonEncode(body)));
                }
                final incoming = await outgoing.close();
                final result =
                    jsonDecode(await incoming.transform(utf8.decoder).join())
                        as Data;
                return (incoming.statusCode, result);
              } finally {
                client.close(force: true);
              }
            }, _LocalNetwork()));
    if (status != 200) {
      throw StateError(result['code'] ?? 'LOCAL_SERVICE_FAILED');
    }
    return result;
  }

  @override
  Future<List<Data>> getUserBusinesses() async =>
      List<Data>.from((await _send('/businesses'))['businesses'] as List);

  @override
  Future<List<Data>> listMultiBranchCampaigns(String businessId) async =>
      List<Data>.from((await _send('/campaigns'))['campaigns'] as List);

  @override
  Future<List<Data>> listCampaignPublishedItems(
          String businessId, String menuBranchId) async =>
      List<Data>.from((await _send(
              '/campaigns', null, {'menuBranchId': menuBranchId}))['items']
          as List);

  @override
  Future<void> writeMultiBranchCampaign(
          String businessId, Data request) async =>
      _send('/campaigns', request);

  Future<void> waitForView() async {
    // Run hosted UI events in the real zone while the loopback adapter replies.
    for (var repeat = 0; repeat < 4; repeat++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }
}

class _ConnectedAgreements extends PersonOnboardingService {
  _ConnectedAgreements(this.api);

  final _ConnectedApi api;

  @override
  Future<Data> call(String path, {Data? body, bool authenticated = true}) {
    final uri = Uri.parse(path);
    return api._send('/${uri.path}', body, uri.queryParameters);
  }
}

void main() {
  testWidgets('owner reviews and accepts the exact platform funding terms',
      (tester) async {
    final api = _ConnectedApi(tester);
    await tester.binding.setSurfaceSize(const Size(960, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: CommercialAgreementsScreen(
        businessId: _branch,
        merchantOfferId: _offer,
        focusSharingId: _policy,
        service: _ConnectedAgreements(api),
      ),
    ));
    await api.waitForView();
    final confirmation = find.text('قرأت شروط هذه النسخة ونطاقها وأوافق عليها');
    expect(confirmation, findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .whereType<String>()
            .join(' | '));
    await tester.ensureVisible(confirmation);
    await tester.pumpAndSettle();
    await tester.tap(confirmation.hitTestable());
    await tester.pumpAndSettle();
    final accept =
        find.widgetWithText(FilledButton, 'تأكيد الموافقة على النسخة');
    await tester.ensureVisible(accept);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(accept).onPressed, isNotNull);
    await tester.tap(accept.hitTestable());
    await tester.pump();
    await api.waitForView();
    final retryError = find.byKey(const Key('commercial-error'));
    await tester.dragUntilVisible(retryError.hitTestable(),
        find.byType(Scrollable).first, const Offset(0, 500));
    expect(find.textContaining('LOCAL_RESPONSE_LOST'), findsOneWidget);
    await tester.ensureVisible(accept);
    await tester.pumpAndSettle();
    await tester.tap(accept.hitTestable());
    await tester.pump();
    await api.waitForView();
    expect(accept, findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: _port == 0 || _token.isEmpty || _policy.isEmpty);

  testWidgets('owner creates a campaign through the local merchant service',
      (tester) async {
    final api = _ConnectedApi(tester);
    await tester.binding.setSurfaceSize(const Size(960, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
      home: MultiBranchCampaignsScreen(businessId: 'fixture', api: api),
    ));
    await api.waitForView();

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }

    Future<void> enter(String label, String value) async {
      final field = find.widgetWithText(TextFormField, label);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      await tester.pump();
    }

    await tap(find.text('إنشاء حملة للفروع'));
    await tester.pump(const Duration(milliseconds: 350));
    await api.waitForView();
    const buyGetCode = String.fromEnvironment('WIZZ_CAMPAIGN_BUY_GET_CODE');
    const firstOrder = bool.fromEnvironment('WIZZ_CAMPAIGN_FIRST_ORDER');
    const weekly = String.fromEnvironment('WIZZ_CAMPAIGN_WEEKLY');
    const audience = String.fromEnvironment('WIZZ_CAMPAIGN_AUDIENCE');
    const frequentCode = String.fromEnvironment('WIZZ_CAMPAIGN_FREQUENT_CODE');
    final lapsed = audience == 'lapsed_v1';
    final frequent = audience == 'frequent_v1';
    final buyGet = buyGetCode.isNotEmpty;
    final selfFunded =
        buyGet || firstOrder || weekly.isNotEmpty || audience.isNotEmpty;
    final title = switch (weekly) {
      'lunch' => 'غداء أيام العمل من Flutter',
      'night' => 'ليالي الخميس من Flutter',
      _ when lapsed => 'عودة بطعم أحلى من Flutter',
      _ when frequent => 'مكافأة الزبائن المتكررين من Flutter',
      _ when firstOrder => 'ترحيب بأول طلب من Flutter',
      _ when buyGet => 'الثالث مجانًا من Flutter',
      _ => 'حملة محفوظة من Flutter',
    };
    await enter('اسم الحملة', title);
    if (buyGet) {
      await tap(find.text('اشترِ اثنين والثالث مجانًا'));
      final code = find.widgetWithText(TextField, 'كود خصم المطعم (مطلوب)');
      await tester.ensureVisible(code);
      await tester.enterText(code, buyGetCode);
    } else if (lapsed) {
      await enter('قيمة الخصم بالدينار', '3000');
      await enter('الحد الأدنى للطلب بالدينار', '18000');
    } else {
      await tap(find.text('خصم بنسبة مئوية'));
      await enter('نسبة الخصم', frequent ? '25' : '15');
      if (weekly != 'night' && !frequent) await enter('أقصى خصم للطلب', '3000');
      if (frequent) {
        final code = find.widgetWithText(TextField, 'كود خصم المطعم (اختياري)');
        await tester.ensureVisible(code);
        await tester.enterText(code, frequentCode);
      }
    }
    await enter('إجمالي مرات الاستخدام', buyGet ? '10' : '100');
    await tap(find.text('متابعة'));
    if (firstOrder) await tap(find.text('أول طلب من النشاط'));
    if (audience.isNotEmpty) {
      await tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tap(find.text(lapsed ? 'المنقطعون' : 'المتكررون').last);
    }
    final product = frequent ? 'مشروب اختبار' : 'وجبة اختبار';
    await tap(find.text('الكرادة'));
    await tap(find.text('تحديد الأصناف'));
    await api.waitForView();
    await tap(find.text(product));
    await tap(find.text('تأكيد الأصناف'));
    await tester.pumpAndSettle();
    await tap(find.text('المنصور'));
    await tap(find.text('تحديد الأصناف').last);
    await api.waitForView();
    await tap(find.text(product));
    await tap(find.text('تأكيد الأصناف'));
    await tester.pumpAndSettle();
    await tap(find.text('متابعة'));
    await tap(find.text('فترة الحملة بتوقيت بغداد'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    final now = DateTime.now().toUtc().add(const Duration(hours: 3));
    final end = now.add(Duration(days: weekly.isEmpty ? 1 : 8));
    String date(DateTime value) => '${value.month}/${value.day}/${value.year}';
    final dateFields = find.descendant(
        of: find.byType(Dialog), matching: find.byType(TextField));
    expect(dateFields, findsNWidgets(2));
    await tester.enterText(dateFields.first, date(now));
    await tester.enterText(dateFields.last, date(end));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    if (weekly == 'lunch') {
      for (final day in [
        'الأحد',
        'الإثنين',
        'الثلاثاء',
        'الأربعاء',
        'الخميس'
      ]) {
        await tap(find.widgetWithText(FilterChip, day));
      }
    }
    if (weekly == 'night') {
      await tap(find.widgetWithText(FilterChip, 'الخميس'));
      Future<void> setTime(String prefix, String hour) async {
        await tap(find.ancestor(
          of: find.textContaining(RegExp('^$prefix')),
          matching: find.byType(TextButton),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(TimePickerDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), hour);
        await tester.enterText(fields.at(1), '00');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }

      await setTime('من ', '22');
      await setTime('إلى ', '02');
      expect(find.text('تنتهي النافذة في اليوم التالي.'), findsOneWidget);
    }

    await tap(find.text('متابعة'));
    await enter('سقف المطعم', '90000');
    if (!selfFunded) await enter('سقف مشاركة وزز المخطط', '60000');

    final allocations = find.widgetWithText(TextFormField, 'مخصص المطعم للفرع');
    final shares = find.widgetWithText(TextFormField, 'حصة وزز المطلوبة للفرع');
    await tester.ensureVisible(allocations.first);
    await tester.enterText(allocations.first, '54000');
    if (!selfFunded) {
      await tester.ensureVisible(shares.first);
      await tester.enterText(shares.first, '36000');
    }
    await tester.ensureVisible(allocations.last);
    await tester.enterText(allocations.last, '36000');
    if (!selfFunded) {
      await tester.ensureVisible(shares.last);
      await tester.enterText(shares.last, '24000');
    }
    await tap(find.text('متابعة'));
    await tap(find.text('حفظ مسودة الحملة'));
    await api.waitForView();
    expect(find.text(title), findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .whereType<String>()
            .join(' | '));
    expect(tester.takeException(), isNull);
  },
      skip: _port == 0 ||
          _token.isEmpty ||
          _policy.isNotEmpty ||
          _publishBranch.isNotEmpty ||
          _revisionAction.isNotEmpty);

  testWidgets('owner saves and explicitly publishes revised campaign terms',
      (tester) async {
    final api = _ConnectedApi(tester);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: MultiBranchCampaignsScreen(businessId: _branch, api: api),
      ),
    ));
    await api.waitForView();
    final campaign = find.byWidgetPredicate((widget) =>
        widget is ExpansionTile &&
        widget.key is PageStorageKey &&
        (widget.key as PageStorageKey).value == _revisionCampaign);
    expect(find.byType(ListView), findsOneWidget);
    await tester.scrollUntilVisible(campaign, 240);
    await tester.tap(find
        .descendant(of: campaign, matching: find.byType(Text))
        .first
        .hitTestable());
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder.hitTestable());
      await tester.pumpAndSettle();
    }

    if (_revisionAction == 'edit') {
      await tap(find.text('تعديل الشروط'));
      await tester.enterText(find.widgetWithText(TextFormField, 'اسم الحملة'),
          'شروط تمويل محدّثة');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'نسبة الخصم (٪)'), '١٠');
      await tap(find.widgetWithText(FilledButton, 'حفظ مسودة'));
      await api.waitForView();
      expect(find.text('مسودة تعديل الشروط'), findsOneWidget);
      expect(find.text('مراجعة النشر'), findsNothing);
    } else {
      expect(find.text('مسودة تعديل الشروط'), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, 'مراجعة النشر'));
      await tap(find.widgetWithText(FilledButton, 'نشر الشروط'));
      await api.waitForView();
      expect(find.text('شروط تمويل محدّثة'), findsOneWidget);
      expect(find.text('مسودة تعديل الشروط'), findsNothing);
    }
    expect(tester.takeException(), isNull);
  }, skip: _port == 0 || _token.isEmpty || _revisionCampaign.isEmpty);

  testWidgets('owner explicitly reviews and publishes a funded branch',
      (tester) async {
    final api = _ConnectedApi(tester);
    await tester.binding.setSurfaceSize(const Size(960, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: MultiBranchCampaignsScreen(businessId: 'fixture', api: api),
    ));
    await api.waitForView();
    final campaign = find.text('حملة محفوظة من Flutter');
    await tester.scrollUntilVisible(campaign, 260);
    await tester.pumpAndSettle();
    await tester.tap(campaign.hitTestable());
    await tester.pumpAndSettle();
    final review = find.widgetWithText(FilledButton, 'مراجعة النشر');
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review.hitTestable());
    await tester.pumpAndSettle();

    final branch = find.widgetWithText(CheckboxListTile, _publishBranch);
    expect(tester.widget<CheckboxListTile>(branch).value, isFalse);
    if (_activeBranches == 1) {
      final other = find.widgetWithText(CheckboxListTile, 'المنصور');
      expect(tester.widget<CheckboxListTile>(other).onChanged, isNull);
      expect(find.textContaining('أكمل موافقات التمويل لهذا الفرع أولًا.'),
          findsOneWidget);
    }
    await tester.ensureVisible(branch);
    await tester.pumpAndSettle();
    await tester.tap(branch.hitTestable());
    await tester.pumpAndSettle();
    await tester
        .tap(find.widgetWithText(FilledButton, 'نشر الفروع المحددة (1) فقط'));
    await tester.pump();
    await api.waitForView();
    final publishedCampaign = find.ancestor(
      of: campaign,
      matching: find.byType(ExpansionTile),
    );
    expect(
        find.descendant(
          of: publishedCampaign,
          matching: find.text('$_activeBranches من 2 فروع نشطة'),
        ),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: _port == 0 || _token.isEmpty || _publishBranch.isEmpty);
}
