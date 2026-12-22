// The server-agnostic API every screen talks to.
//
// Aura speaks to two kinds of server:
//   * Audiobookshelf (ABS) — self-hosted, username/password, play sessions,
//     Socket.IO progress pushes. Implemented by AbsApi (abs_client.dart).
//   * AuraWeb — the serverless Cloudflare replacement: QR pairing, Access
//     service-token headers, no play sessions, polled progress. Implemented
//     by AuraWebApi (aura_web_api.dart).
//
// Both map their server's JSON into the same models (LibraryItem,
// PlaybackSession, MediaProgress, ListeningStats…), so the UI never needs to
// know which one it is talking to. Server-specific inputs that callers used to
// build by hand — ABS filter expressions, sort keys, page numbers, track/cover
// URLs — live behind this interface; callers describe WHAT they want
// ([ItemQuery]) and each backend translates it.
import 'package:dio/dio.dart';

import 'models/library.dart';
import 'models/library_item.dart';
import 'models/listening_stats.dart';
import 'models/media_progress.dart';
import 'models/playback_session.dart';

/// Which server protocol a saved server speaks.
enum BackendKind {
  /// Audiobookshelf (username/password).
  abs,

  /// AuraWeb (QR pairing).
  auraweb;

  /// Parses a stored value. Anything unknown — including servers saved before
  /// this field existed — is ABS, the only kind Aura used to support.
  static BackendKind parse(Object? value) =>
      value == 'auraweb' ? BackendKind.auraweb : BackendKind.abs;
}

/// Sort fields offered by the library browse screen.
enum ItemSort { title, author, addedAt, duration }

/// Listening-status filter for the library browse screen.
enum ListeningStatus { inProgress, finished, notStarted }

/// What to list from a library. At most one filter is applied: ABS accepts a
/// single filter expression, so the UI keeps them mutually exclusive and the
/// backends apply them in the order the fields are declared here.
class ItemQuery {
  const ItemQuery({
    this.sort = ItemSort.title,
    this.desc = false,
    this.authorId,
    this.seriesId,
    this.narrator,
    this.narratorId,
    this.genre,
    this.status,
  });

  final ItemSort sort;

  /// Newest/longest/Z first.
  final bool desc;
  final String? authorId;
  final String? seriesId;

  /// Narrator NAME — what ABS filters narrators on.
  final String? narrator;

  /// Narrator ID — what AuraWeb filters narrators on (ABS has no narrator
  /// ids). Supplied alongside [narrator] when the source knows it.
  final String? narratorId;
  final String? genre;
  final ListeningStatus? status;

  bool get hasNarrator => narrator != null || narratorId != null;
}

/// One page of a library listing.
class ItemPage {
  const ItemPage({required this.items, required this.total, this.nextCursor});

  final List<LibraryItem> items;

  /// Total matches across all pages.
  final int total;

  /// Opaque token for the next page; null when this was the last one.
  final String? nextCursor;
}

/// Result of manually checking a podcast's RSS feed for new episodes.
class PodcastCheckResult {
  const PodcastCheckResult({
    required this.newEpisodes,
    this.queuedDownloads = 0,
  });

  final int newEpisodes;
  final int queuedDownloads;

  /// Human-readable summary matching AuraWeb:
  /// "No new episodes", "1 new episode", "3 new episodes, downloading 2".
  String get summary {
    if (newEpisodes == 0) return 'No new episodes';
    final found = '$newEpisodes new episode${newEpisodes == 1 ? '' : 's'}';
    return queuedDownloads > 0 ? '$found, downloading $queuedDownloads' : found;
  }
}

/// A server Aura can browse, stream from and report progress to.
abstract interface class AuraBackend {
  /// Which protocol this client speaks.
  BackendKind get kind;

  /// Normalized base URL ("https://abs.example.com", no trailing slash).
  String get baseUrl;

  /// The current access token (rotates in place on refresh).
  String? get accessToken;

  /// True when playback goes through server play sessions that are synced
  /// and closed (ABS). False when progress is written directly per item
  /// (AuraWeb) — the player then reports every playback the way it reports a
  /// downloaded book.
  bool get hasServerSessions;

  /// Signs this device out on the server (best effort; never throws).
  Future<void> logout();

  // ── Catalog ───────────────────────────────────────────────────────────────

  Future<List<AbsLibrary>> getLibraries();

  /// Home shelves for one library. Shelf ids follow ABS naming
  /// ("continue-listening", "recently-added", …) so the home screen and the
  /// car browse tree can pick them out by id on any server.
  Future<List<PersonalizedShelf>> getPersonalized(String libraryId);

