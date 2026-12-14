import 'package:flutter/material.dart';

/// Design tokens for "Zajel — Phoenix" (زاجل — العنقاء) under NAWAT-ORG.
/// This is the single source of truth for colors, radii, and typography.
abstract final class ZajelRadii {
  static const card = 16.0;
  static const control = 12.0;
  static const pill = 999.0;
  static const qrCard = 20.0;
  static const scannerFrame = 24.0;
}

abstract final class _Fonts {
  static const arabic = 'IBMPlexSansArabic';
  static const latin = 'Inter';
}

/// Complete Phoenix color palette exposed as a [ThemeExtension] on [ThemeData].
@immutable
class ZajelColors extends ThemeExtension<ZajelColors> {
  const ZajelColors({
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.send,
    required this.receive,
    required this.success,
    required this.error,
  });

  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;

  /// Phoenix Ember — primary send action and active accents.
  final Color send;

  /// Golden Amber — receive action and secondary accents.
  final Color receive;

  final Color success;
  final Color error;

  /// Dark theme (default) — volcanic ash + phoenix ember + golden amber.
  static const dark = ZajelColors(
    bg: Color(0xFF0E0B0A),
    surface: Color(0xFF181311),
    surfaceElevated: Color(0xFF231C19),
    border: Color(0xFF2E2521),
    textPrimary: Color(0xFFF7F3EE),
    textSecondary: Color(0xFFA89B93),
    send: Color(0xFFEB5A28),
    receive: Color(0xFFE5A93C),
    success: Color(0xFF34C77B),
    error: Color(0xFFF04438),
  );

  /// Light theme — warm ivory paper + deep ember + warm amber.
  static const light = ZajelColors(
    bg: Color(0xFFFAF7F2),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFF2ECE4),
    border: Color(0xFFE5DDD3),
    textPrimary: Color(0xFF1A1412),
    textSecondary: Color(0xFF6E615A),
    send: Color(0xFFD14313),
    receive: Color(0xFFB87D14),
    success: Color(0xFF168A4E),
    error: Color(0xFFC81E1E),
  );

  bool get isLight => bg.computeLuminance() > 0.5;

  /// High-contrast primary accent for small text/icons placed directly on surfaces.
  Color get primaryText => isLight ? const Color(0xFFB3380E) : send;

  /// High-contrast secondary accent for text/icons placed directly on surfaces.
  Color get secondaryText => receive;

  /// Foreground color on [success] surfaces.
  Color get onSuccess => const Color(0xFFFFFFFF);

  @override
  ZajelColors copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceElevated,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? send,
    Color? receive,
    Color? success,
    Color? error,
  }) => ZajelColors(
    bg: bg ?? this.bg,
    surface: surface ?? this.surface,
    surfaceElevated: surfaceElevated ?? this.surfaceElevated,
    border: border ?? this.border,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    send: send ?? this.send,
    receive: receive ?? this.receive,
    success: success ?? this.success,
    error: error ?? this.error,
  );

  @override
  ZajelColors lerp(ThemeExtension<ZajelColors>? other, double t) {
    if (other is! ZajelColors) return this;
    return ZajelColors(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      send: Color.lerp(send, other.send, t)!,
      receive: Color.lerp(receive, other.receive, t)!,
      success: Color.lerp(success, other.success, t)!,
      error: Color.lerp(error, other.error, t)!,
    );
  }
}

