// "View all" browse screen: a paginated cover grid of the active library.
//
// Two ways in:
//   * a *preset* filter (genre / author / narrator / series) reached from a
//     chip or the tappable author line — the filter is fixed, only sort is
//     offered; or
//   * the plain "View all" entry from the library home — no preset, so the
//     user gets both a sort control and a filter sheet (genre / status).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/aura_backend.dart';
import '../../api/models/library_item.dart';
import '../../core/responsive/breakpoints.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_theme.dart';
import '../../core/theme/aura_typography.dart';
import '../../data/progress_providers.dart';
import '../../data/providers.dart';
import 'library_providers.dart';
import 'widgets/item_card.dart';

/// A selectable sort field. Each backend maps [ItemSort] to its own sort key.
/// [descByDefault] picks the natural order when the user first chooses it
/// (newest-added first, etc.).
typedef _SortOption = ({String label, ItemSort key, bool descByDefault});

const _sortOptions = <_SortOption>[
  (label: 'Title', key: ItemSort.title, descByDefault: false),
  (label: 'Author', key: ItemSort.author, descByDefault: false),
  (label: 'Recently Added', key: ItemSort.addedAt, descByDefault: true),
  (label: 'Duration', key: ItemSort.duration, descByDefault: true),
];

/// Listening-status filters.
const _statusOptions = <({String label, ListeningStatus? value})>[
  (label: 'All', value: null),
  (label: 'In Progress', value: ListeningStatus.inProgress),
  (label: 'Finished', value: ListeningStatus.finished),
  (label: 'Not Started', value: ListeningStatus.notStarted),
];

/// Orders a series' books by their sequence number ("1", "2.5", …), books
/// without a sequence last (each series-filtered item carries its sequence
/// in `metadata.series`). ABS has no server-side sequence sort, so the
/// series view orders client-side.
void sortBySeriesSequence(List<LibraryItem> items) {
  double seq(LibraryItem item) =>
      double.tryParse(item.metadata.series.firstOrNull?.sequence ?? '') ??
      double.maxFinite;
  items.sort((a, b) {
    final bySeq = seq(a).compareTo(seq(b));
    if (bySeq != 0) return bySeq;
    return a.metadata.title.toLowerCase().compareTo(b.metadata.title.toLowerCase());
  });
}

class LibraryBrowseScreen extends ConsumerStatefulWidget {
  const LibraryBrowseScreen(
      {super.key,
      this.genre,
      this.authorId,
      this.authorName,
      this.narrator,
      this.narratorId,
      this.seriesId,
      this.seriesName});

  /// Optional genre filter (plain text; encoded for the API here).
  final String? genre;

  /// Optional author filter. ABS keys author filters on the author id;
  /// [authorName] is only for the title bar.
  final String? authorId;
  final String? authorName;

  /// Optional narrator filter. ABS keys narrator filters on the name;
  /// AuraWeb on [narratorId] (the name then only titles the screen).
  final String? narrator;
  final String? narratorId;

  /// Optional series filter. Keyed on the series id; [seriesName] is only
  /// for the title bar.
  final String? seriesId;
  final String? seriesName;

  @override
  ConsumerState<LibraryBrowseScreen> createState() => _LibraryBrowseScreenState();
}

class _LibraryBrowseScreenState extends ConsumerState<LibraryBrowseScreen> {
  final _items = <LibraryItem>[];
  final _scroll = ScrollController();

  /// Where the next page starts (null = the first page).
  String? _cursor;

  /// Set once the server reports there are no more pages.
  bool _exhausted = false;

  /// Bumped on every reload so a response for an older listing is dropped.
  int _generation = 0;
  bool _loading = false;

  // Sort state (applies to every view).
  ItemSort _sort = ItemSort.title;
  bool _desc = false;

  /// True once the user picks a sort in the sheet — until then, series views
  /// present books in series order rather than the default title order.
  bool _userSorted = false;

  // User-chosen filter state — only used on the plain "View all" view, where
  // no preset filter is supplied. ABS accepts a single filter expression, so
  // genre and status are mutually exclusive: picking one clears the other.
  String? _genreFilter;
  ListeningStatus? _statusFilter;

  /// True when the screen was opened with a fixed filter (chip / author line).
  bool get _isPreset =>
      widget.genre != null ||
      widget.authorId != null ||
      widget.narrator != null ||
      widget.narratorId != null ||
      widget.seriesId != null;

