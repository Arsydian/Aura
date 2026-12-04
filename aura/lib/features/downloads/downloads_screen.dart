// Downloads: everything available offline on this device, with storage use.
//
// Works with no server at all — the list is read from disk, so this is the
// screen that still functions on a plane.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/responsive/breakpoints.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_theme.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/frosted_container.dart';
import '../../data/download_repository.dart';
import '../../data/progress_providers.dart';
import '../player/player_providers.dart';
import 'download_button.dart';
import 'download_providers.dart';

String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).round()} MB';
  if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
  return '$bytes B';
}

class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = AuraLayout.of(context);
    final books = ref.watch(downloadedBooksProvider);
    final active = ref.watch(downloadControllerProvider);
    final totalBytes = books.fold<int>(0, (sum, b) => sum + b.bytes);

    return Scaffold(
      backgroundColor: AuraColors.deepCanvas,
      appBar: AppBar(
        title: Text('Downloads', style: AuraTypography.titleMd),
      ),
      body: books.isEmpty && active.isEmpty
          ? Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: layout.screenMargin),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.download_for_offline_outlined,
                        size: 44, color: AuraColors.outline),
                    const SizedBox(height: AuraSpacing.md),
                    Text('Nothing downloaded yet.',
                        style: AuraTypography.bodyMd, textAlign: TextAlign.center),
                    const SizedBox(height: 6),
                    Text(
                      'Tap the download button on any book to keep it on this '
                      'device — it plays with no connection, and your progress '
                      'still syncs once you are back online.',
                      style: AuraTypography.labelSmDim,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: EdgeInsets.symmetric(horizontal: layout.screenMargin)
                  .copyWith(top: 8, bottom: 140),
              children: [
                if (books.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AuraSpacing.md),
                    child: Text(
                      '${books.length} ${books.length == 1 ? 'book' : 'books'}'
                      '  ·  ${formatBytes(totalBytes)} on this device',
                      style: AuraTypography.labelSmDim,
                    ),
                  ),
                // In-flight first: that's what the user is waiting on.
                for (final task in active.values)
                  _ActiveRow(itemId: task.itemId),
                for (final book in books) _DownloadedRow(book: book),
              ],
            ),
    );
  }
}

class _ActiveRow extends ConsumerWidget {
  const _ActiveRow({required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(downloadControllerProvider)[itemId];
    if (task == null) return const SizedBox.shrink();
    return FrostedContainer(
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        const SizedBox(width: 44, height: 44, child: LocalCover(path: null)),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                switch (task.status) {
                  DownloadStatus.queued => 'Queued…',
                  DownloadStatus.downloading =>
                    'Downloading  ${(task.progress * 100).round()}%',
                  DownloadStatus.failed => task.error ?? 'Download failed',
                },
                style: AuraTypography.bodyMd,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 3,
                  child: LinearProgressIndicator(
                    value: task.status == DownloadStatus.downloading
                        ? task.progress
                        : null,
                    color: AuraColors.geminiCyan,
                    backgroundColor: AuraColors.surfaceContainerHighest,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        DownloadButton(itemId: itemId),
      ]),
    );
  }
}

class _DownloadedRow extends ConsumerWidget {
  const _DownloadedRow({required this.book});

  final DownloadedBook book;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress =
        ref.watch(progressProvider).value?[progressKey(book.itemId, book.episodeId)];
    final fraction = progress?.progress ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: AuraSpacing.md),
      child: FrostedContainer(
        padding: const EdgeInsets.all(14),
        child: InkWell(
          borderRadius: AuraShapes.cardRadius,
          onTap: () => context.push('/item/${book.itemId}'),
          child: Row(children: [
            SizedBox(
                width: 52, height: 52, child: LocalCover(path: book.coverPath)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(book.title,
                      style: AuraTypography.bodyMd,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                    '${book.author}'
                    '${book.author.isEmpty ? '' : '  ·  '}'
                    '${formatBytes(book.bytes)}'
                    '${fraction > 0.001 ? '  ·  ${formatPercent(fraction)}' : ''}',
                    style: AuraTypography.labelSmDim,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Play offline',
              icon: const Icon(Icons.play_arrow_rounded,
                  color: AuraColors.geminiCyan),
              onPressed: () async {
                await ref
                    .read(playerControllerProvider.notifier)
                    .playItem(book.itemId, episodeId: book.episodeId);
                if (context.mounted) context.push('/player');
              },
            ),
            DownloadButton(itemId: book.itemId),
          ]),
        ),
      ),
    );
  }
}
