import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/product.dart';
import '../utils/product_numbers.dart';

typedef PriceOffer = Future<Map<String, dynamic>> Function(
    List<Map<String, dynamic>> items);

class OwnerOfferPreview extends StatefulWidget {
  const OwnerOfferPreview(
      {super.key,
      required this.products,
      required this.price,
      this.plannedSelfFundedBudgetIqd,
      this.proposedSharedBudgetIqd,
      this.initialQuantities = const {},
      this.title = 'معاينة تكلفة الخصم'});

  final String title;

  final List<Product> products;
  final PriceOffer price;
  final int? plannedSelfFundedBudgetIqd;
  final ({int? merchant, int platform})? proposedSharedBudgetIqd;
  final Map<String, int> initialQuantities;

  @override
  State<OwnerOfferPreview> createState() => _OwnerOfferPreviewState();
}

class _OfferItem {
  _OfferItem(this.product, this.quantity, this.options);

  final Product product;
  int quantity;
  final Map<String, List<String>> options;

  String get configuration => jsonEncode([
        product.id,
        for (final key in (options.keys.toList()..sort()))
          if (options[key]!.isNotEmpty) [key, options[key]!.toList()..sort()],
      ]);

  Map<String, dynamic> toJson() => {
        'productId': product.id,
        'quantity': quantity,
        if (options.values.any((values) => values.isNotEmpty))
          'selectedOptions': options,
      };
}

