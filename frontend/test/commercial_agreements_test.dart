import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/commercial_agreements_screen.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class AgreementApi extends PersonOnboardingService {
  final calls = <Map<String, dynamic>>[];
  bool failed = false, accepted = false, direct = false, sharing = false;
  Completer<Map<String, dynamic>>? waiting;
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    if (body != null) {
      calls.add(Map.from(body));
      if (waiting != null) return waiting!.future;
      if (failed) throw Exception('timeout');
      accepted = true;
      return {};
    }
    if (failed && calls.isEmpty) throw Exception('read failed');
    return {
      'can': {'direct': direct},
      'items': [
        {
          'supportReference': 'AG-000123',
          'draft': {
            'kind': sharing ? 'FUNDING' : 'AGREEMENT',
            'id': 'contract',
            'version': 1,
            'baseVersion': 0,
            'hash': 'draft-hash',
            'businessIds': ['branch-a'],
            'publishedVersion': direct && accepted ? 1 : null,
            'fundingPolicies': [],
            'values': sharing
                ? {
                    'merchantNumerator': 30,
                    'denominator': 100,
                    'effectiveFrom': '2026-10-01T00:00:00.000Z',
                    'effectiveTo': '2026-11-01T00:00:00.000Z'
                  }
                : {
                    'effectiveFrom': '2026-10-01T00:00:00.000Z',
                    'effectiveTo': null,
                    'commission': {
                      'kind': 'PERCENT',
                      'basis': 'AFTER_MERCHANT_DISCOUNT',
                      'rate': {'numerator': 10, 'denominator': 100},
                      'finalRounding': {
                        'incrementIqd': 1,
                        'mode': 'HALF_AWAY_FROM_ZERO'
                      }
                    },
                    'serviceFee': {
                      'kind': 'FIXED',
                      'fixed': {'minorAmount': 500000},
                      'finalRounding': {
                        'incrementIqd': 1,
                        'mode': 'HALF_AWAY_FROM_ZERO'
                      }
                    }
                  }
          },
          'ownerAccepted': accepted,
          'current': null
        }
      ]
    };
  }
}

class MultipleSharingApi extends AgreementApi {
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    final result =
        await super.call(path, body: body, authenticated: authenticated);
    if (body != null) return result;
    final first = Map<String, dynamic>.from((result['items'] as List).first);
    return {
      ...result,
      'items': [
        first,
        {
          ...first,
          'campaignLabel': 'عرض ثان',
          'draft': {...first['draft'], 'id': 'second', 'hash': 'second-hash'}
        }
      ]
    };
  }
}

class FundingReviewApi extends AgreementApi {
  final bool maySign;
  FundingReviewApi({required this.maySign}) {
    sharing = true;
    direct = true;
  }
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    final result =
        await super.call(path, body: body, authenticated: authenticated);
    if (body != null) return result;
    final item = result['items'][0] as Map;
    item['requiresPlatformReview'] = true;
    item['canAcceptFunding'] = maySign;
    item['campaignLabel'] = 'عرض الغداء';
    item['draft']['publishedVersion'] = null;
    item['draft']['fundingBounds'] = {
      'orderDiscountIqd': 1000,
      'merchantPerOrderIqd': 300,
      'platformPerOrderIqd': 700,
      'totalUseLimit': 50,
      'merchantMaximumIqd': 15000,
      'platformMaximumIqd': 35000,
    };
    return result;
  }
}

