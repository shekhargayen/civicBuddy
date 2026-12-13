import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// CivicBuddy's look: Material 3, the brand green, Plus Jakarta Sans (as on
/// the website), rounded cards and smooth page transitions. Every screen
/// takes its colours and shapes from here.
class AppTheme {
  AppTheme._();

  static const String fontFamily = 'PlusJakartaSans';

  // Brand green (light) and its bright variant for dark mode.
  static const Color green = Color(0xFF256D3F);
  static const Color greenDark = Color(0xFF65C98A);

  // Cleanliness colours, the same in the app, on the map and the dashboard.
  static const Color clean = Color(0xFF2E9E50);
  static const Color mild = Color(0xFFD99A1B);
  static const Color dirty = Color(0xFFD1453B);
  static const Color unrated = Color(0xFF8A9A90);
  static const Color info = Color(0xFF2F6FD6);

  /// Colour for a cleanliness answer ("Very Clean", "Mildly Dirty", …).
  static Color cleanliness(String? value) => switch (value) {
    'Very Clean' || 'Clean' => clean,
    'Mildly Dirty' => mild,
    'Very Dirty' => dirty,
    _ => unrated,
  };

  // Backgrounds match the native splash screen, so opening the app has no
  // colour jump.
  static const Color _lightBg = Color(0xFFF5F8F5);
  static const Color _darkBg = Color(0xFF0F1712);

  // Motion used across the app.
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration medium = Duration(milliseconds: 300);
  static const Curve curve = Curves.easeOutCubic;

  static ThemeData light() => _build(
    const ColorScheme.light(
      primary: green,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFDDF0E3),
      onPrimaryContainer: Color(0xFF123A22),
      secondary: Color(0xFF4CAF70),
      onSecondary: Colors.white,
      secondaryContainer: Color(0xFFE3F2E8),
      onSecondaryContainer: Color(0xFF174B2B),
      tertiary: Color(0xFFB7791F),
      tertiaryContainer: Color(0xFFFCF1DA),
      onTertiaryContainer: Color(0xFF6B4A0B),
      surface: Colors.white,
      onSurface: Color(0xFF15231A),
      onSurfaceVariant: Color(0xFF5F6F65),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Color(0xFFF7FAF8),
      surfaceContainer: Color(0xFFF1F5F2),
      surfaceContainerHigh: Color(0xFFEBF1EC),
      surfaceContainerHighest: Color(0xFFE4ECE6),
      outline: Color(0xFFB9C6BD),
      outlineVariant: Color(0xFFE1E8E3),
      error: Color(0xFFBA1A1A),
      onError: Colors.white,
      errorContainer: Color(0xFFFCE8E6),
      onErrorContainer: Color(0xFF8C1D18),
    ),
    _lightBg,
  );

  static ThemeData dark() => _build(
    const ColorScheme.dark(
      primary: greenDark,
      onPrimary: Color(0xFF00391B),
      primaryContainer: Color(0xFF1D3A27),
      onPrimaryContainer: Color(0xFFB9F5C8),
      secondary: Color(0xFF8ED5A5),
      onSecondary: Color(0xFF00391B),
      secondaryContainer: Color(0xFF1D3A27),
      onSecondaryContainer: Color(0xFF9BE3B5),
      tertiary: Color(0xFFF0C46A),
      tertiaryContainer: Color(0xFF3A2E12),
      onTertiaryContainer: Color(0xFFF6D899),
      surface: Color(0xFF16201A),
      onSurface: Color(0xFFE6EFE9),
      onSurfaceVariant: Color(0xFF9DB0A4),
      surfaceContainerLowest: Color(0xFF0B110D),
      surfaceContainerLow: Color(0xFF141D17),
      surfaceContainer: Color(0xFF1A251E),
      surfaceContainerHigh: Color(0xFF1F2B23),
      surfaceContainerHighest: Color(0xFF26342B),
      outline: Color(0xFF4A5C50),
      outlineVariant: Color(0xFF26342C),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF3D1B18),
      onErrorContainer: Color(0xFFFFDAD5),
    ),
    _darkBg,
  );

  static ThemeData _build(ColorScheme colors, Color background) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: colors.brightness,
      colorScheme: colors,
      fontFamily: fontFamily,
    );
    final text = base.textTheme.apply(
      bodyColor: colors.onSurface,
      displayColor: colors.onSurface,
    );
    final rounded16 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    const buttonText = TextStyle(
      fontFamily: fontFamily,
      fontWeight: FontWeight.w700,
      fontSize: 15,
    );

    return base.copyWith(
      scaffoldBackgroundColor: background,
      textTheme: text.copyWith(
        headlineSmall: text.headlineSmall?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
        titleLarge: text.titleLarge?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -0.2,
        ),
        titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        titleSmall: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),

      // Page transitions: Android's "fade forwards" with the predictive back
      // gesture (Android 14+), the native slide on iOS.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      splashFactory: InkSparkle.splashFactory,

      appBarTheme: AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        foregroundColor: colors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.2,
          color: colors.onSurface,
        ),
      ),

      cardTheme: CardThemeData(
        color: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainer,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colors.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colors.primary, width: 1.6),
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: rounded16,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: rounded16,
          side: BorderSide(color: colors.outline.withValues(alpha: 0.6)),
          foregroundColor: colors.onSurface,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: rounded16,
          textStyle: buttonText.copyWith(fontSize: 14),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          minimumSize: const Size(0, 46),
          selectedBackgroundColor: colors.primary,
          selectedForegroundColor: colors.onPrimary,
          side: BorderSide(color: colors.outlineVariant),
          textStyle: buttonText.copyWith(fontSize: 13.5),
        ),
      ),

      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: colors.outlineVariant),
        backgroundColor: colors.surface,
        selectedColor: colors.primary,
        secondarySelectedColor: colors.primary,
        checkmarkColor: colors.onPrimary,
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w600,
          fontSize: 13.5,
          color: colors.onSurface,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
          color: colors.onPrimary,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      ),

      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        elevation: 0,
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: colors.primaryContainer,
        indicatorShape: const StadiumBorder(),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontFamily: fontFamily,
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? colors.onSurface
                : colors.onSurfaceVariant,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? colors.onPrimaryContainer
                : colors.onSurfaceVariant,
          ),
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        elevation: 3,
        highlightElevation: 6,
        extendedTextStyle: buttonText,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: colors.outline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: colors.onSurface,
        ),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w600,
          color: colors.brightness == Brightness.light
              ? Colors.white
              : const Color(0xFF15231A),
        ),
      ),

      listTileTheme: ListTileThemeData(
        shape: rounded16,
        iconColor: colors.primary,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w700,
          fontSize: 15,
          color: colors.onSurface,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 13,
          color: colors.onSurfaceVariant,
        ),
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.primary,
        linearTrackColor: colors.surfaceContainerHighest,
        linearMinHeight: 8,
        borderRadius: BorderRadius.circular(4),
      ),

      dividerTheme: DividerThemeData(color: colors.outlineVariant, space: 1),
    );
  }
}
