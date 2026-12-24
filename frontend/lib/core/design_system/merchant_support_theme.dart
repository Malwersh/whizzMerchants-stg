import 'package:flutter/material.dart';

import 'merchant_management_theme.dart';

/// Logical sizes from the support V2 container breakpoints.
class MerchantSupportTheme {
  const MerchantSupportTheme(this.width);

  final double width;

  static const border = Color(0xFFDCE4EC);
  static const goldTint = Color(0xFFFFF4CC);
  static const maxContentWidth = 1032.0;

  bool get compact => width < 360;
  bool get medium => width >= 601;
  bool get wide => width >= 900;

  double get header => wide ? 76 : (medium ? 68 : 58);
  double get logoWidth => wide ? 112 : (medium ? 100 : 76);
  double get logoHeight => wide ? 53 : (medium ? 49 : 40);
  double get icon => wide ? 30 : (medium ? 27 : (compact ? 22 : 23));
  double get target => wide ? 56 : (medium ? 52 : 48);
  double get gutter => wide ? 28 : (medium ? 24 : (compact ? 12 : 18));
  double get top => medium ? 32 : 26;
  double get title => wide ? 30 : (medium ? 28 : (compact ? 22 : 24));
  double get sectionTitle => wide ? 20 : (medium ? 19 : (compact ? 16 : 17));
  double get rowTitle => wide ? 20 : (medium ? 19 : (compact ? 15 : 16));
  double get body => wide ? 17 : (medium ? 16 : 15);
  double get secondary => wide ? 15 : (medium ? 14 : (compact ? 12 : 13));
  double get gap => medium ? 14 : (compact ? 8 : 10);
  double get tileIcon => medium ? 30 : (compact ? 23 : 26);
  double get topicIconBox => wide ? 56 : (medium ? 54 : (compact ? 40 : 46));
  double get tileInset => medium ? 20 : (compact ? 12 : 15);
  double get tileHeight => wide ? 187 : (medium ? 168 : (compact ? 143 : 145));
  double get quickHeight => medium ? 57 : 48;

  TextStyle text(double size, {bool bold = false, bool muted = false}) {
    return TextStyle(
      fontSize: size,
      height: 1.55,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      color:
          muted ? MerchantManagementTheme.muted : MerchantManagementTheme.navy,
    );
  }
}

class SupportPanel extends StatelessWidget {
  const SupportPanel({super.key, required this.child, this.radius = 11});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: const BorderSide(color: MerchantSupportTheme.border),
      ),
      child: child,
    );
  }
}
