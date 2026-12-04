// Motion tokens for the "Neural Expressive" design system.
//
// DESIGN.md describes motion as "liquid physics": soft, elastic, organic.
// These durations/curves give every animation in the app a consistent feel.
import 'package:flutter/animation.dart';

/// Shared animation durations and curves.
abstract final class AuraMotion {
  /// Quick state changes (button presses, chip selection).
  static const Duration fast = Duration(milliseconds: 150);

  /// Standard transitions (panel slides, fades).
  static const Duration standard = Duration(milliseconds: 300);

  /// Expressive transitions (shared-element morphs, player expansion).
  static const Duration slow = Duration(milliseconds: 500);

  /// The "breathing" cycle used by ambient/aura animations.
  static const Duration breath = Duration(seconds: 4);

  /// Default easing — smooth in/out, no hard stops ("no harsh transitions").
  static const Curve ease = Curves.easeInOutCubic;

  /// Elastic overshoot for "liquid" elements (scrubber release, play morph).
  static const Curve liquid = Curves.easeOutBack;

  /// Gentle settle used when elements float into place.
  static const Curve settle = Curves.easeOutQuart;
}
