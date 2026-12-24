import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/models/business.dart';
import 'package:whizz_merchants/screens/discount_management_page.dart';
import 'package:whizz_merchants/widgets/owner_offer_preview.dart';

import 'helpers/merchant_identity_token.dart';

void main() {
  const centralCatalogEnabled = bool.fromEnvironment('OFFERS_TEMPLATE_CATALOG_ENABLED');
  testWidgets(
      'owner uses a preset, reviews five steps and saves a scoped draft',
      (tester) async {
    const evidence = String.fromEnvironment('OFFERS_NEXT_BATCH_EVIDENCE');
    final boundary = GlobalKey();
    await tester.binding.setSurfaceSize(const Size(390, 844));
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
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final claims = {
      'sub': 'owner-fixture',
      'exp':
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
    };
    String token(String use) {
      final payload = base64Url.encode(
        utf8.encode(jsonEncode({...claims, 'token_use': use})),
      );
      return 'header.$payload.signature';
    }
    FlutterSecureStorage.setMockInitialValues({
      'secure_id_token': token('id'),
      'secure_access_token': token('access'),
      'secure_user_id': 'owner-fixture',
    });
    SharedPreferences.setMockInitialValues({'business_id': 'test-branch'});
    final changes = <Map<String, dynamic>>[];
    final publications = <Map<String, dynamic>>[];
    final edits = <Map<String, dynamic>>[];
    const activeRevision = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    Map<String, dynamic> publishedOffer() => {
      ...publications.single,
      'discountId': 'published-buy-get',
      'revision': activeRevision,
      'status': 'active',
      'applicable_item_ids': ['test-product'],
    };

    await http.runWithClient(() async {
      await tester.pumpWidget(RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: ThemeData(fontFamily: evidence.isEmpty ? null : 'Tajawal'),
            locale: const Locale('ar'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: DiscountManagementPage(
              business: Business(
                  id: 'test-branch',
                  name: 'فرع الاختبار',
                  email: '',
                  businessType: BusinessType.restaurant),
              orders: const [],
            ),
          )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('القوالب'));
      await tester.pumpAndSettle();
      final winBackCard = find.ancestor(
        of: find.text('عودة بطعم أحلى'),
        matching: find.byType(Card),
      );
      final preset = find.descendant(
        of: winBackCard,
        matching: find.text('استخدام القالب'),
      );
      await tester.ensureVisible(preset);
      await tester.pumpAndSettle();
      await tester.tap(preset);
      await tester.pumpAndSettle();
      final stepTitle = find.byKey(const ValueKey('offer-current-step-title'));
      expect(tester.widget<Text>(stepTitle).data, 'العرض');
      final amount = find.byKey(const ValueKey('discount-fixed-amount'));
      expect(tester.widget<TextFormField>(amount).controller!.text, '3000');
      final title = find.byType(TextFormField).first;
      await tester.ensureVisible(title);
      await tester.enterText(title, 'عرض الاستوديو');
      await tester.ensureVisible(amount);
      await tester.enterText(amount, '۲۵۰۰');
      Future<void> next(String button, String label) async {
        final action = find.widgetWithText(FilledButton, button);
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(stepTitle).data, label);
      }

      await next('متابعة', 'الجمهور والفروع');
      await next('متابعة', 'الجدولة');
      await next('متابعة', 'الميزانية');
      await next('مراجعة العرض', 'المراجعة');
      expect(find.text('عرض الاستوديو'), findsOneWidget);
      for (final width in [320.0, 360.0, 390.0, 430.0, 600.0, 768.0, 820.0, 839.0, 840.0, 940.0, 1024.0, 1280.0, 1366.0]) {
        await tester.binding.setSurfaceSize(Size(width, 844));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (width >= 1024) expect(find.text('ملخص العرض'), findsOneWidget);
        if (evidence.isNotEmpty && (width == 390 || width == 1280)) {
          final view = boundary.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await view.toImage(pixelRatio: 1.5);
            try {
              final bytes =
                  await image.toByteData(format: ui.ImageByteFormat.png);
              await File('$evidence/studio-wizard-${width.toInt()}.png')
                  .writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
      }
      await tester.tap(find.widgetWithText(TextButton, 'حفظ مسودة'));
      await tester.pumpAndSettle();
      expect(changes, hasLength(1));
      expect(changes.single['action'], 'SAVE');
      expect(changes.single['version'], 0);
      expect((changes.single['terms'] as Map)['value'], '۲۵۰۰');
      Navigator.of(tester.element(find.widgetWithText(TextButton, 'حفظ مسودة')))
          .pop();
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();

      final template = find.ancestor(
        of: find.text('اشترِ اثنين والثالث مجانًا'),
        matching: find.byType(Card),
      );
      final useBuyGet = find.descendant(
        of: template,
        matching: find.text('استخدام القالب'),
      );
      Future<void> tapVisible(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      if (const bool.fromEnvironment('OFFERS_MEAL_BUNDLE_ENABLED')) {
        final bundleCard = find.ancestor(of: find.text('وجبة بسعر خاص'), matching: find.byType(Card));
        final useBundle = find.descendant(of: bundleCard, matching: find.text('استخدام القالب'));
        await tapVisible(useBundle);
        await tapVisible(find.text('اختر مكونات الوجبة'));
        await tapVisible(find.widgetWithText(CheckboxListTile, 'صنف الاختبار'));
        await tapVisible(find.widgetWithText(CheckboxListTile, 'صنف جانبي'));
        await tapVisible(find.byType(ElevatedButton).last);
        final quantity = find.byKey(const ValueKey('meal-bundle-quantity-test-side'));
        await tester.enterText(quantity, '٢');
        await tapVisible(find.text('بدائل صنف جانبي'));
        await tapVisible(find.widgetWithText(CheckboxListTile, 'ترقية الاختبار'));
        await tapVisible(find.byType(ElevatedButton).last);
        final upgrade = find.byKey(const ValueKey('meal-bundle-upgrade-test-side-test-upgrade'));
        await tester.enterText(upgrade, '٥٠٠');
        final bundlePrice = find.widgetWithText(TextField, 'سعر الوجبة بالدينار');
        await tester.enterText(bundlePrice, '١٥٠٠');
        await tapVisible(find.widgetWithText(FilledButton, 'حفظ مسودة'));
        expect((changes.last['terms'] as Map)['mealBundle'], {
          'version': 1, 'priceIqd': 1500,
          'components': [
            {'productId': 'test-product', 'quantity': 1},
            {'productId': 'test-side', 'quantity': 2, 'alternatives': [
              {'productId': 'test-upgrade', 'upgradeIqd': 500},
            ]},
          ],
        });
        await tapVisible(find.byType(CloseButton));
        await tapVisible(useBundle);
        await tapVisible(find.widgetWithText(SimpleDialogOption, 'وجبة بسعر خاص'));
        expect(tester.widget<TextField>(bundlePrice).controller!.text, '1500');
        expect(tester.widget<TextFormField>(quantity).initialValue, '2');
        expect(tester.widget<TextFormField>(upgrade).initialValue, '500');
        await tester.enterText(find.widgetWithText(TextFormField, 'كود العرض الخاص'), 'MEAL-٣');
        await tester.enterText(find.widgetWithText(TextField, 'ميزانية المطعم بالدينار'), '٣٠٠٠');
        await tester.pump();
        final publish = find.widgetWithText(FilledButton, 'نشر العرض');
        expect(tester.widget<FilledButton>(publish).onPressed, isNull);
        await tapVisible(find.text('معاينة الوجبة'));
        await tapVisible(find.text('احسب الخصم'));
        Navigator.of(tester.element(find.byType(OwnerOfferPreview))).pop();
        await tester.pumpAndSettle();
        await tapVisible(publish);
        expect(publications.single['mealBundle'], (changes.last['terms'] as Map)['mealBundle']);
        expect(publications.single['privateCode'], 'MEAL-3');
        expect(publications.single['mealBundleReview'], activeRevision);
        expect(find.text('تم نشر العرض.'), findsOneWidget);
        return;
      }

      final giftCard = find.ancestor(
        of: find.text('هدية مع الوجبة'),
        matching: find.byType(Card),
      );
      final useGift = find.descendant(of: giftCard, matching: find.text('استخدام القالب'));
      await tapVisible(useGift);
      final giftSku = find.byType(DropdownButtonFormField<String>);
      await tapVisible(giftSku);
      await tapVisible(find.text('صنف الاختبار').last);
      final giftMinimum = find.widgetWithText(TextField, 'الحد الأدنى للبضائع المؤهلة بالدينار');
      await tester.enterText(giftMinimum, '٢٠٠٠٠');
      await tester.pumpAndSettle();
      if (!const bool.fromEnvironment('OFFERS_MERCHANT_GIFT_ENABLED')) {
        expect(find.text('نشر العرض'), findsNothing);
      }
      await tapVisible(find.widgetWithText(FilledButton, 'حفظ مسودة'));
      expect((changes.last['terms'] as Map)['gift'], {
        'version': 1,
        'productId': 'test-product',
        'minimumPaidIqd': 20000,
      });
      await tapVisible(find.byType(CloseButton));
      await tapVisible(useGift);
      await tapVisible(find.widgetWithText(SimpleDialogOption, 'هدية مع الوجبة'));
      expect(tester.widget<TextField>(giftMinimum).controller!.text, '٢٠٠٠٠');
      expect(find.text('صنف الاختبار'), findsOneWidget);
      if (const bool.fromEnvironment('OFFERS_MERCHANT_GIFT_ENABLED')) {
        final publish = find.widgetWithText(FilledButton, 'نشر العرض');
        expect(tester.widget<FilledButton>(publish).onPressed, isNull);
        final codeField = find.widgetWithText(TextFormField, 'كود العرض الخاص');
        final budgetField = find.widgetWithText(TextField, 'ميزانية المطعم بالدينار');
        await tester.enterText(codeField, 'GIFT-٧');
        await tester.enterText(budgetField, '٣٠٠٠');
        await tester.pump();
        await tapVisible(publish);
        expect(publications.single['gift'], (changes.last['terms'] as Map)['gift']);
        expect(publications.single['privateCode'], 'GIFT-7');
        expect(publications.single['selfBudgetIqd'], 3000);
        expect(find.text('تم نشر العرض.'), findsOneWidget);
        await tapVisible(find.byType(CloseButton));
        expect(tester.takeException(), isNull);
        return;
      }
      await tapVisible(find.byType(CloseButton));

      await tapVisible(useBuyGet);
      await tapVisible(find.widgetWithText(SimpleDialogOption, 'إنشاء عرض جديد'));
      final saveBenefit = find.widgetWithText(FilledButton, 'حفظ مسودة');
      expect(tester.widget<FilledButton>(saveBenefit).onPressed, isNull);
      await tapVisible(find.text('اختر صنفًا واحدًا'));
      await tapVisible(find.widgetWithText(CheckboxListTile, 'صنف الاختبار'));
      await tapVisible(find.byType(ElevatedButton).last);
      final limit = find.widgetWithText(
          TextFormField, 'أقصى عدد مرات تطبيق العرض في الطلب');
      await tester.enterText(limit, '٣');
      await tapVisible(saveBenefit);
      final benefitChange = changes.last;
      expect(benefitChange['action'], 'SAVE');
      expect((benefitChange['terms'] as Map)['buyGet'], {
        'version': 1,
        'productId': 'test-product',
        'lineId': 'test-product',
        'buyQuantity': 2,
        'freeQuantity': 1,
        'maxGroups': 3,
      });

      await tapVisible(find.byType(CloseButton));
      await tapVisible(useBuyGet);
      await tapVisible(find.widgetWithText(
          SimpleDialogOption, 'اشترِ اثنين والثالث مجانًا'));
      expect(tester.widget<TextFormField>(limit).initialValue, '3');
      expect(find.text('الأصناف المختارة: 1'), findsOneWidget);

      if (const bool.fromEnvironment('OFFERS_BUY_GET_ENABLED')) {
        final publish = find.widgetWithText(FilledButton, 'نشر العرض');
        expect(tester.widget<FilledButton>(publish).onPressed, isNull);
        await tester.enterText(
            find.widgetWithText(TextFormField, 'كود العرض الخاص'), 'PAIR-٣');
        await tester.enterText(
            find.widgetWithText(TextField, 'ميزانية المطعم بالدينار'), '٢٠٠٠');
        await tester.pump();
        await tapVisible(publish);
        expect(publications.single['privateCode'], 'PAIR-3');
        expect(publications.single['selfBudgetIqd'], 2000);
        expect(publications.single['buyGet'],
            (benefitChange['terms'] as Map)['buyGet']);
        expect(find.text('تم نشر العرض.'), findsOneWidget);
        await tapVisible(find.byType(CloseButton));
        await tapVisible(find.text('عروضي').first);
        final offerTitle = publications.single['title'] as String;
        await tapVisible(find.text('التمويل المشترك').first);
        final fundingOffer = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.widgetWithText(ListTile, offerTitle),
        );
        await tapVisible(fundingOffer);
        expect(find.text('تمويل العرض'), findsOneWidget);
        expect(find.text('طلب مساهمة من وزز'), findsOneWidget);
        Navigator.of(tester.element(find.text('تمويل العرض'))).pop();
        await tester.pumpAndSettle();
        await tapVisible(find.text(offerTitle).first);
        final edit = find.byTooltip('تعديل الخصم');
        final detail = find.byKey(const PageStorageKey(
          'offer-detail-published-buy-get',
        ));
        await tester.scrollUntilVisible(
          edit,
          240,
          scrollable: find.descendant(
            of: detail,
            matching: find.byType(Scrollable),
          ).first,
        );
        await tapVisible(edit);
        expect(tester.widget<TextFormField>(limit).initialValue, '3');
        expect(find.text('ميزانية المطعم بالدينار'), findsNothing);
        await tester.enterText(limit, '٤');
        await tapVisible(find.widgetWithText(FilledButton, 'حفظ شروط العرض'));
        expect(edits.single.keys, unorderedEquals(['title', 'buyGet']));
        expect((edits.single['buyGet'] as Map)['maxGroups'], 4);
        expect(find.text('حُفظت شروط العرض.'), findsOneWidget);
      }

      expect(tester.takeException(), isNull);
    },
        () => MockClient((request) async {
              final path = request.url.path;
              final draftRequest =
                  request.url.queryParameters['view'] == 'drafts';
              Object data;
              if (draftRequest) {
                expect(
                    request.url.queryParameters['businessId'], 'test-branch');
                if (request.method == 'GET') {
                  data = {
                    'success': true,
                    'drafts': [
                      for (final change in changes)
                        if ((change['terms'] as Map).containsKey('buyGet') ||
                            (change['terms'] as Map).containsKey('gift') ||
                            (change['terms'] as Map).containsKey('mealBundle'))
                          {
                            'id': change['id'],
                            'version': 1,
                            'terms': change['terms']
                          },
                    ]
                  };
                } else {
                  final change =
                      jsonDecode(request.body) as Map<String, dynamic>;
                  changes.add(change);
                  data = {
                    'success': true,
                    'draft': {'version': 1}
                  };
                }
              } else if (path.endsWith('/commercial-agreements')) {
                final params = request.url.queryParameters;
                expect(params['businessId'], 'test-branch');
                data = switch (params['view']) {
                  'offer-funding' => {
                      'items': [],
                      'canSubmitFundingProposal': true,
                    },
                  'goods-funding-proposal' => {
                      'eligible': {'maximumMerchantIqd': 2000},
                    },
                  _ => {'items': []},
                };
                if (params.containsKey('view')) {
                  expect(params['campaignId'], 'published-buy-get');
                }
              } else if (path.endsWith('/discounts/validate-discount')) {
                final body = jsonDecode(request.body) as Map<String, dynamic>;
                expect(body['previewTerms']['mealBundle'], (changes.last['terms'] as Map)['mealBundle']);
                expect(body['items'], hasLength(2));
                data = {'success':true,'previewOnly':true,'eligible':true,'mealBundleReview':activeRevision,'goodsGrossMinor':3000000,
                  'discountMinor':1500000,'customerGoodsMinor':1500000};
              } else if (path.endsWith('/discounts')) {
                if (request.method == 'POST') {
                  publications
                      .add(jsonDecode(request.body) as Map<String, dynamic>);
                  return http.Response('{"success":true,"discount":{}}', 201);
                }
                expect(request.method, 'GET');
                data = {'success': true, 'discounts': [
                  if (publications.isNotEmpty) publishedOffer(),
                ]};
              } else if (path.endsWith('/discounts/published-buy-get')) {
                expect(request.method, 'PUT');
                expect(request.url.queryParameters['baseRevision'], activeRevision);
                expect(request.url.queryParameters['businessId'], 'test-branch');
                edits.add(jsonDecode(request.body) as Map<String, dynamic>);
                data = {'success': true, 'discount': {...publishedOffer(), ...edits.single}};
              } else if (path.contains('/categories/')) {
                data = {'success': true, 'categories': []};
              } else if (path.endsWith('/products')) {
                data = {
                  'success': true,
                  'products': [
                    {
                      'id': 'test-product',
                      'businessId': 'test-branch',
                      'isAvailable': true,
                      'name': 'صنف الاختبار',
                      'price': 1000
                    },
                    if (const bool.fromEnvironment('OFFERS_MEAL_BUNDLE_ENABLED')) ...[
                      {'id':'test-side','businessId':'test-branch','isAvailable':true,
                        'name':'صنف جانبي','price':1000},
                      {'id':'test-upgrade','businessId':'test-branch','isAvailable':true,
                        'name':'ترقية الاختبار','price':2000},
                    ],
                  ]
                };
              } else {
                fail('Unexpected request ${request.method} $path');
              }
              return http.Response(jsonEncode(data), 200,
                  headers: {'content-type': 'application/json; charset=utf-8'});
            }));
  }, skip: centralCatalogEnabled);
  testWidgets('central gift opens for an owner session without a cached user ID',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    FlutterSecureStorage.setMockInitialValues({
      'secure_id_token': merchantIdentityToken('id', subject: 'owner-fixture'),
      'secure_access_token':
          merchantIdentityToken('access', subject: 'owner-fixture'),
    });
    SharedPreferences.setMockInitialValues({'business_id': 'test-branch'});
    const template = {
      'templateId': 'central-gift',
      'available': true,
      'schemaVersion': 1,
      'version': 2,
      'benefitKind': 'gift',
      'title': 'هدية مركزية',
      'description': 'عرض من كتالوج المنصة',
      'goalId': 'sales',
      'fields': {
        'giftItem': {'mode': 'requiredSelection'},
        'minimumOrder': {'mode': 'fixed', 'value': 12000},
        'privateCodeRequired': {'mode': 'fixed', 'value': true},
      },
    };
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DiscountManagementPage(
          business: Business(
            id: 'test-branch',
            name: 'فرع الاختبار',
            email: '',
            businessType: BusinessType.restaurant,
          ),
          orders: const [],
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('القوالب'));
      await tester.pumpAndSettle();
      final useTemplate = find.widgetWithText(TextButton, 'استخدام القالب');
      expect(tester.widget<TextButton>(useTemplate).onPressed, isNotNull);
      await tester.ensureVisible(useTemplate);
      await tester.pumpAndSettle();
      await tester.tap(useTemplate);
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == 'هدية مركزية',
        ),
        findsOneWidget,
      );
      final minimum = find.widgetWithText(
        TextField, 'الحد الأدنى للبضائع المؤهلة بالدينار',
      );
      expect(tester.widget<TextField>(minimum).controller!.text, '12000');
      expect(tester.widget<TextField>(minimum).readOnly, isTrue);
      expect(find.textContaining('يُنشر العرض بكود خاص'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, () => MockClient((request) async {
      final params = request.url.queryParameters;
      final response = switch (params['view']) {
        'offer-templates' when params['templateId'] != null => {
          'template': template,
          'editor': {
            'businessId': 'test-branch',
            'defaults': {'minimumOrder': 12000, 'privateCodeRequired': true},
            'requiredSelections': ['giftItem'],
          },
        },
        'offer-templates' => {'templates': [template]},
        'drafts' => {'drafts': []},
        _ => {'discounts': [], 'products': [], 'categories': []},
      };
      return http.Response(
        jsonEncode({'success': true, ...response}), 200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }));
  }, skip: !(centralCatalogEnabled &&
      const bool.fromEnvironment('OFFERS_MERCHANT_GIFT_ENABLED')));
}
