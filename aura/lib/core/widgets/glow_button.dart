// Pill-shaped buttons with the "Gemini Glow" treatment.
//
// DESIGN.md component spec:
//   * Primary: fully rounded pill, Frosted Obsidian base, subtle inner glow.
//   * Secondary: transparent with a 1px silver-white stroke.
//   * On press, buttons emit a radial ripple from the contact point
//     (Material's InkRipple already behaves this way).
import 'package:flutter/material.dart';

import '../theme/aura_colors.dart';
import '../theme/aura_typography.dart';

/// Primary pill button: glass base with an iridescent glow halo.
class GlowButton extends StatelessWidget {
  const GlowButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.glowColor = AuraColors.geminiCyan,
    this.expand = false,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// Color of the soft outer glow ring; cyan for normal actions.
  final Color glowColor;

  /// When true the button stretches to the available width.
  final bool expand;

  /// When true the button ignores taps but keeps its glow lit — used while an
  /// async action it triggered (e.g. starting playback) is in flight.
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final button = DecoratedBox(
      // The glow lives on an outer DecoratedBox so the ink ripple inside the
      // Material isn't tinted by it.
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            // Keep the glow lit while loading so the button still reads active.
            color: glowColor.withValues(alpha: (onPressed == null && !loading) ? 0.0 : 0.25),
            blurRadius: 24,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Material(
        color: AuraColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: BorderRadius.circular(999),
          splashColor: glowColor.withValues(alpha: 0.2),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AuraColors.glassBorder, width: 0.5),
            ),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (loading) ...[
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AuraColors.geminiCyan),
                  ),
                  const SizedBox(width: 8),
                ] else if (icon != null) ...[
                  Icon(icon, size: 18, color: AuraColors.silverText),
                  const SizedBox(width: 8),
                ],
                Text(label, style: AuraTypography.labelMd),
              ],
            ),
          ),
        ),
      ),
    );
    return button;
  }
}

/// Secondary "ghost" pill button: transparent with a silver stroke.
class GhostButton extends StatelessWidget {
  const GhostButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: enabled ? onPressed : null,
        borderRadius: BorderRadius.circular(999),
        splashColor: AuraColors.silverText.withValues(alpha: 0.1),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: AuraColors.silverText.withValues(alpha: 0.6),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading) ...[
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AuraColors.geminiCyan),
                ),
                const SizedBox(width: 8),
              ] else if (icon != null) ...[
                Icon(icon, size: 18, color: AuraColors.silverText),
                const SizedBox(width: 8),
              ],
              Text(label, style: AuraTypography.labelMd),
            ],
          ),
        ),
      ),
    );
  }
}
