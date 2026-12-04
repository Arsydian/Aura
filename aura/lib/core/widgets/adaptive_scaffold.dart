// App-level navigation shell.
//
// Phones get a floating glass bottom navigation bar (per the mockups);
// tablets get a left navigation rail so content keeps the full height.
// The shell also reserves a slot just above the bottom bar for the
// mini-player, which the player feature injects.
import 'package:flutter/material.dart';

import '../responsive/breakpoints.dart';
import '../theme/aura_colors.dart';
import '../theme/aura_typography.dart';
import 'frosted_container.dart';

/// One top-level navigation destination (Library, Search, Stats, Settings…).
class AuraDestination {
  const AuraDestination({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// Scaffold that adapts its navigation chrome to the size class.
class AdaptiveScaffold extends StatelessWidget {
  const AdaptiveScaffold({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.body,
    this.miniPlayer,
  });

  final List<AuraDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget body;

  /// Optional persistent mini-player, docked above the bottom bar (phone)
  /// or at the bottom of the content area (tablet).
  final Widget? miniPlayer;

  @override
  Widget build(BuildContext context) {
    final layout = AuraLayout.of(context);
    return layout.isTablet ? _buildTablet(context) : _buildPhone(context);
  }

  // ── Phone: floating glass bottom bar ───────────────────────────────────────

  Widget _buildPhone(BuildContext context) {
    return Scaffold(
      // Body extends behind the floating bar so the Deep Canvas is continuous.
      extendBody: true,
      body: body,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (miniPlayer != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: miniPlayer!,
                ),
              FrostedContainer(
                borderRadius: const BorderRadius.all(Radius.circular(999)),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    for (var i = 0; i < destinations.length; i++)
                      Expanded(
                        child: _PhoneNavItem(
                          destination: destinations[i],
                          selected: i == selectedIndex,
                          onTap: () => onDestinationSelected(i),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Tablet: left navigation rail ──────────────────────────────────────────

  Widget _buildTablet(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            NavigationRail(
              backgroundColor: Colors.transparent,
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              labelType: NavigationRailLabelType.all,
              indicatorColor: AuraColors.geminiCyan.withValues(alpha: 0.15),
              selectedIconTheme: const IconThemeData(color: AuraColors.geminiCyan),
              unselectedIconTheme:
                  const IconThemeData(color: AuraColors.onSurfaceVariant),
              selectedLabelTextStyle:
                  AuraTypography.labelSm.copyWith(color: AuraColors.geminiCyan),
              unselectedLabelTextStyle: AuraTypography.labelSmDim,
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(icon: Icon(d.icon), label: Text(d.label)),
              ],
            ),
            Expanded(
              child: Column(
                children: [
                  Expanded(child: body),
                  if (miniPlayer != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: miniPlayer!,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A single item in the phone bottom bar: icon + tiny label, cyan when active.
class _PhoneNavItem extends StatelessWidget {
  const _PhoneNavItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final AuraDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AuraColors.geminiCyan : AuraColors.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(destination.icon, color: color, size: 24),
            const SizedBox(height: 2),
            Text(
              destination.label,
              style: AuraTypography.labelSm.copyWith(color: color, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}
