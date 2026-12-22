import 'package:flutter/material.dart';

/// Layout and component values for the owner workspace.
class MerchantManagementTheme {
  const MerchantManagementTheme(this.width, this.height);

  static const arabicFont = 'Noto Sans Arabic';
  static const navy = Color(0xFF082D57);
  static const ink = Color(0xFF122E4D);
  static const muted = Color(0xFF536981);
  static const line = Color(0xFFDBE4ED);
  static const light = Color(0xFFEDF4FB);
  static const background = Color(0xFFF5F7FB);
  static const yellow = Color(0xFFFFCA27);
  static const blue = Color(0xFF125FA8);

  final double width;
  final double height;

  factory MerchantManagementTheme.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return MerchantManagementTheme(size.width, size.height);
  }

  bool get tablet => width >= 760 && height >= 550;
  bool get wide => width >= 1200 && tablet;
  double get headerHeight => wide ? 88 : (tablet ? 80 : 64);
  double get logoWidth => wide ? 140 : (tablet ? 120 : 96);
  double get gutter => wide ? 32 : (tablet ? 24 : 16);
  double get iconSize => tablet ? 28 : 24;
  double get controlHeight => tablet ? 56 : 52;
  double get actionHeight => wide ? 56 : (tablet ? 52 : 48);
  double get titleSize => wide ? 32 : (tablet ? 28 : 24);
  double get cardTitleSize => tablet ? 18 : 16;
  double get bodySize => tablet ? 16 : 14;
  double get captionSize => tablet ? 14 : 13;
  double get railWidth => wide ? 192 : 156;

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
        fontSize: bodySize,
        fontWeight: FontWeight.w700,
      ),
      labelMedium: type.labelMedium?.copyWith(fontSize: captionSize),
    );
    final corners = BorderRadius.circular(12);
    final panel = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: line),
    );
    OutlineInputBorder inputBorder(Color color, {double width = 1}) =>
        OutlineInputBorder(
          borderRadius: corners,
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
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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
