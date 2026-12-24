import 'package:flutter/material.dart';

import '../theme/whizz_colors.dart';

/// Layout and component values for the owner workspace.
class MerchantManagementTheme {
  const MerchantManagementTheme(this.width, this.height,
      {this.textScaler = TextScaler.noScaling});

  static const arabicFont = 'Noto Sans Arabic';
  static const navy = WhizzColors.secondary;
  static const whiteWordmarkAsset = 'assets/images/wizz-wordmark-white.png';
  static const ink = Color(0xFF122E4D);
  static const muted = Color(0xFF536579);
  static const line = Color(0xFFDCE3EB);
  static const light = Color(0xFFEDF4FB);
  static const background = Color(0xFFF4F6F9);
  static const yellow = WhizzColors.primary;
  static const blue = Color(0xFF125FA8);

  final double width;
  final double height;
  final TextScaler textScaler;

  factory MerchantManagementTheme.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return MerchantManagementTheme(size.width, size.height,
        textScaler: MediaQuery.textScalerOf(context));
  }

  bool get tablet => width >= 760;
  bool get wide => width >= 1024;
  static const maxContentWidth = 1220.0;
  bool get medium => width >= 601;
  bool get shortViewport => height < 500;

  double get headerHeight =>
      shortViewport ? 48 : (wide ? 76 : (medium ? 68 : 54));
  double get logoWidth => wide ? 112 : (medium ? 100 : (width < 360 ? 52 : 72));
  double get logoHeight => medium ? headerHeight - 8 : 36;
  double get headerIconSize => wide ? 32 : (medium ? 29 : 25);
  double get headerTargetSize => wide ? 52 : 48;
  double get headerActionGap => medium ? 3 : 0;
  double get branchAvatarSize => wide ? 54 : (medium ? 48 : 36);
  double get branchTitleSize => wide ? 21 : (medium ? 19 : 15);
  double get branchCaptionSize => wide ? 16 : (medium ? 15 : captionSize);
  double get receptionSize => medium ? bodySize : captionSize;

  double get branchHeight {
    final height =
        shortViewport ? 56.0 : (wide ? 88.0 : (medium ? 80.0 : 64.0));
    final branchExtra =
        _textGrowth(branchTitleSize) + _textGrowth(branchCaptionSize);
    final receptionExtra = 2 * _textGrowth(receptionSize);
    return height +
        (branchExtra > receptionExtra ? branchExtra : receptionExtra) * 1.25;
  }

  double get gutter => wide ? 28 : (medium ? 24 : (width < 360 ? 14 : 16));
  double get iconSize => wide ? 27 : (medium ? 25 : 22);
  double get statusIconSize => wide ? 28 : (medium ? 25 : 18);
  double get statusCountSize => wide ? 30 : (medium ? 28 : 21);
  double get statusTileHeight => wide ? 96 : (medium ? 90 : 0);
  double get navigationIconSize => wide ? 30 : (medium ? 28 : 24);
  double get navigationLabelSize => medium ? (wide ? 16 : 15) : captionSize;
  double get navigationHeight =>
      (shortViewport ? 58 : (wide ? 80 : (medium ? 76 : 64))) +
      _textGrowth(navigationLabelSize).clamp(0.0, 32.0);
  double get navigationMaxWidth => medium ? 840 : 680;
  double get controlHeight => wide ? 52 : (medium ? 50 : 46);
  double get actionHeight => controlHeight;
  double get titleSize => wide ? 30 : (medium ? 27 : (width < 360 ? 21 : 23));
  double get cardTitleSize => wide ? 20 : (medium ? 19 : 16);
  double get bodySize => wide ? 17 : (medium ? 16 : 15);
  double get captionSize => wide ? 15 : (medium ? 14 : (width < 360 ? 12 : 13));
  double get commandSize => wide ? 16 : 15;
  double get rowInset => medium ? 15 : 14;
  double get offerRowVerticalInset => wide ? 18 : 17;
  double get productImageSize => wide ? 80 : (medium ? 76 : 64);
  double get offerThumbnailSize => wide ? 66 : 62;
  double get settingsRowHeight => wide ? 84 : (medium ? 80 : 64);
  double get emptyIconSize => wide ? 42 : (medium ? 38 : 34);
  static const twoColumnWidth = 741.0;

  double _textGrowth(double size) =>
      (textScaler.scale(size) - size).clamp(0.0, double.infinity);

  ThemeData apply(ThemeData base, {required bool rtl}) {
    final colors = base.colorScheme.copyWith(
      primary: navy,
      onPrimary: Colors.white,
      secondary: navy,
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: ink,
      onSurfaceVariant: muted,
      outline: line,
      outlineVariant: line,
      secondaryContainer: light,
      onSecondaryContainer: navy,
    );
    final type = base.textTheme.apply(
      fontFamily: rtl ? arabicFont : null,
      bodyColor: ink,
      displayColor: navy,
    );
    final text = type.copyWith(
      headlineSmall: type.headlineSmall?.copyWith(
        fontSize: titleSize,
        fontWeight: FontWeight.w700,
      ),
      titleLarge: type.titleLarge?.copyWith(
        fontSize: cardTitleSize + 2,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: type.titleMedium?.copyWith(
        fontSize: cardTitleSize,
        fontWeight: FontWeight.w700,
      ),
      bodyLarge: type.bodyLarge?.copyWith(fontSize: bodySize),
      bodyMedium: type.bodyMedium?.copyWith(fontSize: bodySize),
      bodySmall: type.bodySmall?.copyWith(fontSize: captionSize, color: muted),
      labelLarge: type.labelLarge?.copyWith(
        fontSize: commandSize,
        fontWeight: FontWeight.w700,
      ),
      labelMedium: type.labelMedium?.copyWith(fontSize: captionSize),
    );
    final corners = BorderRadius.circular(12);
    final panel = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: line),
    );
    OutlineInputBorder inputBorder(Color color, {double width = 1}) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: color, width: width),
        );
    final shape = RoundedRectangleBorder(borderRadius: corners);
    final size = Size(48, actionHeight);
    const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 10);

    return base.copyWith(
      colorScheme: colors,
      textTheme: text,
      scaffoldBackgroundColor: background,
      iconTheme: IconThemeData(size: iconSize, color: navy),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      dividerColor: line,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: Colors.white,
        foregroundColor: navy,
        iconTheme: IconThemeData(color: navy, size: iconSize),
        actionsIconTheme: IconThemeData(color: navy, size: iconSize),
        titleTextStyle: text.titleLarge,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        constraints: BoxConstraints(minHeight: controlHeight),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        labelStyle: text.bodyMedium?.copyWith(color: muted),
        floatingLabelStyle: text.labelLarge?.copyWith(color: navy),
        hintStyle: text.bodyMedium?.copyWith(color: muted),
        border: inputBorder(line),
        enabledBorder: inputBorder(line),
        focusedBorder: inputBorder(blue, width: 2),
        disabledBorder: inputBorder(line),
        errorBorder: inputBorder(colors.error),
        focusedErrorBorder: inputBorder(colors.error, width: 2),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(textStyle: text.bodyMedium),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
        minimumSize: size,
        padding: padding,
        shape: shape,
        backgroundColor: yellow,
        foregroundColor: navy,
        textStyle: text.labelLarge,
      )),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
        minimumSize: size,
        padding: padding,
        shape: shape,
        elevation: 0,
        backgroundColor: yellow,
        foregroundColor: navy,
        textStyle: text.labelLarge,
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
        minimumSize: size,
        padding: padding,
        shape: shape,
        side: const BorderSide(color: line),
        foregroundColor: navy,
        backgroundColor: light,
        textStyle: text.labelLarge,
      )),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: shape,
        foregroundColor: blue,
        textStyle: text.labelLarge,
      )),
      cardTheme: CardThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: panel,
        margin: EdgeInsets.zero,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: panel,
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.white,
        modalBackgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: panel,
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: navy,
        dividerColor: line,
        labelColor: navy,
        unselectedLabelColor: muted,
        labelStyle: text.labelLarge,
        unselectedLabelStyle: text.labelLarge,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: Colors.white,
        selectedColor: yellow,
        disabledColor: light,
        side: const BorderSide(color: line),
        labelStyle: text.bodySmall,
        shape: const StadiumBorder(),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? line
                : states.contains(WidgetState.selected)
                    ? navy
                    : light),
        thumbColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? muted
                : states.contains(WidgetState.selected)
                    ? yellow
                    : muted),
        trackOutlineColor: const WidgetStatePropertyAll(line),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: blue),
    );
  }
}
