// Item detail screen, matching the book_detail mockup:
//   * Large cover with the Environmental Aura glowing behind it
//   * Title / author / narrator / duration metadata
//   * Play-or-Resume glow button (+ progress when started)
//   * Genre chips, description
//   * Chapter list (books) or episode list (podcasts)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/models/library_item.dart';
import '../../core/responsive/breakpoints.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_theme.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/aura_background.dart';
import '../../core/widgets/frosted_container.dart';
import '../../core/widgets/glow_button.dart';
import '../../data/progress_providers.dart';
import '../library/library_providers.dart';
import '../downloads/download_button.dart';
import '../library/widgets/cover_image.dart';
import '../player/player_providers.dart';

class ItemDetailScreen extends ConsumerWidget {
  const ItemDetailScreen({super.key, required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final itemAsync = ref.watch(itemDetailProvider(itemId));

    return Scaffold(
      body: AuraBackground(
        child: itemAsync.when(
          loading: () => const Center(
              child: CircularProgressIndicator(color: AuraColors.geminiCyan)),
          error: (e, _) => Center(
            child: Text('Could not load this title.', style: AuraTypography.bodyMdDim),
          ),
          data: (item) => _ItemDetailBody(item: item),
        ),
      ),
    );
  }
}

class _ItemDetailBody extends ConsumerWidget {
  const _ItemDetailBody({required this.item});

  final LibraryItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = AuraLayout.of(context);
    final progress = ref.watch(itemProgressProvider((item.id, null)));
    final started = (progress?.progress ?? 0) > 0.001 && !(progress?.isFinished ?? false);

    // Tablet landscape: cover pane left, scrollable info right.
    if (layout.isTabletLandscape) {
      return SafeArea(
        child: Row(children: [
          Expanded(
            flex: 2,
            child: Padding(
              padding: const EdgeInsets.all(AuraSpacing.xl),
              child: Center(child: _CoverPane(item: item)),
            ),
          ),
          Expanded(
            flex: 3,
            child: _InfoList(item: item, progress: progress?.progress, started: started),
          ),
        ]),
      );
    }

    return SafeArea(
      child: ListView(
        padding: EdgeInsets.symmetric(horizontal: layout.screenMargin)
            .copyWith(top: 8, bottom: 140),
        children: [
          const _BackRow(),
          const SizedBox(height: AuraSpacing.md),
          Center(
            child: SizedBox(
              width: layout.isTablet ? 320 : 240,
              height: layout.isTablet ? 320 : 240,
              child: _CoverPane(item: item),
            ),
          ),
          const SizedBox(height: AuraSpacing.lg),
          ..._infoChildren(context, ref, item, progress?.progress, started),
        ],
      ),
    );
  }
}

/// Cover with a soft aura glow halo behind it.
class _CoverPane extends StatelessWidget {
  const _CoverPane({required this.item});

  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AuraShapes.radiusLg),
          boxShadow: [
            BoxShadow(
                color: AuraColors.geminiPurple.withValues(alpha: 0.25),
                blurRadius: 60,
                spreadRadius: 4),
            BoxShadow(
                color: AuraColors.geminiCyan.withValues(alpha: 0.18),
                blurRadius: 90,
                spreadRadius: 12),
          ],
        ),
        child: CoverImage(itemId: item.id, radius: AuraShapes.radiusLg),
      ),
    );
  }
}

class _BackRow extends StatelessWidget {
  const _BackRow();

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      IconButton(
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.arrow_back_rounded, color: AuraColors.silverText),
      ),
    ]);
  }
}

/// Scrollable info column used by the tablet-landscape split layout.
class _InfoList extends ConsumerWidget {
  const _InfoList({required this.item, required this.progress, required this.started});

  final LibraryItem item;
  final double? progress;
  final bool started;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, AuraSpacing.xl, AuraSpacing.xl, 140),
      children: [
        const _BackRow(),
        ..._infoChildren(context, ref, item, progress, started),
      ],
    );
  }
}

/// Shared metadata/actions/chapters content for both layouts.
/// Starts playback and then opens the full player. The detail route has no
/// mini player (that lives on the home shell), so without this the screen
/// would give no visible feedback that audio started.
Future<void> _playAndShow(BuildContext context, WidgetRef ref, String itemId,
    {String? episodeId, Duration? startAt}) async {
  await ref
      .read(playerControllerProvider.notifier)
      .playItem(itemId, episodeId: episodeId, startAt: startAt);
  if (context.mounted) context.push('/player');
}

