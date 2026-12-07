// Library search tab: ghost-style search field with debounced queries
// against the active library, results as a cover list.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/responsive/breakpoints.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/utils/formatters.dart';
import '../../data/progress_providers.dart';
import '../library/library_providers.dart';
import '../library/widgets/cover_image.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

/// A labeled row of tappable chips (authors / narrators / series).
class _PeopleSection extends StatelessWidget {
  const _PeopleSection({
    required this.label,
    required this.names,
    required this.onTap,
    this.icon = Icons.person_outline_rounded,
  });

  final String label;
  final List<String> names;
  final ValueChanged<int> onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: AuraTypography.labelSmDim),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (i, name) in names.indexed)
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => onTap(i),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AuraColors.outlineVariant, width: 0.5),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 16, color: AuraColors.geminiCyan),
                  const SizedBox(width: 6),
                  Text(name,
                      style: AuraTypography.labelMd
                          .copyWith(color: AuraColors.silverText)),
                ]),
              ),
            ),
        ]),
      ]),
    );
  }
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Waits for a typing pause before hitting the server.
  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = text);
    });
  }

  @override
  Widget build(BuildContext context) {
    final layout = AuraLayout.of(context);
    final library = ref.watch(activeLibraryProvider);
    final resultsAsync = library == null
        ? null
        : ref.watch(searchProvider((library.id, _query)));

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: layout.screenMargin),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            Text('Search', style: AuraTypography.headlineLgMobile),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              onChanged: _onChanged,
              style: AuraTypography.bodyMd,
              cursorColor: AuraColors.geminiCyan,
              decoration: InputDecoration(
                hintText: 'Titles, authors, narrators…',
                hintStyle: AuraTypography.bodyMd.copyWith(color: AuraColors.outlineVariant),
                prefixIcon: const Icon(Icons.search_rounded, color: AuraColors.onSurfaceVariant),
                enabledBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: AuraColors.outlineVariant),
                ),
                focusedBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: AuraColors.geminiCyan, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: resultsAsync == null
                  ? const SizedBox.shrink()
                  : resultsAsync.when(
                      loading: () => const Center(
                          child: CircularProgressIndicator(color: AuraColors.geminiCyan)),
                      error: (e, _) => Center(
                          child:
                              Text('Search failed.', style: AuraTypography.bodyMdDim)),
                      data: (results) {
                        if (_query.trim().length < 2) {
                          return Center(
                            child: Text('Type to search your library.',
                                style: AuraTypography.bodyMdDim),
                          );
                        }
                        if (results.isEmpty) {
                          return Center(
                            child: Text('No matches for "${_query.trim()}".',
                                style: AuraTypography.bodyMdDim),
                          );
                        }
                        final progress = ref.watch(progressProvider).value ?? const {};
                        return ListView(
                          padding: const EdgeInsets.only(top: 8, bottom: 140),
                          children: [
                            // Author / narrator name matches lead to
                            // filtered browse grids of their books.
                            if (results.authors.isNotEmpty)
                              _PeopleSection(
                                label: 'AUTHORS',
                                names: [for (final a in results.authors) a.name],
                                onTap: (i) => context.push(Uri(
                                  path: '/browse',
                                  queryParameters: {
                                    'authorId': results.authors[i].id,
                                    'author': results.authors[i].name,
                                  },
                                ).toString()),
                              ),
                            // Servers with narrator ids (AuraWeb) filter
                            // by id; ABS filters by name.
                            if (results.narratorRefs.isNotEmpty)
                              _PeopleSection(
                                label: 'NARRATORS',
                                names: [for (final n in results.narratorRefs) n.name],
                                onTap: (i) => context.push(Uri(
                                  path: '/browse',
                                  queryParameters: {
                                    'narrator': results.narratorRefs[i].name,
                                    'narratorId': results.narratorRefs[i].id,
                                  },
                                ).toString()),
                              )
                            else if (results.narrators.isNotEmpty)
                              _PeopleSection(
                                label: 'NARRATORS',
                                names: results.narrators,
                                onTap: (i) => context.push(Uri(
                                  path: '/browse',
                                  queryParameters: {'narrator': results.narrators[i]},
                                ).toString()),
                              ),
                            if (results.series.isNotEmpty)
                              _PeopleSection(
                                label: 'SERIES',
                                icon: Icons.collections_bookmark_outlined,
                                names: [for (final s in results.series) s.name],
                                onTap: (i) => context.push(Uri(
                                  path: '/browse',
                                  queryParameters: {
                                    'seriesId': results.series[i].id,
                                    'series': results.series[i].name,
                                  },
                                ).toString()),
                              ),
                            if (results.items.isNotEmpty &&
                                (results.authors.isNotEmpty ||
                                    results.narrators.isNotEmpty ||
                                    results.series.isNotEmpty))
                              Padding(
                                padding: const EdgeInsets.only(top: 16, bottom: 4),
                                child: Text('TITLES', style: AuraTypography.labelSmDim),
                              ),
                            for (final item in results.items)
                              Builder(builder: (context) {
                                final fraction =
                                    progress[progressKey(item.id)]?.progress ?? 0;
                                return ListTile(
                                  contentPadding:
                                      const EdgeInsets.symmetric(vertical: 6),
                                  leading: SizedBox(
                                      width: 52,
                                      height: 52,
                                      child: CoverImage(itemId: item.id, radius: 12)),
                                  title: Text(item.metadata.title,
                                      style: AuraTypography.bodyMd,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  subtitle: Text(
                                    '${item.metadata.authorName}'
                                    '${fraction > 0.001 ? ' • ${formatPercent(fraction)}' : ''}',
                                    style: AuraTypography.labelSmDim,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () => context.push('/item/${item.id}'),
                                );
                              }),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