  @override
  void initState() {
    super.initState();
    _loadMore();
    // Infinite scroll: fetch the next page as the user nears the bottom.
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _loadMore();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// What to list. The backend turns this into its own filter/sort syntax
  /// (ABS: one base64url filter expression; AuraWeb: query parameters).
  /// Preset filters win over the sheet's, which are never set alongside them.
  ItemQuery _buildQuery() => ItemQuery(
        sort: _sort,
        desc: _desc,
        authorId: widget.authorId,
        seriesId: widget.seriesId,
        narrator: widget.narrator,
        narratorId: widget.narratorId,
        genre: widget.genre ?? _genreFilter,
        status: _statusFilter,
      );

  /// Drops the loaded pages and reloads from the top — used whenever the sort
  /// or filter changes.
  void _reload() {
    setState(() {
      _items.clear();
      _cursor = null;
      _exhausted = false;
      _generation++;
      // Let the reload start even while an older page is still in flight;
      // that response is discarded by the generation check.
      _loading = false;
    });
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || _exhausted) return;
    final api = ref.read(absApiProvider);
    final library = ref.read(activeLibraryProvider);
    if (api == null || library == null) return;
    setState(() => _loading = true);
    final generation = _generation;
    try {
      final page = await api.listItems(library.id, _buildQuery(), cursor: _cursor, limit: 48);
      // A reload may have reset paging while this request was in flight; drop
      // a stale response rather than appending it to the fresh list.
      if (!mounted || generation != _generation) return;
      setState(() {
        _items.addAll(page.items);
        if (widget.seriesId != null && !_userSorted) {
          sortBySeriesSequence(_items);
        }
        _cursor = page.nextCursor;
        _exhausted = page.nextCursor == null;
      });
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _openSortSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AuraColors.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => _Sheet(
          title: 'Sort by',
          children: [
            for (final opt in _sortOptions)
              _CheckRow(
                label: opt.label,
                selected: _sort == opt.key,
                onTap: () {
                  setState(() {
                    _sort = opt.key;
                    _desc = opt.descByDefault;
                    _userSorted = true;
                  });
                  setSheet(() {});
                  _reload();
                },
              ),
            const Divider(color: AuraColors.outlineVariant, height: 24),
            SwitchListTile(
              value: _desc,
              activeThumbColor: AuraColors.geminiCyan,
              contentPadding: EdgeInsets.zero,
              title: Text('Descending', style: AuraTypography.bodyMd),
              subtitle: Text(_desc ? 'Z → A / newest first' : 'A → Z / oldest first',
                  style: AuraTypography.labelSmDim),
              onChanged: (v) {
                setState(() {
                  _desc = v;
                  _userSorted = true;
                });
                setSheet(() {});
                _reload();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openFilterSheet() async {
    final library = ref.read(activeLibraryProvider);
    final genres = library == null
        ? const <String>[]
        : (ref.read(genresProvider(library.id)).value ?? const <String>[]);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AuraColors.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => _Sheet(
          title: 'Filter',
          children: [
            Text('STATUS', style: AuraTypography.labelSmDim),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final opt in _statusOptions)
                _FilterChip(
                  label: opt.label,
                  selected: _statusFilter == opt.value &&
                      (opt.value != null || _genreFilter == null),
                  onTap: () {
                    setState(() {
                      _statusFilter = opt.value;
                      _genreFilter = null; // ABS allows one filter at a time.
                    });
                    setSheet(() {});
                    _reload();
                  },
                ),
            ]),
            if (genres.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('GENRE', style: AuraTypography.labelSmDim),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final g in genres)
                  _FilterChip(
                    label: g,
                    selected: _genreFilter == g,
                    onTap: () {
                      setState(() {
                        _genreFilter = _genreFilter == g ? null : g;
                        _statusFilter = null;
                      });
                      setSheet(() {});
                      _reload();
                    },
                  ),
              ]),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = AuraLayout.of(context);
    final progress = ref.watch(progressProvider).value ?? const {};
    final library = ref.watch(activeLibraryProvider);

    // Warm the genre facets so the filter sheet opens populated.
    if (!_isPreset && library != null) ref.watch(genresProvider(library.id));

    final hasActiveFilter = _genreFilter != null || _statusFilter != null;
    final title = widget.authorName ??
        widget.seriesName ??
        widget.narrator ??
        widget.genre ??
        _genreFilter ??
        library?.name ??
        'Library';

    return Scaffold(
      backgroundColor: AuraColors.deepCanvas,
      appBar: AppBar(
        title: Text(title, style: AuraTypography.titleMd),
        actions: [
          if (!_isPreset)
            IconButton(
              tooltip: 'Filter',
              icon: Icon(Icons.tune_rounded,
                  color: hasActiveFilter ? AuraColors.geminiCyan : null),
              onPressed: _openFilterSheet,
            ),
          IconButton(
            tooltip: 'Sort',
            icon: const Icon(Icons.swap_vert_rounded),
            onPressed: _openSortSheet,
          ),
        ],
      ),
      body: _items.isEmpty && !_loading
          ? Center(
              child: Text('Nothing matches this filter.',
                  style: AuraTypography.bodyMdDim))
          : GridView.builder(
              controller: _scroll,
              padding: EdgeInsets.symmetric(horizontal: layout.screenMargin)
                  .copyWith(top: 8, bottom: 140),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layout.gridColumns,
                mainAxisSpacing: AuraSpacing.lg,
                crossAxisSpacing: AuraSpacing.gutter,
                childAspectRatio: 0.62, // cover + two text lines
              ),
              itemCount: _items.length + (_loading ? 1 : 0),
              itemBuilder: (context, i) {
                if (i >= _items.length) {
                  return const Center(
                      child: CircularProgressIndicator(color: AuraColors.geminiCyan));
                }
                final item = _items[i];
                return ItemCard(
                    item: item, progress: progress[progressKey(item.id)]?.progress);
              },
            ),
    );
  }
}

/// Shared rounded bottom-sheet scaffold with a grab handle and title.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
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
            Text(title, style: AuraTypography.titleMd),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// A single-select sort row with a trailing check on the active option.
class _CheckRow extends StatelessWidget {
  const _CheckRow(
      {required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Expanded(
            child: Text(label,
                style: AuraTypography.bodyMd.copyWith(
                    color: selected ? AuraColors.geminiCyan : AuraColors.silverText)),
          ),
          if (selected)
            const Icon(Icons.check_rounded, color: AuraColors.geminiCyan, size: 20),
        ]),
      ),
    );
  }
}

/// A pill-shaped selectable filter chip in the design-system accent.
class _FilterChip extends StatelessWidget {
  const _FilterChip(
      {required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected ? AuraColors.chipFill(AuraColors.geminiCyan) : null,
          border: Border.all(
            color: selected ? AuraColors.geminiCyan : AuraColors.outlineVariant,
            width: selected ? 1 : 0.5,
          ),
        ),
        child: Text(
          label,
          style: AuraTypography.labelMd.copyWith(
              color: selected ? AuraColors.geminiCyan : AuraColors.silverText),
        ),
      ),
    );
  }
}
