// HTTP client for one AuraWeb server (the serverless Audiobookshelf
// replacement: a Cloudflare Worker behind Cloudflare Access).
//
// Responsibilities:
//   * Sends the Access service-token headers (CF-Access-Client-Id/-Secret)
//     plus `Authorization: Bearer <accessToken>` on EVERY request — API calls,
//     cover images, audio streams and downloads. Without the service token,
//     Access answers the request itself and it never reaches the Worker.
//   * Refreshes the 15-minute access token on a 401 (refresh token in the
//     JSON body), single-flight, persisting the new pair BEFORE retrying.
//     AuraWeb rotates refresh tokens and signs a device out when an old one
//     is replayed, so the latest pair is the only one ever kept or sent.
//   * Maps AuraWeb's flat JSON (ItemSummary/ItemDetail, Progress, Stats) onto
//     Aura's existing models, so screens can't tell the servers apart.
//   * Builds playback "sessions" in memory from item detail: AuraWeb has no
//     play sessions — tracks are streamed directly with the auth headers.
//   * Polls GET /progress?since= in place of ABS's Socket.IO pushes.
//
// The contract lives in the AuraWeb repo (shared/schemas.ts; OpenAPI at
// /api/v1/openapi.json). One instance exists per active AuraWeb server.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../core/utils/aura_log.dart';
import 'abs_client.dart' show AbsAuthExpiredException, AbsRefreshUnavailableException, AuthExpired;
import 'aura_backend.dart';
import 'models/library.dart';
import 'models/library_item.dart';
import 'models/listening_stats.dart';
import 'models/media_progress.dart';
import 'models/playback_session.dart';

/// A fresh AuraWeb token pair. [expiresAt] is epoch millis.
class AuraWebTokens {
  const AuraWebTokens({required this.accessToken, required this.refreshToken, required this.expiresAt});
  final String accessToken;
  final String refreshToken;
  final int expiresAt;
}

/// Callback to persist a rotated token pair. Awaited before the request that
/// triggered the refresh is retried.
typedef AuraWebTokensRefreshed = Future<void> Function(AuraWebTokens tokens);

/// The AuraWeb account a device was paired to.
class AuraWebUser {
  const AuraWebUser({required this.id, required this.email, this.name, required this.role});

  factory AuraWebUser.fromJson(Map<String, dynamic> json) => AuraWebUser(
        id: json['id'] as String,
        email: json['email'] as String? ?? '',
        name: json['name'] as String?,
        role: json['role'] as String? ?? 'listener',
      );

  final String id;
  final String email;
  final String? name;

  /// "listener", "contributor" or "admin".
  final String role;

  /// What to show for this account in the server switcher.
  String get displayName => (name?.trim().isNotEmpty ?? false) ? name!.trim() : email;
}

/// Result of a successful pairing.
class AuraWebPairResult {
  const AuraWebPairResult({required this.tokens, required this.user, required this.deviceId});
  final AuraWebTokens tokens;
  final AuraWebUser user;
  final String deviceId;
}

/// The decoded setup string the AuraWeb web app shows as a QR code
/// (Settings → Devices → Pair a device):
/// `aura1:` + base64url(JSON {v, url, clientId, clientSecret, code}).
class AuraWebSetup {
  const AuraWebSetup({
    required this.url,
    required this.clientId,
    required this.clientSecret,
    required this.code,
  });

  static const prefix = 'aura1:';

  /// Parses a scanned or pasted setup string. Whitespace anywhere is ignored
  /// (pasting from chat apps tends to wrap long strings). Throws a
  /// [FormatException] with a human-readable message when it isn't one.
  factory AuraWebSetup.parse(String raw) {
    final compact = raw.replaceAll(RegExp(r'\s+'), '');
    if (!compact.startsWith(prefix)) {
      throw const FormatException('That isn’t an AuraWeb setup string (it should start with "aura1:").');
    }
    final Object? decoded;
    try {
      final payload = compact.substring(prefix.length);
      decoded = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(payload))));
    } catch (_) {
      throw const FormatException('The setup string is damaged — copy or scan it again.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The setup string is damaged — copy or scan it again.');
    }
    final json = decoded;
    if (json['v'] != 1) {
      throw const FormatException('This setup string is from a newer AuraWeb — update Aura.');
    }
    String field(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('The setup string is missing "$key".');
      }
      return value.trim();
    }

    var url = field('url');
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http') || uri.host.isEmpty) {
      throw const FormatException('The setup string has an invalid server address.');
    }
    return AuraWebSetup(
      url: url,
      clientId: field('clientId'),
      clientSecret: field('clientSecret'),
      code: field('code'),
    );
  }

  /// Normalized server URL, no trailing slash.
  final String url;
  final String clientId;
  final String clientSecret;

  /// One-time pairing code (valid 10 minutes).
  final String code;
}

/// A request Cloudflare Access answered itself (HTML or a redirect, not the
/// Worker's JSON): the service token was rejected — usually rotated.
class AuraWebServiceTokenRejected implements Exception {
  const AuraWebServiceTokenRejected();
  @override
  String toString() =>
      'Cloudflare Access rejected this device’s service token — pair it again from AuraWeb.';
}

