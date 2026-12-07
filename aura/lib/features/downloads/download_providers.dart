// Download orchestration.
//
// One download runs at a time: audiobooks are big, and saturating the
// connection would starve playback of whatever is streaming right now.
// Completed downloads live on disk (see DownloadRepository) — this controller
// only tracks what is in flight, so state is never a second source of truth
// about what is available offline.
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/aura_log.dart';
import '../../data/download_repository.dart';
import '../../data/providers.dart';

/// Overridden in main() once the downloads directory is known.
final downloadRepositoryProvider = Provider<DownloadRepository>(
  (ref) => throw UnimplementedError('Overridden in main()'),
);

/// Every complete download on this device. Invalidated whenever the set
/// changes so the UI re-reads from disk (the only authority).
final downloadedBooksProvider = Provider<List<DownloadedBook>>(
    (ref) => ref.watch(downloadRepositoryProvider).readAll());

/// The download for one item, or null when it isn't available offline.
final downloadedBookProvider = Provider.family<DownloadedBook?, String>(
    (ref, itemId) => ref
        .watch(downloadedBooksProvider)
        .where((b) => b.itemId == itemId)
        .firstOrNull);

enum DownloadStatus { queued, downloading, failed }

/// An in-flight (or failed) download. Completed ones leave this map.
class DownloadTask {
  const DownloadTask({
    required this.itemId,
    required this.status,
    this.progress = 0,
    this.error,
  });

  final String itemId;
  final DownloadStatus status;

  /// 0..1 across all of the book's tracks.
  final double progress;
  final String? error;

  DownloadTask copyWith({DownloadStatus? status, double? progress, String? error}) =>
      DownloadTask(
        itemId: itemId,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        error: error,
      );
}

class DownloadController extends Notifier<Map<String, DownloadTask>> {
  final _cancels = <String, CancelToken>{};
  Future<void> _chain = Future.value();

  @override
  Map<String, DownloadTask> build() => const {};

  DownloadRepository get _repo => ref.read(downloadRepositoryProvider);

  void _set(String itemId, DownloadTask task) =>
      state = {...state, itemId: task};

  void _clear(String itemId) =>
      state = {...state}..remove(itemId);

  /// Queues [itemId] for download. Safe to call twice — an in-flight or
  /// already-downloaded book is ignored.
  Future<void> download(String itemId) {
    if (state.containsKey(itemId)) return Future.value();
    if (_repo.read(itemId) != null) return Future.value();
    _set(itemId, DownloadTask(itemId: itemId, status: DownloadStatus.queued));
    // Serialize: one book at a time, and a failure never breaks the chain.
    _chain = _chain.then((_) => _run(itemId)).catchError((_) {});
    return _chain;
  }

