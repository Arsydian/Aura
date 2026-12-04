// Extracts a two-color palette from an item's cover art to drive the
// Environmental Aura background and player glow. Falls back to the Gemini
// accents when art is missing or too dark/muddy to be useful.
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:palette_generator/palette_generator.dart';

import '../../core/theme/aura_colors.dart';
import '../../data/providers.dart';

/// Two accent colors derived from the cover of [itemId].
final coverPaletteProvider =
    FutureProvider.family<List<Color>, String>((ref, itemId) async {
  final api = ref.watch(absApiProvider);
  if (api == null) return AuraColors.activeGradient;
  try {
    final palette = await PaletteGenerator.fromImageProvider(
      CachedNetworkImageProvider(api.coverUrl(itemId), headers: api.coverHeaders),
      maximumColorCount: 12,
      timeout: const Duration(seconds: 6),
    );
    // Prefer vibrant tones — they read best as glow on true black.
    final primary = palette.vibrantColor?.color ??
        palette.lightVibrantColor?.color ??
        palette.dominantColor?.color;
    final secondary = palette.darkVibrantColor?.color ??
        palette.mutedColor?.color ??
        palette.dominantColor?.color;
    if (primary == null) return AuraColors.activeGradient;
    return [_ensureGlowable(primary), _ensureGlowable(secondary ?? primary)];
  } catch (_) {
    return AuraColors.activeGradient;
  }
});

/// Very dark or desaturated colors disappear against the Deep Canvas;
/// nudge them toward something that can visibly glow.
Color _ensureGlowable(Color color) {
  final hsl = HSLColor.fromColor(color);
  return hsl
      .withLightness(hsl.lightness.clamp(0.45, 0.75))
      .withSaturation(hsl.saturation.clamp(0.35, 1.0))
      .toColor();
}