class _OwnerOfferPreviewState extends State<OwnerOfferPreview> {
  final _items = <_OfferItem>[];
  Map<String, dynamic>? _result;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    for (final product in widget.products) {
      final quantity = widget.initialQuantities[product.id];
      if (quantity != null) _items.add(_OfferItem(product, quantity, {}));
    }
  }

  Future<void> _addItem() async {
    final item = await showDialog<_OfferItem>(
      context: context,
      builder: (_) => _OfferItemPicker(products: widget.products),
    );
    if (!mounted || item == null) return;
    setState(() {
      final same = _items
          .where((existing) => existing.configuration == item.configuration)
          .firstOrNull;
      _error = null;
      _result = null;
      if (same == null) {
        _items.add(item);
      } else if (same.quantity + item.quantity <= 1000) {
        same.quantity += item.quantity;
      } else {
        _error = 'الكمية لهذه التشكيلة تتجاوز حد المعاينة.';
      }
    });
  }

  Future<void> _price() async {
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final result =
          await widget.price(_items.map((item) => item.toJson()).toList());
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (mounted) {
        setState(() => _error = error is StateError
            ? error.message
            : 'تعذرت معاينة الخصم. أعد المحاولة.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _amount(String label, String key) {
    final minor = _result?[key];
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      trailing:
          Text(minor is int ? formatProductAmount(minor / 1000) : 'غير متاح'),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(widget.title),
        content: SizedBox(
          width: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'مثال من كتالوج الفرع وفق قاعدة التقريب الحالية. أهلية الزبون وحصص التمويل تُحددان عند الطلب.'),
              if (widget.plannedSelfFundedBudgetIqd case final budget?)
                Text('مخصص الفرع المخطّط: ${formatProductAmount(budget)}'),
              if (widget.proposedSharedBudgetIqd case final proposed?) ...[
                const Text('مخصصات الفرع المقترحة'),
                Text('المطعم: ${proposed.merchant == null ? 'غير محدد' : formatProductAmount(proposed.merchant!)}'),
                Text('مساهمة وزز المطلوبة: ${formatProductAmount(proposed.platform)}'),
                const Text(
                    'تُحسب حصة كل طرف لكل طلب عند صدور اتفاقية تمويل معتمدة لهذا الفرع.'),
              ],
              if (_result?['eligible'] == false && widget.initialQuantities.isNotEmpty)
                const Text('هذه السلة لا تتضمن باقة مكتملة بتوفير صالح.'),
              const SizedBox(height: 12),
              for (final item in _items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${item.quantity} × ${item.product.name}'),
                  subtitle: item.options.values.any((v) => v.isNotEmpty)
                      ? Text(_optionLabels(item))
                      : null,
                  trailing: IconButton(
                    tooltip: 'إزالة الصنف',
                    icon: const Icon(Icons.close),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _items.remove(item);
                              _result = null;
                              _error = null;
                            }),
                  ),
                ),
              OutlinedButton.icon(
                onPressed:
                    _busy || _items.length >= 40 || widget.products.isEmpty
                        ? null
                        : _addItem,
                icon: const Icon(Icons.add),
                label: const Text('أضف صنفًا'),
              ),
              if (widget.products.isEmpty)
                const Text('لا توجد أصناف متاحة للمعاينة.'),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              if (_result != null) ...[
                if (_result?['customerEligibilityChecked'] == false)
                  const Text(
                      'هذه معاينة للمبلغ. يتحقق الدفع من أهلية حساب الزبون للعرض.'),
                if (_result?['addressEligibilityChecked'] == false)
                  const Text('يتحقق الدفع من منطقة عنوان التوصيل.'),
                if (_result?['giftPreview'] case final Map gift) ...[
                  if ((gift['paidBaseMinor'], gift['minimumMinor'])
                      case (final int base, final int minimum))
                    Text(
                        'قيمة الأصناف المؤهلة ${formatProductAmount(base / 1000)}'
                        ' من الحد الأدنى ${formatProductAmount(minimum / 1000)}.'),
                  if (gift['eligible'] == true)
                    Text(
                        'هدية واحدة · ${widget.products.where((p) => p.id == gift['productId']).firstOrNull?.name ?? 'الصنف المحدد'}')
                  else
                    const Text('السلة دون الحد الأدنى للأصناف المؤهلة.'),
                  for (final option in (gift['optionSummary'] as List? ?? const []).whereType<String>())
                    Text(option),
                  _amount('القيمة المرجعية للهدية', 'discountMinor'),
                ] else ...[
                  _amount('قيمة الأصناف', 'goodsGrossMinor'),
                  _amount('خصم الأصناف', 'discountMinor'),
                ],
                if (_result?['mealBundleUpgradeMinor'] != null)
                  _amount('فرق الترقية داخل الباقة', 'mealBundleUpgradeMinor'),
                if (_result?['mealBundleMaximumDiscountMinor'] != null)
                  _amount('أعلى خصم مع البدائل المختارة', 'mealBundleMaximumDiscountMinor'),
                _amount('ما يدفعه الزبون للأصناف', 'customerGoodsMinor'),
                if (_result?['fundingPreview']
                    case final Map<String, dynamic> funding) ...[
                  const SizedBox(height: 12),
                  Text('اتفاقية التمويل المعتمدة · الإصدار ${funding['version']}'),
                  for (final entry in {
                    'حصة المطعم': funding['merchantMinor'],
                    'حصة وزز': funding['platformMinor'],
                  }.entries)
                    if (entry.value case final int minor)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(entry.key),
                        trailing: Text(formatProductAmount(minor / 1000)),
                      ),
                  if (funding['budgetAvailable'] == false)
                    const Text('المخصص المتبقي لا يكفي لتمويل هذه السلة.'),
                ],
                if (widget.plannedSelfFundedBudgetIqd case final budget?)
                  if ((_result?['mealBundleMaximumDiscountMinor'] ?? _result?['discountMinor']) case final int discountMinor)
                    if (discountMinor > budget * 1000)
                      const Text(
                          'قيمة خصم هذه السلة تتجاوز مخصص الفرع المخطّط.'),
                if (widget.proposedSharedBudgetIqd case final proposed?)
                  if ((proposed.merchant, _result?['discountMinor'])
                      case (final int merchant, final int discountMinor))
                    if (discountMinor > (merchant + proposed.platform) * 1000)
                      const Text(
                          'قيمة خصم هذه السلة تتجاوز مجموع المخصصات المقترحة للفرع.'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إغلاق')),
          FilledButton(
            onPressed: _items.isEmpty || _busy ? null : _price,
            child: const Text('احسب الخصم'),
          ),
        ],
      );
}

