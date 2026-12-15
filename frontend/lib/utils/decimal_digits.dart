import 'package:flutter/services.dart';

const _arabicDigits = '٠١٢٣٤٥٦٧٨٩';
const _persianDigits = '۰۱۲۳۴۵۶۷۸۹';

String asciiDecimalDigits(String value) =>
    value.replaceAllMapped(RegExp('[٠-٩۰-۹]'), (match) {
      final digit = match[0]!;
      final arabicIndex = _arabicDigits.indexOf(digit);
      return (arabicIndex < 0 ? _persianDigits.indexOf(digit) : arabicIndex)
          .toString();
    });

final asciiDecimalInputFormatter = TextInputFormatter.withFunction(
  (oldValue, newValue) => newValue.composing.isCollapsed
      ? newValue.copyWith(text: asciiDecimalDigits(newValue.text))
      : newValue,
);
