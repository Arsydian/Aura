// HTTP client for one AudioBookShelf server.
//
// Responsibilities:
//   * Holds the dio instance with the server's base URL.
//   * Attaches `Authorization: Bearer <accessToken>` to every request.
//   * On a 401, transparently calls POST /auth/refresh with the stored
//     refresh token, persists the new pair via [onTokensRefreshed], and
//     retries the original request once.
//   * When that refresh is itself rejected (401/403 = the refresh token is
//     dead or revoked), reports it once via [onAuthExpired] so the app can
//     sign out cleanly. Transient failures never do this — see
//     [_performRefresh].
//   * Exposes typed methods for every endpoint Aura uses.
//
// One AbsApi instance exists per *active* server; switching servers builds a
// new instance (see data/providers.dart).
import 'package:dio/dio.dart';

import '../core/utils/aura_log.dart';
import 'models/library.dart';
import 'models/library_item.dart';
import 'models/listening_stats.dart';
import 'models/media_progress.dart';
import 'models/playback_session.dart';
import 'models/user.dart';

/// Callback to persist a refreshed token pair (access, refresh).
typedef TokensRefreshed = Future<void> Function(String accessToken, String? refreshToken);

/// Callback fired once when the stored refresh token is rejected outright, so
/// the app can drop the dead session and send the user back to /login.
typedef AuthExpired = Future<void> Function();

/// Error thrown when the session is unrecoverable: the server answered the
/// refresh call itself with 401/403, so the stored refresh token is dead or
/// revoked. Retrying can never fix it — the UI responds by sending the user
/// back to the login screen.
class AbsAuthExpiredException implements Exception {
  const AbsAuthExpiredException();
  @override
  String toString() => 'Session expired — please log in again.';
}

/// Refresh failed for a reason that may well fix itself (rate limiting,
/// timeouts, connection errors, server hiccups). The session is KEPT: signing
/// the user out over a flaky network would be its own bug.
class AbsRefreshUnavailableException implements Exception {
  const AbsRefreshUnavailableException(this.reason);
  final String reason;
  @override
  String toString() => 'Could not refresh the session ($reason).';
}