/// Shared typography helpers (including tabular Inter figures for telemetry).
abstract final class ZajelTypography {
  static TextStyle speedHero(Color color) => TextStyle(
    fontFamily: _Fonts.latin,
    fontSize: 48,
    height: 1.1,
    fontWeight: FontWeight.w600,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static TextStyle pinCode(Color color) => TextStyle(
    fontFamily: _Fonts.latin,
    fontSize: 24,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: 6,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static TextStyle numericMeta(BuildContext context, {Color? color}) =>
      (Theme.of(context).textTheme.bodySmall ?? const TextStyle(fontSize: 12))
          .copyWith(
            fontFamily: _Fonts.latin,
            fontFamilyFallback: const [_Fonts.arabic],
            fontWeight: FontWeight.w500,
            color: color ?? context.zajelColors.textSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          );
}

extension ZajelThemeContext on BuildContext {
  ZajelColors get zajelColors => Theme.of(this).extension<ZajelColors>()!;
}

abstract final class AppTheme {
  static ThemeData dark(Locale locale) => _build(Brightness.dark, locale);
  static ThemeData light(Locale locale) => _build(Brightness.light, locale);

  static ThemeData _build(Brightness brightness, Locale locale) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? ZajelColors.dark : ZajelColors.light;

    final scheme = ColorScheme(
      brightness: brightness,
      primary: palette.send,
      onPrimary: Colors.white,
      secondary: palette.receive,
      onSecondary: isDark ? palette.bg : Colors.white,
      error: palette.error,
      onError: Colors.white,
      surface: palette.surface,
      onSurface: palette.textPrimary,
      surfaceContainerLowest: palette.bg,
      surfaceContainerLow: palette.surface,
      surfaceContainer: palette.surface,
      surfaceContainerHigh: palette.surfaceElevated,
      surfaceContainerHighest: palette.surfaceElevated,
      onSurfaceVariant: palette.textSecondary,
      outline: palette.border,
      outlineVariant: palette.border,
    );

    final isArabic = locale.languageCode == 'ar';
    final fontFamily = isArabic ? _Fonts.arabic : _Fonts.latin;
    final fontFallback = isArabic ? const [_Fonts.latin] : const [_Fonts.arabic];

    final cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ZajelRadii.card),
      side: BorderSide(color: palette.border, width: 1),
    );
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ZajelRadii.control),
    );

    final baseText = (isDark ? ThemeData.dark() : ThemeData.light()).textTheme;
    final textTheme = baseText.apply(
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      bodyColor: palette.textPrimary,
      displayColor: palette.textPrimary,
    ).copyWith(
      headlineSmall: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 22,
        height: 1.3,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
      ),
      titleLarge: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 20,
        height: 1.3,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
      ),
      titleMedium: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 16,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: palette.textPrimary,
      ),
      titleSmall: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 14,
        height: 1.4,
        fontWeight: FontWeight.w600,
        color: palette.textPrimary,
      ),
      bodyMedium: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 14,
        height: 1.5,
        fontWeight: FontWeight.w400,
        color: palette.textPrimary,
      ),
      bodySmall: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 12,
        height: 1.35,
        fontWeight: FontWeight.w500,
        color: palette.textSecondary,
      ),
      labelSmall: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 12,
        height: 1.3,
        fontWeight: FontWeight.w500,
        color: palette.textSecondary,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.bg,
      dividerColor: palette.border,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      textTheme: textTheme,
      extensions: [palette],
      appBarTheme: AppBarTheme(
        backgroundColor: palette.bg,
        foregroundColor: palette.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          fontSize: 20,
          height: 1.3,
          fontWeight: FontWeight.w700,
          color: palette.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        elevation: isDark ? 0 : 1,
        shadowColor: isDark ? Colors.transparent : Colors.black12,
        margin: EdgeInsets.zero,
        shape: cardShape,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.send,
          foregroundColor: Colors.white,
          shape: controlShape,
          minimumSize: const Size.fromHeight(52),
          elevation: 0,
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.textPrimary,
          side: BorderSide(color: palette.border, width: 1.2),
          shape: controlShape,
          minimumSize: const Size.fromHeight(50),
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.primaryText,
          shape: controlShape,
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: controlShape,
        iconColor: palette.textSecondary,
        textColor: palette.textPrimary,
      ),
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.send,
        linearTrackColor: palette.surfaceElevated,
        stopIndicatorColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceElevated,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ZajelRadii.control),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ZajelRadii.control),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ZajelRadii.control),
          borderSide: BorderSide(color: palette.send, width: 1.5),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        shape: cardShape,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(ZajelRadii.card),
          ),
          side: BorderSide(color: palette.border),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surfaceElevated,
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          color: palette.textPrimary,
          fontSize: 14,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ZajelRadii.control),
          side: BorderSide(color: palette.border),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(controlShape),
          side: WidgetStatePropertyAll(BorderSide(color: palette.border)),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return palette.send.withValues(alpha: isDark ? 0.22 : 0.14);
            }
            return palette.surface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return palette.primaryText;
            }
            return palette.textSecondary;
          }),
        ),
      ),
    );
  }
}
