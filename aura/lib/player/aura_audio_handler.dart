// The audio_service handler: bridges just_audio to the platform media
// session (lock-screen / notification controls, headset buttons).
//
// Key concept — the GLOBAL TIMELINE: an audiobook may be split across many
// audio files (tracks). ABS gives each track a `startOffset` on the book's
// single continuous timeline. just_audio plays the tracks as a gapless
// playlist; this handler converts between just_audio's (trackIndex,
// trackPosition) and the global book position that everything else (UI,
// lock screen, progress sync, chapters) uses.
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../api/models/library_item.dart';
import '../core/utils/aura_log.dart';
import 'car_browse.dart';
import '../api/models/playback_session.dart';

/// Maps a global timeline position to (track index, position within track).
/// Pure function so the multi-file timeline math is unit-testable.
(int, Duration) locateTrack(List<AudioTrack> tracks, Duration global) {
  final seconds = global.inMilliseconds / 1000.0;
  for (var i = tracks.length - 1; i >= 0; i--) {
    if (seconds >= tracks[i].startOffset) {
      return (i, Duration(milliseconds: ((seconds - tracks[i].startOffset) * 1000).round()));
    }
  }
  return (0, global);
}

/// The chapter containing [position], or null (chapterless media / past end).
Chapter? chapterAtPosition(List<Chapter> chapters, Duration position) {
  final s = position.inMilliseconds / 1000.0;
  for (final c in chapters) {
    if (s >= c.start && s < c.end) return c;
  }
  return null;
}

class AuraAudioHandler extends BaseAudioHandler with SeekHandler {
  AuraAudioHandler() {
    // Mirror every just_audio event into audio_service's playbackState so
    // the media notification stays in sync. Errors (a stream that died while
    // paused behind a phone call, a network drop mid-book…) previously left a
    // "zombie" player: just_audio drops to idle and loses its sources, but its
    // `playing` intent flag stays true — so the UI showed playing with no
    // audio, and play/pause did nothing. Surface errors as a paused state and
    // remember that the player needs re-preparing.
    _player.playbackEventStream.listen(
      (event) {
        playbackState.add(_transformEvent(event));
        if (_player.processingState == ProcessingState.ready) {
          _stallWatchdog?.cancel();
        }
        if (_player.processingState != ProcessingState.idle) {
          _lastLivePosition = globalPosition;
        }
      },
      onError: _onPlayerError,
    );
    _initAudioSession();
  }

  // Interruption handling is ours (see _initAudioSession): just_audio's
  // built-in version resumes by calling the raw player's play(), which is a
  // silent no-op once the player has error'd out and lost its sources.
  final _player = AudioPlayer(handleInterruptions: false);

  // Static description of what's loaded (set by loadSession).
  List<AudioTrack> _tracks = const [];
  List<Chapter> _chapters = const [];
  List<Uri> _trackUrls = const [];

  /// Headers sent with every track request (AuraWeb's auth headers); null
  /// when the URLs carry their own credentials (ABS) or are local files.
  Map<String, String>? _trackHeaders;
  Duration _totalDuration = Duration.zero;

  /// Last position observed while the player was alive — the revival point
  /// when the underlying player dies and has to be re-prepared.
  Duration _lastLivePosition = Duration.zero;

  /// Set when the platform player error'd out; the next play() re-prepares.
  bool _playerDead = false;

  /// Whether playback should restart when an interruption (phone call,
  /// navigation prompt) ends.
  bool _resumeOnInterruptionEnd = false;

  /// Fallback for duck-type interruptions (notification dings, nav prompts):
  /// some devices never deliver the interruption-END event, which left the
  /// player paused forever. Ducks mean "you may keep playing", so resuming on
  /// a short timer is safe; calls arrive as `pause` type and never use this.
  Timer? _duckResumeTimer;

  /// Delayed resume after an interruption ends. Resuming immediately (~10ms
  /// after the focus re-grant) races Android 16's focus-hardening unmute
  /// pass: the track restarts while still op-muted (`mutedState:
  /// opControlAudio`) and plays SILENTLY forever — captured live on a
  /// Pixel 9a. Waiting ~1s lets the system settle, exactly like the manual
  /// pause→play that always cleared it.
  Timer? _interruptionResumeTimer;

