// The "Environmental Aura" — DESIGN.md's Z-Index 1 layer.
//
// A pair of large, heavily-blurred colored blobs that float behind content,
// slowly "breathing" (scaling/drifting) to make the interface feel alive.
// The colors are normally derived from the current book's cover art (see the
// player feature); they default to the Gemini accents.
import 'package:flutter/material.dart';

import '../theme/aura_colors.dart';
import '../theme/aura_motion.dart';

/// Paints the Deep Canvas plus an animated ambient glow behind [child].
///
/// Place this at the root of a screen:
/// ```dart
/// AuraBackground(colors: palette, child: ...)
/// ```
class AuraBackground extends StatefulWidget {
  const AuraBackground({
    super.key,
    required this.child,
    this.colors = AuraColors.activeGradient,
    this.intensity = 0.35,
  });

  final Widget child;

  /// Two-or-more colors driving the glow blobs (usually from cover art).
  final List<Color> colors;

  /// Peak opacity of the glow (kept low — the canvas must stay near-black).
  final double intensity;

  @override
  State<AuraBackground> createState() => _AuraBackgroundState();
}

class _AuraBackgroundState extends State<AuraBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath;

  @override
  void initState() {
    super.initState();
    // A slow oscillation (0→1→0) drives both blob scale and drift, giving
    // the "breathing organism" effect.
    _breath = AnimationController(vsync: this, duration: AuraMotion.breath)
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorA = widget.colors.first;
    final colorB = widget.colors.length > 1 ? widget.colors[1] : widget.colors.first;

    return ColoredBox(
      color: AuraColors.deepCanvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _breath,
            builder: (context, _) {
              final t = Curves.easeInOut.transform(_breath.value);
              return Stack(
                children: [
                  // Upper-left blob drifts down-right as it "inhales".
                  _GlowBlob(
                    color: colorA,
                    opacity: widget.intensity * (0.7 + 0.3 * t),
                    alignment: Alignment(-0.8 + 0.2 * t, -0.7 + 0.15 * t),
                    radiusFactor: 0.9 + 0.15 * t,
                  ),
                  // Lower-right blob breathes in the opposite phase.
                  _GlowBlob(
                    color: colorB,
                    opacity: widget.intensity * (1.0 - 0.3 * t),
                    alignment: Alignment(0.9 - 0.2 * t, 0.8 - 0.15 * t),
                    radiusFactor: 1.05 - 0.15 * t,
                  ),
                ],
              );
            },
          ),
          widget.child,
        ],
      ),
    );
  }
}

/// One soft radial glow. Implemented as a radial gradient rather than a
/// blurred solid so it costs nothing beyond a single gradient fill.
class _GlowBlob extends StatelessWidget {
  const _GlowBlob({
    required this.color,
    required this.opacity,
    required this.alignment,
    required this.radiusFactor,
  });

  final Color color;
  final double opacity;
  final Alignment alignment;
  final double radiusFactor;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: alignment,
          radius: radiusFactor,
          colors: [color.withValues(alpha: opacity), color.withValues(alpha: 0)],
        ),
      ),
    );
  }
}