List<Map<String, dynamic>> _options(Map<String, dynamic> group) =>
    (group['options'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .toList();

String _optionLabels(_OfferItem item) => [
      for (final group in item.product.optionGroups)
        for (final option in _options(group))
          if (item.options[group['id']]?.contains(option['id']) == true)
            '${option['name']} × ${item.options[group['id']]!.where((id) => id == option['id']).length}',
    ].join(' · ');

Future<({String productId, Map<String, List<String>> options})?>
    pickOwnerOfferGift(
  BuildContext context, {
  required List<Product> products,
  String? productId,
  required Map<String, List<String>> options,
}) async {
  final item = await showDialog<_OfferItem>(
    context: context,
    builder: (_) => _OfferItemPicker(
      products: products,
      gift: true,
      initialProductId: productId,
      initialOptions: options,
    ),
  );
  if (item == null) return null;
  return (productId: item.product.id, options: item.options);
}

class _OfferItemPicker extends StatefulWidget {
  const _OfferItemPicker({
    required this.products,
    this.gift = false,
    this.initialProductId,
    this.initialOptions = const {},
  });

  final List<Product> products;
  final bool gift;
  final String? initialProductId;
  final Map<String, List<String>> initialOptions;

  @override
  State<_OfferItemPicker> createState() => _OfferItemPickerState();
}

class _OfferItemPickerState extends State<_OfferItemPicker> {
  Product? _product;
  final _quantity = TextEditingController(text: '1');
  final _optionsByGroup = <String, List<String>>{};

  @override
  void initState() {
    super.initState();
    _product = widget.products
        .where((product) => product.id == widget.initialProductId)
        .firstOrNull;
    for (final group in _product?.optionGroups ?? <Map<String, dynamic>>[]) {
      final id = group['id'];
      if (id is! String) continue;
      final available = _options(group)
          .where((option) => option['isAvailable'] == true)
          .map((option) => option['id'])
          .toSet();
      _optionsByGroup[id] = (widget.initialOptions[id] ?? [])
          .where(available.contains)
          .toList();
    }
  }

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groups = _product?.optionGroups ?? [];
    final quantity =
        int.tryParse(asciiProductDigits(_quantity.text.trim())) ?? 0;
    final complete = _product != null &&
        quantity >= 1 &&
        quantity <= 1000 &&
        groups.every((group) =>
            group['required'] != true ||
            (_optionsByGroup[group['id']]?.isNotEmpty ?? false));
    return AlertDialog(
      title: Text(widget.gift ? 'اختر الهدية وخياراتها' : 'إضافة صنف للمعاينة'),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButton<Product>(
              isExpanded: true,
              value: _product,
              hint: const Text('اختر صنفًا من الفرع'),
              items: widget.products
                  .map((product) => DropdownMenuItem(
                        value: product,
                        child:
                            Text(product.name, overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (value) => setState(() {
                _product = value;
                _optionsByGroup.clear();
              }),
            ),
            if (!widget.gift)
              TextField(
                controller: _quantity,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'عدد القطع'),
              ),
            for (final group in groups)
              if (group['id'] is String) ...[
                const SizedBox(height: 12),
                Text(
                    '${group['title']}${group['required'] == true ? ' · مطلوب' : ''}'),
                for (final option in _options(group))
                  if (option['id'] is String && option['isAvailable'] == true)
                    _choice(group, option),
              ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('رجوع')),
        FilledButton(
          onPressed: complete
              ? () => Navigator.pop(
                    context,
                    _OfferItem(_product!, quantity, {
                      for (final entry in _optionsByGroup.entries)
                        if (entry.value.isNotEmpty)
                          entry.key: List<String>.of(entry.value),
                    }),
                  )
              : null,
          child: Text(widget.gift ? 'اختيار الهدية' : 'إضافة'),
        ),
      ],
    );
  }

  Widget _choice(Map<String, dynamic> group, Map<String, dynamic> option) {
    final groupId = group['id'] as String;
    final optionId = option['id'] as String;
    final chosen = _optionsByGroup[groupId] ?? const <String>[];
    final count = chosen.where((id) => id == optionId).length;
    final max = group['maxSelections'] as int? ?? 1;
    final multiples = option['extraUnitPrice'] is num;
    final maxUnits = multiples ? (option['maxQuantity'] as int? ?? 40) : 1;
    void change(int next) => setState(() {
          _optionsByGroup[groupId] = [
            if (max > 1 || next == 0) ...chosen.where((id) => id != optionId),
            ...List.filled(next, optionId),
          ];
        });
    if (!multiples) {
      return CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text('${option['name']}'),
        value: count > 0,
        onChanged: count == 0 && max > 1 && chosen.toSet().length >= max
            ? null
            : (value) => change(value == true ? 1 : 0),
      );
    }
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text('${option['name']}'),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            tooltip: 'إنقاص الكمية',
            onPressed: count > 0 ? () => change(count - 1) : null,
            icon: const Icon(Icons.remove)),
        Text('$count'),
        IconButton(
            tooltip: 'زيادة الكمية',
            onPressed: count < maxUnits &&
                    (count > 0 || max == 1 || chosen.toSet().length < max)
                ? () => change(count + 1)
                : null,
            icon: const Icon(Icons.add)),
      ]),
    );
  }
}