class OwnerProposalApi extends FundingReviewApi {
  OwnerProposalApi() : super(maySign: true);
  String? status;
  int version = 0;
  bool loseConsentReply = true;

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    final view = Uri.parse(path).queryParameters['view'];
    if (body != null) {
      calls.add(Map.of(body));
      switch (body['action']) {
        case 'SUBMIT_GOODS_FUNDING_PROPOSAL':
          expect(body['campaignVersion'], 3);
          expect(body['expectedVersion'], version);
          expect(body['maximumMerchantIqd'], 12000);
          status = 'SUBMITTED';
          version++;
        case 'WITHDRAW_GOODS_FUNDING_PROPOSAL':
          expect(body['expectedVersion'], version);
          status = 'WITHDRAWN';
          version++;
        case 'ACCEPT_FUNDING':
          expect(body['hash'], 'draft-hash');
          accepted = true;
          if (loseConsentReply) {
            loseConsentReply = false;
            throw StateError('response lost after commit');
          }
        default:
          throw StateError('Unexpected action');
      }
      return {};
    }
    if (view == 'goods-funding-proposal') {
      return {
        'eligible': {
          'campaignVersion': 3,
          'maximumOfferIqd': 50000,
          'orderDiscountIqd': 1000,
          'totalUseLimit': 50,
          'from': '2026-10-01T00:00:00.000Z',
          'to': '2026-11-01T00:00:00.000Z'
        },
        if (status != null)
          'proposal': {
            'status': status,
            'version': version,
            'ownerAccepted': accepted,
            'maximumMerchantIqd': 12000,
            if (status == 'DECLINED') 'responseReason': 'ميزانية الفترة مكتملة'
          },
      };
    }
    final result = await super.call(path);
    final item = Map<String, dynamic>.from(result['items'][0] as Map);
    final draft = Map<String, dynamic>.from(item['draft'] as Map);
    draft['values'] = {
      ...Map<String, dynamic>.from(draft['values'] as Map),
      'source': 'MERCHANT',
      'campaignId': 'offer-a'
    };
    draft['budgetAllocation'] = {'merchantIqd': 200000, 'platformIqd': 100000};
    if (status == 'APPROVED') {
      draft['publishedVersion'] = 1;
      item['campaignBudget'] = {
        'merchant': {
          'allocatedIqd': 5800,
          'reservedIqd': 0,
          'consumedIqd': 1800,
          'reversedIqd': 450,
          'netIqd': 1350,
          'availableIqd': 4000
        },
        'platform': {
          'allocatedIqd': 100000,
          'reservedIqd': 4000,
          'consumedIqd': 46000,
          'reversedIqd': 1000,
          'netIqd': 45000,
          'availableIqd': 50000
        },
      };
      item['merchantLifetimeBudget'] = {
        'allocatedIqd': 10000,
        'reservedIqd': 0,
        'consumedIqd': 4800,
        'reversedIqd': 450,
        'netIqd': 4350,
        'availableIqd': 5200,
        'availableUnderAgreementIqd': 4000,
      };
    }
    return {
      ...result,
      'canSubmitFundingProposal': true,
      'items': ['COUNTER_OFFERED', 'APPROVED'].contains(status)
          ? [
              {...item, 'draft': draft}
            ]
          : []
    };
  }
}

class RevisedFundingApi extends FundingReviewApi {
  RevisedFundingApi() : super(maySign: true);

  bool revised = false;

  @override
  Future<Map<String, dynamic>> call(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) async {
    if (body != null && !revised) {
      calls.add(Map.of(body));
      revised = true;
      throw LegalRegistrationException('VERSION_OR_STATE_CONFLICT');
    }
    final result =
        await super.call(path, body: body, authenticated: authenticated);
    if (body == null && revised) {
      final draft = result['items'][0]['draft'] as Map;
      draft['version'] = 2;
      draft['hash'] = 'revised-hash';
      draft['values']['merchantNumerator'] = 45;
    }
    return result;
  }
}

class DeliveryApi extends AgreementApi {
  String? lastReadPath;
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    final result =
        await super.call(path, body: body, authenticated: authenticated);
    if (body != null) return {'publishedVersion': 1};
    lastReadPath = path;
    final item = (result['items'] as List).first as Map;
    item['draft'] = {
      ...item['draft'],
      'kind': 'DELIVERY',
      'version': accepted ? 2 : 1,
      'publishedVersion': accepted ? 1 : null,
      'values': {
        'customerRule': {
          'kind': 'CAPPED_PRICE',
          'amount': {'minorAmount': 1500000}
        },
        'funding': {'kind': 'PLATFORM'},
        'limits': {
          'merchantPerOrder': {'minorAmount': 0},
          'platformPerOrder': {'minorAmount': 2500000},
          'merchantBudget': {'minorAmount': 0},
          'platformBudget': {'minorAmount': 100000000},
          'perCustomerUses': 3
        },
        'eligibility': {
          'minimumGoods': {'minorAmount': 10000000},
          'minimumGoodsBasis': 'AFTER_GOODS_DISCOUNTS',
          'maximumRoadMeters': 5000,
          'regionIds': ['zone'],
          'audience': 'ALL',
          'goodsDiscountStacking': 'ALLOW'
        },
        'effectiveFrom': '2026-10-18T00:00:00.000Z',
        'effectiveTo': '2026-10-25T00:00:00.000Z'
      }
    };
    if (accepted) {
      item['current'] = {
        'version': 1,
        'policy': {'schemaVersion': 1},
      };
      item['deliveryBudget'] = {
        'version': 1,
        'platform': {
          'totalIqd': 100000,
          'reservedIqd': 2500,
          'spentIqd': 7500,
          'availableIqd': 90000,
        }
      };
    }
    return result;
  }
}

