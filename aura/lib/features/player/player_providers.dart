// Player orchestration.
//
// PlayerController is the conductor between:
//   * the backend   — ABS: opens/syncs/closes playback sessions on the server;
//                     AuraWeb: item detail in, progress PUTs out
//   * AuraAudioHandler — actual audio playback + media notification
//   * progressProvider — keeps the UI's progress map fresh while playing
//   * settingsProvider — global speed, smart-resume setting
//
// Progress sync strategy (matching the official ABS clients):
//   * a sync ping every 15s while playing (currentTime + listened delta)
//   * an immediate flush on pause
//   * close the session when playback of that item ends/changes
// Downloaded books (any server) and everything on AuraWeb have no server
// session: the same moments write progress directly instead, and a write
// that can't reach the server waits in the offline queue.
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart' show DioException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;

import '../../api/aura_backend.dart';
import '../../api/aura_web_api.dart';
import '../../api/models/library_item.dart';
import '../../core/utils/aura_log.dart';
import '../../api/models/media_progress.dart';
import '../../api/models/playback_session.dart';
import '../../data/download_repository.dart';
import '../../data/offline_progress_queue.dart';
import '../../data/progress_providers.dart';
import '../../data/providers.dart';
import '../../player/aura_audio_handler.dart';
import '../../player/sleep_timer.dart';
import '../downloads/download_providers.dart';
import '../library/library_providers.dart';
import '../../player/smart_resume.dart';

/// Overridden in main() after AudioService.init().
final audioHandlerProvider = Provider<AuraAudioHandler>(
  (ref) => throw UnimplementedError('Overridden in main()'),
);

/// What's currently loaded in the player (null = nothing yet).
class NowPlaying {
  const NowPlaying({
    required this.session,
    required this.title,
    required this.author,
    required this.coverItemId,
    required this.duration,
    this.sleepTimer = const SleepTimerState.off(),
    this.localCoverPath,
    this.backend = BackendKind.abs,
  });

  final PlaybackSession session;
  final String title;
  final String author;

  /// Library item id used to fetch cover art (and palette).
  final String coverItemId;
  final Duration duration;
  final SleepTimerState sleepTimer;

  /// Saved cover file for a downloaded book, so artwork renders with no
  /// network. Null for streamed playback (the cover comes from the server).
  final String? localCoverPath;

  /// Kind of server this playback belongs to — decides how progress is
  /// reported (see [PlayerController]).
  final BackendKind backend;

  List<Chapter> get chapters => session.chapters;

  /// True when this is a downloaded book playing from local files. There is
  /// no server session to sync or close — progress is written directly (and
  /// queued when offline).
  bool get isLocal => session.id.startsWith(PlayerController.localSessionPrefix);

  /// True when progress is written directly per item instead of through a
  /// server play session: downloaded playback on any server, and all
  /// playback on AuraWeb (which has no sessions).
  bool get reportsDirectly => isLocal || backend == BackendKind.auraweb;

  NowPlaying copyWith({SleepTimerState? sleepTimer}) => NowPlaying(
        session: session,
        title: title,
        author: author,
        coverItemId: coverItemId,
        duration: duration,
        sleepTimer: sleepTimer ?? this.sleepTimer,
        localCoverPath: localCoverPath,
        backend: backend,
      );
}

class PlayerController extends Notifier<NowPlaying?> {
  /// Session-id prefix marking playback from downloaded files.
  static const localSessionPrefix = 'local:';

  Timer? _syncTimer;
  Timer? _sleepTicker;
  final Stopwatch _listened = Stopwatch();
  DateTime? _pausedAt;
  bool _wasPlaying = false;
  bool _completedHandled = false;
  bool _recovering = false;
  bool _flushing = false;

  /// Whether the home shelves were refetched since this item started playing
  /// (see [_refreshHomeShelves]).
  bool _shelvesRefreshed = false;
  DateTime? _lastRecovery;
  StreamSubscription<PlaybackState>? _stateSub;

  @override
  NowPlaying? build() {
    // Watch playback state to drive the listened-stopwatch, smart resume,
    // and pause-flush behaviors.
    final handler = ref.watch(audioHandlerProvider);
    _stateSub?.cancel();
    _stateSub = handler.playbackState.listen(_onPlaybackState);
    ref.onDispose(() {
      _stateSub?.cancel();
      _syncTimer?.cancel();
      _sleepTicker?.cancel();
    });
    // Anything listened to offline goes to the server as soon as we start up
    // with a reachable one.
    unawaited(flushPendingProgress());
    return null;
  }

