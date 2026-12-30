import 'package:material_ui/material_ui.dart';

/// Refined Studio Dark & Clean Daylight Material 3 themes tuned for
/// comfortable reading of Vietnamese diacritics and long live transcripts.
class AppTheme {
  AppTheme._();

  static const Color darkBg = Color(0xFF0A101D);
  static const Color darkSurface = Color(0xFF111A2C);
  static const Color darkCard = Color(0xFF172238);
  static const Color darkBorder = Color(0xFF263550);
  static const Color mintAccent = Color(0xFF2DD4BF);
  static const Color cyanAccent = Color(0xFF38BDF8);
  static const Color amberWarn = Color(0xFFF59E0B);
  static const Color roseRecord = Color(0xFFF43F5E);

  static const Color lightBg = Color(0xFFF4F7FB);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightBorder = Color(0xFFE2E8F0);
  static const Color lightTeal = Color(0xFF0D9488);

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: mintAccent,
      brightness: Brightness.dark,
      primary: mintAccent,
      onPrimary: const Color(0xFF042F2E),
      secondary: cyanAccent,
      surface: darkSurface,
      onSurface: const Color(0xFFF1F5F9),
      surfaceContainerHighest: darkCard,
      outline: darkBorder,
      outlineVariant: const Color(0xFF1E293B),
      error: roseRecord,
    );

    return _buildTheme(
      scheme: scheme,
      scaffoldBg: darkBg,
      cardColor: darkCard,
      borderColor: darkBorder,
    );
  }

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: lightTeal,
      brightness: Brightness.light,
      primary: lightTeal,
      onPrimary: Colors.white,
      secondary: const Color(0xFF0284C7),
      surface: lightSurface,
      onSurface: const Color(0xFF0F172A),
      surfaceContainerHighest: const Color(0xFFEFF4F9),
      outline: lightBorder,
      outlineVariant: const Color(0xFFE2E8F0),
      error: const Color(0xFFE11D48),
    );

    return _buildTheme(
      scheme: scheme,
      scaffoldBg: lightBg,
      cardColor: lightCard,
      borderColor: lightBorder,
    );
  }

  static ThemeData _buildTheme({
    required ColorScheme scheme,
    required Color scaffoldBg,
    required Color cardColor,
    required Color borderColor,
  }) {
    final baseText = scheme.brightness == Brightness.dark
        ? Typography.material2021().white
        : Typography.material2021().black;

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      textTheme: baseText.copyWith(
        headlineSmall: baseText.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: scheme.onSurface,
        ),
        titleLarge: baseText.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: scheme.onSurface,
        ),
        titleMedium: baseText.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        bodyLarge: baseText.bodyLarge?.copyWith(
          fontSize: 16.5,
          height: 1.62,
          color: scheme.onSurface,
        ),
        bodyMedium: baseText.bodyMedium?.copyWith(
          fontSize: 14,
          height: 1.5,
          color: scheme.onSurface.withValues(alpha: 0.85),
        ),
        bodySmall: baseText.bodySmall?.copyWith(
          fontSize: 12.5,
          height: 1.4,
          color: scheme.onSurface.withValues(alpha: 0.65),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: borderColor, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.brightness == Brightness.dark
            ? const Color(0xFF0E1626)
            : const Color(0xFFF8FAFC),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        elevation: 0,
        indicatorColor: scheme.primary.withValues(alpha: 0.16),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.62),
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.62),
            size: 22,
          );
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}
