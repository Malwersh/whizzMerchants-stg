import 'package:flutter/material.dart';

class MerchantStartHeader extends StatelessWidget {
  const MerchantStartHeader({
    super.key,
    this.onBack,
    this.onLanguage,
  });

  final VoidCallback? onBack;
  final VoidCallback? onLanguage;

  static double height(Size viewport) {
    if (viewport.height <= 720) return 48;
    return viewport.width >= 640 ? 82 : 65;
  }

  static double horizontalInset(double width) {
    if (width <= 365) return 14;
    return width >= 640 ? width * .06 : 18;
  }

  @override
  Widget build(BuildContext context) {
    final english = Localizations.localeOf(context).languageCode == 'en';
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final width = MediaQuery.sizeOf(context).width;
    final fontSize = width >= 900 ? 22.0 : (width >= 640 ? 19.0 : 14.0);
    final labelStyle = TextStyle(
      fontFamily: 'Noto Sans Arabic',
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
    );
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: const Color(0xFF07589C),
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: labelStyle,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (onBack != null)
          Flexible(
              child: TextButton.icon(
            key: const ValueKey('merchant-start-back'),
            onPressed: onBack,
            style: buttonStyle,
            icon: Icon(
              isRtl ? Icons.chevron_right : Icons.chevron_left,
              size: fontSize + 3,
              textDirection: TextDirection.ltr,
            ),
            label: Text(english ? 'Back' : 'رجوع'),
          ))
        else
          const SizedBox.shrink(),
        if (onLanguage != null)
          Flexible(
            child: TextButton(
              style: buttonStyle,
              onPressed: onLanguage,
              child: Text(english ? 'العربية' : 'English'),
            ),
          ),
      ],
    );
  }
}

class MerchantStartAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const MerchantStartAppBar({
    super.key,
    required this.viewport,
    this.toolbarHeight,
    this.onBack,
    required this.onLanguage,
  });

  final Size viewport;
  final double? toolbarHeight;
  final VoidCallback? onBack;
  final VoidCallback onLanguage;

  @override
  Size get preferredSize =>
      Size.fromHeight(toolbarHeight ?? MerchantStartHeader.height(viewport));

  @override
  Widget build(BuildContext context) {
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: preferredSize.height,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      titleSpacing: 0,
      title: LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: EdgeInsets.symmetric(
            horizontal:
                MerchantStartHeader.horizontalInset(constraints.maxWidth),
          ),
          child: Align(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child:
                  MerchantStartHeader(onBack: onBack, onLanguage: onLanguage),
            ),
          ),
        ),
      ),
    );
  }
}
