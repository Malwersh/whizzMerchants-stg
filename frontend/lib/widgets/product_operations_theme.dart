import 'package:flutter/material.dart';

/// Keep operational text readable: navy on light surfaces, white on filled buttons.
class ProductOperationsTheme extends StatelessWidget {
  final Widget child;
  const ProductOperationsTheme({super.key, required this.child});
  static const navy = Color(0xFF0B2E63);
  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: Color(0xFFDDE5F0)),
    );
    final errorOutline = outline.copyWith(
      borderSide: BorderSide(color: base.colorScheme.error),
    );
    return Theme(
      data: base.copyWith(
        colorScheme: base.colorScheme.copyWith(
          primary: navy,
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFEDF2FA),
          onPrimaryContainer: navy,
          secondary: const Color(0xFFFDC500),
          secondaryContainer: const Color(0xFFEDF2FA),
          onSecondaryContainer: navy,
          onSecondary: navy,
        ),
        inputDecorationTheme: base.inputDecorationTheme.copyWith(
          filled: true,
          fillColor: const Color(0xFFF5F7FB),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          labelStyle: const TextStyle(color: Color(0xFF4A5E7B), fontSize: 15),
          floatingLabelStyle:
              const TextStyle(color: navy, fontWeight: FontWeight.w600),
          hintStyle: const TextStyle(color: Color(0xFF65748A)),
          prefixIconColor: navy,
          suffixIconColor: navy,
          border: outline,
          enabledBorder: outline,
          disabledBorder: outline,
          focusedBorder: outline.copyWith(
            borderSide: const BorderSide(color: navy, width: 1.5),
          ),
          errorBorder: errorOutline,
          focusedErrorBorder: errorOutline.copyWith(
            borderSide: BorderSide(color: base.colorScheme.error, width: 1.5),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: navy),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: navy,
            minimumSize: const Size(0, 44),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: navy,
            foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(0xFFE4E8EF),
            disabledForegroundColor: const Color(0xFF65748A),
            minimumSize: const Size(0, 44),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ),
      child: child,
    );
  }
}
