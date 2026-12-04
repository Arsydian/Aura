// Gemini Glow gradient helpers.
//
// DESIGN.md: gradients must have a "sharp leading edge" at the point of focus
// that transitions into a "diffused tail" fading toward the black canvas.
// We encode that as non-uniform gradient stops: the first color holds briefly
// (sharp edge) and the tail stretches over most of the run.
import 'package:flutter/material.dart';

import '../theme/aura_colors.dart';

/// Builders for the signature iridescent gradients.
abstract final class GeminiGradients {
  /// The active/playback sweep: cyan (sharp) → purple (diffused).
  static LinearGradient active({
    AlignmentGeometry begin = Alignment.centerLeft,
    AlignmentGeometry end = Alignment.centerRight,
  }) =>
      LinearGradient(
        begin: begin,
        end: end,
        colors: AuraColors.activeGradient,
        stops: const [0.05, 0.95], // hold cyan briefly, long purple tail
      );

  /// High-importance sweep: pink (sharp) → cyan (diffused).
  static LinearGradient alert({
    AlignmentGeometry begin = Alignment.centerLeft,
    AlignmentGeometry end = Alignment.centerRight,
  }) =>
      LinearGradient(
        begin: begin,
        end: end,
        colors: AuraColors.alertGradient,
        stops: const [0.05, 0.95],
      );

  /// A radial glow that fades to transparent — used behind active controls
  /// and as the basis of the Environmental Aura.
  static RadialGradient glow(Color color, {double opacity = 0.45}) =>
      RadialGradient(
        colors: [color.withValues(alpha: opacity), color.withValues(alpha: 0)],
        stops: const [0.0, 1.0],
      );
}

/// Renders [text] filled with a Gemini gradient (e.g. the "NOW PLAYING"
/// label in the mockups). Uses a ShaderMask so the text itself stays crisp.
class GradientText extends StatelessWidget {
  const GradientText(
    this.text, {
    super.key,
    required this.style,
    Gradient? gradient,
    this.textAlign,
    this.maxLines,
    this.softWrap,
  }) : gradient = gradient ?? const LinearGradient(colors: AuraColors.activeGradient);

  final String text;
  final TextStyle style;
  final Gradient gradient;
  final TextAlign? textAlign;
  final int? maxLines;
  final bool? softWrap;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => gradient.createShader(bounds),
      // Text color must be opaque for srcIn to fully replace it.
      child: Text(
        text,
        textAlign: textAlign,
        maxLines: maxLines,
        softWrap: softWrap,
        style: style.copyWith(color: Colors.white),
      ),
    );
  }
}
