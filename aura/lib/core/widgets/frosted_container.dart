// "Frosted Obsidian" glass container — the standard floating surface of the
// Neural Expressive design system.
//
// DESIGN.md rules implemented here:
//   * Translucent rgba(18,18,18,0.7) fill with a strong backdrop blur.
//   * No drop shadows (invisible on true black); edges are defined by a
//     0.5px silver border instead.
//   * Extreme corner radius (32px default).
import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/aura_colors.dart';
import '../theme/aura_theme.dart';

/// A glassmorphic container used for cards, sheets, and floating panels.
class FrostedContainer extends StatelessWidget {
  const FrostedContainer({
    super.key,
    required this.child,
    this.borderRadius = AuraShapes.cardRadius,
    this.padding,
    this.blurSigma = 15,
    this.fillColor = AuraColors.frostedObsidian,
    this.borderColor = AuraColors.glassBorder,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;

  /// Backdrop blur strength. DESIGN.md asks for a heavy 30px CSS blur; a
  /// sigma of ~15 is the visual equivalent (CSS blur radius ≈ 2×sigma).
  final double blurSigma;

  final Color fillColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      // Clip first so the backdrop blur only samples what's behind the card.
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: fillColor,
            borderRadius: borderRadius,
            border: Border.all(color: borderColor, width: 0.5),
          ),
          // Transparent Material so descendants (ListTile, InkWell) paint
          // their ink effects above the glass fill instead of on a Material
          // hidden behind it.
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}