  Future<void> _run(String itemId) async {
    // Cancelled while it sat in the queue.
    if (!state.containsKey(itemId)) return;
    final api = ref.read(absApiProvider);
    if (api == null) {
      _set(itemId, DownloadTask(itemId: itemId, status: DownloadStatus.failed,
          error: 'Not signed in'));
      return;
    }
    final cancel = CancelToken();
    _cancels[itemId] = cancel;
    _set(itemId,
        DownloadTask(itemId: itemId, status: DownloadStatus.downloading));

    try {
      // A session is the server's own answer to "what files make up this
      // book" — including per-track offsets. forceDirectPlay because a
      // transcoded session yields HLS playlists, not saveable audio. (On
      // AuraWeb the "session" is built from item detail; nothing opens.)
      final session = await api.play(
        itemId,
        deviceId: ref.read(deviceIdProvider),
        forceDirectPlay: true,
      );
      final tracks = session.audioTracks;
      if (tracks.isEmpty) throw const FormatException('no audio tracks');

      final dir = await _repo.prepare(itemId);
      final totalDuration = tracks.fold<double>(0, (s, t) => s + t.duration);
      final saved = <DownloadedTrack>[];
      var bytes = 0;

      for (final (i, track) in tracks.indexed) {
        // AuraWeb stream URLs have no extension; its tracks name their file.
        final ext = _extensionFor(
            track.filename.isNotEmpty ? track.filename : track.contentUrl);
        final path = '${dir.path}/track_${i.toString().padLeft(3, '0')}$ext';
        // Weight progress by duration so the bar tracks the book, not files.
        final before = saved.fold<double>(0, (s, t) => s + t.duration);
        await api.downloadTo(
          api.trackUrl(track),
          path,
          cancelToken: cancel,
          onProgress: (received, total) {
            if (total <= 0 || totalDuration <= 0) return;
            final trackFraction = received / total;
            _set(
              itemId,
              DownloadTask(
                itemId: itemId,
                status: DownloadStatus.downloading,
                progress:
                    ((before + track.duration * trackFraction) / totalDuration)
                        .clamp(0.0, 1.0),
              ),
            );
          },
        );
        bytes += File(path).existsSync() ? File(path).lengthSync() : 0;
        saved.add(DownloadedTrack(
            path: path, startOffset: track.startOffset, duration: track.duration));
      }

      // Cover art, so the offline library and the player look right.
      String? coverPath;
      try {
        coverPath = '${dir.path}/cover.img';
        await api.downloadTo(api.coverDownloadUrl(itemId), coverPath,
            cancelToken: cancel);
        bytes += File(coverPath).existsSync() ? File(coverPath).lengthSync() : 0;
      } catch (_) {
        coverPath = null; // A missing cover must not fail the download.
      }

      await _repo.writeManifest(DownloadedBook(
        itemId: itemId,
        episodeId: session.episodeId,
        title: session.displayTitle,
        author: session.displayAuthor,
        duration: Duration(milliseconds: (session.duration * 1000).round()),
        tracks: saved,
        chapters: session.chapters,
        bytes: bytes,
        downloadedAt: DateTime.now(),
        coverPath: coverPath,
      ));

      // Close the session we opened purely to enumerate files, without
      // moving the listener's position. (AuraWeb opened none — and its
      // closeSession would write progress.)
      if (api.hasServerSessions) {
        try {
          await api.closeSession(session.id,
              currentTime: session.currentTime,
              timeListened: 0,
              duration: session.duration);
        } catch (_) {/* best effort */}
      }

      AuraLog.warn('aura-dl',
          'downloaded $itemId (${saved.length} tracks, ${bytes ~/ 1024}KB)');
      _clear(itemId);
      ref.invalidate(downloadedBooksProvider);
    } catch (error) {
      // Cancelled or failed: never leave a half-written book behind, or the
      // player could try to play a truncated file.
      await _repo.delete(itemId);
      if (cancel.isCancelled) {
        _clear(itemId);
      } else {
        AuraLog.warn('aura-dl', 'download of $itemId failed: $error');
        _set(itemId, DownloadTask(
            itemId: itemId,
            status: DownloadStatus.failed,
            error: _friendly(error)));
      }
      ref.invalidate(downloadedBooksProvider);
    } finally {
      _cancels.remove(itemId);
    }
  }

  /// Stops an in-flight download and discards its partial files.
  Future<void> cancel(String itemId) async {
    _cancels[itemId]?.cancel('cancelled by user');
    _clear(itemId);
    await _repo.delete(itemId);
    ref.invalidate(downloadedBooksProvider);
  }

  /// Removes a completed download from the device.
  Future<void> delete(String itemId) async {
    await _repo.delete(itemId);
    _clear(itemId);
    ref.invalidate(downloadedBooksProvider);
  }

  /// Clears a failed task so the button returns to "Download".
  void dismissFailure(String itemId) => _clear(itemId);

  static String _extensionFor(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final dot = path.lastIndexOf('.');
    if (dot < 0 || path.length - dot > 6) return '.mp3';
    return path.substring(dot);
  }

  static String _friendly(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code != null) return 'Server error $code';
      return 'Network problem — try again';
    }
    if (error is FileSystemException) return 'Not enough space';
    if (error is FormatException) {
      return 'This title can’t be downloaded (no direct audio files)';
    }
    return 'Download failed';
  }
}

final downloadControllerProvider =
    NotifierProvider<DownloadController, Map<String, DownloadTask>>(
        DownloadController.new);
