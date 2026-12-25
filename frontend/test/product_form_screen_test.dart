import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/models/product.dart';
import 'package:whizz_merchants/providers/product_provider_riverpod.dart';
import 'package:whizz_merchants/screens/add_product_screen.dart';
import 'package:whizz_merchants/screens/edit_product_screen.dart';
import 'package:whizz_merchants/screens/product_form_screen.dart';

Product fixture() => Product.fromJson({
      'productId': 'p',
      'businessId': 'b',
      'name': 'برغر',
      'description': 'وصف محفوظ',
      'price': 3000,
      'categoryId': 'c',
      'imageUrl': 'https://example.invalid/old.jpg',
      'isAvailable': false,
      'stock': 7,
      'barcode': '12345',
      'optionGroups': [
        {
          'id': 'g',
          'title': 'إضافات',
          'required': false,
          'maxSelections': 1,
          'options': [
            {'id': 'o', 'name': 'جبن', 'extraPrice': 500, 'isAvailable': true}
          ]
        }
      ]
    });

class FormFake extends ProductNotifier {
  final List<Product> writes = [];
  FormFake(super.ref) : super(businessId: 'b') {
    state = ProductState(products: [
      fixture()
    ], categories: [
      ProductCategory.fromJson({'categoryId': 'c', 'categoryName': 'وجبات'}),
      ProductCategory.fromJson({
        'categoryId': 'branch-desserts',
        'categoryName': 'آيس كريم',
        'businessId': 'b',
      }),
    ]);
  }
  @override
  Future<void> loadCategories(String type, {bool force = false}) async {}
  @override
  Future<bool> updateProduct(Product p) async {
    writes.add(p);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    state =
        state.copyWith(error: const ProductError(message: 'تعذر الحفظ مؤقتًا'));
    return false;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'business_id': 'b'}));
  Future<FormFake> mount(WidgetTester t, Widget child) async {
    t.view.physicalSize = const Size(900, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    late FormFake fake;
    await t.pumpWidget(ProviderScope(overrides: [
      productProviderRiverpod.overrideWith((ref) => fake = FormFake(ref))
    ], child: MaterialApp(home: child)));
    await t.pumpAndSettle();
    return fake;
  }

  testWidgets('add and edit entry points use identical shared form', (t) async {
    await mount(t, const AddProductScreen(businessId: 'b'));
    expect(find.byType(ProductFormScreen), findsOneWidget);
    expect(find.text('إضافة منتج'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    await mount(t, EditProductScreen(product: fixture()));
    expect(find.byType(ProductFormScreen), findsOneWidget);
    expect(find.text('تعديل المنتج'), findsOneWidget);
    expect(find.text('برغر'), findsOneWidget);
    expect(find.text('وصف محفوظ'), findsOneWidget);
    expect(find.text('٣٠٠٠'), findsOneWidget);
  });
  testWidgets('product form keeps typing focus and the save action above the keyboard',
      (t) async {
    await mount(t, EditProductScreen(product: fixture()));
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetViewInsets);
    await t.pumpAndSettle();

    final name = find.widgetWithText(TextFormField, 'اسم المنتج *');
    await t.ensureVisible(name);
    await t.enterText(name, 'برغر بالجبن');
    final field = find.descendant(of: name, matching: find.byType(EditableText));
    expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);

    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    expect(t.widget<EditableText>(field).controller.text, 'برغر بالجبن');
    expect(t.getBottomLeft(find.byKey(const ValueKey('product-save'))).dy,
        lessThan(844 - 300));

    await t.tapAt(const Offset(5, 120));
    await t.pump();
    expect(t.widget<EditableText>(field).focusNode.hasFocus, isFalse);

    t.view.resetViewInsets();
    await t.pumpAndSettle();
    final additions = find.text('إضافات يختارها الزبون');
    await t.ensureVisible(additions);
    await t.tap(additions);
    await t.pumpAndSettle();
    final price = find.byKey(const ValueKey('price_o'));
    await t.ensureVisible(price);
    await t.enterText(price, '١٠٠٠');
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.pumpAndSettle();
    final priceField =
        find.descendant(of: price, matching: find.byType(EditableText));
    expect(t.widget<EditableText>(priceField).focusNode.hasFocus, isTrue);
    expect(t.widget<EditableText>(priceField).controller.text, '١٠٠٠');
    await t.tap(find.byTooltip('إخفاء لوحة المفاتيح'));
    await t.pump();
    expect(t.widget<EditableText>(priceField).focusNode.hasFocus, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'failed save preserves image stock options and inputs; double tap submits once',
      (t) async {
    final original = fixture();
    final fake =
        await mount(t, ProductFormScreen(product: original, businessId: 'b'));
    await t.enterText(
        find.byWidgetPredicate(
            (w) => w is TextFormField && w.controller?.text == '٣٠٠٠'),
        '٤٬٥٠٠');
    final save = find.byKey(const ValueKey('product-save'));
    await t.tap(save);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('product-save')));
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(fake.writes, hasLength(1));
    final p = fake.writes.single;
    expect(p.price, 4500);
    expect(p.imageUrls, original.imageUrls);
    expect(p.optionGroups, original.optionGroups);
    expect(p.barcode, '12345');
    expect(p.stock, 7);
    expect(p.isAvailable, false);
    await t.scrollUntilVisible(find.text('تعذر الحفظ مؤقتًا'), 400,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('تعذر الحفظ مؤقتًا'), findsOneWidget);
    expect(find.byType(ProductFormScreen), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'zero price blocks update before network; stored product remains unchanged',
      (t) async {
    final original = fixture();
    final fake =
        await mount(t, ProductFormScreen(product: original, businessId: 'b'));
    await t.enterText(
        find.byWidgetPredicate(
            (w) => w is TextFormField && w.controller?.text == '٣٠٠٠'),
        '0');
    await t.tap(find.byKey(const ValueKey('product-save')));
    await t.pumpAndSettle();
    expect(fake.writes, isEmpty);
    expect(original.price, 3000);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'menu search separates branch and public sections and saves the selected ID',
      (t) async {
    final fake =
        await mount(t, ProductFormScreen(product: fixture(), businessId: 'b'));
    final field = find.byIcon(Icons.keyboard_arrow_down_rounded);
    await t.ensureVisible(field);
    await t.tap(field);
    await t.pumpAndSettle();

    expect(find.text('أقسام الفرع'), findsOneWidget);
    expect(find.text('الأقسام العامة'), findsOneWidget);
    expect(find.text('إنشاء قسم خاص بالفرع'), findsOneWidget);
    final search = find.widgetWithText(TextField, 'ابحث عن قسم');
    await t.enterText(search, 'ايس');
    await t.pumpAndSettle();
    expect(find.text('الأقسام العامة'), findsNothing);
    await t.tap(find.widgetWithText(ListTile, 'آيس كريم'));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('product-save')));
    await t.pumpAndSettle();
    expect(fake.writes.single.categoryId, 'branch-desserts');
    expect(t.takeException(), isNull);
  });

  testWidgets('sizes use one editor and preserve the separate add-on groups',
      (t) async {
    final original = fixture();
    final fake =
        await mount(t, ProductFormScreen(product: original, businessId: 'b'));
    final sizes = find.text('للمنتج أحجام بأسعار مختلفة');
    await t.ensureVisible(sizes);
    await t.tap(sizes);
    await t.pumpAndSettle();
    final prices = find.widgetWithText(TextFormField, 'السعر الكامل (د.ع)');
    expect(prices, findsNWidgets(3));
    await t.enterText(prices.at(1), '٤٬٥٠٠');
    await t.enterText(prices.at(2), '۶۰۰۰');
    await t.tap(find.text('اعتماد الأحجام والأسعار'));
    await t.pumpAndSettle();

    expect(find.text('السعر يبدأ من ٣٬٠٠٠ د.ع'), findsOneWidget);
    expect(find.text('السعر بالدينار العراقي *'), findsNothing);
    final additions = find.text('إضافات يختارها الزبون');
    await t.ensureVisible(additions);
    await t.tap(additions);
    await t.pumpAndSettle();
    expect(find.text('جبن'), findsOneWidget);
    expect(find.text('صغير'), findsNothing);

    await t.tap(find.byKey(const ValueKey('product-save')));
    await t.pumpAndSettle();
    final saved = fake.writes.single;
    expect(saved.price, 3000);
    expect(saved.optionGroups.first, original.optionGroups.single);
    final group = saved.optionGroups.last;
    expect(group['required'], true);
    expect(group['maxSelections'], 1);
    expect((group['options'] as List).map((o) => o['extraPrice']),
        [0, 1500, 3000]);
  });
}