/// Primary Play/Resume button that shows a spinner inside and a pulsing glow
/// halo *around* itself while playback is being prepared on the server — which
/// can take several seconds before the player screen opens.
class _PlayButton extends ConsumerStatefulWidget {
  const _PlayButton({required this.itemId, required this.started, this.playable = true});

  final String itemId;
  final bool started;

  /// False for titles the server can't stream (AuraWeb "unsupported", e.g.
  /// encrypted .aaxc): the button stays visible but disabled.
  final bool playable;

  @override
  ConsumerState<_PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends ConsumerState<_PlayButton>
    with SingleTickerProviderStateMixin {
  // Created in initState, NOT as a lazy `late final`: the field is only read
  // while loading, so leaving the page without pressing Play meant dispose()
  // was the first read — constructing an AnimationController mid-unmount,
  // which trips "Looking up a deactivated widget's ancestor is unsafe".
  late final AnimationController _pulse;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1100))
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      await ref
          .read(playerControllerProvider.notifier)
          .playItem(widget.itemId);
      if (mounted) context.push('/player');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Couldn’t start playback.')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.playable) {
      return const GlowButton(
        label: 'Can’t play this format',
        icon: Icons.block_rounded,
        expand: true,
      );
    }
    final button = GlowButton(
      label: _loading ? 'Starting…' : (widget.started ? 'Resume' : 'Play'),
      icon: Icons.play_arrow_rounded,
      expand: true,
      loading: _loading,
      onPressed: _start,
    );
    if (!_loading) return button;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final t = _pulse.value;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: AuraColors.geminiCyan.withValues(alpha: 0.20 + 0.30 * t),
                blurRadius: 18 + 26 * t,
                spreadRadius: 1 + 4 * t,
              ),
            ],
          ),
          child: child,
        );
      },
      child: button,
    );
  }
}

