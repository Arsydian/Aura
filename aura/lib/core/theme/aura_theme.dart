// Assembles the Neural Expressive tokens into a Flutter ThemeData.
//
// The app is dark-only by design: the "Deep Canvas" true-black background is
// a core brand decision (OLED efficiency + infinite depth), so there is no
// light theme.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'aura_colors.dart';
import 'aura_typography.dart';

/// Shape constants from DESIGN.md ("strictly circular and organic").
abstract final class AuraShapes {
  /// Sharp corners are prohibited; this is the *minimum* radius in the app.
  static const double radiusSm = 8;
  static const double radius = 16;
  static const double radiusMd = 24;
  static const double radiusLg = 32;

  /// Standard container radius for floating cards ("extremely high").
  static const BorderRadius cardRadius = BorderRadius.all(Radius.circular(radiusLg));
  static const BorderRadius chipRadius = BorderRadius.all(Radius.circular(999));
}

/// Spacing constants from DESIGN.md (8px base unit).
abstract final class AuraSpacing {
  static const double unit = 8;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;

  /// Safe screen margin on phones.
  static const double marginMobile = 24;

  /// Safe screen margin on tablets/desktop-width layouts.
  static const double marginTablet = 64;

  /// Grid gutter.
  static const double gutter = 16;

  /// "Use at least 2x the standard padding between primary sections."
  static const double sectionGap = 48;
}

/// Builds the single (dark) ThemeData for the app.
ThemeData buildAuraTheme() {
  final colorScheme = const ColorScheme.dark(
    surface: AuraColors.deepCanvas,
    onSurface: AuraColors.silverText,
    surfaceContainerLowest: AuraColors.deepCanvas,
    surfaceContainerLow: AuraColors.surfaceContainerLow,
    surfaceContainer: AuraColors.surfaceContainer,
    surfaceContainerHigh: AuraColors.surfaceContainerHigh,
    surfaceContainerHighest: AuraColors.surfaceContainerHighest,
    onSurfaceVariant: AuraColors.onSurfaceVariant,
    // The Gemini accents are applied through gradients in custom widgets;
    // cyan stands in as the flat "primary" for stock Material widgets.
    primary: AuraColors.geminiCyan,
    onPrimary: Color(0xFF00363B),
    secondary: AuraColors.geminiPurple,
    onSecondary: Color(0xFF2E004E),
    tertiary: AuraColors.geminiPink,
    onTertiary: Color(0xFF55000F),
    error: AuraColors.error,
    onError: AuraColors.onError,
    errorContainer: AuraColors.errorContainer,
    onErrorContainer: AuraColors.onErrorContainer,
    outline: AuraColors.outline,
    outlineVariant: AuraColors.outlineVariant,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: AuraColors.deepCanvas,
    // Map the design-system type roles onto Material slots so stock widgets
    // (dialogs, list tiles…) automatically pick up Inter + silver-white.
    textTheme: TextTheme(
      displayLarge: AuraTypography.headlineXl,
      headlineLarge: AuraTypography.headlineLg,
      headlineMedium: AuraTypography.headlineLgMobile,
      titleLarge: AuraTypography.titleMd,
      bodyLarge: AuraTypography.bodyLg,
      bodyMedium: AuraTypography.bodyMd,
      labelLarge: AuraTypography.labelMd,
      labelSmall: AuraTypography.labelSm,
    ),
    splashFactory: InkRipple.splashFactory, // radial ripple per DESIGN.md
    // Dialogs/sheets float as glass-adjacent dark surfaces with the
    // mandated extreme corner radius.
    dialogTheme: const DialogThemeData(
      backgroundColor: AuraColors.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: AuraShapes.cardRadius),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent, // sheets draw their own glass
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AuraShapes.radiusLg)),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: AuraColors.geminiCyan,
      inactiveTrackColor: AuraColors.surfaceContainerHighest,
      thumbColor: AuraColors.geminiCyan,
      overlayColor: AuraColors.geminiCyan.withValues(alpha: 0.15),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: AuraColors.silverText,
      systemOverlayStyle: SystemUiOverlayStyle.light,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AuraColors.surfaceContainerHigh,
      contentTextStyle: AuraTypography.bodyMd,
      behavior: SnackBarBehavior.floating,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AuraShapes.radiusMd)),
      ),
    ),
  );
}
