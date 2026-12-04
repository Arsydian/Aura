// Responsive layout helpers.
//
// Aura supports phones and tablets in both orientations. Rather than
// sprinkling MediaQuery math through every screen, widgets ask for an
// [AuraLayout] which answers the two questions that actually matter:
//   1. Is this a tablet-class width? (drives nav rail vs bottom bar,
//      grid column counts, margins)
//   2. Is the window landscape? (drives two-pane layouts on tablets)
import 'package:flutter/widgets.dart';

import '../theme/aura_theme.dart';

/// Width (dp) at or above which we use tablet layouts. 600dp is the
/// conventional Material breakpoint between phone and tablet.
const double kTabletBreakpoint = 600;

/// Describes the current size class of the window.
enum AuraSizeClass { phone, tablet }

/// Snapshot of the responsive context for the current build.
class AuraLayout {
  const AuraLayout._(this.sizeClass, this.isLandscape, this.width);

  /// Reads the responsive snapshot from the nearest MediaQuery.
  factory AuraLayout.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return AuraLayout._(
      size.shortestSide >= kTabletBreakpoint ? AuraSizeClass.tablet : AuraSizeClass.phone,
      size.width > size.height,
      size.width,
    );
  }

  final AuraSizeClass sizeClass;
  final bool isLandscape;
  final double width;

  bool get isTablet => sizeClass == AuraSizeClass.tablet;
  bool get isPhone => sizeClass == AuraSizeClass.phone;

  /// True for the tablet-landscape case that gets dedicated two-pane layouts.
  bool get isTabletLandscape => isTablet && isLandscape;

  /// Horizontal screen margin per DESIGN.md (24px mobile / 64px tablet).
  double get screenMargin =>
      isTablet ? AuraSpacing.marginTablet : AuraSpacing.marginMobile;

  /// Cover-grid column count, tuned per class/orientation.
  int get gridColumns {
    if (isPhone) return isLandscape ? 4 : 2;
    return isLandscape ? 6 : 4;
  }
}
