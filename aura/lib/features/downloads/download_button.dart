// The per-book download control: download, watch progress, cancel, delete.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_typography.dart';
import 'download_providers.dart';

class DownloadButton extends ConsumerWidget {
  const DownloadButton({super.key, required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(downloadControllerProvider)[itemId];
    final downloaded = ref.watch(downloadedBookProvider(itemId)) != null;
    final controller = ref.read(downloadControllerProvider.notifier);

    if (task != null) {
      switch (task.status) {
        case DownloadStatus.queued:
          return _Shell(
            tooltip: 'Queued — tap to cancel',
            onTap: () => controller.cancel(itemId),
            child: const Icon(Icons.hourglass_empty_rounded,
                size: 22, color: AuraColors.onSurfaceVariant),
          );
        case DownloadStatus.downloading:
          return _Shell(
            tooltip: '${(task.progress * 100).round()}% — tap to cancel',
            onTap: () => controller.cancel(itemId),
            child: Stack(alignment: Alignment.center, children: [
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  value: task.progress == 0 ? null : task.progress,
                  strokeWidth: 2.5,
                  color: AuraColors.geminiCyan,
                  backgroundColor: AuraColors.surfaceContainerHighest,
                ),
              ),
              const Icon(Icons.stop_rounded, size: 11, color: AuraColors.silverText),
            ]),
          );
        case DownloadStatus.failed:
          return _Shell(
            tooltip: task.error ?? 'Download failed — tap to retry',
            onTap: () {
              controller.dismissFailure(itemId);
              controller.download(itemId);
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(task.error ?? 'Download failed')));
            },
            child: const Icon(Icons.error_outline_rounded,
                size: 22, color: AuraColors.geminiPink),
          );
      }
    }

    if (downloaded) {
      return _Shell(
        tooltip: 'Downloaded — tap to remove',
        onTap: () async {
          final remove = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              backgroundColor: AuraColors.surfaceContainerHigh,
              title: Text('Remove download?', style: AuraTypography.titleMd),
              content: Text(
                'The book stays in your library — only the offline copy on '
                'this device is deleted.',
                style: AuraTypography.bodyMdDim,
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text('Keep', style: AuraTypography.labelMd),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text('Remove',
                      style: AuraTypography.labelMd
                          .copyWith(color: AuraColors.geminiPink)),
                ),
              ],
            ),
          );
          if (remove ?? false) await controller.delete(itemId);
        },
        child: const Icon(Icons.download_done_rounded,
            size: 22, color: AuraColors.geminiCyan),
      );
    }

    return _Shell(
      tooltip: 'Download for offline listening',
      onTap: () => controller.download(itemId),
      child: const Icon(Icons.download_for_offline_outlined,
          size: 22, color: AuraColors.silverText),
    );
  }
}

/// Circular glass button matching the player's secondary controls.
class _Shell extends StatelessWidget {
  const _Shell({required this.child, required this.onTap, required this.tooltip});

  final Widget child;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AuraColors.glassBorder, width: 0.5),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Square cover for a downloaded book, read straight off disk so it renders
/// with no network.
class LocalCover extends StatelessWidget {
  const LocalCover({super.key, required this.path, this.radius = 8});

  final String? path;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final file = path == null ? null : File(path!);
    if (file == null || !file.existsSync()) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: AuraColors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: const Center(
          child: Icon(Icons.menu_book_rounded,
              color: AuraColors.onSurfaceVariant, size: 20),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.file(file, fit: BoxFit.cover),
    );
  }
}