  void _scheduleInterruptionResume() {
    _interruptionResumeTimer?.cancel();
    _interruptionResumeTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!_resumeOnInterruptionEnd) return;
      _resumeOnInterruptionEnd = false;
      AuraLog.debug('aura-audio', 'resuming after interruption (delayed)');
      play();
    });
  }

  /// Re-opens the server playback session at the given position. Set by
  /// PlayerController. This is the only real recovery from a session the
  /// server has expired (ABS track URLs are session-scoped, so re-preparing
  /// the old URLs after a long pause just streams from a dead endpoint).
  Future<void> Function(Duration position)? sessionRecovery;

  /// When set, a stream error during playback triggers [sessionRecovery]
  /// right away instead of waiting for the next play(). Used for header-auth
  /// streams (AuraWeb): their token is fixed when the source is built, so
  /// after it expires the next request (new file, unbuffered seek) fails with
  /// 401 — and recovery rebuilds the sources with a fresh token.
  bool recoverOnStreamError = false;

  /// Car / MediaBrowser hooks, wired in main() so they exist even on a
  /// headless start (Android Auto binding the service with no UI running).
  Future<List<MediaItem>> Function(String parentMediaId)? browseChildren;
  Future<void> Function(String mediaId)? playMediaId;

  /// Fires if play() doesn't reach audible playback in time (stale session
  /// stuck buffering forever) and triggers [sessionRecovery].
  Timer? _stallWatchdog;

  /// Configures the OS audio session for spoken audio and takes over
  /// interruption handling: pause on focus loss / unplugged headphones,
  /// auto-resume through our revival-aware play() when the interruption ends.
  Future<void> _initAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());

    session.interruptionEventStream.listen((event) async {
      AuraLog.debug(
          'aura-audio', 'interruption begin=${event.begin} type=${event.type}');
      if (event.begin) {
        _duckResumeTimer?.cancel();
        _interruptionResumeTimer?.cancel();
        switch (event.type) {
          case AudioInterruptionType.duck:
          case AudioInterruptionType.pause:
          case AudioInterruptionType.unknown:
            // Pause on EVERY interruption type — including duck. Spoken audio
            // is unintelligible under another sound, and the speech session
            // config promises the OS we pause when ducked: merely lowering
            // the volume breaks that promise, and Android 12+ enforces it by
            // fading the app to silence (~1s) while it keeps "playing".
            _resumeOnInterruptionEnd = _player.playing;
            // Raw player pause: the public pause() is for user/system intent
            // and cancels the auto-resume this interruption just armed.
            await _player.pause();
            // Ducks are short (a ding, a turn instruction) but the END event
            // is unreliable on some devices — resume on a timer as a backstop.
            if (event.type == AudioInterruptionType.duck &&
                _resumeOnInterruptionEnd) {
              _duckResumeTimer = Timer(const Duration(seconds: 4), () {
                if (!_resumeOnInterruptionEnd || _player.playing) return;
                AuraLog.debug('aura-audio', 'duck end never arrived — timed resume');
                _resumeOnInterruptionEnd = false;
                play();
              });
            }
        }
      } else {
        _duckResumeTimer?.cancel();
        switch (event.type) {
          case AudioInterruptionType.duck:
          case AudioInterruptionType.pause:
            // Transient interruption over (notification ding, nav prompt,
            // call): pick playback back up where the listener left off —
            // after a settle delay (see _scheduleInterruptionResume).
            if (_resumeOnInterruptionEnd) {
              _scheduleInterruptionResume();
            }
          case AudioInterruptionType.unknown:
            // Focus was taken permanently (another media app): stay paused.
            _resumeOnInterruptionEnd = false;
        }
      }
    });

    // Headphones unplugged: pause rather than blast the speaker.
    session.becomingNoisyEventStream.listen((_) => pause());
  }

  void _onPlayerError(Object error, StackTrace stackTrace) {
    AuraLog.warn('aura-audio', 'player error, marking dead: $error');
    // just_audio keeps its `playing` intent through an error, so this is
    // whether the listener was listening when the stream died.
    final wasPlaying = _player.playing;
    _playerDead = true;
    // Reset just_audio's `playing` intent flag — it stays true after an error,
    // which made togglePlayPause route the next tap to pause() (a no-op).
    unawaited(_player.pause());
    // Tell the UI/notification the truth: nothing is playing.
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      processingState: AudioProcessingState.ready,
      controls: [
        MediaControl.rewind,
        MediaControl.play,
        MediaControl.fastForward,
        MediaControl.skipToNext,
      ],
      updatePosition: _lastLivePosition,
    ));
    final recover = sessionRecovery;
    if (recoverOnStreamError && wasPlaying && recover != null) {
      AuraLog.warn('aura-audio', 'stream failed mid-play — rebuilding sources');
      unawaited(recover(_lastLivePosition));
    }
  }

  /// Re-prepares a dead/idle player with the last loaded tracks at the last
  /// live position, so play() works again after an error killed the sources.
  Future<void> _revive() async {
    _playerDead = false;
    final (index, position) = locateTrack(_tracks, _lastLivePosition);
    await _player.setAudioSources(
      [for (final url in _trackUrls) AudioSource.uri(url, headers: _trackHeaders)],
      initialIndex: index,
      initialPosition: position,
    );
  }

  AudioPlayer get player => _player;
  List<Chapter> get chapters => _chapters;
  Duration get totalDuration => _totalDuration;

  // ── Loading ───────────────────────────────────────────────────────────────

  /// Loads a playback session's tracks as a gapless playlist, positioned at
  /// [startAt] on the global timeline. [headers] go with every track request
  /// (just_audio serves header-carrying sources through its local proxy).
  Future<void> loadSession({
    required List<Uri> trackUrls,
    required List<AudioTrack> tracks,
    required List<Chapter> chapters,
    required MediaItem item,
    required Duration startAt,
    required double speed,
    Map<String, String>? headers,
  }) async {
    _tracks = tracks;
    _chapters = chapters;
    _trackUrls = trackUrls;
    _trackHeaders = headers;
    _totalDuration = Duration(milliseconds: (tracks.fold<double>(0, (sum, t) => sum + t.duration) * 1000).round());
    _playerDead = false;
    _lastLivePosition = startAt;

    mediaItem.add(item.copyWith(duration: _totalDuration));

    final (index, position) = locateTrack(_tracks, startAt);
    await _player.setAudioSources(
      [for (final url in trackUrls) AudioSource.uri(url, headers: headers)],
      initialIndex: index,
      initialPosition: position,
    );
    await _player.setSpeed(speed);
  }

  /// Current position on the global timeline. A dead/idle player reads as
  /// position ~0, which would corrupt progress syncs — report the last live
  /// position instead.
  Duration get globalPosition {
    if (_playerDead || _player.processingState == ProcessingState.idle) {
      return _lastLivePosition;
    }
    final idx = _player.currentIndex;
    final offset = (idx != null && idx < _tracks.length) ? _tracks[idx].startOffset : 0.0;
    return Duration(milliseconds: (offset * 1000).round()) + _player.position;
  }

  /// The chapter containing [position] (null when the book has no chapters).
  Chapter? chapterAt(Duration position) => chapterAtPosition(_chapters, position);

  // ── Transport controls (also invoked by the lock screen) ─────────────────

  @override
  Future<void> play() async {
    // A dead/idle player lost its sources (stream error after a long pause,
    // network drop). Re-opening the server session is the only recovery that
    // also survives session expiry; re-preparing the old URLs is the fallback.
    if (_tracks.isNotEmpty &&
        (_playerDead || _player.processingState == ProcessingState.idle)) {
      final recover = sessionRecovery;
      if (recover != null) {
        await recover(_lastLivePosition);
        return; // recovery reloads and starts playback itself
      }
      await _revive();
    }
    _armStallWatchdog();
    // Not awaited: just_audio's play() future completes when playback later
    // pauses/ends, and interruption auto-resume must not hang on it.
    unawaited(_player.play());
  }

  /// If play() is still not producing audio after this long (a stale session
  /// can sit in `buffering` forever without ever erroring), re-open the
  /// session. Cancelled as soon as the player reaches `ready`.
  void _armStallWatchdog() {
    _stallWatchdog?.cancel();
    if (sessionRecovery == null) return;
    _stallWatchdog = Timer(const Duration(seconds: 12), () async {
      final ps = _player.processingState;
      final stalled = _player.playing &&
          (ps == ProcessingState.loading || ps == ProcessingState.buffering);
      if (!stalled) return;
      final recover = sessionRecovery;
      if (recover == null) return;
      await _player.pause(); // abandon the doomed attempt
      await recover(_lastLivePosition);
    });
  }

  @override
  Future<void> pause() {
    // Deliberate pause (UI button, media notification, sleep timer): any
    // pending interruption auto-resume must not override the user's intent.
    _resumeOnInterruptionEnd = false;
    _duckResumeTimer?.cancel();
    _interruptionResumeTimer?.cancel();
    return _player.pause();
  }

  /// Seeks on the GLOBAL timeline (lock-screen scrubbers send global
  /// positions because mediaItem.duration is the total book length).
  @override
  Future<void> seek(Duration position) async {
    final clamped = position < Duration.zero
        ? Duration.zero
        : (position > _totalDuration ? _totalDuration : position);
    final (index, trackPos) = locateTrack(_tracks, clamped);
    await _player.seek(trackPos, index: index);
  }

  /// Next chapter (or +30s when the media has no chapters).
  @override
  Future<void> skipToNext() async {
    final current = chapterAt(globalPosition);
    if (current != null) {
      final next = _chapters.where((c) => c.start >= current.end - 0.5).firstOrNull;
      if (next != null) return seek(next.startDuration);
    }
    return seek(globalPosition + const Duration(seconds: 30));
  }

  /// Chapter start, or previous chapter when near the start (standard
  /// audiobook behavior), or -30s without chapters.
  @override
  Future<void> skipToPrevious() async {
    final pos = globalPosition;
    final current = chapterAt(pos);
    if (current != null) {
      // Within the first 3s of a chapter → go to the previous one.
      final intoChapter = pos - current.startDuration;
      if (intoChapter > const Duration(seconds: 3)) return seek(current.startDuration);
      final prev = _chapters.lastWhere(
        (c) => c.start < current.start,
        orElse: () => current,
      );
      return seek(prev.startDuration);
    }
    return seek(pos - const Duration(seconds: 30));
  }

  // ── Car / MediaBrowser (Android Auto, head units, Assistant) ─────────────

  /// Serves the browse tree. Never throws into the platform channel: a car
  /// that gets an error shows a hard failure, whereas an empty list degrades
  /// to "nothing here" and the rest of the tree keeps working.
  @override
  Future<List<MediaItem>> getChildren(String parentMediaId,
      [Map<String, dynamic>? options]) async {
    final loader = browseChildren;
    if (loader == null) return const [];
    try {
      return await loader(parentMediaId);
    } catch (error) {
      AuraLog.warn('aura-car', 'browse "$parentMediaId" failed: $error');
      return const [];
    }
  }

  /// A book tapped in the car (or asked for by voice) — [mediaId] is the ABS
  /// library item id, which the player controller opens a session for.
  @override
  Future<void> playFromMediaId(String mediaId,
      [Map<String, dynamic>? extras]) async {
    final play = playMediaId;
    if (play == null) return;
    AuraLog.debug('aura-car', 'playFromMediaId $mediaId');
    try {
      await play(mediaId);
    } catch (error) {
      AuraLog.warn('aura-car', 'playFromMediaId failed: $error');
    }
  }

  /// Voice search ("play `<book>` on Aura") — treated as a browse of the
  /// in-progress shelf, matched by title, falling back to resuming.
  @override
  Future<void> playFromSearch(String query,
      [Map<String, dynamic>? extras]) async {
    final loader = browseChildren;
    final play = playMediaId;
    if (loader == null || play == null) return;
    try {
      final needle = query.trim().toLowerCase();
      final candidates = [
        ...await loader(CarMediaIds.continueListening),
        ...await loader(CarMediaIds.recentlyAdded),
      ];
      if (candidates.isEmpty) return;
      final match = needle.isEmpty
          ? candidates.first
          : candidates.firstWhere(
              (m) => m.title.toLowerCase().contains(needle),
              orElse: () => candidates.first,
            );
      await play(match.id);
    } catch (error) {
      AuraLog.warn('aura-car', 'playFromSearch failed: $error');
    }
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  Future<void> setVolume(double volume) => _player.setVolume(volume);

  Future<void> disposePlayer() => _player.dispose();

  // ── State mapping ─────────────────────────────────────────────────────────

  /// Converts a just_audio event into the audio_service playback state that
  /// drives the media notification.
  PlaybackState _transformEvent(PlaybackEvent event) {
    final idx = _player.currentIndex;
    final offset = (idx != null && idx < _tracks.length)
        ? Duration(milliseconds: (_tracks[idx].startOffset * 1000).round())
        : Duration.zero;
    return PlaybackState(
      controls: [
        MediaControl.rewind, // ±10s handled by SeekHandler's seekBackward
        if (_player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.fastForward,
        MediaControl.skipToNext, // next chapter
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: _player.playing,
      updatePosition: offset + _player.position,
      bufferedPosition: offset + _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: event.currentIndex,
    );
  }
}
