import 'decimal_digits.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

const _arabicDigits = '٠١٢٣٤٥٦٧٨٩';

String asciiProductDigits(String value) => asciiDecimalDigits(value);

String arabicProductDigits(String value) =>
    asciiProductDigits(value).replaceAllMapped(
      RegExp('[0-9]'),
      (match) => _arabicDigits[int.parse(match[0]!)],
    );

String normalizeProductNumber(String value) {
  final normalized = asciiProductDigits(value.trim())
      .replaceAll('٫', '.')
      .replaceAll('٬', ',');
  return RegExp(r'^[+-]?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?$')
          .hasMatch(normalized)
      ? normalized.replaceAll(',', '')
      : normalized;
}

String formatProductAmount(num amount) =>
    '${NumberFormat("#,##0.###", "ar_EG").format(amount)} د.ع';

final arabicProductDigitInput = TextInputFormatter.withFunction(
  (_, value) => value.composing.isCollapsed
      ? value.copyWith(text: arabicProductDigits(value.text))
      : value,
);
