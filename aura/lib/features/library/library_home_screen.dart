// Library home — the main browsing screen, matching the library_home mockup:
//   * Header: app title + library picker + server switcher avatar
//   * "Continue Listening" hero card (most recent in-progress item)
//   * Genre chips
//   * Personalized shelves (Recently Added, etc.) as cover rows
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/models/library_item.dart';
import '../../api/models/media_progress.dart';
import '../../core/responsive/breakpoints.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_theme.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/widgets/frosted_container.dart';
import '../../core/widgets/gemini_gradient.dart';
import '../../data/progress_providers.dart';
import 'library_providers.dart';
import 'widgets/cover_image.dart';
import 'widgets/item_card.dart';
import 'widgets/server_switcher.dart';

class LibraryHomeScreen extends ConsumerWidget {
  const LibraryHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = AuraLayout.of(context);
    final library = ref.watch(activeLibraryProvider);
    final shelvesAsync = library == null
        ? const AsyncValue<List<PersonalizedShelf>>.data([])
        : ref.watch(personalizedShelvesProvider(library.id));

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: AuraColors.geminiCyan,
        backgroundColor: AuraColors.surfaceContainerLow,
        onRefresh: () async {
          ref.invalidate(librariesProvider);
          if (library != null) ref.invalidate(personalizedShelvesProvider(library.id));
          ref.invalidate(progressProvider);
        },
        child: ListView(
          padding: EdgeInsets.symmetric(horizontal: layout.screenMargin)
              .copyWith(top: 8, bottom: 140),
          children: [
            const _HomeHeader(),
            const SizedBox(height: AuraSpacing.lg),
            ...shelvesAsync.when(
              loading: () => [
                const Padding(
                  padding: EdgeInsets.only(top: 120),
                  child: Center(
                      child: CircularProgressIndicator(color: AuraColors.geminiCyan)),
                ),
              ],
              error: (e, _) => [_ErrorState(onRetry: () {
                if (library != null) {
                  ref.invalidate(personalizedShelvesProvider(library.id));
                }
              })],
              data: (shelves) => _buildShelves(context, ref, shelves, layout),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildShelves(
      BuildContext context, WidgetRef ref, List<PersonalizedShelf> shelves, AuraLayout layout) {
    final progress = ref.watch(progressProvider).value ?? const {};

    // The "continue listening" shelf feeds a side-scrolling carousel of the
    // 3 most-recently-played, not-yet-finished titles. Anything the server
    // (or a fresh local sync) marks finished is dropped, and the rest are
    // ordered newest-listened first.
    final continueShelf =
        shelves.where((s) => s.id.contains('continue')).firstOrNull;
    final continueItems = [
      ...?continueShelf?.items.where(
          (it) => !(progress[progressKey(it.id)]?.isFinished ?? false))
    ]..sort((a, b) {
        final la = progress[progressKey(a.id)]?.lastUpdate ?? 0;
        final lb = progress[progressKey(b.id)]?.lastUpdate ?? 0;
        return lb.compareTo(la);
      });
    final continueTop = continueItems.take(3).toList();

    // Remaining shelves render as horizontal cover rows. The "Listen Again"
    // shelf (finished titles) is replaced by an explicit "View all" entry.
    final rowShelves = shelves
        .where((s) =>
            s != continueShelf &&
            !s.id.contains('listen-again') &&
            s.items.isNotEmpty)
        .toList();

    // Genre chips: most frequent genres across everything on screen.
    final genreCounts = <String, int>{};
    for (final shelf in shelves) {
      for (final item in shelf.items) {
        for (final g in item.metadata.genres) {
          genreCounts[g] = (genreCounts[g] ?? 0) + 1;
        }
      }
    }
    final topGenres = genreCounts.keys.toList()
      ..sort((a, b) => genreCounts[b]!.compareTo(genreCounts[a]!));

    return [
      if (continueTop.isNotEmpty) ...[
        Text('Continue Listening', style: AuraTypography.titleMd),
        const SizedBox(height: AuraSpacing.md),
        _ContinueListeningCarousel(items: continueTop, progress: progress),
        const SizedBox(height: AuraSpacing.sectionGap),
      ],
      if (topGenres.isNotEmpty) ...[
        Text('Genres', style: AuraTypography.titleMd),
        const SizedBox(height: AuraSpacing.md),
        _GenreChips(genres: topGenres.take(8).toList()),
        const SizedBox(height: AuraSpacing.sectionGap),
      ],
      for (final shelf in rowShelves) ...[
        Text(shelf.label, style: AuraTypography.titleMd),
        const SizedBox(height: AuraSpacing.md),
        _ShelfRow(shelf: shelf, layout: layout),
        const SizedBox(height: AuraSpacing.sectionGap),
      ],
      // Replaces the old "Listen Again" shelf: a gateway into the full
      // library with filter + sort controls.
      const _ViewAllButton(),
      if (continueTop.isEmpty && rowShelves.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 120),
          child: Center(
            child: Text('This library is empty.', style: AuraTypography.bodyMdDim),
          ),
        ),
    ];
  }
}

/// Title row: wordmark, library picker, and the server avatar.
class _HomeHeader extends ConsumerWidget {
  const _HomeHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final libraries = ref.watch(librariesProvider).value ?? const [];
    final active = ref.watch(activeLibraryProvider);

    return Row(
      children: [
        GradientText('Aura', style: AuraTypography.headlineLgMobile),
        const Spacer(),
        // Library picker only appears when the server has several libraries.
        if (libraries.length > 1 && active != null)
          PopupMenuButton<String>(
            color: AuraColors.surfaceContainerHigh,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            onSelected: (id) {
              final lib = libraries.where((l) => l.id == id).firstOrNull;
              if (lib != null) ref.read(activeLibraryProvider.notifier).select(lib);
            },
            itemBuilder: (_) => [
              for (final lib in libraries)
                PopupMenuItem(
                  value: lib.id,
                  child: Row(children: [
                    Icon(lib.isPodcast ? Icons.podcasts_rounded : Icons.menu_book_rounded,
                        size: 18,
                        color: lib.id == active.id
                            ? AuraColors.geminiCyan
                            : AuraColors.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Text(lib.name, style: AuraTypography.bodyMd),
                  ]),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(children: [
                Icon(active.isPodcast ? Icons.podcasts_rounded : Icons.menu_book_rounded,
                    size: 18, color: AuraColors.geminiCyan),
                const SizedBox(width: 6),
                Text(active.name, style: AuraTypography.labelMd),
                const Icon(Icons.expand_more_rounded,
                    size: 18, color: AuraColors.onSurfaceVariant),
              ]),
            ),
          ),
        const SizedBox(width: 8),
        const ServerSwitcherButton(),
      ],
    );
  }
}

/// Side-scrolling carousel of the most-recent in-progress titles. With a
/// single item it fills the width like the old hero; with several it pages
/// through full-bleed cards that peek the next one.
class _ContinueListeningCarousel extends StatelessWidget {
  const _ContinueListeningCarousel({required this.items, required this.progress});

  final List<LibraryItem> items;
  final Map<String, MediaProgress> progress;

  @override
  Widget build(BuildContext context) {
    final multiple = items.length > 1;
    return SizedBox(
      // Tall enough for a two-line pill AND a two-line title plus the
      // author line and progress bar.
      height: 200,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cardWidth = multiple ? constraints.maxWidth * 0.86 : constraints.maxWidth;
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: multiple
                ? const PageScrollPhysics()
                : const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: AuraSpacing.gutter),
            itemBuilder: (context, i) {
              final item = items[i];
              return SizedBox(
                width: cardWidth,
                child: _ContinueListeningCard(
                  item: item,
                  progress: progress[progressKey(item.id)]?.progress ?? 0,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// One "CONTINUE LISTENING" card from the mockup, sized for the carousel.
class _ContinueListeningCard extends StatelessWidget {
  const _ContinueListeningCard({required this.item, required this.progress});

  final LibraryItem item;
  final double progress;

  @override
  Widget build(BuildContext context) {
    return FrostedContainer(
      padding: const EdgeInsets.all(20),
      child: InkWell(
        onTap: () => context.push('/item/${item.id}'),
        borderRadius: AuraShapes.cardRadius,
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Pill label with gradient text, as in the mockup.
                  // IntrinsicWidth snugs the pill to the text (instead of
                  // stretching to the column width and stranding the label on
                  // the left), and centered text keeps both lines balanced when
                  // the label wraps on narrow cards.
                  IntrinsicWidth(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AuraColors.glassBorder),
                        color: AuraColors.chipFill(AuraColors.geminiCyan),
                      ),
                      child: GradientText(
                        'CONTINUE LISTENING',
                        style: AuraTypography.labelSm.copyWith(height: 1.2),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(item.metadata.title,
                      style: AuraTypography.titleMd,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 6),
                  Text(item.metadata.authorName,
                      style: AuraTypography.bodyMdDim,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 14),
                  // Thin gradient progress bar.
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: 4,
                      child: Stack(children: [
                        Container(color: AuraColors.surfaceContainerHighest),
                        FractionallySizedBox(
                          widthFactor: progress.clamp(0.0, 1.0),
                          child: DecoratedBox(
                            decoration:
                                BoxDecoration(gradient: GeminiGradients.active()),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(width: 84, height: 84, child: CoverImage(itemId: item.id)),
          ],
        ),
      ),
    );
  }
}

/// Full-width gateway into the whole library, where filter + sort live.
class _ViewAllButton extends StatelessWidget {
  const _ViewAllButton();

  @override
  Widget build(BuildContext context) {
    return FrostedContainer(
      padding: const EdgeInsets.all(20),
      child: InkWell(
        onTap: () => context.push('/browse'),
        borderRadius: AuraShapes.cardRadius,
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AuraColors.chipFill(AuraColors.geminiCyan),
              ),
              child: const Icon(Icons.grid_view_rounded,
                  color: AuraColors.geminiCyan, size: 22),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('View all', style: AuraTypography.titleMd),
                  const SizedBox(height: 2),
                  Text('Browse the whole library — filter & sort',
                      style: AuraTypography.labelSmDim,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AuraColors.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Horizontally scrolling genre capsules, tinted per the design system.
class _GenreChips extends StatelessWidget {
  const _GenreChips({required this.genres});

  final List<String> genres;

  // Rotate through the Gemini accents so adjacent chips differ.
  static const _accents = [AuraColors.geminiCyan, AuraColors.geminiPurple, AuraColors.geminiPink];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: genres.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final accent = _accents[i % _accents.length];
          return InkWell(
            onTap: () => context.push('/browse?genre=${Uri.encodeComponent(genres[i])}'),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AuraColors.chipFill(accent),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: accent.withValues(alpha: 0.4), width: 0.5),
              ),
              child: Text(genres[i],
                  style: AuraTypography.labelMd.copyWith(color: accent)),
            ),
          );
        },
      ),
    );
  }
}

/// One personalized shelf as a horizontal cover row with a "View All" link.
class _ShelfRow extends ConsumerWidget {
  const _ShelfRow({required this.shelf, required this.layout});

  final PersonalizedShelf shelf;
  final AuraLayout layout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(progressProvider).value ?? const {};
    final cardWidth = layout.isTablet ? 168.0 : 136.0;
    return SizedBox(
      height: cardWidth + 64, // cover + two text lines
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: shelf.items.length,
        separatorBuilder: (_, _) => const SizedBox(width: AuraSpacing.gutter),
        itemBuilder: (context, i) {
          final item = shelf.items[i];
          return SizedBox(
            width: cardWidth,
            child: ItemCard(
              item: item,
              progress: progress[progressKey(item.id)]?.progress,
            ),
          );
        },
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 120),
      child: Column(children: [
        Text('Could not load the library.', style: AuraTypography.bodyMdDim),
        const SizedBox(height: 16),
        TextButton(
          onPressed: onRetry,
          child: Text('Retry',
              style: AuraTypography.labelMd.copyWith(color: AuraColors.geminiCyan)),
        ),
      ]),
    );
  }
}
