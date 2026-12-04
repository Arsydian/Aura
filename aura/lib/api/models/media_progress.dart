// Listening-progress model.
//
// ABS tracks progress per library item (and per episode for podcasts).
// `progress` is a 0..1 fraction; `currentTime` is seconds into the media.
class MediaProgress {
  const MediaProgress({
    required this.id,
    required this.libraryItemId,
    this.episodeId,
    this.duration = 0,
    this.progress = 0,
    this.currentTime = 0,
    this.isFinished = false,
    this.lastUpdate = 0,
  });

  factory MediaProgress.fromJson(Map<String, dynamic> json) => MediaProgress(
        id: json['id'] as String? ?? '',
        libraryItemId: json['libraryItemId'] as String? ?? '',
        episodeId: json['episodeId'] as String?,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        progress: (json['progress'] as num?)?.toDouble() ?? 0,
        currentTime: (json['currentTime'] as num?)?.toDouble() ?? 0,
        isFinished: json['isFinished'] as bool? ?? false,
        lastUpdate: (json['lastUpdate'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String libraryItemId;

  /// Set when this row tracks a single podcast episode.
  final String? episodeId;

  /// Total media duration in seconds (as known at last sync).
  final double duration;

  /// 0..1 fraction listened.
  final double progress;

  /// Playhead position in seconds.
  final double currentTime;

  final bool isFinished;

  /// Unix millis of the last server-side update; used to pick the freshest
  /// progress when local and server disagree.
  final int lastUpdate;

  Duration get position => Duration(milliseconds: (currentTime * 1000).round());
}
