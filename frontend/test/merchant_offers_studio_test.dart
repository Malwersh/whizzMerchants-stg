import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whizz_merchants/models/business.dart';
import 'package:whizz_merchants/models/discount.dart';
import 'package:whizz_merchants/screens/merchant_offers_studio.dart';
import 'package:whizz_merchants/screens/merchant_offer_studio_sections.dart';
import 'package:whizz_merchants/services/order_service.dart';
import 'package:whizz_merchants/widgets/merchant_offer_type_picker.dart';

Discount offer(String id, String title,
    {String status = 'active',
    DateTime? from,
    DateTime? to,
    int uses = 0,
    int limit = 10}) {
  final now = DateTime.now();
  return Discount.fromJson({
    'discountId': id,
    'title': title,
    'value': 500,
    'type': 'fixedAmount',
    'status': status,
    'valid_from':
        (from ?? now.subtract(const Duration(days: 1))).toIso8601String(),
    'valid_to': (to ?? now.add(const Duration(days: 1))).toIso8601String(),
    'usage_count': uses,
    'usage_limit': limit,
  });
}

void main() {
  testWidgets('central templates retry, filter and never use local presets',
      (tester) async {
    const coverUrl = 'https://example.test/central-template.jpg';
    var requests = 0;
    Map<String, dynamic>? selectedTemplate;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MerchantOfferTemplates(
          enabled: true,
          onUsePreset: (_) => fail('A central card must not use a local preset'),
          onUseTemplate: (template) => selectedTemplate = template,
          loadTemplates: () async {
            if (++requests == 1) throw StateError('offline');
            return [
              {
                'title': 'قالب مركزي',
                'templateId': 'central-template',
                'version': 3,
                'benefitKind': 'percentage',
                'description': 'خصم على الطلب',
                'goalId': 'sales',
                'coverUrl': coverUrl,
                'available': true,
              },
              {
                'title': 'قالب متوقف',
                'description': 'خصم على الطلب',
                'goalId': 'sales',
                'available': false,
              },
            ];
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('ترحيب بأول طلب'), findsNothing);
    await tester.tap(find.text('تعذّر تحميل القوالب. أعد المحاولة'));
    await tester.pumpAndSettle();
    expect(find.text('قالب مركزي'), findsOneWidget);
    expect(find.text('قالب متوقف'), findsNothing);
    final cover = tester.widget<Image>(find.byType(Image));
    expect((cover.image as NetworkImage).url, coverUrl);
    expect(tester.takeException(), isNull);
    final action = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'استخدام القالب'),
    );
    expect(action.onPressed, isNotNull);
    await tester.tap(find.widgetWithText(TextButton, 'استخدام القالب'));
    expect(selectedTemplate?['templateId'], 'central-template');
    expect(selectedTemplate?['version'], 3);
    await tester.enterText(find.byType(TextField), 'لا يطابق');
    await tester.pumpAndSettle();
    expect(find.text('لا توجد قوالب متاحة'), findsOneWidget);
    expect(find.text('قالب مركزي'), findsNothing);
    expect(requests, 2);
  });

  testWidgets('central gift requires support in the current build', (tester) async {
    Map<String, dynamic>? selection;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MerchantOfferTemplates(
          enabled: true,
          onUseTemplate: (template) => selection = template,
          loadTemplates: () async => [
            {
              'title': 'هدية مركزية',
              'templateId': 'central-gift',
              'version': 2,
              'benefitKind': 'gift',
              'description': 'هدية مع الوجبة',
              'goalId': 'sales',
              'available': true,
            },
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    const canUseGift = bool.fromEnvironment('OFFERS_MERCHANT_GIFT_ENABLED');
    final action = find.widgetWithText(
      TextButton, canUseGift ? 'استخدام القالب' : 'القالب غير متاح للاستخدام',
    );
    expect(tester.widget<TextButton>(action).onPressed != null, canUseGift);
    await tester.tap(action);
    expect(selection?['templateId'], canUseGift ? 'central-gift' : null);
    expect(selection?['version'], canUseGift ? 2 : null);
  });

  testWidgets('central capped-unit card opens only when the server enables it',
      (tester) async {
    Map<String, dynamic>? selection;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MerchantOfferTemplates(
          enabled: true,
          onUseTemplate: (template) => selection = template,
          loadTemplates: () async => [
            for (final available in [true, false])
              {
                'title': available ? 'خصم على كل قطعة' : 'خصم غير متاح',
                'templateId': available ? 'central-unit' : 'disabled-unit',
                'version': 2,
                'benefitKind': 'cappedUnit',
                'description': 'خصم على القطع المؤهلة',
                'goalId': 'sales',
                'available': available,
              },
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('خصم غير متاح'), findsNothing);
    final action = find.widgetWithText(TextButton, 'استخدام القالب');
    expect(tester.widget<TextButton>(action).onPressed, isNotNull);
    await tester.tap(action);
    expect(selection?['templateId'], 'central-unit');
    expect(selection?['version'], 2);
  });

  test('display state respects Baghdad periods, pause and usage caps', () {
    final now = DateTime.utc(2026, 12, 22, 20, 59);
    final start = baghdadDayStart(DateTime(2026, 12, 22));
    final end = baghdadDayStart(DateTime(2026, 12, 22), offsetDays: 1);
    expect(end, DateTime.utc(2026, 12, 22, 21));
    expect(OfferDisplayState.at(offer('a', 'عرض', from: start, to: end), now),
        OfferDisplayState.active);
    expect(OfferDisplayState.at(offer('a', 'عرض', from: start, to: end), end),
        OfferDisplayState.expired);
    expect(
        OfferDisplayState.at(
            offer('a', 'عرض', status: 'inactive', from: start, to: end), now),
        OfferDisplayState.inactive);
    expect(
        OfferDisplayState.at(
            offer('a', 'عرض', from: start, to: end, uses: 10), now),
        OfferDisplayState.exhausted);
  });

  test('custom reporting dates include the final Baghdad day', () {
    final period = offerReportRangeInUtc(DateTimeRange(
      start: DateTime(2026, 12, 30),
      end: DateTime(2027, 1, 2),
    ));

    expect(period.start, DateTime.utc(2026, 12, 29, 21));
    expect(period.end, DateTime.utc(2027, 1, 2, 21));
    expect(period.duration.inDays, 4);
  });

  testWidgets('calendar shows the prior Baghdad day’s overnight window',
      (tester) async {
    final now = inBaghdad(DateTime.now());
    final today = DateTime.utc(now.year, now.month, now.day);
    final previous = today.subtract(const Duration(days: 1));
    final campaign = Discount.fromJson({
      ...offer('overnight', 'عرض مسائي',
              from: baghdadDayStart(previous),
              to: baghdadDayStart(today, offsetDays: 1))
          .toJson(),
      'weeklySchedule': [
        {'day': previous.weekday, 'startMinute': 1320, 'endMinute': 120},
      ],
    });
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MerchantOfferCalendar(
          offers: [campaign],
          branchName: 'فرع الاختبار',
          statusLabel: (_) => 'سارٍ',
          onOpen: (item) => opened = item.id,
        ),
      ),
    ));
    expect(find.text('عرض مسائي'), findsOneWidget);
    final midnight = find.textContaining('12:00 AM');
    expect(midnight, findsOneWidget);
    expect(find.textContaining('2:00 AM'), findsOneWidget);
    await tester.tap(find.text('عرض مسائي'));
    expect(opened, campaign.id);
    await tester.tap(find.byTooltip('الأسبوع التالي'));
    await tester.pumpAndSettle();
    expect(find.text('لا توجد عروض مسجّلة لهذا اليوم.'), findsOneWidget);
  });

  testWidgets('search and phone details survive resizing to a split view',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var supportOpens = 0;
    await tester.pumpWidget(MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: MerchantOffersStudio(
          business: Business(
              id: 'branch',
              name: 'فرع المناذرة',
              regionName: 'النجف',
              email: '',
              businessType: BusinessType.restaurant),
          offers: [offer('one', 'عرض الغداء'), offer('two', 'عرض العشاء')],
          loading: false,
          unavailable: false,
          onRefresh: () {},
          onCreate: () {},
          onFunding: null,
          onSupport: () => supportOpens++,
          buildDetails: (item) => Text('تفاصيل ${item.id}'),
        ),
      ),
    ));
    final support = find.byTooltip('التواصل مع الدعم');
    await tester.tap(support);
    expect(supportOpens, 1);
    await tester.enterText(find.byType(TextField), 'two');
    await tester.pump();
    expect(find.text('عرض الغداء'), findsNothing);
    expect(find.text('عرض العشاء'), findsOneWidget);
    await tester.tap(find.text('عرض العشاء'));
    await tester.pumpAndSettle();
    expect(find.text('تفاصيل two'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(support);
    expect(supportOpens, 2);
    await tester.binding.setSurfaceSize(const Size(1366, 820));
    await tester.pumpAndSettle();
    expect(find.text('تفاصيل two'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(support);
    expect(supportOpens, 3);
    expect(tester.takeException(), isNull);
  });
  testWidgets('orders owner controls and filters offers by branch',
      (tester) async {
    final home = Business(
        id: 'current',
        name: 'الكرادة',
        email: '',
        businessType: BusinessType.restaurant);
    final other = Business(
        id: 'other',
        name: 'المنصور',
        email: '',
        businessType: BusinessType.restaurant);
    var campaignsOpened = false;
    await tester.pumpWidget(MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: MerchantOffersStudio(
          business: home,
          offers: [offer('first', 'عرض الكرادة')],
          loading: false,
          unavailable: false,
          onRefresh: () {},
          onCreate: () {},
          onFunding: () {},
          onCampaigns: () => campaignsOpened = true,
          showOwnerInsights: true,
          loadOtherBranchOffers: () async => {
            other: [offer('second', 'عرض المنصور')],
          },
          buildDetails: (_) => const SizedBox.shrink(),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    double y(Finder finder) => tester.getTopLeft(finder).dy;
    expect(y(find.text('العروض')), lessThan(y(find.text('عروضي'))));
    expect(y(find.text('عروضي')), lessThan(y(find.text('جميع الفروع'))));
    expect(y(find.text('جميع الفروع')), lessThan(y(find.text('حملات الفروع'))));
    expect(y(find.text('حملات الفروع')), lessThan(y(find.byType(TextField))));
    expect(find.text('عرض الكرادة'), findsOneWidget);
    expect(find.text('عرض المنصور'), findsOneWidget);
    final filter = find.byTooltip('فلترة العروض');
    expect(y(filter), closeTo(y(find.byTooltip('تحديث العروض')), 1));

    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.textContaining('موقوف').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('عرض المنصور'), findsNothing);
    await tester.tap(find.byTooltip('فلترة العروض · موقوف'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('كل العروض (').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('عرض المنصور'), findsOneWidget);

    await tester.tap(find.text('جميع الفروع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('المنصور').hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('عرض الكرادة'), findsNothing);
    expect(find.text('عرض المنصور'), findsOneWidget);

    await tester.tap(find.text('التمويل المشترك'));
    await tester.pumpAndSettle();
    expect(find.text('عرض المنصور'), findsNothing);
    expect(find.text('طلب مساهمة وزز'), findsOneWidget);
    await tester.tap(find.text('حملات الفروع'));
    expect(campaignsOpened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'offers remain usable at narrow widths and preserve queue position',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final offers = List.generate(
      35,
      (index) => offer('offer-$index', 'عرض باسم طويل متعدد الكلمات $index'),
    );
    var textScale = 1.0;
    Future<void> mount() => tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: MerchantOffersStudio(
              business: Business(
                  id: 'queue',
                  name: 'اسم فرع طويل لمراجعة التفاف النص',
                  email: '',
                  businessType: BusinessType.restaurant),
              offers: offers,
              loading: false,
              unavailable: false,
              onRefresh: () {},
              onCreate: () {},
              onCampaigns: () {},
              onFunding: () {},
              showOwnerInsights: true,
              buildDetails: (item) => Text('تفاصيل ${item.id}'),
            ),
          ),
        ));

    await mount();
    final queue = find.byType(ListView);
    final scrollable =
        find.descendant(of: queue, matching: find.byType(Scrollable)).first;
    ScrollPosition queuePosition() =>
        tester.state<ScrollableState>(scrollable).position;
    queuePosition().jumpTo(580);
    await tester.pumpAndSettle();
    final previousOffset = queuePosition().pixels;
    expect(previousOffset, greaterThan(0));
    final visibleRow = find
        .byWidgetPredicate((widget) =>
            widget is InkWell &&
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('offer-'))
        .hitTestable()
        .first;
    await tester.tap(visibleRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('كل العروض'));
    await tester.pumpAndSettle();
    expect(queuePosition().pixels, closeTo(previousOffset, 1));

    textScale = 1.6;
    await mount();
    for (final size in [
      const Size(320, 700),
      const Size(360, 780),
      const Size(430, 932),
      const Size(600, 960),
      const Size(768, 1024),
      const Size(820, 1180),
      const Size(852, 225),
      const Size(940, 520),
      const Size(1024, 768),
      const Size(1366, 1024),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.text('عروضي'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'viewport $size');
    }
  });

  testWidgets('offer type and basket preset remain usable at both widths',
      (tester) async {
    var perItem = false;
    final presetsApplied = <MerchantOfferPreset>[];
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setState) => Center(
              child: MerchantOfferTypePicker(
                perItem: perItem,
                onModeChanged: (mode) => setState(() => perItem = mode),
                onPreset: presetsApplied.add,
              ),
            ),
          ),
        ),
      ),
    ));

    final basket = find.text('خصم على الطلب');
    final item = find.text('خصم لكل قطعة');
    expect(tester.getCenter(item).dy, greaterThan(tester.getCenter(basket).dy));
    await tester.tap(item);
    await tester.pump();
    expect(perItem, isTrue);

    await tester.binding.setSurfaceSize(const Size(840, 640));
    await tester.pump();
    expect(tester.getCenter(item).dy, tester.getCenter(basket).dy);
    expect(tester.getCenter(basket).dx, greaterThan(tester.getCenter(item).dx));
    await tester.tap(find.text('زيادة قيمة الطلب'));
    await tester.tap(find.text('ترويج صنف'));
    expect(presetsApplied, [
      MerchantOfferPreset.basketValue,
      MerchantOfferPreset.productPromotion,
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offer report uses the selected Baghdad period and branch',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 940));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const evidence = String.fromEnvironment('OFFERS_NEXT_BATCH_EVIDENCE');
    final boundary = GlobalKey();
    final queries = <Map<String, String>>[];
    if (evidence.isNotEmpty) {
      await tester.runAsync(() async {
        final font = FontLoader('Tajawal')
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Bold.ttf'));
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([font.load(), icons.load()]);
      });
    }
    await http.runWithClient(() async {
      await tester.pumpWidget(RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'Tajawal'),
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
            home: Scaffold(
              body: MerchantOffersStudio(
                business: Business(
                  id: 'branch',
                  name: 'فرع الاختبار',
                  email: '',
                  businessType: BusinessType.restaurant,
                ),
                offers: [offer('only-offer', 'عرض الاختبار')],
                orderService: OrderService(
                  tokenProvider: () async => 'fixture-access',
                  orderTokenProvider: () async => 'fixture-id',
                ),
                loading: false,
                unavailable: false,
                onRefresh: () {},
                onCreate: null,
                onFunding: null,
                showOwnerInsights: true,
                buildDetails: (_) => const SizedBox.shrink(),
              ),
            ),
          )));
      await tester.tap(find.text('عرض الاختبار'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('النتائج'));
      await tester.pumpAndSettle();
      expect(find.text('لا تتوفر مبالغ موثّقة لهذه الفترة.'), findsOneWidget);
      await tester.tap(find.text('اليوم'));
      await tester.pumpAndSettle();
      expect(find.text('تغطية بيانات التسعير · 1 من 2 طلبًا مكتملًا'),
          findsOneWidget);
      expect(find.text('حصة النشاط من الخصم'), findsOneWidget);
      expect(find.text('الطلبات المفتوحة'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^[3٣]$')), findsOneWidget);
      expect(find.text('تصدير CSV'), findsOneWidget);
      final distribution = find.text('التوزيع حسب اليوم');
      await tester.ensureVisible(distribution);
      await tester.pumpAndSettle();
      await tester.tap(distribution);
      await tester.pumpAndSettle();
      final dayTile = find.text('2026-12-16');
      await tester.ensureVisible(dayTile);
      await tester.pumpAndSettle();
      await tester.tap(dayTile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('\u2066#0042\u2069'));
      await tester.pumpAndSettle();
      expect(find.text('التسعير الأصلي للأصناف'), findsOneWidget);
      if (evidence.isNotEmpty) {
        await tester.runAsync(() async {
          final view = boundary.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          final image = await view.toImage(pixelRatio: 1.5);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await File('$evidence/studio-order-report-detail-390.png')
              .writeAsBytes(data!.buffer.asUint8List());
        });
      }
      expect(find.text('حصة النشاط من الخصم'), findsOneWidget);
      Navigator.of(tester.element(find.text('التسعير الأصلي للأصناف'))).pop();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('\u2066#0042\u2069'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('2026-12-16'), findsOneWidget);
    },
        () => MockClient((request) async {
              expect(request.url.pathSegments.last, 'branch');
              final params = request.url.queryParameters;
              expect(params['offerId'], 'only-offer');
              expect(params['administration'], 'true');
              queries.add(params);
              if (params['orderDay'] != null) {
                expect(params['orderDay'], '2026-12-16');
                expect(params['from'], queries[1]['from']);
                expect(params['to'], queries[1]['to']);
                return http.Response(
                  jsonEncode({
                    'offerAnalytics': {
                      'orders': [
                        {
                          'orderId': 'internal-order',
                          'storeOrderNumber': '0042',
                          'createdAt': '2026-12-16T01:00:00.000Z',
                          'group': 'completed',
                          'amounts': {
                            'goodsGrossMinor': 20000000,
                            'customerGoodsMinor': 17000000,
                            'merchantShareMinor': 1800000,
                            'platformShareMinor': 1200000,
                            'merchantBeforeCommissionMinor': 18200000,
                            'merchantAfterCommissionMinor': 16835000,
                          },
                        }
                      ],
                    },
                  }),
                  200,
                );
              }
              return http.Response(
                jsonEncode({
                  'offerAnalytics': {
                    'completed': 2,
                    'attributed': queries.length == 1 ? 0 : 1,
                    'canceled': 0,
                    'returned': 1,
                    'open': 3,
                    'daily': [
                      {
                        'day': '2026-12-16',
                        'completed': 2,
                        'returned': 1,
                        'canceled': 0,
                        'open': 3
                      }
                    ],
                    'totals': queries.length == 1
                        ? null
                        : {'merchantShareMinor': 1800000},
                  },
                }),
                200,
              );
            }));
    expect(queries, hasLength(3));
    int days(Map<String, String> query) => DateTime.parse(query['to']!)
        .difference(DateTime.parse(query['from']!))
        .inDays;
    expect(days(queries.first), 30);
    expect(days(queries.last), 1);
    expect(DateTime.parse(queries.last['to']!).hour, 21);
  });

  testWidgets(
      'empty owner studio offers supported templates and a Baghdad calendar',
      (tester) async {
    const evidence = String.fromEnvironment('OFFERS_NEXT_BATCH_EVIDENCE');
    final boundary = GlobalKey();
    final picked = <MerchantOfferPreset>[];
    addTearDown(() => tester.binding.setSurfaceSize(null));
    if (evidence.isNotEmpty) {
      await tester.runAsync(() async {
        final font = FontLoader('Tajawal')
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Bold.ttf'));
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([font.load(), icons.load()]);
      });
    }
    await tester.binding.setSurfaceSize(const Size(390, 900));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Tajawal'),
      home: RepaintBoundary(
        key: boundary,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: MerchantOffersStudio(
            business: Business(
                id: 'branch',
                name: 'فرع الاختبار',
                email: '',
                businessType: BusinessType.restaurant),
            offers: const [],
            loading: false,
            unavailable: false,
            onRefresh: () {},
            onCreate: () {},
            onFunding: null,
            onUsePreset: picked.add,
            onDeliveryOffers: () => Navigator.of(boundary.currentContext!).push(
                MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                        appBar: AppBar(),
                        body: const Text('مراجعة دعم الفرع')))),
            showOwnerInsights: true,
            buildDetails: (_) => const SizedBox(),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    if (evidence.isNotEmpty) {
      final context = tester.element(find.byType(MerchantOffersStudio));
      await tester.runAsync(() => Future.wait([
            precacheImage(
                const AssetImage('assets/images/wizz-wordmark-blue.png'),
                context),
            precacheImage(
                const AssetImage(
                    'assets/images/offers-template-photo-grid.webp'),
                context),
          ]));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('استخدام القالب').first);
    expect(picked, [MerchantOfferPreset.firstOrder]);
    for (final width in [320.0, 390.0, 820.0, 1024.0, 1280.0]) {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('قوالب جاهزة'), findsOneWidget);
      if (evidence.isNotEmpty && (width == 390 || width == 1280)) {
        await tester.runAsync(() async {
          final view = boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await view.toImage(pixelRatio: 1.5);
          try {
            final bytes =
                await image.toByteData(format: ui.ImageByteFormat.png);
            await File('$evidence/studio-gallery-${width.toInt()}.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
    }
    await tester.tap(find.widgetWithText(ChoiceChip, 'استقطاب وولاء'));
    await tester.pumpAndSettle();
    expect(find.text('ترحيب بأول طلب'), findsOneWidget);
    expect(find.text('مكافأة الزبائن المتكررين'), findsOneWidget);
    expect(find.text('استخدام القالب'), findsNWidgets(3));
    await tester.tap(find.widgetWithText(ChoiceChip, 'توفير التوصيل'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('مراجعة عروض التوصيل'));
    await tester.tap(find.text('مراجعة عروض التوصيل'));
    await tester.pumpAndSettle();
    expect(find.text('مراجعة دعم الفرع'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('الجدول'));
    await tester.pumpAndSettle();
    expect(find.text('فرع الاختبار · توقيت بغداد'), findsOneWidget);
    await tester.tap(find.byTooltip('الأسبوع التالي'));
    await tester.pumpAndSettle();
    expect(find.text('لا توجد عروض مسجّلة لهذا اليوم.'), findsOneWidget);
    await tester.tap(find.text('النتائج'));
    await tester.pumpAndSettle();
    expect(find.text('ستظهر نتائج الفرع بعد إنشاء عرض.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('owner details show real limits and an unavailable budget',
      (tester) async {
    const evidence = String.fromEnvironment('OFFERS_NEXT_BATCH_EVIDENCE');
    final boundary = GlobalKey();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    if (evidence.isNotEmpty) {
      await tester.runAsync(() async {
        final font = FontLoader('Tajawal')
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Tajawal-Bold.ttf'));
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await Future.wait([font.load(), icons.load()]);
      });
    }
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Tajawal'),
      home: RepaintBoundary(
        key: boundary,
        child: Scaffold(
          body: SafeArea(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: MerchantOffersStudio(
                business: Business(
                  id: 'test-branch',
                  name: 'فرع المناذرة',
                  regionName: 'النجف',
                  email: '',
                  businessType: BusinessType.restaurant,
                ),
                offers: [
                  offer('offer-test-01', 'عرض الغداء',
                      status: 'inactive', uses: 2),
                ],
                loading: false,
                unavailable: false,
                onRefresh: () {},
                onCreate: () {},
                onFunding: null,
                showOwnerInsights: true,
                buildDetails: (_) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('عرض الغداء'));
    await tester.pumpAndSettle();
    expect(find.text('بيانات العرض'), findsOneWidget);
    expect(
        find.text('العرض موقوف. تغيير بياناته يحفظه موقوفًا.'), findsOneWidget);
    expect(find.text('الميزانية المتبقية'), findsOneWidget);
    expect(find.text('غير متاح'), findsWidgets);
    expect(find.text('offer-test-01'), findsNothing);
    expect(find.text('مرجع العرض'), findsNothing);
    expect(find.text('مرجع المراجعة'), findsNothing);
    expect(find.text('٢ من ١٠'), findsOneWidget);
    expect(tester.takeException(), isNull);

    Future<void> capture(String size) async {
      if (evidence.isEmpty) return;
      final view =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await view.toImage(pixelRatio: 2);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$evidence/offers-owner-$size.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }

    await capture('phone');
    await tester.binding.setSurfaceSize(const Size(1200, 850));
    await tester.pumpAndSettle();
    expect(find.text('بيانات العرض'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture('wide');
  });
}
