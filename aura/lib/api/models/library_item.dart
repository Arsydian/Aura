// Library item models: the unit of content in ABS (one audiobook or one
// podcast), plus the media/metadata structures nested inside it.
//
// ABS returns items in two shapes:
//   * "minified" (in lists/shelves): metadata has flattened fields like
//     `authorName`; no chapters/episodes.
//   * "expanded" (GET /api/items/{id}): full chapters, episodes, tracks.
// These models accept both — expanded-only fields are simply empty/null on
// minified payloads.

/// A chapter marker within an audiobook.
class Chapter {
  const Chapter({required this.id, required this.start, required this.end, required this.title});

  factory Chapter.fromJson(Map<String, dynamic> json) => Chapter(
        id: (json['id'] as num?)?.toInt() ?? 0,
        start: (json['start'] as num?)?.toDouble() ?? 0,
        end: (json['end'] as num?)?.toDouble() ?? 0,
        title: json['title'] as String? ?? '',
      );

  final int id;

  /// Chapter boundaries in seconds from the start of the whole book.
  final double start;
  final double end;
  final String title;

  Duration get startDuration => Duration(milliseconds: (start * 1000).round());
  Duration get endDuration => Duration(milliseconds: (end * 1000).round());
}

/// One episode of a podcast (expanded item payloads only).
class PodcastEpisode {
  const PodcastEpisode({
    required this.id,
    required this.libraryItemId,
    required this.title,
    this.subtitle,
    this.description,
    this.season,
    this.episode,
    this.publishedAt,
    this.duration = 0,
    this.audioAvailable = true,
    this.status,
  });

  factory PodcastEpisode.fromJson(Map<String, dynamic> json) => PodcastEpisode(
        id: json['id'] as String,
        libraryItemId: json['libraryItemId'] as String? ?? '',
        title: json['title'] as String? ?? 'Episode',
        subtitle: json['subtitle'] as String?,
        description: json['description'] as String?,
        season: json['season'] as String?,
        episode: json['episode'] as String?,
        publishedAt: (json['publishedAt'] as num?)?.toInt(),
        // Duration lives on the nested audio file/track depending on shape.
        duration: ((json['duration'] ?? json['audioFile']?['duration'] ?? json['audioTrack']?['duration']) as num?)
                ?.toDouble() ??
            0,
      );

  final String id;
  final String libraryItemId;
  final String title;
  final String? subtitle;
  final String? description;
  final String? season;
  final String? episode;

  /// Unix millis publication date.
  final int? publishedAt;

  /// Seconds.
  final double duration;

  /// False when the server lists the episode (from the show's feed) but has
  /// no audio for it yet — AuraWeb only. Such episodes are shown dimmed and
  /// can't be played. Always true on ABS, which lists only downloaded ones.
  final bool audioAvailable;

  /// Server-side download state of an unavailable episode ("available",
  /// "queued", "downloading", "failed"); null when not reported.
  final String? status;

  /// True while the server is actively queuing or downloading this episode's
  /// audio from the show's feed (AuraWeb).
  bool get isServerFetching =>
      !audioAvailable && (status == 'queued' || status == 'downloading');
}

/// Subscription/RSS feed metadata attached to a podcast item.
class PodcastFeedInfo {
  const PodcastFeedInfo({
    required this.feedUrl,
    this.autoDownload,
    this.lastCheckedAt,
    this.lastError,
  });

  final String feedUrl;
  final bool? autoDownload;
  final int? lastCheckedAt;
  final String? lastError;
}

/// Grouped library-search results: title-matched items plus the author and
/// narrator name matches ABS reports in their own sections.
class SearchResults {
  const SearchResults({
    this.items = const [],
    this.authors = const [],
    this.narrators = const [],
    this.narratorRefs = const [],
    this.series = const [],
  });

  final List<LibraryItem> items;
  final List<AuthorRef> authors;
  final List<String> narrators;

  /// Narrators with ids, when the server has them (AuraWeb filters narrators
  /// by id). Empty on ABS, which keys narrators by name — use [narrators].
  final List<AuthorRef> narratorRefs;
  final List<SeriesRef> series;