class DatedDeliveryApi extends DeliveryApi {
  dynamic schemaVersion = 2;
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    final result =
        await super.call(path, body: body, authenticated: authenticated);
    if (body != null) return result;
    final values = result['items'][0]['draft']['values'] as Map;
    values.remove('limits');
    values['schemaVersion'] = schemaVersion;
    values['customerRule']['kind'] = 'FIXED_TARIFF';
    values['commission'] = {
      'rate': {'numerator': 5, 'denominator': 100}
    };
    return result;
  }
}

void main() {
  Future<void> open(WidgetTester t, AgreementApi api,
      {String branch = 'branch-a'}) async {
    await t.pumpWidget(MaterialApp(
        home: CommercialAgreementsScreen(businessId: branch, service: api)));
    await t.pumpAndSettle();
    if (find.byType(ExpansionTile).evaluate().isNotEmpty) {
      await t.tap(find.byType(ExpansionTile).first);
      await t.pumpAndSettle();
    }
  }

  Future<void> consent(WidgetTester t) async {
    await t.scrollUntilVisible(find.byType(CheckboxListTile), 250,
        scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.tap(find.byType(CheckboxListTile));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('تأكيد الموافقة على النسخة'));
    await t.pumpAndSettle();
    await t.tap(find.text('تأكيد الموافقة على النسخة'));
    await t.pump();
  }

  for (final width in [390.0, 1024.0]) {
    testWidgets(
        'owner requests, withdraws, reads refusal and accepts counter terms at $width',
        (t) async {
      const evidence = String.fromEnvironment('OFFERS_NEXT_BATCH_EVIDENCE');
      if (evidence.isNotEmpty) {
        await t.runAsync(() async {
          await (FontLoader('Tajawal')
                ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'))
                ..addFont(rootBundle.load('assets/fonts/Tajawal-Bold.ttf')))
              .load();
          final icons =
              File('build/unit_test_assets/fonts/MaterialIcons-Regular.otf');
          final font = ByteData.sublistView(await icons.readAsBytes());
          await (FontLoader('MaterialIcons')..addFont(Future.value(font)))
              .load();
        });
      }
      await t.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final api = OwnerProposalApi(), boundary = GlobalKey();
      Future<void> capture(String state) async {
        if (evidence.isEmpty) return;
        await t.runAsync(() async {
          final render = boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$evidence/owner-${width.toInt()}-$state.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      Future<void> tapText(String label) async {
        final target = find.text(label).last;
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await t.pumpWidget(RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(
                fontFamily: 'Tajawal',
                colorSchemeSeed: const Color(0xff0a294e)),
            home: CommercialAgreementsScreen(
                businessId: 'branch-a',
                businessName: 'فرع المناذرة',
                merchantOfferId: 'offer-a',
                focusSharingId: 'contract',
                service: api),
          )));
      await t.pumpAndSettle();
      Future<void> submit({bool screenshot = false}) async {
        await tapText('طلب مساهمة من وزز');
        expect(find.text('نسخة العرض'), findsOneWidget);
        expect(find.text('أقصى تكلفة محتملة'), findsOneWidget);
        if (screenshot) await capture('request');
        await t.enterText(find.byType(TextFormField).first, '١٢٠٠٠');
        await t.enterText(find.byType(TextFormField).last, 'دعم عرض الغداء');
        await tapText('إرسال للمنصة');
        expect(find.text('بانتظار رد وزز'), findsOneWidget);
        expect(find.text('طلب مساهمة من وزز'), findsNothing);
      }

      await submit(screenshot: true);
      await tapText('سحب الطلب قبل الموافقة');
      await t.enterText(find.byType(TextFormField), 'إعادة التخطيط للعرض');
      await tapText('تأكيد السحب');
      expect(find.text('تم سحب الطلب'), findsOneWidget);
      await submit();
      Future<void> refresh() async {
        await t.tap(find.byIcon(Icons.refresh));
        await t.pumpAndSettle();
      }

      api.status = 'DECLINED';
      await refresh();
      expect(find.text('ميزانية الفترة مكتملة'), findsOneWidget);
      await submit();
      api.status = 'COUNTER_OFFERED';
      await refresh();
      expect(find.text('مساهمة وزز'), findsOneWidget);
      expect(find.text('أقصى خصم للطلب'), findsOneWidget);
      await capture('terms');
      await consent(t);
      await t.pumpAndSettle();
      expect(api.accepted, isTrue);
      expect(api.calls.last['action'], 'ACCEPT_FUNDING');
      await refresh();
      await t.scrollUntilVisible(
          find.text('سُجلت موافقتك. بانتظار اعتماد وزز'), -140,
          scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      expect(find.text('سحب الطلب قبل الموافقة'), findsNothing);
      await capture('accepted');
      api.status = 'APPROVED';
      await refresh();
      await t.scrollUntilVisible(find.text('تم اعتماد اتفاقية المشاركة'), -140,
          scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      expect(find.text('تم اعتماد اتفاقية المشاركة'), findsOneWidget);
      await capture('approved');
      await t.scrollUntilVisible(find.text('سقف المطعم طوال الحملة'), 140,
          scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      expect(find.text('المتبقي من السقف'), findsOneWidget);
      expect(find.text('5,200 د.ع'), findsOneWidget);
      expect(find.text('4,350 د.ع'), findsOneWidget);
      expect(find.text('450 د.ع'), findsWidgets);
      expect(find.text('المتاح للمطعم ضمن الاتفاق'), findsOneWidget);
      expect(find.text('4,000 د.ع'), findsWidgets);
      await capture('budget');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
      'shows explicit rates and requires checkbox before acceptance; sends only versioned consent',
      (t) async {
    final api = AgreementApi();
    await open(t, api);
    expect(find.textContaining('10%'), findsOneWidget);
    expect(find.textContaining('500 دينار'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await consent(t);
    await t.pumpAndSettle();
    expect(api.calls.single['businessId'], 'branch-a');
    expect(api.calls.single['baseVersion'], 0);
    expect(api.calls.single['hash'], 'draft-hash');
    expect(api.calls.single.containsKey('commission'), false);
    expect(find.textContaining('تنتظر اعتماد المنصة.'), findsWidgets);
  });
  testWidgets(
      'failed acceptance keeps same request id and never shows accepted state',
      (t) async {
    final api = AgreementApi()..failed = true;
    api.calls.add({'setup': true});
    await open(t, api);
    api.calls.clear();
    await consent(t);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('تأكيد الموافقة على النسخة'));
    await t.pumpAndSettle();
    await t.tap(find.text('تأكيد الموافقة على النسخة'));
    await t.pumpAndSettle();
    expect(api.calls.length, 2);
    expect(api.calls.first['requestId'], api.calls.last['requestId']);
    expect(find.textContaining('وافقت على هذه النسخة'), findsNothing);
  });
  testWidgets('read failure is explicit and clears old agreement scope',
      (t) async {
    final api = AgreementApi();
    await open(t, api);
    api.failed = true;
    await open(t, api, branch: 'branch-b');
    expect(find.text('read failed'), findsNothing);
    expect(find.byKey(const Key('commercial-error')), findsOneWidget);
    expect(find.text('تعذّر تحميل الاتفاقيات. أعد المحاولة.'), findsOneWidget);
    expect(find.textContaining('read failed'), findsNothing);
    expect(find.textContaining('AG-000123'), findsNothing);
    expect(find.byType(CheckboxListTile), findsNothing);
  });
  testWidgets(
      'late success from previous branch does not acknowledge consent in new branch',
      (t) async {
    final api = AgreementApi()..waiting = Completer();
    await open(t, api);
    await consent(t);
    await open(t, api, branch: 'branch-b');
    api.waiting!.complete({});
    await t.pumpAndSettle();
    expect(find.text('سُجلت موافقتك على هذه النسخة. تنتظر اعتماد المنصة.'),
        findsNothing);
  });
  testWidgets(
      'direct agreement flow does not show pending peer approval after publication',
      (t) async {
    final api = AgreementApi()..direct = true;
    await open(t, api);
    expect(find.textContaining('حتى اعتماد المنصة'), findsNothing);
    await consent(t);
    await t.pumpAndSettle();
    expect(find.text('تم اعتماد هذه النسخة.'), findsOneWidget);
    expect(find.textContaining('تنتظر اعتماد المنصة'), findsNothing);
  });

  testWidgets(
      'readable agreement hides technical references and formats dates and money on narrow RTL screen',
      (t) async {
    t.view.physicalSize = const Size(375, 812);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = AgreementApi();
    await t.pumpWidget(MaterialApp(
        home: CommercialAgreementsScreen(
            businessId: 'branch-a', businessName: 'مطعم فتوش', service: api)));
    await t.pumpAndSettle();
    await t.tap(find.byType(ExpansionTile).first);
    await t.pumpAndSettle();
    expect(find.text('مطعم فتوش'), findsWidgets);
    expect(find.textContaining('10%'), findsOneWidget);
    expect(find.textContaining('500 دينار'), findsOneWidget);
    expect(find.textContaining('2026-10-01T'), findsNothing);
    expect(find.textContaining('branch-a'), findsNothing);
    expect(find.textContaining('contract'), findsNothing);
    expect(t.takeException(), isNull);
    await t.scrollUntilVisible(find.text('AG-000123'), 250,
        scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    expect(find.text('AG-000123'), findsOneWidget);
    expect(find.textContaining('contract'), findsNothing);
    expect(find.text('branch-a'), findsNothing);
    expect(find.byTooltip('نسخ مرجع الدعم'), findsOneWidget);
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await t.ensureVisible(find.byTooltip('نسخ مرجع الدعم'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('نسخ مرجع الدعم'));
    await t.pumpAndSettle();
    expect(copied, 'AG-000123 / V1');
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'sharing consent shows campaign shares separately and sends ACCEPT_FUNDING',
      (t) async {
    final api = AgreementApi()..sharing = true;
    await open(t, api);
    expect(find.textContaining('30%'), findsOneWidget);
    expect(find.textContaining('70%'), findsOneWidget);
    expect(find.text('العمولة ورسوم الخدمة'), findsNothing);
    await consent(t);
    await t.pumpAndSettle();
    expect(api.calls.single['action'], 'ACCEPT_FUNDING');
    expect(api.calls.single.containsKey('merchantNumerator'), false);
    expect(t.takeException(), isNull);
  });

  testWidgets('reloads revised funding terms and requires fresh consent',
      (t) async {
    final api = RevisedFundingApi();
    await open(t, api);
    await consent(t);
    await t.pumpAndSettle();
    expect(api.calls, hasLength(1));
    expect(find.textContaining('تغيّرت الشروط من النسخة 1 إلى النسخة 2'),
        findsOneWidget);
    expect(t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse);
    final previous = find.text('الشروط التي كنت تراجعها · النسخة 1');
    await t.scrollUntilVisible(previous, -250,
        scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.tap(previous);
    await t.pumpAndSettle();
    expect(find.textContaining('30%'), findsOneWidget);
    expect(find.textContaining('45%'), findsOneWidget);
    await consent(t);
    await t.pumpAndSettle();
    expect(
        api.calls.map((call) => call['hash']), ['draft-hash', 'revised-hash']);
    expect(api.calls.first['requestId'], isNot(api.calls.last['requestId']));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'funding review remains read-only for a manager and shows the outstanding Platform decision for the owner',
      (t) async {
    final manager = FundingReviewApi(maySign: false);
    await open(t, manager);
    expect(find.text('تتطلب هذه النسخة موافقة مالك النشاط.'), findsOneWidget);
    expect(find.text('أقصى خصم للطلب'), findsOneWidget);
    expect(find.text('15,000 د.ع'), findsOneWidget);
    expect(find.text('35,000 د.ع'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(manager.calls, isEmpty);

    await t.pumpWidget(const SizedBox.shrink());
    final owner = FundingReviewApi(maySign: true);
    await open(t, owner);
    await consent(t);
    await t.pumpAndSettle();
    expect(owner.calls.single['action'], 'ACCEPT_FUNDING');
    expect(find.textContaining('تنتظر اعتماد المنصة'), findsWidgets);
    expect(find.text('تم اعتماد هذه النسخة.'), findsNothing);
  });

  testWidgets(
      'delivery shows funding terms and sends acceptance without another staff approval',
      (t) async {
    final api = DeliveryApi();
    await t.pumpWidget(MaterialApp(
      home: CommercialAgreementsScreen(
        businessId: 'branch-a',
        service: api,
        deliveryOffersOnly: true,
      ),
    ));
    await t.pumpAndSettle();
    expect(api.lastReadPath, contains('view=delivery-offers'));
    expect(find.text('توصيل أوفر'), findsOneWidget);
    expect(find.text('عرض توصيل'), findsOneWidget);
    await t.ensureVisible(find.text('عرض توصيل'));
    await t.tap(find.text('عرض توصيل'));
    await t.pumpAndSettle();
    expect(find.textContaining('1,500 دينار'), findsOneWidget);
    expect(find.text('المنصة تتحمل دعم التوصيل بالكامل'), findsOneWidget);
    expect(find.text('العمولة ورسوم الخدمة'), findsNothing);
    await consent(t);
    await t.pumpAndSettle();
    expect(api.calls.single['action'], 'ACCEPT_DELIVERY');
    expect(api.calls.single.containsKey('values'), false);
    expect(find.text('تم اعتماد هذه النسخة.'), findsOneWidget);
    await t.scrollUntilVisible(find.textContaining('مخصص التوصيل المعتمد'), 200);
    expect(find.textContaining('مخصص التوصيل المعتمد'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'multiple requests start collapsed and each can open and close independently',
      (t) async {
    final api = MultipleSharingApi()..sharing = true;
    await t.pumpWidget(MaterialApp(
        home:
            CommercialAgreementsScreen(businessId: 'branch-a', service: api)));
    await t.pumpAndSettle();
    expect(find.text('عرض ثان'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    await t.tap(find.byType(ExpansionTile).first);
    await t.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    await t.ensureVisible(find.text('مشاركة تمويل خصم'));
    await t.tap(find.text('مشاركة تمويل خصم'));
    await t.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    await t.tap(find.text('عرض ثان'));
    await t.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(api.calls, isEmpty);
  });

  testWidgets(
      'notification opens dated agreement without budget limits and requires explicit consent',
      (t) async {
    final api = DatedDeliveryApi();
    await t.pumpWidget(MaterialApp(
        home: CommercialAgreementsScreen(
            businessId: 'branch-a',
            focusSharingId: 'contract',
            focusRequestKind: 'DELIVERY',
            service: api)));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('اتفاقية أسعار وتوصيل'), findsOneWidget);
    expect(find.textContaining('5%'), findsOneWidget);
    expect(find.textContaining('توصيل ثابت للزبون: 1,500'), findsOneWidget);
    expect(api.calls, isEmpty);
    await consent(t);
    await t.pumpAndSettle();
    expect(api.calls.single['action'], 'ACCEPT_DELIVERY');
    expect(api.calls.single['hash'], 'draft-hash');
    expect(api.calls.single.containsKey('values'), false);
  });
  testWidgets(
      'unsupported delivery terms without limits cannot crash or solicit consent',
      (t) async {
    final api = DatedDeliveryApi()..schemaVersion = 3;
    await open(t, api);
    expect(t.takeException(), isNull);
    expect(find.text('تعذر عرض شروط الاتفاقية'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(api.calls, isEmpty);
  });
}