  AuraAudioHandler get _handler => ref.read(audioHandlerProvider);

  // ── Starting playback ─────────────────────────────────────────────────────

  /// Opens a server playback session for an item (or one podcast episode)
  /// and starts playing. [startAt] overrides the server's resume position
  /// (used when tapping a specific chapter).
  Future<void> playItem(String itemId, {String? episodeId, Duration? startAt}) async {
    // If something else is playing, close out its session first.
    await _closeCurrentSession();

    // Downloaded books play from disk — no server needed, which is the whole
    // point offline. Checked first so a download is also preferred on a bad
    // connection, not just a dead one.
    final downloaded = ref.read(downloadedBookProvider(itemId));
    if (downloaded != null) {
      await _playDownloaded(downloaded, startAt: startAt);
      return;
    }

    final api = ref.read(absApiProvider);
    if (api == null) return;

    final deviceId = ref.read(deviceIdProvider);
    final session = await api.play(itemId, episodeId: episodeId, deviceId: deviceId);
    // Header-auth streams (AuraWeb) check the token when each request starts:
    // begin with one that won't lapse while the first files load.
    await api.prepareForStreaming();

    final resumeAt = startAt ??
        Duration(milliseconds: (session.currentTime * 1000).round());

    // ABS: the cover URL; AuraWeb: a cached local copy (the notification
    // can't send auth headers). Never worth holding playback up for.
    final artUri = await api
        .artworkUri(itemId)
        .timeout(const Duration(seconds: 3), onTimeout: () => null);

    await _handler.loadSession(
      trackUrls: [for (final t in session.audioTracks) Uri.parse(api.trackUrl(t))],
      tracks: session.audioTracks,
      chapters: session.chapters,
      item: MediaItem(
        id: session.id,
        title: session.displayTitle.isEmpty ? 'Audiobook' : session.displayTitle,
        artist: session.displayAuthor,
        artUri: artUri,
      ),
      startAt: resumeAt,
      speed: ref.read(settingsProvider).playbackSpeed,
      headers: api.streamHeaders,
    );

    _shelvesRefreshed = false;
    state = NowPlaying(
      session: session,
      title: session.displayTitle,
      author: session.displayAuthor,
      coverItemId: itemId,
      duration: Duration(milliseconds: (session.duration * 1000).round()),
      backend: api.kind,
    );

    _listened.reset();
    _startSyncTimer();
    // If this session later goes stale (server expires it during a long
    // pause; a stream error kills the player), the handler calls back here
    // to transparently re-open a fresh session at the same position.
    _handler.sessionRecovery = _recoverSession;
    // Header-auth streams fail once their token has expired and a new request
    // starts (next file, unbuffered seek); rebuild them straight away.
    _handler.recoverOnStreamError = api.streamHeaders != null;
    // Not awaited: just_audio's play() future only completes when playback
    // later pauses or finishes, so awaiting it would hang playItem's caller
    // for the length of the book.
    unawaited(_handler.play());
  }