class AbsApi {
  AbsApi({
    required this.baseUrl,
    String? accessToken,
    String? refreshToken,
    this.onTokensRefreshed,
    this.onAuthExpired,
    Dio? dio,
  })  : _accessToken = accessToken, // ignore: prefer_initializing_formals
        _refreshToken = refreshToken, // ignore: prefer_initializing_formals
        _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = baseUrl
      ..connectTimeout = const Duration(seconds: 12)
      ..receiveTimeout = const Duration(seconds: 30);
    _dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (_accessToken != null && !options.headers.containsKey('Authorization')) {
        options.headers['Authorization'] = 'Bearer $_accessToken';
      }
      handler.next(options);
    }, onError: (error, handler) async {
      // Single transparent retry after refreshing an expired access token.
      final isAuthError = error.response?.statusCode == 401;
      final alreadyRetried = error.requestOptions.extra['aura_retried'] == true;
      // NEVER try to refresh in response to the refresh call itself: that
      // recursed (401 → refresh → 401 → refresh …) and machine-gunned
      // POST /auth/refresh until the server's rate limiter locked the
      // account out. Observed in production against a real ABS server.
      final isRefreshCall = error.requestOptions.extra[_refreshCallFlag] == true;
      if (!isAuthError || alreadyRetried || isRefreshCall || _refreshToken == null) {
        handler.next(error);
        return;
      }
      try {
        await _refreshTokens();
        final opts = error.requestOptions..extra['aura_retried'] = true;
        opts.headers['Authorization'] = 'Bearer $_accessToken';
        final response = await _dio.fetch<dynamic>(opts);
        handler.resolve(response);
      } on AbsAuthExpiredException catch (expired) {
        // Surface a dead session distinctly from an ordinary request failure:
        // the app signs out on this one (see onAuthExpired), so callers that
        // care can tell it apart instead of showing "could not load".
        handler.reject(DioException(
          requestOptions: error.requestOptions,
          response: error.response,
          type: DioExceptionType.badResponse,
          error: expired,
        ));
      } catch (_) {
        handler.next(error);
      }
    }));
  }

  /// Normalized base URL ("https://abs.example.com", no trailing slash).
  final String baseUrl;
  final Dio _dio;
  final TokensRefreshed? onTokensRefreshed;
  final AuthExpired? onAuthExpired;

  String? _accessToken;
  String? _refreshToken;

  /// The one in-flight token refresh, shared by every request waiting on it.
  Future<void>? _refreshInFlight;

  /// Set when the server rate-limits a refresh; no refresh is attempted again
  /// until it passes.
  DateTime? _refreshBlockedUntil;

  /// Set once the server rejects the refresh token (401/403). Terminal: this
  /// client never touches /auth/refresh again, and [onAuthExpired] fires once.
  bool _authExpired = false;

  /// Marks the refresh request so the error interceptor leaves it alone.
  static const _refreshCallFlag = 'aura_refresh_call';
  static const _refreshBackoff = Duration(minutes: 2);

  String? get accessToken => _accessToken;

  // ── Auth ──────────────────────────────────────────────────────────────────

  /// Logs in with username/password. `x-return-tokens` asks ABS (>= 2.26) to
  /// include the refresh token in the body instead of an HTTP-only cookie.
  Future<LoginResult> login(String username, String password) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/login',
      data: {'username': username, 'password': password},
      options: Options(headers: {'x-return-tokens': 'true'}),
    );
    final result = LoginResult.fromJson(res.data!);
    _accessToken = result.user.bearerToken;
    _refreshToken = result.user.refreshToken;
    return result;
  }

  /// Mints a new access token from the stored refresh token.
  ///
  /// SINGLE-FLIGHT. An expired access token 401s every request in flight at
  /// once (startup fires libraries + shelves + progress + covers together),
  /// and one refresh per failure meant a burst of POST /auth/refresh. ABS
  /// rotates the refresh token, so only the first would have succeeded — the
  /// rest presented an already-spent token, failed, and tripped the server's
  /// rate limiter. Every caller now awaits the same in-flight refresh.
  Future<void> _refreshTokens() =>
      _refreshInFlight ??= _performRefresh().whenComplete(() {
        _refreshInFlight = null;
      });

  Future<void> _performRefresh() async {
    // The refresh token is dead for good — don't ask again, and don't report
    // the sign-out twice. (The app has already been told; see _reportExpiry.)
    if (_authExpired) throw const AbsAuthExpiredException();
    // After a rate-limit rejection, stop trying for a while: hammering a
    // server that is already throttling us is what escalates to a lockout.
    // TRANSIENT — the session survives a backoff window.
    final blockedUntil = _refreshBlockedUntil;
    if (blockedUntil != null && DateTime.now().isBefore(blockedUntil)) {
      throw const AbsRefreshUnavailableException('rate-limited, backing off');
    }
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/refresh',
        options: Options(
          headers: {
            'x-refresh-token': _refreshToken,
            // Don't send the (expired) access token on this call.
            'Authorization': null,
          },
          // Marks this as the refresh call so the error interceptor won't
          // try to refresh it (see the recursion note there).
          extra: {_refreshCallFlag: true},
        ),
      );
      final user = AbsUser.fromJson(res.data!['user'] as Map<String, dynamic>);
      final newAccess = user.accessToken;
      // A 200 with no token is a broken answer, not a revoked token — treat it
      // as transient rather than throwing the user out over a server oddity.
      if (newAccess == null) {
        AuraLog.warn('aura-api', 'refresh returned no access token');
        throw const AbsRefreshUnavailableException('no access token in response');
      }
      _accessToken = newAccess;
      _refreshToken = user.refreshToken ?? _refreshToken;
      _refreshBlockedUntil = null;
      await onTokensRefreshed?.call(newAccess, user.refreshToken);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      // PERMANENT vs TRANSIENT. Only the refresh endpoint answering 401/403
      // means the refresh token is genuinely dead or revoked; everything else
      // (429, timeouts, connection errors, 5xx) can succeed on a later try, so
      // the session is kept and the app just fails this request.
      if (status == 401 || status == 403) {
        AuraLog.warn('aura-api', 'refresh rejected ($status) — session expired');
        _authExpired = true;
        await _reportExpiry();
        throw const AbsAuthExpiredException();
      }
      if (status == 429) {
        _refreshBlockedUntil = DateTime.now().add(_refreshBackoff);
        AuraLog.warn('aura-api',
            'refresh rate-limited by server — backing off ${_refreshBackoff.inSeconds}s');
      } else {
        AuraLog.warn('aura-api', 'token refresh failed (${status ?? error.type})');
      }
      rethrow;
    }
  }

  /// Tells the app the session is unrecoverable. Never throws: the sign-out
  /// path must not be derailed by a failing listener.
  Future<void> _reportExpiry() async {
    try {
      await onAuthExpired?.call();
    } catch (e) {
      AuraLog.warn('aura-api', 'auth-expiry handler failed: $e');
    }
  }

  /// Validates connectivity/credentials and returns the current user with
  /// their media progress.
  Future<AbsUser> getMe() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/me');
    return AbsUser.fromJson(res.data!);
  }

  /// Server health/identity check used when adding a server (no auth needed).
  Future<bool> ping() async {
    final res = await _dio.get<Map<String, dynamic>>('/ping');
    return res.data?['success'] == true;
  }

  Future<void> logout() async {
    try {
      await _dio.post<void>('/logout',
          options: Options(headers: {'x-refresh-token': _refreshToken}));
    } catch (_) {
      // Best-effort: local token deletion is what actually logs us out.
    }
  }

  // ── Libraries & items ─────────────────────────────────────────────────────

  Future<List<AbsLibrary>> getLibraries() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/libraries');
    final libs = (res.data!['libraries'] as List<dynamic>)
        .map((e) => AbsLibrary.fromJson(e as Map<String, dynamic>))
        .toList()
      ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
    return libs;
  }

  /// The personalized home shelves (Continue Listening, Recently Added…).
  Future<List<PersonalizedShelf>> getPersonalized(String libraryId) async {
    final res = await _dio.get<List<dynamic>>('/api/libraries/$libraryId/personalized');
    return res.data!
        .map((e) => PersonalizedShelf.fromJson(e as Map<String, dynamic>))
        .whereType<PersonalizedShelf>()
        .toList();
  }

  /// Genres available in a library, for building filter UI. Reads the ABS
  /// filter-data facets endpoint and returns just the genre names, sorted.
  Future<List<String>> getGenres(String libraryId) async {
    final res = await _dio.get<Map<String, dynamic>>(
        '/api/libraries/$libraryId/filterdata');
    final genres = (res.data?['genres'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .where((g) => g.isNotEmpty)
        .toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return genres;
  }

  /// Paginated library listing. [sort] examples: 'media.metadata.title',
  /// 'addedAt'. Set [desc] for newest-first. [filter] is an ABS filter
  /// expression like `genres.<base64url(genre)>`.
  Future<(List<LibraryItem>, int total)> getLibraryItems(
    String libraryId, {
    int limit = 36,
    int page = 0,
    String sort = 'media.metadata.title',
    bool desc = false,
    String? filter,
  }) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/libraries/$libraryId/items',
      queryParameters: {
        'limit': limit,
        'page': page,
        'sort': sort,
        'desc': desc ? 1 : 0,
        'filter': ?filter,
      },
    );
    final items = (res.data!['results'] as List<dynamic>)
        .map((e) => LibraryItem.fromJson(e as Map<String, dynamic>))
        .toList();
    // Diagnostics: filtered-browse issues on real servers show the exact
    // request + result count in the shareable debug log.
    AuraLog.debug(
        'aura-api', 'GET ${res.realUri} -> ${items.length}/${res.data!['total']}');
    return (items, (res.data!['total'] as num?)?.toInt() ?? items.length);
  }

  /// Full (expanded) item with chapters/episodes.
  Future<LibraryItem> getItem(String itemId) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/items/$itemId',
      queryParameters: {'expanded': 1, 'include': 'progress'},
    );
    return LibraryItem.fromJson(res.data!);
  }

  /// Library search. The ABS endpoint groups matches by kind — books and
  /// podcasts match on TITLE, while author and narrator name matches come
  /// back in their own sections (as people, not items), so they must be
  /// surfaced separately rather than discarded.
  Future<SearchResults> search(String libraryId, String query, {int limit = 12}) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/libraries/$libraryId/search',
      queryParameters: {'q': query, 'limit': limit},
    );
    final data = res.data!;
    // { book: [{libraryItem: {...}}], podcast: [...],
    //   authors: [{id, name, ...}], narrators: [{name, numBooks}], ... }
    final items = <LibraryItem>[];
    for (final key in ['book', 'podcast']) {
      for (final entry in data[key] as List<dynamic>? ?? []) {
        final raw = (entry as Map<String, dynamic>)['libraryItem'];
        if (raw is Map<String, dynamic>) items.add(LibraryItem.fromJson(raw));
      }
    }
    final authors = (data['authors'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map((a) =>
            AuthorRef(id: a['id']?.toString() ?? '', name: a['name'] as String? ?? ''))
        .where((a) => a.id.isNotEmpty && a.name.isNotEmpty)
        .toList();
    final narrators = (data['narrators'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map((n) => n['name'] as String? ?? '')
        .where((n) => n.isNotEmpty)
        .toList();
    // Series entries wrap the series object: [{series: {id, name}, books: [...]}]
    final series = (data['series'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map((e) => e['series'])
        .whereType<Map<String, dynamic>>()
        .map((s) =>
            SeriesRef(id: s['id']?.toString() ?? '', name: s['name'] as String? ?? ''))
        .where((s) => s.id.isNotEmpty && s.name.isNotEmpty)
        .toList();
    return SearchResults(
        items: items, authors: authors, narrators: narrators, series: series);
  }

  /// Absolute URL for an item's cover image (auth via header in the image
  /// loader — see coverHeaders).
  String coverUrl(String itemId) => '$baseUrl/api/items/$itemId/cover';

  /// Cover URL with the access token in the query string, for consumers that
  /// can't attach headers — Android Auto / CarPlay fetch artwork themselves.
  /// ABS accepts `?token=` on any authenticated route (its JWT strategy uses
  /// `ExtractJwt.fromUrlQueryParameter('token')`).
  String coverUrlForCar(String itemId) =>
      '${coverUrl(itemId)}${_accessToken == null ? '' : '?token=$_accessToken'}';

  /// Headers the image loader must send with cover requests.
  Map<String, String> get coverHeaders =>
      {if (_accessToken != null) 'Authorization': 'Bearer $_accessToken'};

  // ── Playback & progress ───────────────────────────────────────────────────

  /// Opens a playback session. The device payload tells ABS what we can play
  /// directly; it transcodes to HLS otherwise.
  /// Opens a playback session. [forceDirectPlay] is used by the downloader:
  /// a transcoded (HLS) session hands back .m3u8 playlists, which are useless
  /// as offline files, so downloads demand real audio files or fail loudly.
  Future<PlaybackSession> play(String itemId,
      {String? episodeId,
      required String deviceId,
      bool forceDirectPlay = false}) async {
    final path = episodeId == null ? '/api/items/$itemId/play' : '/api/items/$itemId/play/$episodeId';
    final res = await _dio.post<Map<String, dynamic>>(path, data: {
      'deviceInfo': {'clientName': 'Aura', 'deviceId': deviceId},
      'mediaPlayer': 'just_audio',
      'supportedMimeTypes': [
        'audio/flac', 'audio/mpeg', 'audio/mp4', 'audio/ogg', 'audio/aac', 'audio/webm',
      ],
      'forceDirectPlay': forceDirectPlay,
      'forceTranscode': false,
    });
    return PlaybackSession.fromJson(res.data!);
  }

  /// Resolves a track's server-relative contentUrl to an absolute, playable
  /// URL. Streaming uses the token query param because the platform players
  /// fetch these URLs outside dio (GET requests accept ?token=).
  String trackUrl(AudioTrack track) {
    final sep = track.contentUrl.contains('?') ? '&' : '?';
    return '$baseUrl${track.contentUrl}$sep' 'token=$_accessToken';
  }

  /// Reports listening progress for an open session. [timeListened] is the
  /// seconds of real listening since the previous sync.
  Future<void> syncSession(String sessionId,
      {required double currentTime, required double timeListened, required double duration}) async {
    await _dio.post<void>('/api/session/$sessionId/sync', data: {
      'currentTime': currentTime,
      'timeListened': timeListened,
      'duration': duration,
    });
  }

  /// Closes a session (final sync included).
  Future<void> closeSession(String sessionId,
      {required double currentTime, required double timeListened, required double duration}) async {
    await _dio.post<void>('/api/session/$sessionId/close', data: {
      'currentTime': currentTime,
      'timeListened': timeListened,
      'duration': duration,
    });
  }

  /// Streams a URL to a local file, reporting progress. Used by the offline
  /// downloader; the auth interceptor applies as for any other request.
  Future<void> downloadTo(
    String url,
    String savePath, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      _dio.download(
        url,
        savePath,
        onReceiveProgress: onProgress,
        cancelToken: cancelToken,
        // Absolute URL (already carries the token for media routes).
        options: Options(headers: {'Authorization': ?_accessToken == null ? null : 'Bearer $_accessToken'}),
      );

  /// Direct progress write — used for "mark finished" and seek-while-paused.
  Future<void> updateProgress(String itemId,
      {String? episodeId, double? currentTime, double? progress, bool? isFinished, double? duration}) async {
    final path = episodeId == null ? '/api/me/progress/$itemId' : '/api/me/progress/$itemId/$episodeId';
    await _dio.patch<void>(path, data: {
      'currentTime': ?currentTime,
      'progress': ?progress,
      'isFinished': ?isFinished,
      'duration': ?duration,
    });
  }

  Future<MediaProgress?> getProgress(String itemId, {String? episodeId}) async {
    final path = episodeId == null ? '/api/me/progress/$itemId' : '/api/me/progress/$itemId/$episodeId';
    try {
      final res = await _dio.get<Map<String, dynamic>>(path);
      return MediaProgress.fromJson(res.data!);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null; // never started
      rethrow;
    }
  }

  // ── Stats ─────────────────────────────────────────────────────────────────

  Future<ListeningStats> getListeningStats() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/me/listening-stats');
    return ListeningStats.fromJson(res.data!);
  }
}
