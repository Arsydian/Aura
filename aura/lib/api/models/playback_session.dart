// Playback session models.
//
// POST /api/items/{id}/play asks the server to prepare playback and returns a
// session: an ordered list of audio tracks (direct-play file URLs or an HLS
// stream when transcoding), plus chapters and the saved playhead. The client
// reports progress against the session id while listening.

import 'library_item.dart';

/// One audio track within a session. Books split across multiple files get
/// one track per file; `startOffset` places the track on the book's single
/// continuous timeline.
class AudioTrack {
  const AudioTrack({
    required this.index,
    required this.startOffset,
    required this.duration,
    required this.contentUrl,
    this.mimeType = '',
    this.title = '',
    this.filename = '',
  });

  factory AudioTrack.fromJson(Map<String, dynamic> json) => AudioTrack(
        index: (json['index'] as num?)?.toInt() ?? 0,
        startOffset: (json['startOffset'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        contentUrl: json['contentUrl'] as String? ?? '',
        mimeType: json['mimeType'] as String? ?? '',
        title: json['title'] as String? ?? '',
      );

  final int index;

  /// Seconds from the start of the whole book to the start of this track.
  final double startOffset;

  /// Track length in seconds.
  final double duration;

  /// Server-relative URL (e.g. "/api/items/{id}/file/{ino}" for direct play
  /// or "/hls/{sessionId}/output.m3u8" when transcoding).
  final String contentUrl;
  final String mimeType;
  final String title;

  /// Original file name, when the server reports it (AuraWeb). The
  /// downloader takes the saved file's extension from it.
  final String filename;
}

/// An active playback session returned by the /play endpoints.
class PlaybackSession {
  const PlaybackSession({
    required this.id,
    required this.libraryItemId,
    this.episodeId,
    required this.mediaType,
    this.displayTitle = '',
    this.displayAuthor = '',
    this.currentTime = 0,
    this.duration = 0,
    this.chapters = const [],
    this.audioTracks = const [],
    this.libraryItem,
  });

  factory PlaybackSession.fromJson(Map<String, dynamic> json) => PlaybackSession(
        id: json['id'] as String,
        libraryItemId: json['libraryItemId'] as String? ?? '',
        episodeId: json['episodeId'] as String?,
        mediaType: json['mediaType'] as String? ?? 'book',
        displayTitle: json['displayTitle'] as String? ?? '',
        displayAuthor: json['displayAuthor'] as String? ?? '',
        currentTime: (json['currentTime'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        chapters: (json['chapters'] as List<dynamic>? ?? [])
            .map((e) => Chapter.fromJson(e as Map<String, dynamic>))
            .toList(),
        audioTracks: (json['audioTracks'] as List<dynamic>? ?? [])
            .map((e) => AudioTrack.fromJson(e as Map<String, dynamic>))
            .toList(),
        libraryItem: json['libraryItem'] is Map<String, dynamic>
            ? LibraryItem.fromJson(json['libraryItem'] as Map<String, dynamic>)
            : null,
      );

  final String id;
  final String libraryItemId;

  /// Set when playing a single podcast episode.
  final String? episodeId;
  final String mediaType;
  final String displayTitle;
  final String displayAuthor;

  /// Server-saved playhead (seconds) — where to resume.
  final double currentTime;

  /// Total duration (seconds) of the playing media.
  final double duration;
  final List<Chapter> chapters;
  final List<AudioTrack> audioTracks;
  final LibraryItem? libraryItem;
}
