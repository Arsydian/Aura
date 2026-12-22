// Authenticated, cached cover-art image with the design system's rounded
// corners and a graceful placeholder (covers can be missing or slow on LAN).
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/aura_colors.dart';
import '../../../core/theme/aura_theme.dart';
import '../../../data/providers.dart';

class CoverImage extends ConsumerWidget {
  const CoverImage({super.key, required this.itemId, this.radius = AuraShapes.radius, this.fit = BoxFit.cover});

  final String itemId;
  final double radius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(absApiProvider);
    if (api == null) return _placeholder();
    final url = api.coverUrl(itemId);
    if (url.isEmpty) return _placeholder();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url,
        httpHeaders: api.coverHeaders,
        fit: fit,
        fadeInDuration: const Duration(milliseconds: 250),
        placeholder: (_, _) => _placeholder(),
        errorWidget: (_, _, _) => _placeholder(icon: Icons.menu_book_rounded),
      ),
    );
  }

  Widget _placeholder({IconData icon = Icons.graphic_eq_rounded}) => Container(
        color: AuraColors.surfaceContainerLow,
        alignment: Alignment.center,
        child: Icon(icon, color: AuraColors.outlineVariant, size: 32),
      );
}
