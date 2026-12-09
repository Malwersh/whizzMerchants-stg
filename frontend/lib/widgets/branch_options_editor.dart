import '../utils/product_numbers.dart';
import 'dart:convert';
import 'package:flutter/material.dart';

class BranchOptionsEditor extends StatelessWidget {
  final List<Map<String, dynamic>> value;
  final ValueChanged<List<Map<String, dynamic>>> onChanged;
  final bool enabled;
  final bool showHeading;
  final int maxGroups;
  const BranchOptionsEditor(
      {super.key,
      required this.value,
      required this.onChanged,
      this.enabled = true,
      this.showHeading = true,
      this.maxGroups = 20});
  static int _sequence = 0;
  String _id() => 'opt_${DateTime.now().microsecondsSinceEpoch}_${_sequence++}';
  void _change(void Function(List<dynamic>) edit) {
    final copy = jsonDecode(jsonEncode(value)) as List;
    edit(copy);
    for (final group in copy) {
      for (final option in group['options']) {
        if (option['extraUnitPrice'] != null) {
          option['extraPrice'] =
              option['includedQuantity'] > 0 ? 0 : option['extraUnitPrice'];
        }
      }
    }
    onChanged(copy.map((v) => Map<String, dynamic>.from(v)).toList());
  }

  @override
  Widget build(BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    String t(String en, String arabic) => ar ? arabic : en;
    final colors = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showHeading) ...[
        Text(t('Branch options', 'خيارات الفرع'),
            style: Theme.of(context).textTheme.titleMedium),
        Text(t('Prices and availability apply to this branch only.',
            'الأسعار والتوفر خاصان بهذا الفرع فقط.')),
      ],
      for (var g = 0; g < value.length; g++)
        Card.outlined(
            key: ValueKey(value[g]['id']),
            margin: const EdgeInsets.only(bottom: 12),
            color: colors.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                TextFormField(
                    key: ValueKey('title_${value[g]['id']}'),
                    initialValue: value[g]['title'],
                    enabled: enabled,
                    decoration: InputDecoration(
                        labelText: t('Group name', 'اسم المجموعة')),
                    validator: (v) =>
                        v == null || v.trim().isEmpty || v.length > 150
                            ? t('Enter a group name (max 150 characters)',
                                'أدخل اسم المجموعة (150 حرفاً كحد أقصى)')
                            : null,
                    onChanged: (v) => _change((rows) => rows[g]['title'] = v)),
                CheckboxListTile(
                    title: Text(t('Selection required', 'الاختيار مطلوب')),
                    value: value[g]['required'] == true,
                    onChanged: enabled
                        ? (v) => _change((rows) => rows[g]['required'] = v)
                        : null),
                Row(children: [
                  Expanded(
                      child: Text(t(
                          'Maximum choices: ${value[g]['maxSelections']}',
                          'أقصى عدد للاختيارات: ${arabicProductDigits(value[g]['maxSelections'].toString())}'))),
                  IconButton(
                      tooltip: t('Fewer choices', 'تقليل الاختيارات'),
                      icon: const Icon(Icons.remove),
                      onPressed: enabled && value[g]['maxSelections'] > 1
                          ? () => _change((rows) => rows[g]['maxSelections']--)
                          : null),
                  IconButton(
                      tooltip: t('More choices', 'زيادة الاختيارات'),
                      icon: const Icon(Icons.add),
                      onPressed: enabled &&
                              value[g]['maxSelections'] <
                                  (value[g]['options'] as List).length
                          ? () => _change((rows) => rows[g]['maxSelections']++)
                          : null),
                ]),
                for (var o = 0; o < (value[g]['options'] as List).length; o++)
                  Container(
                      key: ValueKey(value[g]['options'][o]['id']),
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextFormField(
                                key: ValueKey(
                                    'name_${value[g]['options'][o]['id']}'),
                                initialValue: value[g]['options'][o]['name'],
                                enabled: enabled,
                                decoration: InputDecoration(
                                    labelText: t('Option name', 'اسم الخيار')),
                                validator: (v) => v == null ||
                                        v.trim().isEmpty ||
                                        v.length > 150
                                    ? t('Enter an option name',
                                        'أدخل اسم الخيار')
                                    : null,
                                onChanged: (v) => _change((rows) =>
                                    rows[g]['options'][o]['name'] = v)),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(t(
                                  'Allow quantities', 'السماح باختيار الكمية')),
                              value: value[g]['options'][o]['extraUnitPrice'] !=
                                  null,
                              onChanged: enabled
                                  ? (active) => _change((rows) {
                                        final option = rows[g]['options'][o];
                                        if (active) {
                                          option['extraUnitPrice'] =
                                              option['extraPrice'];
                                          option['includedQuantity'] = 1;
                                        } else {
                                          option['extraPrice'] =
                                              option.remove('extraUnitPrice');
                                          option.remove('includedQuantity');
                                          option.remove('maxQuantity');
                                        }
                                      })
                                  : null,
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                                key: ValueKey(
                                    'price_${value[g]['options'][o]['id']}'),
                                initialValue: arabicProductDigits((value[g]
                                            ['options'][o]['extraUnitPrice'] ??
                                        value[g]['options'][o]['extraPrice'])
                                    .toString()),
                                enabled: enabled,
                                keyboardType: const TextInputType.numberWithOptions(
                                    decimal: true),
                                inputFormatters: [arabicProductDigitInput],
                                decoration: InputDecoration(
                                    labelText: value[g]['options'][o]
                                                ['extraUnitPrice'] ==
                                            null
                                        ? t(
                                            'Extra price (IQD)', 'السعر الإضافي (د.ع)')
                                        : t('Price per extra unit (IQD)',
                                            'سعر الوحدة الزائدة (د.ع)')),
                                validator: (v) {
                                  final normalized =
                                      normalizeProductNumber(v ?? '');
                                  final n = double.tryParse(normalized);
                                  return n == null ||
                                          !n.isFinite ||
                                          n < 0 ||
                                          n > 1e9 ||
                                          !RegExp(r'^\d+(?:\.\d{1,3})?$')
                                              .hasMatch(normalized)
                                      ? t('Enter a valid price; zero is allowed',
                                          'أدخل سعراً صالحاً؛ الصفر مسموح')
                                      : null;
                                },
                                onChanged: (v) => _change((rows) => rows[g]['options'][o][rows[g]['options'][o]['extraUnitPrice'] != null ? 'extraUnitPrice' : 'extraPrice'] = double.tryParse(normalizeProductNumber(v)) ?? -1)),
                            if (value[g]['options'][o]['extraUnitPrice'] !=
                                null) ...[
                              for (final field in [
                                'includedQuantity',
                                'maxQuantity'
                              ]) ...[
                                const SizedBox(height: 12),
                                TextFormField(
                                  key: ValueKey(
                                      '${field}_${value[g]['options'][o]['id']}'),
                                  initialValue: arabicProductDigits(
                                      (value[g]['options'][o][field] ?? '')
                                          .toString()),
                                  enabled: enabled,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [arabicProductDigitInput],
                                  decoration: InputDecoration(
                                      labelText: field == 'includedQuantity'
                                          ? t('Included quantity',
                                              'الكمية المشمولة بالسعر')
                                          : t('Maximum quantity (optional)',
                                              'الحد الأقصى للكمية (اختياري)'),
                                      hintText: field == 'maxQuantity'
                                          ? t('No restaurant limit',
                                              'بدون حد من المطعم')
                                          : null),
                                  validator: (text) {
                                    final input =
                                        normalizeProductNumber(text ?? '');
                                    final option = value[g]['options'][o];
                                    final maximum =
                                        option['maxQuantity'] as int?;
                                    if (field == 'maxQuantity' && input.isEmpty)
                                      return null;
                                    final quantity = int.tryParse(input);
                                    final valid = field == 'includedQuantity'
                                        ? quantity != null &&
                                            quantity >= 0 &&
                                            quantity <=
                                                (maximum == null || maximum < 2
                                                    ? 40
                                                    : maximum)
                                        : quantity != null &&
                                            quantity >= 2 &&
                                            quantity <= 40 &&
                                            quantity >=
                                                option['includedQuantity'];
                                    return valid
                                        ? null
                                        : t('Enter a valid quantity',
                                            'أدخل كمية صالحة');
                                  },
                                  onChanged: (text) => _change((rows) {
                                    final option = rows[g]['options'][o];
                                    final input = normalizeProductNumber(text);
                                    if (field == 'maxQuantity' &&
                                        input.isEmpty) {
                                      option.remove(field);
                                    } else {
                                      option[field] = int.tryParse(input) ?? -1;
                                    }
                                  }),
                                ),
                              ],
                            ],
                            const SizedBox(height: 4),
                            Row(children: [
                              Expanded(
                                  child: SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(t('Available', 'متاح')),
                                      value: value[g]['options'][o]
                                              ['isAvailable'] ==
                                          true,
                                      onChanged: enabled
                                          ? (v) => _change((rows) => rows[g]
                                              ['options'][o]['isAvailable'] = v)
                                          : null)),
                              IconButton(
                                  tooltip: t('Remove option', 'حذف الخيار'),
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: enabled &&
                                          (value[g]['options'] as List).length >
                                              1
                                      ? () => _change((rows) {
                                            rows[g]['options'].removeAt(o);
                                            if (rows[g]['maxSelections'] >
                                                rows[g]['options'].length)
                                              rows[g]['maxSelections'] =
                                                  rows[g]['options'].length;
                                          })
                                      : null),
                            ]),
                          ])),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          icon: const Icon(Icons.add),
                          label: Text(t('Add option', 'إضافة خيار')),
                          onPressed: enabled &&
                                  (value[g]['options'] as List).length < 40
                              ? () => _change((rows) => rows[g]['options'].add({
                                    'id': _id(),
                                    'name': '',
                                    'extraPrice': 0,
                                    'isAvailable': true
                                  }))
                              : null)),
                  const SizedBox(width: 8),
                  TextButton(
                      onPressed: enabled
                          ? () => _change((rows) => rows.removeAt(g))
                          : null,
                      child: Text(t('Remove group', 'حذف المجموعة'))),
                ]),
              ]),
            )),
      OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: Text(t('Add option group', 'إضافة مجموعة خيارات')),
          onPressed: enabled && value.length < maxGroups
              ? () => _change((rows) => rows.add({
                    'id': _id(),
                    'title': '',
                    'required': false,
                    'maxSelections': 1,
                    'options': [
                      {
                        'id': _id(),
                        'name': '',
                        'extraPrice': 0,
                        'isAvailable': true
                      }
                    ]
                  }))
              : null),
    ]);
  }
}
