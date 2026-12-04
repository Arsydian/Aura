// Typography tokens for the "Neural Expressive" design system.
//
// DESIGN.md prescribes Inter exclusively, with a "rhythmic but not aggressive"
// scale. Two notable rules are encoded here:
//   * Headline weights run slightly lighter than typical light-mode designs
//     (500–600) to counteract the visual bleed of bright text on black.
//   * Metadata labels are uppercase with widened letter spacing.
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'aura_colors.dart';

/// Static text styles for Aura, mirroring the named roles in DESIGN.md.
/// Use these (or the ThemeData mapping in aura_theme.dart) instead of ad-hoc
/// TextStyles.
abstract final class AuraTypography {
  /// Base Inter style all roles derive from. Silver-white by default —
  /// never pure white (anti-haloing rule).
  static TextStyle get _base => GoogleFonts.inter(color: AuraColors.silverText);

  // ── Narrative display ─────────────────────────────────────────────────────

  /// headline-xl: 48/56, w700, -0.02em. Book titles and hero greetings only.
  static TextStyle get headlineXl => _base.copyWith(
        fontSize: 48,
        fontWeight: FontWeight.w700,
        height: 56 / 48,
        letterSpacing: 48 * -0.02,
      );

  /// headline-lg: 32/40, w600, -0.01em. Section heroes on tablet.
  static TextStyle get headlineLg => _base.copyWith(
        fontSize: 32,
        fontWeight: FontWeight.w600,
        height: 40 / 32,
        letterSpacing: 32 * -0.01,
      );

  /// headline-lg-mobile: 28/36, w600. Section heroes on phones.
  static TextStyle get headlineLgMobile => _base.copyWith(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        height: 36 / 28,
      );

  /// Section headers ("Genres", "Recent Books") — between body and headline.
  static TextStyle get titleMd => _base.copyWith(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        height: 28 / 22,
      );

  // ── Reading hierarchy ─────────────────────────────────────────────────────

  /// body-lg: 18/28. Generous 1.5x+ line height to prevent eye strain.
  static TextStyle get bodyLg => _base.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w400,
        height: 28 / 18,
      );

  /// body-md: 16/24. Default body text.
  static TextStyle get bodyMd => _base.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        height: 24 / 16,
      );

  /// Dimmed variant of bodyMd for secondary copy (authors, descriptions).
  static TextStyle get bodyMdDim =>
      bodyMd.copyWith(color: AuraColors.onSurfaceVariant);

  // ── Metadata labels ───────────────────────────────────────────────────────

  /// label-md: 14/20, w500, +0.05em. Buttons and prominent labels.
  static TextStyle get labelMd => _base.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        height: 20 / 14,
        letterSpacing: 14 * 0.05,
      );

  /// label-sm: 12/16, w600, +0.08em. Uppercase metadata (chapter numbers,
  /// time remaining). Callers should pass already-uppercased strings.
  static TextStyle get labelSm => _base.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        height: 16 / 12,
        letterSpacing: 12 * 0.08,
      );

  /// labelSm in the dim metadata color.
  static TextStyle get labelSmDim =>
      labelSm.copyWith(color: AuraColors.onSurfaceVariant);
}
