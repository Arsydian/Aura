// Cover-grid card for one library item: cover art, title, author, and a
// thin Gemini progress bar when the item is partially listened.
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../api/models/library_item.dart';
import '../../../core/theme/aura_colors.dart';
import '../../../core/theme/aura_typography.dart';
import 'cover_image.dart';

class ItemCard extends StatelessWidget {
  const ItemCard({super.key, required this.item, this.progress});

  final LibraryItem item;

  /// 0..1 listened fraction; hides the bar when null/0.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => context.push('/item/${item.id}'),
      borderRadius: BorderRadius.circular(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CoverImage(itemId: item.id),
                // Progress bar floats at the bottom edge of the cover.
                if ((progress ?? 0) > 0.001)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: progress!.clamp(0.0, 1.0),
                        minHeight: 4,
                        backgroundColor: Colors.black.withValues(alpha: 0.45),
                        valueColor: const AlwaysStoppedAnimation(AuraColors.geminiCyan),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.metadata.title,
            style: AuraTypography.bodyMd.copyWith(fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            item.metadata.authorName,
            style: AuraTypography.labelSmDim,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
