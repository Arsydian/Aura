// Persistent mini-player docked above the navigation bar: cover thumbnail,
// title, play/pause, and a hairline progress bar. Tapping it expands to the
// full Now Playing screen. Renders nothing until something has been played.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/aura_colors.dart';
import '../../../core/theme/aura_typography.dart';
import '../../../core/widgets/frosted_container.dart';
import '../../../core/widgets/gemini_gradient.dart';
import '../../library/widgets/cover_image.dart';
import '../player_providers.dart';

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nowPlaying = ref.watch(playerControllerProvider);
    if (nowPlaying == null) return const SizedBox.shrink();

    final playing = ref.watch(playerPlayingProvider).value ?? false;
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final fraction = nowPlaying.duration.inMilliseconds == 0
        ? 0.0
        : position.inMilliseconds / nowPlaying.duration.inMilliseconds;

    return FrostedContainer(
      borderRadius: const BorderRadius.all(Radius.circular(24)),
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: () => context.push('/player'),
        borderRadius: const BorderRadius.all(Radius.circular(24)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 6),
              child: Row(
                children: [
                  SizedBox(
                      width: 40,
                      height: 40,
                      child: CoverImage(itemId: nowPlaying.coverItemId, radius: 10)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(nowPlaying.title,
                            style:
                                AuraTypography.bodyMd.copyWith(fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        Text(nowPlaying.author,
                            style: AuraTypography.labelSmDim,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () =>
                        ref.read(playerControllerProvider.notifier).togglePlayPause(),
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: AuraColors.silverText,
                      size: 30,
                    ),
                  ),
                ],
              ),
            ),
            // Hairline gradient progress along the bottom edge.
            ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
              child: SizedBox(
                height: 3,
                child: Stack(children: [
                  Container(color: AuraColors.surfaceContainerHighest),
                  FractionallySizedBox(
                    widthFactor: fraction.clamp(0.0, 1.0),
                    child: DecoratedBox(
                        decoration: BoxDecoration(gradient: GeminiGradients.active())),
                  ),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
