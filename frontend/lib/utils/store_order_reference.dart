/// Compact display label only. Actions and lookup use the original order.
String storeOrderReference(String number) {
  if (!RegExp(r'^(?:ORD)?[0-9]{9,}$', caseSensitive: false).hasMatch(number)) {
    return number;
  }
  return number.substring(number.length - 8);
}