  /// Plays a downloaded book from local files.
  ///
  /// A synthetic session keeps the rest of the player (chapters, scrubber,
  /// sleep timer) working unchanged; the `local:` id is what tells the sync
  /// path to write progress directly instead of to a server session.
  Future<void> _playDownloaded(DownloadedBook book, {Duration? startAt}) async {
    final resumeAt = startAt ??
        ref.read(progressProvider).value?[progressKey(book.itemId, book.episodeId)]
            ?.position ??
        Duration.zero;

    final session = PlaybackSession(
      id: '$localSessionPrefix${book.itemId}',
      libraryItemId: book.itemId,
      episodeId: book.episodeId,
      mediaType: 'book',
      displayTitle: book.title,
      displayAuthor: book.author,
      currentTime: resumeAt.inMilliseconds / 1000.0,
      duration: book.duration.inMilliseconds / 1000.0,
      chapters: book.chapters,
      audioTracks: book.audioTracks,
    );

    final api = ref.read(absApiProvider);
    final cover = book.coverPath;
    await _handler.loadSession(
      trackUrls: book.trackUris,
      tracks: book.audioTracks,
      chapters: book.chapters,
      item: MediaItem(
        id: session.id,
        title: book.title.isEmpty ? 'Audiobook' : book.title,
        artist: book.author,
        // Prefer the saved cover so artwork works with no network at all.
        artUri: cover != null
            ? Uri.file(cover)
            : await api
                ?.artworkUri(book.itemId)
                .timeout(const Duration(seconds: 3), onTimeout: () => null),
      ),
      startAt: resumeAt,
      speed: ref.read(settingsProvider).playbackSpeed,
    );

    _shelvesRefreshed = false;
    state = NowPlaying(
      session: session,
      title: book.title,
      author: book.author,
      coverItemId: book.itemId,
      duration: book.duration,
      localCoverPath: cover,
      backend: api?.kind ?? BackendKind.abs,
    );

    _listened.reset();
    _startSyncTimer();
    // Local files never expire, so there is no session to recover; leaving a
    // stale callback armed would have the stall watchdog reopen a *server*
    // session for a book that is playing offline.
    _handler.sessionRecovery = null;
    _handler.recoverOnStreamError = false;
    AuraLog.debug('aura-dl', 'playing ${book.itemId} from local files');
    unawaited(_handler.play());
  }

  /// Writes progress without a server session: downloaded books on any
  /// server (ABS: PATCH /api/me/progress) and all AuraWeb playback (PUT
  /// /progress with listened time and a report id). Works whenever the
  /// server is reachable — and parks the write in the offline queue when it
  /// isn't. [listenedSeconds] only reaches servers that count it (AuraWeb).
  Future<void> _writeDirectProgress(NowPlaying current, Duration position,
      {bool isFinished = false, double listenedSeconds = 0}) async {
    final durationSeconds = current.duration.inMilliseconds / 1000.0;
    final now = DateTime.now();
    final auraWeb = current.backend == BackendKind.auraweb;
    final entry = PendingProgress(
      itemId: current.session.libraryItemId,
      episodeId: current.session.episodeId,
      currentTime: position.inMilliseconds / 1000.0,
      duration: durationSeconds,
      isFinished: isFinished,
      recordedAt: now.millisecondsSinceEpoch,
      // AuraWeb keeps every report (see OfflineProgressQueue): the report id
      // and local date are fixed NOW so a later replay is the same report.
      listenedSeconds: auraWeb ? listenedSeconds : 0,
      reportId: auraWeb ? AuraWebApi.newReportId() : null,
      localDate: auraWeb ? AuraWebApi.localDateOf(now) : null,
      serverId: ref.read(authProvider).value?.server.id,
    );
    _mirrorProgressLocally(current, position, isFinished: isFinished);

    final api = ref.read(absApiProvider);
    if (api == null) {
      await ref.read(offlineProgressQueueProvider).enqueue(entry);
      return;
    }
    try {
      await _send(api, entry);
      _refreshHomeShelves(force: isFinished);
      // Back online: anything parked earlier goes now.
      await flushPendingProgress();
    } catch (error) {
      // A report the server refused outright would only be refused again.
      if (_isRejected(api, error)) {
        AuraLog.warn('aura-sync', 'server refused progress for ${entry.itemId}: $error');
        return;
      }
      await ref.read(offlineProgressQueueProvider).enqueue(entry);
      AuraLog.debug('aura-dl', 'offline — queued progress for ${entry.itemId}');
    }
  }

  /// Sends one parked or fresh progress write to [api].
  Future<void> _send(AuraBackend api, PendingProgress entry) => api.writeProgress(
        itemId: entry.itemId,
        episodeId: entry.episodeId,
        currentTime: entry.currentTime,
        duration: entry.duration,
        isFinished: entry.isFinished,
        clientUpdatedAt: entry.recordedAt,
        listenedSeconds: entry.listenedSeconds,
        reportId: entry.reportId,
        localDate: entry.localDate,
      );

  /// AuraWeb: a 4xx other than 401 (auth) or 429 (rate limit) means the
  /// server will never accept this report (item deleted, invalid body), so
  /// it is dropped rather than retried forever. ABS keeps its old rule:
  /// every failure is retried later.
  static bool _isRejected(AuraBackend api, Object error) {
    if (api.kind != BackendKind.auraweb || error is! DioException) return false;
    final status = error.response?.statusCode ?? 0;
    return status >= 400 && status < 500 && status != 401 && status != 429;
  }

