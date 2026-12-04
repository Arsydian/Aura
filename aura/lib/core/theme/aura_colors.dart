// Color tokens for the "Neural Expressive" design system.
//
// Source of truth: stitch_neural_audio_vault/neural_expressive/DESIGN.md.
// Key rules encoded here:
//   * The base canvas is true black ("Deep Canvas") for OLED efficiency.
//   * Text is never pure white — always the "Silver-White" palette, which
//     avoids the halo/vibration effect of #FFFFFF on black.
//   * The Gemini accent colors (cyan/purple/pink) signal activity and mood,
//     not decoration.
import 'package:flutter/material.dart';

/// Static color palette for Aura. All UI code should reference these tokens
/// instead of hard-coding color values, so the design system stays consistent.
abstract final class AuraColors {
  // ── Deep Canvas (backgrounds) ─────────────────────────────────────────────

  /// Pure black base background. Provides "infinite depth" on OLED.
  static const Color deepCanvas = Color(0xFF000000);

  /// Slightly lifted dark surface used where true black needs separation
  /// (e.g. cards rendered without blur support).
  static const Color surface = Color(0xFF131313);
  static const Color surfaceContainerLow = Color(0xFF1B1B1B);
  static const Color surfaceContainer = Color(0xFF1F1F1F);
  static const Color surfaceContainerHigh = Color(0xFF2A2A2A);
  static const Color surfaceContainerHighest = Color(0xFF353535);

  // ── Typography ────────────────────────────────────────────────────────────

  /// "Silver-White" — the brightest allowed text color. Never use pure white.
  static const Color silverText = Color(0xFFE2E8F0);

  /// Secondary/dimmed text.
  static const Color onSurfaceVariant = Color(0xFFCFC4C5);

  /// Tertiary text and hairline outlines.
  static const Color outline = Color(0xFF988E90);
  static const Color outlineVariant = Color(0xFF4C4546);

  // ── Gemini Glow accents ───────────────────────────────────────────────────

  /// Cyan — leading edge of "active" gradients (playback, processing).
  static const Color geminiCyan = Color(0xFF00F0FF);

  /// Purple — the middle of the signature cyan→purple sweep.
  static const Color geminiPurple = Color(0xFFBF5AF2);

  /// Pink — used for notifications and high-importance interactions.
  static const Color geminiPink = Color(0xFFFF2D55);

  // ── Frosted Obsidian (glass surfaces) ─────────────────────────────────────

  /// Translucent surface color for glass containers; always paired with a
  /// backdrop blur (see FrostedContainer).
  static const Color frostedObsidian = Color.fromRGBO(18, 18, 18, 0.7);

  /// The 0.5px "silver" border that defines glass edges against black.
  /// DESIGN.md: rgba(226, 232, 240, 0.2).
  static const Color glassBorder = Color.fromRGBO(226, 232, 240, 0.2);

  // ── Semantic ──────────────────────────────────────────────────────────────

  static const Color error = Color(0xFFFFB4AB);
  static const Color onError = Color(0xFF690005);
  static const Color errorContainer = Color(0xFF93000A);
  static const Color onErrorContainer = Color(0xFFFFDAD6);

  // ── Derived helpers ───────────────────────────────────────────────────────

  /// The signature playback/active gradient: cyan → purple.
  static const List<Color> activeGradient = [geminiCyan, geminiPurple];

  /// High-importance gradient: pink → cyan.
  static const List<Color> alertGradient = [geminiPink, geminiCyan];

  /// Low-opacity accent fills for genre chips/tags (DESIGN.md: "low-opacity
  /// versions of the secondary colors, e.g. Purple at 15%").
  static Color chipFill(Color accent) => accent.withValues(alpha: 0.15);
}