  /// Genre names in a library, sorted case-insensitively.
  Future<List<String>> getGenres(String libraryId);

  /// One page of a library listing. Pass the previous page's
  /// [ItemPage.nextCursor] as [cursor] to continue.
  Future<ItemPage> listItems(String libraryId, ItemQuery query,
      {String? cursor, int limit = 48});

  /// Full item with chapters (books) or episodes (podcasts).
  Future<LibraryItem> getItem(String itemId);

  Future<SearchResults> search(String libraryId, String query, {int limit = 12});

  /// True when the signed-in account may trigger a manual RSS feed check.
  Future<bool> canCheckPodcastFeed();

  /// Asks the server to check a podcast's RSS feed for new episodes now.
  Future<PodcastCheckResult> checkPodcastFeed(String itemId);

  // ── Covers & artwork ──────────────────────────────────────────────────────

  /// Absolute cover URL for in-app images (send [coverHeaders] with it).
  String coverUrl(String itemId);

  /// Headers the image loader must send with cover requests.
  Map<String, String> get coverHeaders;

  /// Artwork for consumers OUTSIDE the app that cannot send headers: the
  /// media notification, lock screen and Android Auto. [forCar] picks the
  /// variant those car hosts fetch themselves. Null when unavailable.
  Future<Uri?> artworkUri(String itemId, {bool forCar = false});

  /// URL the downloader saves as an item's offline cover.
  String coverDownloadUrl(String itemId);

  // ── Playback ──────────────────────────────────────────────────────────────

  /// Everything needed to play an item (or one podcast episode): tracks on
  /// the book's single timeline, chapters and the saved resume point.
  /// [forceDirectPlay] demands real audio files (the downloader uses it).
  Future<PlaybackSession> play(String itemId,
      {String? episodeId, required String deviceId, bool forceDirectPlay = false});

  /// Absolute, playable URL for a track of a session from [play].
  String trackUrl(AudioTrack track);

  /// Headers the audio player must send with [trackUrl] requests, or null
  /// when the URL already carries its own credentials.
  Map<String, String>? get streamHeaders;

  /// Called right before track URLs are handed to the player, so a token
  /// that would expire mid-listen is refreshed first (header-auth streams
  /// check the token only when each request starts).
  Future<void> prepareForStreaming();

  /// Reports progress for an open play session ([hasServerSessions] only).
  Future<void> syncSession(String sessionId,
      {required double currentTime, required double timeListened, required double duration});

  /// Closes a play session with a final report ([hasServerSessions] only).
  Future<void> closeSession(String sessionId,
      {required double currentTime, required double timeListened, required double duration});

  /// Streams [url] to [savePath] for offline playback, with this server's
  /// credentials attached.
  Future<void> downloadTo(String url, String savePath,
      {void Function(int received, int total)? onProgress, CancelToken? cancelToken});

  // ── Progress ──────────────────────────────────────────────────────────────

  /// Direct progress write, used for "mark finished".
  Future<void> updateProgress(String itemId,
      {String? episodeId, double? currentTime, double? progress, bool? isFinished, double? duration});

  /// Writes one progress report without a play session: downloaded playback
  /// on any server, and all playback on servers without sessions. Also the
  /// replay path of the offline queue.
  ///
  /// [clientUpdatedAt] is the device clock (ms) when [currentTime] was
  /// reached; [listenedSeconds] is listening time since the previous report;
  /// [reportId] makes a retried report count once. Servers that don't take a
  /// field ignore it.
  Future<void> writeProgress({
    required String itemId,
    String? episodeId,
    required double currentTime,
    required double duration,
    bool isFinished = false,
    required int clientUpdatedAt,
    double listenedSeconds = 0,
    String? reportId,
    String? localDate,
  });

  /// Every progress row of the signed-in user (seeds the progress map).
  Future<List<MediaProgress>> getAllProgress();

  /// Progress changed by OTHER clients (web app, another phone). ABS pushes
  /// these over Socket.IO; AuraWeb polls while the app is in the foreground.
  /// Live updates run while the stream has a listener.
  Stream<MediaProgress> get progressUpdates;

  /// Fetches changes now (app resume, opening Home or an item). A no-op on
  /// servers that push.
  Future<void> syncProgressNow();

  /// Pauses (false) or resumes (true) background polling with the app's
  /// lifecycle. Resuming also catches up immediately.
  void setForeground(bool foreground);

  // ── Stats ─────────────────────────────────────────────────────────────────

  Future<ListeningStats> getListeningStats();
}