  /// Replays progress recorded while the server was unreachable. Safe to call
  /// often: it no-ops when the queue is empty (or a replay is already
  /// running), and drops each entry only after the server has accepted it.
  /// Only the active server's entries are sent; entries queued before
  /// servers were tracked belong to ABS, as they always did.
  Future<void> flushPendingProgress() async {
    final api = ref.read(absApiProvider);
    final queue = ref.read(offlineProgressQueueProvider);
    if (api == null || _flushing) return;
    final serverId = ref.read(authProvider).value?.server.id;
    final pending = queue
        .load()
        .where((e) =>
            e.serverId == serverId || (e.serverId == null && api.kind == BackendKind.abs))
        .toList();
    if (pending.isEmpty) return;
    _flushing = true;
    try {
      for (final entry in pending) {
        try {
          await _send(api, entry);
          await _dropPending(queue, entry);
          AuraLog.warn('aura-dl', 'synced offline progress for ${entry.itemId}');
        } catch (error) {
          if (_isRejected(api, error)) {
            await _dropPending(queue, entry);
            AuraLog.warn('aura-dl', 'dropped refused offline progress for ${entry.itemId}');
            continue;
          }
          // Still unreachable — keep the rest for next time.
          return;
        }
      }
    } finally {
      _flushing = false;
    }
  }

  Future<void> _dropPending(OfflineProgressQueue queue, PendingProgress entry) {
    final reportId = entry.reportId;
    return reportId != null ? queue.removeReport(reportId) : queue.remove(entry.key);
  }

  /// Seconds on the listened-stopwatch since the last report; restarts it
  /// when still playing.
  double _takeListened() {
    final seconds = _listened.elapsed.inMilliseconds / 1000.0;
    _listened.reset();
    if (_handler.player.playing) _listened.start();
    return seconds;
  }

  /// Re-opens the current item's playback session at [position] — the same
  /// thing the book page's Resume button does, but without user action.
  /// Rate-limited so a genuinely unreachable server can't cause a reopen loop.
  Future<void> _recoverSession(Duration position) async {
    final current = state;
    if (current == null || _recovering) return;
    final last = _lastRecovery;
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _recovering = true;
    _lastRecovery = DateTime.now();
    AuraLog.warn('aura-audio', 'reopening session at ${position.inSeconds}s');
    try {
      await playItem(
        current.session.libraryItemId,
        episodeId: current.session.episodeId,
        startAt: position,
      );
    } catch (_) {
      // Server unreachable: leave the paused state; the user can retry play.
    } finally {
      _recovering = false;
    }
  }

  // ── Transport pass-throughs used by the UI ───────────────────────────────

  Future<void> togglePlayPause() async {
    // Pressing play while ExoPlayer sits in `completed` causes an event
    // storm (completed→play→completed…) that can ANR the platform thread.
    // Restart from the beginning instead — the listener finished the book.
    if (_handler.player.processingState == ProcessingState.completed) {
      await _handler.seek(Duration.zero);
      await _handler.play();
      return;
    }
    return _handler.player.playing ? _handler.pause() : _handler.play();
  }

  Future<void> seek(Duration position) => _handler.seek(position);

  Future<void> skipForward() =>
      _handler.seek(_handler.globalPosition + const Duration(seconds: 30));

  Future<void> skipBack() =>
      _handler.seek(_handler.globalPosition - const Duration(seconds: 10));

  Future<void> nextChapter() => _handler.skipToNext();

  Future<void> previousChapter() => _handler.skipToPrevious();

  Future<void> setSpeed(double speed) async {
    await ref.read(settingsProvider.notifier).setPlaybackSpeed(speed);
    await _handler.setSpeed(speed);
  }

  // ── Sleep timer ───────────────────────────────────────────────────────────

  void setSleepTimer(SleepTimerState timer) {
    final current = state;
    if (current == null) return;
    state = current.copyWith(sleepTimer: timer);
    _sleepTicker?.cancel();
    if (timer.isActive) {
      _sleepTicker = Timer.periodic(const Duration(seconds: 1), (_) => _tickSleepTimer());
    }
  }

