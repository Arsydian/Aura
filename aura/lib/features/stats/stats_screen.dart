// Listening stats dashboard.
//
// Built from the server's listening stats (ABS: GET /api/me/listening-stats;
// AuraWeb: GET /api/v1/me/stats — per-day seconds + totals, and on AuraWeb the
// streak too) and the local progress map (finished count). Rendered as Neural Expressive glass
// cards: headline numbers, a 14-day activity bar chart, and the streak.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/models/listening_stats.dart';
import '../../core/responsive/breakpoints.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_theme.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/frosted_container.dart';
import '../../core/widgets/gemini_gradient.dart';
import '../../data/progress_providers.dart';
import '../../data/providers.dart';
import '../library/library_providers.dart';
import '../library/widgets/cover_image.dart';

final listeningStatsProvider = FutureProvider<ListeningStats?>((ref) async {
  final api = ref.watch(absApiProvider);
  if (api == null) return null;
  return api.getListeningStats();
});

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = AuraLayout.of(context);
    final statsAsync = ref.watch(listeningStatsProvider);
    final finished = (ref.watch(progressProvider).value ?? const {})
        .values
        .where((p) => p.isFinished)
        .length;

    return SafeArea(
      bottom: false,
      child: statsAsync.when(
        loading: () => const Center(
            child: CircularProgressIndicator(color: AuraColors.geminiCyan)),
        error: (e, _) => Center(
            child: Text('Stats unavailable.', style: AuraTypography.bodyMdDim)),
        data: (stats) {
          if (stats == null) return const SizedBox.shrink();
          final streak = stats.streakDays(DateTime.now());
          return ListView(
            padding: EdgeInsets.symmetric(horizontal: layout.screenMargin)
                .copyWith(top: 8, bottom: 140),
            children: [
              Text('Listening', style: AuraTypography.headlineLgMobile),
              const SizedBox(height: AuraSpacing.lg),

              // Headline number cards: today / total / streak / finished.
              GridView.count(
                shrinkWrap: true,
                padding: EdgeInsets.zero, // don't inherit safe-area padding
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: layout.isTablet ? 4 : 2,
                mainAxisSpacing: AuraSpacing.gutter,
                crossAxisSpacing: AuraSpacing.gutter,
                childAspectRatio: 1.5,
                children: [
                  _StatCard(
                      label: 'TODAY',
                      value: formatHoursMinutes(
                          Duration(seconds: stats.todaySeconds.round()))),
                  _StatCard(label: 'ALL TIME', value: formatHoursMinutes(stats.totalTime)),
                  _StatCard(label: 'DAY STREAK', value: '$streak'),
                  _StatCard(
                    label: 'FINISHED',
                    value: '$finished',
                    onTap: finished == 0
                        ? null
                        : () => showModalBottomSheet<void>(
                              context: context,
                              backgroundColor: AuraColors.surfaceContainerHigh,
                              shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(24))),
                              isScrollControlled: true,
                              builder: (_) => const _FinishedBooksSheet(),
                            ),
                  ),
                ],
              ),
              const SizedBox(height: AuraSpacing.sectionGap),

              Text('LAST 14 DAYS', style: AuraTypography.labelSmDim),
              const SizedBox(height: AuraSpacing.md),
              FrostedContainer(
                padding: const EdgeInsets.all(20),
                child: _ActivityChart(days: stats.days),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One glass card with an uppercase label and a gradient headline value.
/// When [onTap] is set the card becomes tappable and shows a chevron hint.
class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value, this.onTap});

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(children: [
          Text(label, style: AuraTypography.labelSmDim),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded,
                size: 14, color: AuraColors.onSurfaceVariant),
          ],
        ]),
        const SizedBox(height: 6),
        FittedBox(
          child: GradientText(value, style: AuraTypography.headlineLgMobile),
        ),
      ],
    );
    return FrostedContainer(
      borderRadius: const BorderRadius.all(Radius.circular(24)),
      padding: const EdgeInsets.all(16),
      child: onTap == null
          ? content
          : InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(24),
              child: content,
            ),
    );
  }
}

/// Bottom sheet listing every finished title (resolved from the local progress
/// map), each opening its detail page. Item metadata is fetched per row.
class _FinishedBooksSheet extends ConsumerWidget {
  const _FinishedBooksSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Unique library items the user has finished (dedupe podcast episodes that
    // share a libraryItemId).
    final ids = {
      for (final p in (ref.watch(progressProvider).value ?? const {}).values)
        if (p.isFinished) p.libraryItemId,
    }.toList();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AuraColors.outlineVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Finished  ·  ${ids.length}', style: AuraTypography.titleMd),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: ids.length,
                itemBuilder: (context, i) => _FinishedRow(itemId: ids[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One finished-book row; resolves the item's title/author/cover lazily.
class _FinishedRow extends ConsumerWidget {
  const _FinishedRow({required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final itemAsync = ref.watch(itemDetailProvider(itemId));
    return itemAsync.when(
      loading: () => const ListTile(
        contentPadding: EdgeInsets.symmetric(vertical: 6),
        leading: SizedBox(
            width: 44,
            height: 44,
            child: Center(
                child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AuraColors.geminiCyan)))),
        title: Text('Loading…'),
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (item) => ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
        leading: SizedBox(
            width: 44, height: 44, child: CoverImage(itemId: item.id, radius: 8)),
        title: Text(item.metadata.title,
            style: AuraTypography.bodyMd,
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        subtitle: Text(item.metadata.authorName,
            style: AuraTypography.labelSmDim,
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.check_circle_rounded,
            color: AuraColors.geminiCyan, size: 20),
        onTap: () {
          Navigator.of(context).pop();
          context.push('/item/${item.id}');
        },
      ),
    );
  }
}

/// Simple 14-day bar chart; bar height ∝ seconds listened that day.
class _ActivityChart extends StatelessWidget {
  const _ActivityChart({required this.days});

  /// "YYYY-MM-DD" → seconds.
  final Map<String, double> days;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final entries = List.generate(14, (i) {
      final d = DateTime(now.year, now.month, now.day)
          .subtract(Duration(days: 13 - i));
      final key =
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      return (d, days[key] ?? 0.0);
    });
    final peak = entries.fold<double>(0, (m, e) => e.$2 > m ? e.$2 : m);

    return SizedBox(
      height: 120,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (date, seconds) in entries)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    // Bar (minimum sliver so empty days still show a base).
                    Container(
                      height: peak <= 0 ? 2 : (4 + 86 * (seconds / peak)),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: seconds > 0
                            ? GeminiGradients.active(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter)
                            : null,
                        color: seconds > 0 ? null : AuraColors.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('${date.day}',
                        style: AuraTypography.labelSm
                            .copyWith(fontSize: 9, color: AuraColors.outline)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