List<Widget> _infoChildren(
    BuildContext context, WidgetRef ref, LibraryItem item, double? progress, bool started) {
  final meta = item.metadata;
  return [
    Text(meta.title, style: AuraTypography.headlineLgMobile, textAlign: TextAlign.start),
    if (meta.subtitle != null) ...[
      const SizedBox(height: 4),
      Text(meta.subtitle!, style: AuraTypography.bodyMdDim),
    ],
    const SizedBox(height: AuraSpacing.sm),
    // Authors with ids (expanded book payloads) link to an author-filtered
    // browse grid; otherwise the name is plain text.
    if (meta.authors.isEmpty)
      Text(meta.authorName, style: AuraTypography.bodyMdDim)
    else
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (i, author) in meta.authors.indexed) ...[
            if (i > 0) Text(', ', style: AuraTypography.bodyMdDim),
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => context.push(Uri(
                path: '/browse',
                queryParameters: {'authorId': author.id, 'author': author.name},
              ).toString()),
              child: Text(
                author.name,
                style: AuraTypography.bodyMdDim.copyWith(color: AuraColors.geminiCyan),
              ),
            ),
          ],
        ],
      ),
    if (meta.narratorName.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('Narrated by ${meta.narratorName}', style: AuraTypography.labelSmDim),
      ),
    // Series membership links to the series' full book list, so the next
    // book is one tap away.
    for (final s in meta.series)
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => context.push(Uri(
            path: '/browse',
            queryParameters: {'seriesId': s.id, 'series': s.name},
          ).toString()),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.collections_bookmark_outlined,
                size: 16, color: AuraColors.geminiCyan),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                s.sequence == null || s.sequence!.isEmpty
                    ? s.name
                    : '${s.name} · Book ${s.sequence}',
                style:
                    AuraTypography.labelMd.copyWith(color: AuraColors.geminiCyan),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: AuraColors.onSurfaceVariant),
          ]),
        ),
      ),
    const SizedBox(height: AuraSpacing.sm),
    if (!item.isPodcast)
      Text(
        '${formatHoursMinutes(item.duration)}'
        '${(progress ?? 0) > 0.001 ? ' • ${formatPercent(progress!)} listened' : ''}',
        style: AuraTypography.labelSmDim,
      ),
    const SizedBox(height: AuraSpacing.lg),
    if (!item.isPodcast)
      Row(children: [
        Expanded(
            child: _PlayButton(itemId: item.id, started: started, playable: item.playable)),
        if (item.playable) ...[
          const SizedBox(width: AuraSpacing.md),
          DownloadButton(itemId: item.id),
        ],
      ]),
    if (meta.genres.isNotEmpty) ...[
      const SizedBox(height: AuraSpacing.lg),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          // Each genre chip links to a genre-filtered browse grid.
          for (final (i, g) in meta.genres.indexed)
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => context.push(
                  Uri(path: '/browse', queryParameters: {'genre': g}).toString()),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: AuraColors.chipFill(
                      [AuraColors.geminiCyan, AuraColors.geminiPurple, AuraColors.geminiPink][i % 3]),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(g, style: AuraTypography.labelSm),
              ),
            ),
        ],
      ),
    ],
    if (meta.description != null && meta.description!.isNotEmpty) ...[
      const SizedBox(height: AuraSpacing.lg),
      Text(_stripHtml(meta.description!), style: AuraTypography.bodyLg),
    ],
    // Chapters (books) / episodes (podcasts)
    if (item.media.chapters.isNotEmpty) ...[
      const SizedBox(height: AuraSpacing.sectionGap),
      Text('CHAPTERS', style: AuraTypography.labelSmDim),
      const SizedBox(height: AuraSpacing.md),
      FrostedContainer(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          for (final chapter in item.media.chapters)
            ListTile(
              dense: true,
              title: Text(chapter.title, style: AuraTypography.bodyMd),
              trailing: Text(formatClock(chapter.startDuration),
                  style: AuraTypography.labelSmDim),
              onTap: item.playable
                  ? () => _playAndShow(context, ref, item.id, startAt: chapter.startDuration)
                  : null,
            ),
        ]),
      ),
    ],
    if (item.isPodcast && item.media.episodes.isNotEmpty) ...[
      const SizedBox(height: AuraSpacing.sectionGap),
      Text('EPISODES', style: AuraTypography.labelSmDim),
      const SizedBox(height: AuraSpacing.md),
      FrostedContainer(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          for (final ep in _sortedEpisodes(item))
            Consumer(builder: (context, ref, _) {
              final epProgress = ref.watch(itemProgressProvider((item.id, ep.id)));
              final fraction = epProgress?.progress ?? 0;
              // Feed episodes the server hasn't downloaded yet (AuraWeb) are
              // listed for context but dimmed and not playable.
              if (!ep.audioAvailable) {
                return Opacity(
                  opacity: 0.45,
                  child: ListTile(
                    title: Text(ep.title,
                        style: AuraTypography.bodyMd,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        if (_episodeDate(ep).isNotEmpty) _episodeDate(ep),
                        _episodeStatusLabel(ep.status),
                      ].join(' • '),
                      style: AuraTypography.labelSmDim,
                    ),
                    trailing: const Icon(Icons.cloud_off_rounded,
                        color: AuraColors.onSurfaceVariant),
                  ),
                );
              }
              return ListTile(
                title: Text(ep.title,
                    style: AuraTypography.bodyMd, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${_episodeDate(ep)}${ep.duration > 0 ? ' • ${formatHoursMinutes(Duration(seconds: ep.duration.round()))}' : ''}'
                  '${fraction > 0.001 ? ' • ${formatPercent(fraction)}' : ''}',
                  style: AuraTypography.labelSmDim,
                ),
                trailing: Icon(
                  (epProgress?.isFinished ?? false)
                      ? Icons.check_circle_rounded
                      : Icons.play_circle_outline_rounded,
                  color: (epProgress?.isFinished ?? false)
                      ? AuraColors.geminiCyan
                      : AuraColors.silverText,
                ),
                onTap: () => _playAndShow(context, ref, item.id, episodeId: ep.id),
              );
            }),
        ]),
      ),
    ],
  ];
}

/// Human label for an unavailable episode's server-side download state.
String _episodeStatusLabel(String? status) => switch (status) {
      'queued' => 'Queued on server',
      'downloading' => 'Downloading on server',
      'failed' => 'Server download failed',
      _ => 'Not on server yet',
    };

/// Newest episodes first (matching every podcast app convention).
List<PodcastEpisode> _sortedEpisodes(LibraryItem item) {
  final eps = [...item.media.episodes];
  eps.sort((a, b) => (b.publishedAt ?? 0).compareTo(a.publishedAt ?? 0));
  return eps;
}

String _episodeDate(PodcastEpisode ep) {
  if (ep.publishedAt == null) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ep.publishedAt!);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// ABS descriptions are often HTML; we render plain text in v1.
String _stripHtml(String html) =>
    html.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