  Future<void> _tickSleepTimer() async {
    final current = state;
    if (current == null || !current.sleepTimer.isActive) {
      _sleepTicker?.cancel();
      return;
    }
    final timer = current.sleepTimer;

    if (timer.mode == SleepTimerMode.duration) {
      if (timer.firesOnNextTick) {
        state = current.copyWith(sleepTimer: const SleepTimerState.off());
        _sleepTicker?.cancel();
        await _fadeOutAndPause();
      } else {
        state = current.copyWith(sleepTimer: timer.tick());
      }
      return;
    }

    // End-of-chapter mode: fire when the playhead crosses the chapter end.
    final chapter = _handler.chapterAt(_handler.globalPosition);
    if (chapter == null) return; // chapterless media: stays armed until pause
    final remaining = chapter.endDuration - _handler.globalPosition;
    if (remaining <= const Duration(seconds: 1) && _handler.player.playing) {
      state = current.copyWith(sleepTimer: const SleepTimerState.off());
      _sleepTicker?.cancel();
      await _fadeOutAndPause();
    }
  }

  /// Gentle 5-second volume fade before pausing, then volume restore so the
  /// next manual play is at full volume.
  Future<void> _fadeOutAndPause() async {
    const steps = 10;
    for (var i = steps - 1; i >= 0; i--) {
      await _handler.setVolume(i / steps);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await _handler.pause();
    await _handler.setVolume(1.0);
  }

  // ── Progress sync ─────────────────────────────────────────────────────────

  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 15), (_) => _syncNow());
  }

  /// Pushes the playhead + listened-time delta to the server and mirrors it
  /// into the local progress map so the UI updates immediately.
  Future<void> _syncNow() async {
    final current = state;
    if (current == null) return;
    if (!_handler.player.playing && _listened.elapsed == Duration.zero) return;

    // No server session to sync (downloaded book, or AuraWeb): write progress
    // directly, or park it until the server is reachable.
    if (current.reportsDirectly) {
      if (current.backend == BackendKind.auraweb) {
        // AuraWeb counts listened time per report, for stats.
        await _writeDirectProgress(current, _handler.globalPosition,
            listenedSeconds: _takeListened());
        return;
      }
      if (_handler.player.playing) {
        _listened
          ..reset()
          ..start();
      }
      await _writeDirectProgress(current, _handler.globalPosition);
      return;
    }

    final api = ref.read(absApiProvider);
    if (api == null) return;
    final position = _handler.globalPosition;
    final listened = _listened.elapsed.inMilliseconds / 1000.0;
    _listened.reset();
    if (_handler.player.playing) _listened.start();

    try {
      await api.syncSession(
        current.session.id,
        currentTime: position.inMilliseconds / 1000.0,
        timeListened: listened,
        duration: current.duration.inMilliseconds / 1000.0,
      );
      _mirrorProgressLocally(current, position);
      _refreshHomeShelves();
    } catch (_) {
      // Network blips are fine — the next periodic sync retries. ABS also
      // re-syncs on close.
    }
  }

  /// Refetches the server-built home shelves, once per playback (or on
  /// [force], for a finish): right after the server first confirms this
  /// item's progress, which is when ABS adds a newly started book to its
  /// Continue Listening shelf. Otherwise the shelves are only fetched when the
  /// home screen first loads — and with the audio service keeping the process
  /// alive, that can be days ago.
  void _refreshHomeShelves({bool force = false}) {
    if (_shelvesRefreshed && !force) return;
    _shelvesRefreshed = true;
    ref.invalidate(personalizedShelvesProvider);
  }

  /// Updates the in-memory progress map without waiting for the server's echo.
  void _mirrorProgressLocally(NowPlaying current, Duration position,
      {bool isFinished = false}) {
    final seconds = position.inMilliseconds / 1000.0;
    final durationS = current.duration.inMilliseconds / 1000.0;
    ref.read(progressProvider.notifier).upsert(MediaProgress(
          id: 'local',
          libraryItemId: current.session.libraryItemId,
          episodeId: current.session.episodeId,
          duration: durationS,
          currentTime: seconds,
          progress: durationS > 0 ? (seconds / durationS).clamp(0.0, 1.0) : 0,
          isFinished: isFinished,
          lastUpdate: DateTime.now().millisecondsSinceEpoch,
        ));
  }

  Future<void> _closeCurrentSession() async {
    _syncTimer?.cancel();
    _sleepTicker?.cancel();
    final current = state;
    if (current == null) return;
    // Sessionless playback: flush the final position instead of closing a
    // session that never existed on the server.
    if (current.reportsDirectly) {
      final localPosition = _handler.globalPosition;
      final listened = current.backend == BackendKind.auraweb
          ? _listened.elapsed.inMilliseconds / 1000.0
          : 0.0;
      _listened
        ..stop()
        ..reset();
      await _writeDirectProgress(current, localPosition, listenedSeconds: listened);
      return;
    }
    final api = ref.read(absApiProvider);
    if (api == null) return;
    final position = _handler.globalPosition;
    final listened = _listened.elapsed.inMilliseconds / 1000.0;
    _listened
      ..stop()
      ..reset();
    try {
      await api.closeSession(
        current.session.id,
        currentTime: position.inMilliseconds / 1000.0,
        timeListened: listened,
        duration: current.duration.inMilliseconds / 1000.0,
      );
    } catch (_) {/* best effort */}
  }

  // ── Reactions to play/pause state changes ─────────────────────────────────

  Future<void> _onPlaybackState(PlaybackState playback) async {
    // Natural end of the media: pause, mark finished on the server, and
    // flush the final position so it shows as 100% everywhere.
    if (playback.processingState == AudioProcessingState.completed && !_completedHandled) {
      _completedHandled = true;
      await _handler.pause();
      final current = state;
      if (current == null) return;
      // Finishing a downloaded book offline must still register — the write
      // goes through the same queue as its progress updates. On AuraWeb this
      // is also how any finish is reported: isFinished on the progress PUT.
      if (current.reportsDirectly) {
        await _writeDirectProgress(current, _handler.globalPosition,
            isFinished: true,
            listenedSeconds:
                current.backend == BackendKind.auraweb ? _takeListened() : 0);
        return;
      }
      final api = ref.read(absApiProvider);
      if (api != null) {
        try {
          await api.updateProgress(
            current.session.libraryItemId,
            episodeId: current.session.episodeId,
            isFinished: true,
          );
        } catch (_) {/* best effort */}
        await _syncNow();
        _mirrorProgressLocally(current, _handler.globalPosition, isFinished: true);
        _refreshHomeShelves(force: true);
      }
      return;
    }
    if (playback.processingState == AudioProcessingState.ready) {
      _completedHandled = false; // re-arm after seeks away from the end
    }

    final playing = playback.playing;
    if (playing == _wasPlaying) return;
    _wasPlaying = playing;

    if (playing) {
      // Smart resume: rewind proportionally to how long we were paused.
      final pausedAt = _pausedAt;
      _pausedAt = null;
      if (pausedAt != null && state != null) {
        final rewind = smartResumeRewind(
          pauseLength: DateTime.now().difference(pausedAt),
          maxSeconds: ref.read(settingsProvider).smartResumeMaxSeconds,
        );
        if (rewind > Duration.zero) {
          await _handler.seek(_handler.globalPosition - rewind);
        }
      }
      _listened.start();
    } else {
      _pausedAt = DateTime.now();
      _listened.stop();
      // Flush progress immediately on pause so other devices resume right.
      await _syncNow();
    }
  }
}

final playerControllerProvider =
    NotifierProvider<PlayerController, NowPlaying?>(PlayerController.new);

// ── UI-facing streams ────────────────────────────────────────────────────────

/// Smooth global playhead position for scrubbers (interpolated by
/// audio_service between actual events).
final playerPositionProvider = StreamProvider<Duration>((ref) => AudioService.position);

/// Whether audio is actually playing right now.
final playerPlayingProvider = StreamProvider<bool>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  return handler.playbackState.map((s) => s.playing).distinct();
});

/// Whether the stream has started but audio isn't flowing yet (loading or
/// buffering). Drives the play orb's pulsing-glow animation.
final playerBufferingProvider = StreamProvider<bool>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  return handler.playbackState
      .map((s) =>
          s.processingState == AudioProcessingState.loading ||
          s.processingState == AudioProcessingState.buffering)
      .distinct();
});