  bool get isEmpty =>
      items.isEmpty && authors.isEmpty && narrators.isEmpty && series.isEmpty;
}

/// A series reference (search results / expanded item metadata). The id is
/// what ABS series filters key on.
class SeriesRef {
  const SeriesRef({required this.id, required this.name, this.sequence});

  final String id;
  final String name;

  /// Position of the book within the series ("1", "2.5", …), when known.
  final String? sequence;
}

/// A structured author reference (only present in expanded payloads).
/// The id is what ABS author filters key on.
class AuthorRef {
  const AuthorRef({required this.id, required this.name});

  final String id;
  final String name;
}

/// Metadata shared by both books and podcasts, with book-specific extras.
class MediaMetadata {
  const MediaMetadata({
    required this.title,
    this.subtitle,
    this.authorName = '',
    this.authors = const [],
    this.narratorName = '',
    this.narrators = const [],
    this.seriesName = '',
    this.series = const [],
    this.genres = const [],
    this.description,
    this.publishedYear,
    this.explicit = false,
  });

  factory MediaMetadata.fromJson(Map<String, dynamic> json) {
    // Expanded payloads carry structured lists; minified carry flat strings.
    // Prefer the flat string, fall back to joining the structured form.
    String joinNames(String flatKey, String listKey) {
      final flat = json[flatKey] as String?;
      if (flat != null && flat.isNotEmpty) return flat;
      final list = json[listKey];
      if (list is! List) return '';
      return list
          .map((e) => e is Map<String, dynamic> ? (e['name'] as String? ?? '') : e.toString())
          .where((s) => s.isNotEmpty)
          .join(', ');
    }

    // ABS returns `series` as a LIST in expanded payloads, but as a single
    // MAP in the minified items of a series-filtered listing. Casting it to
    // a list crashed the parse, which surfaced as an empty "Nothing matches
    // this filter" browse grid.
    final rawSeries = json['series'];
    final seriesEntries = rawSeries is List
        ? rawSeries
        : (rawSeries is Map<String, dynamic>
            ? <dynamic>[rawSeries]
            : const <dynamic>[]);

    return MediaMetadata(
      title: json['title'] as String? ?? 'Untitled',
      subtitle: json['subtitle'] as String?,
      // Podcasts use a plain `author` string; books use authorName/authors.
      authorName: json['author'] as String? ?? joinNames('authorName', 'authors'),
      authors: (json['authors'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((e) => AuthorRef(
              id: e['id']?.toString() ?? '', name: e['name'] as String? ?? ''))
          .where((a) => a.id.isNotEmpty && a.name.isNotEmpty)
          .toList(),
      narratorName: joinNames('narratorName', 'narrators'),
      seriesName: (json['seriesName'] as String?)?.isNotEmpty ?? false
          ? json['seriesName'] as String
          : seriesEntries
              .map((e) =>
                  e is Map<String, dynamic> ? (e['name'] as String? ?? '') : e.toString())
              .where((s) => s.isNotEmpty)
              .join(', '),
      series: seriesEntries
          .whereType<Map<String, dynamic>>()
          .map((e) => SeriesRef(
                id: e['id']?.toString() ?? '',
                name: e['name'] as String? ?? '',
                sequence: e['sequence']?.toString(),
              ))
          .where((s) => s.id.isNotEmpty && s.name.isNotEmpty)
          .toList(),
      genres: (json['genres'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      description: json['description'] as String?,
      publishedYear: json['publishedYear']?.toString(),
      explicit: json['explicit'] as bool? ?? false,
    );
  }

  final String title;
  final String? subtitle;
  final String authorName;

  /// Structured authors with ids, when the payload is expanded. Empty for
  /// minified items and podcasts; fall back to [authorName] for display.
  final List<AuthorRef> authors;
  final String narratorName;

  /// Structured narrators with ids (AuraWeb only; ABS narrators have no ids).
  final List<AuthorRef> narrators;
  final String seriesName;

  /// Structured series with ids (expanded payloads); links to series browse.
  final List<SeriesRef> series;
  final List<String> genres;
  final String? description;
  final String? publishedYear;
  final bool explicit;
}

/// The `media` object inside a library item.
class Media {
  const Media({
    required this.metadata,
    this.duration = 0,
    this.numTracks = 0,
    this.numEpisodes = 0,
    this.chapters = const [],
    this.episodes = const [],
    this.coverPath,
    this.feed,
  });

  factory Media.fromJson(Map<String, dynamic> json) {
    final metaJson = json['metadata'] as Map<String, dynamic>? ?? const {};
    final rawFeedUrl = ((metaJson['feedUrl'] ?? metaJson['feedURL']) as String?)?.trim();
    final rawLastCheck = (json['lastEpisodeCheck'] as num?)?.toInt();
    final lastCheckedAt = (rawLastCheck != null && rawLastCheck > 0) ? rawLastCheck : null;
    final feed = (rawFeedUrl != null && rawFeedUrl.isNotEmpty)
        ? PodcastFeedInfo(
            feedUrl: rawFeedUrl,
            autoDownload: json['autoDownloadEpisodes'] as bool?,
            lastCheckedAt: lastCheckedAt,
          )
        : null;
    return Media(
      metadata: MediaMetadata.fromJson(metaJson),
      duration: (json['duration'] as num?)?.toDouble() ?? 0,
      numTracks: (json['numTracks'] as num?)?.toInt() ?? 0,
      numEpisodes: (json['numEpisodes'] as num?)?.toInt() ?? 0,
      chapters: (json['chapters'] as List<dynamic>? ?? [])
          .map((e) => Chapter.fromJson(e as Map<String, dynamic>))
          .toList(),
      episodes: (json['episodes'] as List<dynamic>? ?? [])
          .map((e) => PodcastEpisode.fromJson(e as Map<String, dynamic>))
          .toList(),
      coverPath: json['coverPath'] as String?,
      feed: feed,
    );
  }

  final MediaMetadata metadata;

  /// Total audio length in seconds (books; 0 for podcasts).
  final double duration;
  final int numTracks;
  final int numEpisodes;
  final List<Chapter> chapters;
  final List<PodcastEpisode> episodes;
  final String? coverPath;
  final PodcastFeedInfo? feed;
}

/// A library item: one audiobook or one podcast.
class LibraryItem {
  const LibraryItem({
    required this.id,
    required this.libraryId,
    required this.mediaType,
    required this.media,
    this.addedAt = 0,
    this.playable = true,
  });

  factory LibraryItem.fromJson(Map<String, dynamic> json) => LibraryItem(
        id: json['id'] as String,
        libraryId: json['libraryId'] as String? ?? '',
        mediaType: json['mediaType'] as String? ?? 'book',
        media: Media.fromJson(json['media'] as Map<String, dynamic>? ?? const {}),
        addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String libraryId;

  /// 'book' or 'podcast'.
  final String mediaType;
  final Media media;

  /// Unix millis when added to the library.
  final int addedAt;

  /// False when the server can't stream this item's files (AuraWeb reports
  /// encrypted .aaxc books as "unsupported"): shown, but Play is disabled.
  final bool playable;

  bool get isPodcast => mediaType == 'podcast';
  bool get hasFeed => media.feed != null;
  MediaMetadata get metadata => media.metadata;
  Duration get duration => Duration(milliseconds: (media.duration * 1000).round());
}

/// One row of the personalized home view (GET /libraries/{id}/personalized):
/// "Continue Listening", "Recently Added", etc.
class PersonalizedShelf {
  const PersonalizedShelf({required this.id, required this.label, required this.type, required this.items});

  /// Returns null for shelf types we don't render (series/authors rows).
  static PersonalizedShelf? fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String? ?? '';
    // 'book' | 'podcast' | 'episode' shelves contain library items.
    if (type != 'book' && type != 'podcast' && type != 'episode') return null;
    return PersonalizedShelf(
      id: json['id'] as String? ?? '',
      label: json['label'] as String? ?? '',
      type: type,
      items: (json['entities'] as List<dynamic>? ?? [])
          .map((e) => LibraryItem.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  final String id;
  final String label;
  final String type;
  final List<LibraryItem> items;
}