class AuraWebApi implements AuraBackend {
  AuraWebApi({
    required this.baseUrl,
    required this.clientId,
    required this.clientSecret,
    this._accessToken,
    this._refreshToken,
    this._accessExpiresAt,
    this.onTokensRefreshed,
    this.onAuthExpired,
    Dio? dio,
    Future<Directory> Function()? cacheDir,
    DateTime Function()? clock,
    this._pollInterval = const Duration(seconds: 60),
  })  : _dio = dio ?? Dio(),
        _cacheDir = cacheDir ?? getTemporaryDirectory,
        _now = clock ?? DateTime.now {
    _dio.options
      ..baseUrl = baseUrl
      ..connectTimeout = const Duration(seconds: 12)
      ..receiveTimeout = const Duration(seconds: 30);
    _dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      options.headers.addAll(_serviceHeaders);
      // The refresh call sets Authorization to null explicitly (it carries
      // the refresh token in its body instead).
      if (_accessToken != null && !options.headers.containsKey('Authorization')) {
        options.headers['Authorization'] = 'Bearer $_accessToken';
      }
      handler.next(options);
    }, onError: _onError));
  }

  /// Session-id prefix of the in-memory sessions built by [play]:
  /// `auraweb:<itemId>` or `auraweb:<itemId>:<episodeId>`.
  static const sessionPrefix = 'auraweb:';

  /// Normalized base URL ("https://books.example.com", no trailing slash).
  @override
  final String baseUrl;

  /// Cloudflare Access service token (same for every device).
  final String clientId;
  final String clientSecret;

  final AuraWebTokensRefreshed? onTokensRefreshed;
  final AuthExpired? onAuthExpired;

  final Dio _dio;
  final Future<Directory> Function() _cacheDir;
  final DateTime Function() _now;
  final Duration _pollInterval;

  String? _accessToken;
  String? _refreshToken;
  int? _accessExpiresAt;

  /// The one in-flight token refresh, shared by every request waiting on it.
  /// Two concurrent refreshes would present the same refresh token twice —
  /// which AuraWeb treats as theft and answers by signing the device out.
  Future<void>? _refreshInFlight;
  DateTime? _refreshBlockedUntil;
  bool _authExpired = false;

  static const _refreshCallFlag = 'aura_refresh_call';
  static const _retriedFlag = 'aura_retried';
  static const _noRetryFlag = 'aura_no_retry';
  static const _roleGatedFlag = 'aura_role_gated';

  /// AuraWeb sends no Retry-After; its docs say to back off for a minute.
  static const _refreshBackoff = Duration(minutes: 1);

  /// Refresh this long before expiry when about to hand out headers that
  /// outlive the call (streams, downloads).
  static const _freshnessMargin = Duration(minutes: 3);

  @override
  BackendKind get kind => BackendKind.auraweb;

  @override
  String? get accessToken => _accessToken;

  /// AuraWeb has no play sessions: every report is a direct progress PUT.
  @override
  bool get hasServerSessions => false;

  Map<String, String> get _serviceHeaders =>
      {'CF-Access-Client-Id': clientId, 'CF-Access-Client-Secret': clientSecret};

  /// Every header an AuraWeb request needs, for requests made outside dio
  /// (image loader, audio player).
  Map<String, String> get authHeaders => {
        ..._serviceHeaders,
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
      };

  // ── Auth ──────────────────────────────────────────────────────────────────

  /// Pairs this device with a one-time [code] from the web app. [deviceName]
  /// (the phone model) is what the listener sees on their Devices page.
  Future<AuraWebPairResult> pair(String code, {required String deviceName}) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/auth/pair',
      data: {'code': code, 'deviceName': deviceName},
      options: Options(headers: {'Authorization': null}, extra: {_noRetryFlag: true}),
    );
    final data = _json(res);
    final tokens = _tokensFrom(data);
    _setTokens(tokens);
    return AuraWebPairResult(
      tokens: tokens,
      user: AuraWebUser.fromJson(data['user'] as Map<String, dynamic>),
      deviceId: data['deviceId'] as String? ?? '',
    );
  }

  /// Sets the listener's IANA time zone so stats days end at their midnight.
  Future<void> updateTimezone(String timezone) async {
    await _dio.patch<void>('/api/v1/me', data: {'timezone': timezone});
  }

  /// Revokes this device's refresh token. Best effort: removing the local
  /// tokens is what actually signs the app out.
  @override
  Future<void> logout() async {
    try {
      await _dio.post<void>('/api/v1/auth/logout', options: Options(extra: {_noRetryFlag: true}));
    } catch (_) {}
  }

  AuraWebTokens _tokensFrom(Map<String, dynamic> data) {
    final expiresIn = (data['expiresIn'] as num?)?.toDouble() ?? 900;
    return AuraWebTokens(
      accessToken: data['accessToken'] as String,
      refreshToken: data['refreshToken'] as String,
      expiresAt: _now().millisecondsSinceEpoch + (expiresIn * 1000).round(),
    );
  }

  void _setTokens(AuraWebTokens tokens) {
    _accessToken = tokens.accessToken;
    _refreshToken = tokens.refreshToken;
    _accessExpiresAt = tokens.expiresAt;
  }

  /// Error interceptor: one transparent retry after refreshing on 401, and
  /// terminal sign-out when the device or its service token is rejected.
  Future<void> _onError(DioException error, ErrorInterceptorHandler handler) async {
    final options = error.requestOptions;
    final status = error.response?.statusCode;
    final isRefreshCall = options.extra[_refreshCallFlag] == true;

    // Cloudflare Access answered instead of the Worker (HTML page, redirect),
    // or the Worker refused the service token (403 "forbidden"). Either way
    // no request from this device can succeed until it is paired again.
    if (!isRefreshCall &&
        _isServiceTokenRejection(
          error.response,
          roleGated: options.extra[_roleGatedFlag] == true,
        )) {
      AuraLog.warn('aura-web', 'service token rejected ($status) — signing out');
      _authExpired = true;
      await _reportExpiry();
      handler.reject(DioException(
        requestOptions: options,
        response: error.response,
        type: DioExceptionType.badResponse,
        error: const AuraWebServiceTokenRejected(),
      ));
      return;
    }

    final retryable = status == 401 &&
        !isRefreshCall &&
        options.extra[_retriedFlag] != true &&
        options.extra[_noRetryFlag] != true &&
        _refreshToken != null;
    if (!retryable) {
      handler.next(error);
      return;
    }
    try {
      // A request that left with a token since replaced (a refresh finished
      // while it was in flight) only needs the new token, not another
      // refresh.
      if (options.headers['Authorization'] == 'Bearer $_accessToken') {
        await _refreshTokens();
      }
      options.extra[_retriedFlag] = true;
      options.headers['Authorization'] = 'Bearer $_accessToken';
      handler.resolve(await _dio.fetch<dynamic>(options));
    } on AbsAuthExpiredException catch (expired) {
      handler.reject(DioException(
        requestOptions: options,
        response: error.response,
        type: DioExceptionType.badResponse,
        error: expired,
      ));
    } on DioException catch (retryError) {
      handler.next(retryError);
    } catch (_) {
      handler.next(error);
    }
  }

  /// A 403 is the service token being refused when it is either an Access
  /// HTML page (not JSON) or the Worker's JSON `forbidden` error. For
  /// [roleGated] endpoints (such as manual podcast checks), a user-role
  /// refusal also returns JSON `forbidden`, so only the service-token
  /// rejection messages from `assertAuraServiceToken` sign the device out.
  static bool _isServiceTokenRejection(
    Response<dynamic>? response, {
    bool roleGated = false,
  }) {
    if (response == null) return false;
    final status = response.statusCode ?? 0;
    final isJson = response.headers.value(Headers.contentTypeHeader)?.contains('json') ?? false;
    if (status == 403) {
      if (!isJson) return true;
      if (_errorCode(response.data) != 'forbidden') return false;
      if (!roleGated) return true;
      final message = (_errorMessage(response.data) ?? '').toLowerCase();
      return message.contains('service token') || message.contains('aura app');
    }
    // Access redirects unauthenticated requests to its login page.
    return status >= 300 && status < 400;
  }

  static String? _errorCode(Object? body) {
    if (body is Map && body['error'] is Map) return (body['error'] as Map)['code']?.toString();
    return null;
  }

  static String? _errorMessage(Object? body) {
    if (body is Map && body['error'] is Map) return (body['error'] as Map)['message']?.toString();
    return null;
  }

  /// SINGLE-FLIGHT refresh: every caller awaits the same request.
  Future<void> _refreshTokens() => _refreshInFlight ??= _performRefresh().whenComplete(() {
        _refreshInFlight = null;
      });

  Future<void> _performRefresh() async {
    if (_authExpired) throw const AbsAuthExpiredException();
    final blockedUntil = _refreshBlockedUntil;
    if (blockedUntil != null && _now().isBefore(blockedUntil)) {
      throw const AbsRefreshUnavailableException('rate-limited, backing off');
    }
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/auth/refresh',
        data: {'refreshToken': _refreshToken},
        options: Options(
          // Service-token headers only: no (expired) access token.
          headers: {'Authorization': null},
          extra: {_refreshCallFlag: true},
        ),
      );
      final tokens = _tokensFrom(_json(res));
      // Adopt the new pair at once (it is the only valid one now), then
      // persist it before anything retries: a crash between the two would
      // otherwise leave the spent refresh token on disk.
      _setTokens(tokens);
      _refreshBlockedUntil = null;
      await onTokensRefreshed?.call(tokens);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      // 401 = the device was signed out or removed (or its refresh token was
      // replayed). 403 = the service token is wrong. Both are terminal.
      if (status == 401 || status == 403 || _isServiceTokenRejection(error.response)) {
        AuraLog.warn('aura-web', 'refresh rejected ($status) — device signed out');
        _authExpired = true;
        await _reportExpiry();
        throw const AbsAuthExpiredException();
      }
      if (status == 429) {
        _refreshBlockedUntil = _now().add(_refreshBackoff);
        AuraLog.warn('aura-web', 'refresh rate-limited — backing off ${_refreshBackoff.inSeconds}s');
      } else {
        AuraLog.warn('aura-web', 'token refresh failed (${status ?? error.type})');
      }
      rethrow;
    }
  }

  /// Refreshes now if the access token expires within [margin]. Headers
  /// handed to the audio player or downloader are fixed for as long as those
  /// requests live, so they should start with plenty of token life.
  Future<void> ensureFreshToken({Duration margin = _freshnessMargin}) async {
    final expiresAt = _accessExpiresAt;
    if (expiresAt == null || _refreshToken == null || _authExpired) return;
    if (_now().add(margin).millisecondsSinceEpoch < expiresAt) return;
    await _refreshTokens();
  }

  Future<void> _reportExpiry() async {
    try {
      await onAuthExpired?.call();
    } catch (e) {
      AuraLog.warn('aura-web', 'auth-expiry handler failed: $e');
    }
  }

  /// The JSON body of [res]. A non-JSON 2xx means something other than the
  /// Worker answered — Cloudflare Access's login page, after following its
  /// redirect — so the service token was rejected: terminal, like a 403.
  Map<String, dynamic> _json(Response<dynamic> res) {
    final data = res.data;
    if (data is Map<String, dynamic>) return data;
    AuraLog.warn('aura-web', 'non-JSON answer from ${res.requestOptions.path} — service token rejected');
    if (!_authExpired) {
      _authExpired = true;
      unawaited(_reportExpiry());
    }
    throw DioException(
      requestOptions: res.requestOptions,
      response: res,
      type: DioExceptionType.badResponse,
      error: const AuraWebServiceTokenRejected(),
    );
  }

  Future<Map<String, dynamic>> _get(String path, [Map<String, dynamic>? query]) async =>
      _json(await _dio.get<dynamic>(path, queryParameters: query));

  // ── Catalog ───────────────────────────────────────────────────────────────

  /// AuraWeb always has exactly these two libraries.
  static const booksLibrary = AbsLibrary(id: 'books', name: 'Books', mediaType: 'book', icon: 'book');
  static const podcastsLibrary =
      AbsLibrary(id: 'podcasts', name: 'Podcasts', mediaType: 'podcast', icon: 'podcast', displayOrder: 1);

  @override
  Future<List<AbsLibrary>> getLibraries() async => const [booksLibrary, podcastsLibrary];

  /// GET /home covers both libraries; each library shows its own shelves,
  /// under the ABS shelf ids the home screen and car tree look for.
  @override
  Future<List<PersonalizedShelf>> getPersonalized(String libraryId) async {
    final home = await _get('/api/v1/home');
    unawaited(syncProgressNow());
    List<LibraryItem> summaries(String key) => _list(home[key]).map(mapItem).toList();
    List<LibraryItem> shows(String key) {
      // Episode rows collapse to their show, newest first, one card per show.
      final seen = <String>{};
      return [
        for (final ep in _list(home[key]))
          if (seen.add(ep['itemId'] as String)) mapEpisodeShow(ep),
      ];
    }

    if (libraryId == podcastsLibrary.id) {
      return [
        PersonalizedShelf(
            id: 'continue-listening', label: 'Continue Listening', type: 'episode', items: shows('continueEpisodes')),
        PersonalizedShelf(
            id: 'newest-episodes', label: 'Newest Episodes', type: 'episode', items: shows('newEpisodes')),
      ];
    }
    return [
      PersonalizedShelf(
          id: 'continue-listening', label: 'Continue Listening', type: 'book', items: summaries('continueListening')),
      PersonalizedShelf(
          id: 'continue-series', label: 'Continue Series', type: 'book', items: summaries('continueSeries')),
      PersonalizedShelf(
          id: 'recently-added', label: 'Recently Added', type: 'book', items: summaries('recentlyAdded')),
    ];
  }

  @override
  Future<List<String>> getGenres(String libraryId) async {
    final res = await _get('/api/v1/genres', {'library': libraryId});
    return _list(res['genres']).map((g) => g['name']?.toString() ?? '').where((g) => g.isNotEmpty).toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  static const _sortKeys = {
    ItemSort.title: 'title',
    ItemSort.author: 'author',
    ItemSort.addedAt: 'added',
    ItemSort.duration: 'duration',
  };

  static const _statusKeys = {
    ListeningStatus.inProgress: 'in-progress',
    ListeningStatus.finished: 'finished',
    ListeningStatus.notStarted: 'not-started',
  };

  /// Query parameters for GET /items. Like ABS, one filter at a time, in
  /// the same priority order.
  static Map<String, dynamic> itemQueryParameters(String libraryId, ItemQuery query,
      {String? cursor, int limit = 48}) {
    final filter = <String, String>{};
    if (query.authorId != null) {
      filter['author'] = query.authorId!;
    } else if (query.seriesId != null) {
      filter['series'] = query.seriesId!;
    } else if (query.narratorId != null) {
      filter['narrator'] = query.narratorId!;
    } else if (query.genre != null) {
      filter['genre'] = query.genre!;
    } else if (query.status != null) {
      filter['status'] = _statusKeys[query.status]!;
    }
    return {
      'library': libraryId,
      'sort': _sortKeys[query.sort]!,
      'order': query.desc ? 'desc' : 'asc',
      ...filter,
      'cursor': ?cursor,
      'limit': limit.clamp(1, 200),
    };
  }

  @override
  Future<ItemPage> listItems(String libraryId, ItemQuery query, {String? cursor, int limit = 48}) async {
    final res = await _get('/api/v1/items', itemQueryParameters(libraryId, query, cursor: cursor, limit: limit));
    final items = _list(res['items']).map(mapItem).toList();
    return ItemPage(
      items: items,
      total: (res['total'] as num?)?.toInt() ?? items.length,
      nextCursor: res['nextCursor'] as String?,
    );
  }

  @override
  Future<LibraryItem> getItem(String itemId) async {
    unawaited(syncProgressNow());
    return mapItem(await _getItemJson(itemId));
  }

  Future<Map<String, dynamic>> _getItemJson(String itemId) => _get('/api/v1/items/$itemId');

  @override
  Future<SearchResults> search(String libraryId, String query, {int limit = 12}) async {
    final res = await _get('/api/v1/search', {'q': query, 'library': libraryId});
    return mapSearch(res);
  }

  @override
  Future<bool> canCheckPodcastFeed() async {
    final res = await _get('/api/v1/me');
    return res['permissions'] is List &&
        (res['permissions'] as List).contains('podcast.subscribe');
  }

  @override
  Future<PodcastCheckResult> checkPodcastFeed(String itemId) async {
    final res = _json(await _dio.post<dynamic>(
      '/api/v1/podcasts/${Uri.encodeComponent(itemId)}/check',
      options: Options(
        receiveTimeout: const Duration(seconds: 45),
        extra: {_roleGatedFlag: true},
      ),
    ));
    return PodcastCheckResult(
      newEpisodes: (res['newEpisodes'] as num?)?.toInt() ?? 0,
      queuedDownloads: (res['queuedDownloads'] as num?)?.toInt() ?? 0,
    );
  }

  // ── Covers & artwork ──────────────────────────────────────────────────────

  /// Versioned cover URLs (`…/cover?v=<etag>`) learned from every item this
  /// client has mapped; the version changes whenever the cover does, so a
  /// cached image can be kept forever.
  final Map<String, String> _coverPaths = {};

  String _absolute(String path) => path.startsWith('http') ? path : '$baseUrl$path';

  @override
  String coverUrl(String itemId) => _absolute(_coverPaths[itemId] ?? '/api/v1/items/$itemId/cover');

  /// Image loads happen outside dio, so they can't refresh on a 401: nudge a
  /// refresh in the background when the token is about to lapse.
  @override
  Map<String, String> get coverHeaders {
    unawaited(ensureFreshToken().catchError((_) {}));
    return authHeaders;
  }

  /// The notification, lock screen and Android Auto load artwork themselves
  /// and can't send headers, so the cover is fetched (with headers) into the
  /// cache directory and handed over as a file:// URI.
  @override
  Future<Uri?> artworkUri(String itemId, {bool forCar = false}) async {
    try {
      final version = Uri.tryParse(_coverPaths[itemId] ?? '')?.queryParameters['v'] ?? '0';
      final dir = Directory('${(await _cacheDir()).path}/aura_artwork');
      final server = Uri.parse(baseUrl).authority.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final safeId = itemId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final safeVersion = version.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final file = File('${dir.path}/${server}_${safeId}_$safeVersion.img');
      if (!file.existsSync()) {
        if (!dir.existsSync()) await dir.create(recursive: true);
        final res = await _dio.get<List<int>>(coverUrl(itemId), options: Options(responseType: ResponseType.bytes));
        final bytes = res.data;
        if (bytes == null || bytes.isEmpty) return null;
        // Write-then-rename so a half-written file never looks cached.
        final partial = File('${file.path}.part');
        await partial.writeAsBytes(bytes, flush: true);
        await partial.rename(file.path);
      }
      return Uri.file(file.path);
    } catch (e) {
      AuraLog.debug('aura-web', 'artwork for $itemId unavailable: $e');
      return null;
    }
  }

  @override
  String coverDownloadUrl(String itemId) => coverUrl(itemId);

  // ── Playback ──────────────────────────────────────────────────────────────

  /// Builds a [PlaybackSession] in memory from item detail. Tracks keep their
  /// `startOffset` on the book's single timeline; the resume point is the
  /// caller's saved progress. A podcast episode is one track at offset 0.
  @override
  Future<PlaybackSession> play(String itemId,
      {String? episodeId, required String deviceId, bool forceDirectPlay = false}) async {
    return sessionFromDetail(await _getItemJson(itemId), episodeId: episodeId);
  }

  /// [play]'s mapping, exposed for tests.
  PlaybackSession sessionFromDetail(Map<String, dynamic> detail, {String? episodeId}) {
    final item = mapItem(detail);
    final itemId = item.id;
    if (!item.playable) {
      throw StateError('This title’s files can’t be played (unsupported format).');
    }
    final author = item.metadata.authorName;

    if (episodeId != null) {
      final ep = _list(detail['episodes']).where((e) => e['id'] == episodeId).firstOrNull;
      if (ep == null) throw StateError('Episode not found');
      final audioUrl = ep['audioUrl'] as String?;
      if (audioUrl == null) throw StateError('This episode hasn’t been downloaded to the server yet.');
      final duration = _num(ep['duration']);
      return PlaybackSession(
        id: '$sessionPrefix$itemId:$episodeId',
        libraryItemId: itemId,
        episodeId: episodeId,
        mediaType: 'podcast',
        displayTitle: ep['title'] as String? ?? 'Episode',
        displayAuthor: item.metadata.title,
        currentTime: _num(_map(ep['progress'])?['position']),
        duration: duration,
        chapters: _list(ep['chapters']).map(mapChapter).toList(),
        audioTracks: [
          AudioTrack(
            index: 0,
            startOffset: 0,
            duration: duration,
            contentUrl: audioUrl,
            mimeType: ep['mime'] as String? ?? '',
            title: ep['title'] as String? ?? '',
          ),
        ],
        libraryItem: item,
      );
    }

    final tracks = _list(detail['tracks'])
        .map((t) => AudioTrack(
              index: (t['index'] as num?)?.toInt() ?? 0,
              startOffset: _num(t['startOffset']),
              duration: _num(t['duration']),
              contentUrl: t['url'] as String? ?? '',
              mimeType: t['mime'] as String? ?? '',
              title: t['title'] as String? ?? '',
              filename: t['filename'] as String? ?? '',
            ))
        .toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    if (tracks.isEmpty) throw StateError('This title has no audio files.');
    final trackTotal = tracks.fold<double>(0, (sum, t) => sum + t.duration);
    return PlaybackSession(
      id: '$sessionPrefix$itemId',
      libraryItemId: itemId,
      mediaType: 'book',
      displayTitle: item.metadata.title,
      displayAuthor: author,
      currentTime: _num(_map(detail['progress'])?['position']),
      duration: item.media.duration > 0 ? item.media.duration : trackTotal,
      chapters: item.media.chapters,
      audioTracks: tracks,
      libraryItem: item,
    );
  }

  /// Track URLs are server-relative and carry no credentials: they're
  /// fetched with [streamHeaders] (AuraWeb never takes tokens in query
  /// strings, where they'd end up in logs and caches).
  @override
  String trackUrl(AudioTrack track) => _absolute(track.contentUrl);

  @override
  Map<String, String>? get streamHeaders => authHeaders;

  /// The token is checked when each stream request STARTS, so a long track
  /// keeps playing after it expires — but the next file or an unbuffered
  /// seek needs a valid one. Start every playback with a fresh token.
  /// Transient refresh failures are swallowed: the stream may still work.
  @override
  Future<void> prepareForStreaming() async {
    try {
      await ensureFreshToken();
    } on AbsAuthExpiredException {
      rethrow;
    } catch (e) {
      AuraLog.debug('aura-web', 'pre-stream refresh failed: $e');
    }
  }

  /// Parses `auraweb:<itemId>[:<episodeId>]`.
  static (String itemId, String? episodeId) parseSessionId(String sessionId) {
    final rest = sessionId.startsWith(sessionPrefix) ? sessionId.substring(sessionPrefix.length) : sessionId;
    final colon = rest.indexOf(':');
    return colon < 0 ? (rest, null) : (rest.substring(0, colon), rest.substring(colon + 1));
  }

  /// Not used by the player for AuraWeb ([hasServerSessions] is false), but
  /// meaningful anyway: a session report is a progress PUT.
  @override
  Future<void> syncSession(String sessionId,
      {required double currentTime, required double timeListened, required double duration}) {
    final (itemId, episodeId) = parseSessionId(sessionId);
    return writeProgress(
      itemId: itemId,
      episodeId: episodeId,
      currentTime: currentTime,
      duration: duration,
      listenedSeconds: timeListened,
      clientUpdatedAt: _now().millisecondsSinceEpoch,
    );
  }

  @override
  Future<void> closeSession(String sessionId,
          {required double currentTime, required double timeListened, required double duration}) =>
      syncSession(sessionId, currentTime: currentTime, timeListened: timeListened, duration: duration);

  /// Downloads with the auth headers. dio's download can't be replayed by
  /// the 401 interceptor, so the token is refreshed up front and a 401 is
  /// retried once here.
  @override
  Future<void> downloadTo(String url, String savePath,
      {void Function(int received, int total)? onProgress, CancelToken? cancelToken}) async {
    Future<void> attempt() => _dio.download(url, savePath,
        onReceiveProgress: onProgress,
        cancelToken: cancelToken,
        options: Options(extra: {_noRetryFlag: true}));
    await prepareForStreaming();
    try {
      await attempt();
    } on DioException catch (e) {
      if (e.response?.statusCode != 401 || _refreshToken == null) rethrow;
      await _refreshTokens();
      await attempt();
    }
  }

  // ── Progress ──────────────────────────────────────────────────────────────

  @override
  Future<void> updateProgress(String itemId,
      {String? episodeId, double? currentTime, double? progress, bool? isFinished, double? duration}) async {
    var total = duration;
    if (total == null) {
      // The PUT needs a duration; look it up when the caller didn't know it.
      final item = await getItem(itemId);
      total = episodeId == null
          ? item.media.duration
          : item.media.episodes.where((e) => e.id == episodeId).firstOrNull?.duration ?? 0;
    }
    final position = currentTime ?? (isFinished == true ? total : (progress ?? 0) * total);
    await writeProgress(
      itemId: itemId,
      episodeId: episodeId,
      currentTime: position,
      duration: total,
      isFinished: isFinished ?? false,
      clientUpdatedAt: _now().millisecondsSinceEpoch,
    );
  }

  /// PUT /progress/{itemId}[/episodes/{episodeId}]. Last write wins on
  /// [clientUpdatedAt]; [reportId] makes retries count once, so replaying the
  /// offline queue in any order is safe.
  @override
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
  }) async {
    final path = episodeId == null ? '/api/v1/progress/$itemId' : '/api/v1/progress/$itemId/episodes/$episodeId';
    await _dio.put<dynamic>(path,
        data: progressBody(
          currentTime: currentTime,
          duration: duration,
          isFinished: isFinished,
          clientUpdatedAt: clientUpdatedAt,
          listenedSeconds: listenedSeconds,
          reportId: reportId ?? newReportId(),
          localDate: localDate ?? localDateOf(DateTime.fromMillisecondsSinceEpoch(clientUpdatedAt)),
        ));
  }

  /// The PUT body, within the server's validation limits.
  static Map<String, dynamic> progressBody({
    required double currentTime,
    required double duration,
    required bool isFinished,
    required int clientUpdatedAt,
    required double listenedSeconds,
    required String reportId,
    required String localDate,
  }) =>
      {
        'position': currentTime < 0 ? 0.0 : currentTime,
        'duration': duration < 0 ? 0.0 : duration,
        if (isFinished) 'isFinished': true,
        'listenedSeconds': listenedSeconds.clamp(0.0, 86400.0),
        'localDate': localDate,
        'reportId': reportId,
        'clientUpdatedAt': clientUpdatedAt,
      };

  static final _random = Random.secure();

  /// A random UUID v4, used as a progress report id.
  static String newReportId() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String hex(int from, int to) => [for (final x in b.sublist(from, to)) x.toRadixString(16).padLeft(2, '0')].join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  /// "YYYY-MM-DD" in the device's local time zone.
  static String localDateOf(DateTime time) {
    final d = time.toLocal();
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  /// Server clock of the last progress fetch; ?since= asks for what changed
  /// after it.
  int? _serverTime;
  bool _syncing = false;

  @override
  Future<List<MediaProgress>> getAllProgress() async {
    final res = await _get('/api/v1/progress');
    _serverTime = (res['serverTime'] as num?)?.toInt();
    return _list(res['progress']).map(mapProgress).toList();
  }

  StreamController<MediaProgress>? _live;
  Timer? _pollTimer;
  bool _foreground = true;

  /// Changes from other clients, polled every minute while listened to and
  /// the app is in the foreground.
  @override
  Stream<MediaProgress> get progressUpdates =>
      (_live ??= StreamController<MediaProgress>.broadcast(onListen: _startPolling, onCancel: _stopPolling)).stream;

  void _startPolling() {
    _pollTimer?.cancel();
    if (!_foreground) return;
    _pollTimer = Timer.periodic(_pollInterval, (_) => unawaited(syncProgressNow()));
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  @override
  void setForeground(bool foreground) {
    _foreground = foreground;
    if (!(_live?.hasListener ?? false)) return;
    if (foreground) {
      _startPolling();
      unawaited(syncProgressNow());
    } else {
      _stopPolling();
    }
  }

  /// `GET /progress?since=<serverTime>`: only rows changed since the last
  /// fetch come back. Before the first full fetch there is nothing to diff
  /// against, so this waits for [getAllProgress] to seed the cursor.
  @override
  Future<void> syncProgressNow() async {
    final since = _serverTime;
    final live = _live;
    if (since == null || _syncing || live == null || !live.hasListener || _authExpired) return;
    _syncing = true;
    try {
      final res = await _get('/api/v1/progress', {'since': since});
      for (final row in _list(res['progress'])) {
        live.add(mapProgress(row));
      }
      _serverTime = (res['serverTime'] as num?)?.toInt() ?? since;
    } catch (e) {
      AuraLog.debug('aura-web', 'progress poll failed: $e');
    } finally {
      _syncing = false;
    }
  }

  // ── Stats ─────────────────────────────────────────────────────────────────

  @override
  Future<ListeningStats> getListeningStats() async => mapStats(await _get('/api/v1/me/stats'));

  // ── JSON → Aura models ────────────────────────────────────────────────────
  //
  // Static where possible so the mapping is unit-testable without a server;
  // mapItem is an instance method only because it records cover URLs.

  static List<Map<String, dynamic>> _list(Object? raw) =>
      raw is List ? raw.whereType<Map<String, dynamic>>().toList() : const [];

  static Map<String, dynamic>? _map(Object? raw) => raw is Map<String, dynamic> ? raw : null;

  static double _num(Object? raw) => (raw as num?)?.toDouble() ?? 0;

  static List<AuthorRef> _people(Object? raw) => _list(raw)
      .map((p) => AuthorRef(id: p['id']?.toString() ?? '', name: p['name'] as String? ?? ''))
      .where((p) => p.id.isNotEmpty && p.name.isNotEmpty)
      .toList();

  static Chapter mapChapter(Map<String, dynamic> json) => Chapter(
        id: (json['index'] as num?)?.toInt() ?? 0,
        start: _num(json['start']),
        end: _num(json['end']),
        title: json['title'] as String? ?? '',
      );

  static PodcastEpisode mapEpisode(Map<String, dynamic> json) => PodcastEpisode(
        id: json['id'] as String,
        libraryItemId: json['itemId'] as String? ?? '',
        title: json['title'] as String? ?? 'Episode',
        description: json['description'] as String?,
        season: json['season'] as String?,
        episode: json['episode'] as String?,
        publishedAt: (json['pubDate'] as num?)?.toInt(),
        duration: _num(json['duration']),
        audioAvailable: json['audioUrl'] != null,
        status: json['status'] as String?,
      );

  /// ItemSummary or ItemDetail → [LibraryItem]. Detail-only fields (tracks,
  /// chapters, episodes, description…) are simply absent on summaries.
  LibraryItem mapItem(Map<String, dynamic> json) {
    final item = mapItemJson(json);
    final cover = json['coverUrl'] as String?;
    if (cover != null) _coverPaths[item.id] = cover;
    return item;
  }

  /// [mapItem] without the cover bookkeeping.
  static LibraryItem mapItemJson(Map<String, dynamic> json) {
    final authors = _people(json['authors']);
    final narrators = _people(json['narrators']);
    final series = _list(json['series'])
        .map((s) => SeriesRef(
              id: s['id']?.toString() ?? '',
              name: s['name'] as String? ?? '',
              sequence: s['sequence']?.toString(),
            ))
        .where((s) => s.id.isNotEmpty && s.name.isNotEmpty)
        .toList();
    final mediaType = json['mediaType'] as String? ?? 'book';
    final tracks = json['tracks'];
    final rawFeed = _map(json['feed']);
    final rawFeedUrl = (rawFeed?['feedUrl'] as String?)?.trim();
    final rawLastChecked = (rawFeed?['lastCheckedAt'] as num?)?.toInt();
    final feed = (rawFeedUrl != null && rawFeedUrl.isNotEmpty)
        ? PodcastFeedInfo(
            feedUrl: rawFeedUrl,
            autoDownload: rawFeed?['autoDownload'] as bool?,
            lastCheckedAt: (rawLastChecked != null && rawLastChecked > 0) ? rawLastChecked : null,
            lastError: rawFeed?['lastError'] as String?,
          )
        : null;
    return LibraryItem(
      id: json['id'] as String,
      libraryId: json['libraryId'] as String? ?? (mediaType == 'podcast' ? 'podcasts' : 'books'),
      mediaType: mediaType,
      addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
      playable: json['status'] != 'unsupported',
      media: Media(
        metadata: MediaMetadata(
          title: json['title'] as String? ?? 'Untitled',
          subtitle: json['subtitle'] as String?,
          authorName: authors.map((a) => a.name).join(', '),
          authors: authors,
          narratorName: narrators.map((n) => n.name).join(', '),
          narrators: narrators,
          seriesName: series.map((s) => s.name).join(', '),
          series: series,
          genres: (json['genres'] as List<dynamic>? ?? const []).map((g) => g.toString()).toList(),
          description: json['description'] as String?,
          publishedYear: json['publishedYear']?.toString(),
          explicit: json['explicit'] as bool? ?? false,
        ),
        duration: _num(json['duration']),
        numTracks: tracks is List ? tracks.length : 0,
        numEpisodes: (json['episodeCount'] as num?)?.toInt() ?? 0,
        chapters: _list(json['chapters']).map(mapChapter).toList(),
        episodes: _list(json['episodes']).map(mapEpisode).toList(),
        coverPath: json['coverUrl'] as String?,
        feed: feed,
      ),
    );
  }

  /// A home-screen episode row (EpisodeWithShow) → a card for its show.
  LibraryItem mapEpisodeShow(Map<String, dynamic> json) {
    final itemId = json['itemId'] as String;
    final cover = json['coverUrl'] as String?;
    if (cover != null) _coverPaths[itemId] = cover;
    return LibraryItem(
      id: itemId,
      libraryId: podcastsLibrary.id,
      mediaType: 'podcast',
      addedAt: (json['pubDate'] as num?)?.toInt() ?? 0,
      media: Media(
        metadata: MediaMetadata(
          title: json['showTitle'] as String? ?? 'Podcast',
          subtitle: json['title'] as String?,
        ),
        coverPath: cover,
      ),
    );
  }

  /// Progress → [MediaProgress]. `position` is `currentTime`, the server's
  /// `updatedAt` is `lastUpdate`, and the id is "itemId|episodeId".
  static MediaProgress mapProgress(Map<String, dynamic> json) {
    final itemId = json['itemId'] as String;
    final episodeId = json['episodeId'] as String?;
    return MediaProgress(
      id: '$itemId|${episodeId ?? ''}',
      libraryItemId: itemId,
      episodeId: episodeId,
      duration: _num(json['duration']),
      progress: _num(json['progress']),
      currentTime: _num(json['position']),
      isFinished: json['isFinished'] as bool? ?? false,
      lastUpdate: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }

  /// Stats → [ListeningStats]: the 14-day array becomes the date map, and the
  /// server's own streak (computed in the listener's time zone) is kept.
  static ListeningStats mapStats(Map<String, dynamic> json) => ListeningStats(
        totalTimeSeconds: _num(json['allTimeSeconds']),
        todaySeconds: _num(json['todaySeconds']),
        days: {
          for (final d in _list(json['days']))
            if (d['date'] is String) d['date'] as String: _num(d['seconds']),
        },
        itemsFinished: ((json['booksFinished'] as num?)?.toInt() ?? 0) +
            ((json['episodesFinished'] as num?)?.toInt() ?? 0),
        serverStreakDays: (json['currentStreakDays'] as num?)?.toInt(),
      );

  /// SearchResult → [SearchResults]. People carry roles; narrators keep their
  /// ids because AuraWeb filters narrators by id.
  SearchResults mapSearch(Map<String, dynamic> json) {
    final people = _list(json['people']);
    List<AuthorRef> withRole(String role) => people
        .where((p) => (p['roles'] as List<dynamic>? ?? const []).contains(role))
        .map((p) => AuthorRef(id: p['id']?.toString() ?? '', name: p['name'] as String? ?? ''))
        .where((p) => p.id.isNotEmpty && p.name.isNotEmpty)
        .toList();
    final narrators = withRole('narrator');
    return SearchResults(
      items: _list(json['items']).map(mapItem).toList(),
      authors: withRole('author'),
      narrators: [for (final n in narrators) n.name],
      narratorRefs: narrators,
      series: _list(json['series'])
          .map((s) => SeriesRef(id: s['id']?.toString() ?? '', name: s['name'] as String? ?? ''))
          .where((s) => s.id.isNotEmpty && s.name.isNotEmpty)
          .toList(),
    );
  }
}
