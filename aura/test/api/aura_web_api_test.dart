// Behavioral tests for AuraWebApi: setup-string parsing, the auth headers on
// every request, refresh-on-401 discipline (AuraWeb signs a device out when a
// refresh token is replayed, so single-flight and "persist before retry"
// matter even more than on ABS), terminal sign-out, and the mapping of
// AuraWeb JSON into Aura's models — run against a canned HttpClientAdapter
// (no network). Fixture shapes follow AuraWeb's shared/schemas.ts.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura/api/abs_client.dart';
import 'package:aura/api/aura_backend.dart';
import 'package:aura/api/aura_web_api.dart';
import 'package:aura/api/models/media_progress.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'aura_web_fixtures.dart';

/// A scriptable dio adapter: maps "METHOD path" to a queue of responses (or
/// a handler) and records every request it sees.
class FakeAdapter implements HttpClientAdapter {
  final Map<String, List<ResponseBody Function(RequestOptions)>> scripts = {};
  final List<RequestOptions> seen = [];

  void on(String method, String path, int status, Object body) =>
      handle(method, path, (_) => json(body, status));

  void handle(String method, String path, ResponseBody Function(RequestOptions) build) =>
      scripts.putIfAbsent('$method $path', () => []).add(build);

  static ResponseBody json(Object body, [int status = 200]) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );

  Iterable<RequestOptions> requestsTo(String path) => seen.where((o) => o.uri.path == path);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    seen.add(options);
    final queue = scripts['${options.method} ${options.uri.path}'];
    if (queue == null || queue.isEmpty) {
      return json({
        'error': {'code': 'not_found', 'message': 'unscripted'}
      }, 404);
    }
    return (queue.length == 1 ? queue.first : queue.removeAt(0))(options);
  }

  @override
  void close({bool force = false}) {}
}

const _base = 'https://books.example.com';

void main() {
  late FakeAdapter adapter;
  late List<AuraWebTokens> saved;
  late int expiries;
  late DateTime now;

  late Directory artDir;

  AuraWebApi build({
    String? access = 'at1.old',
    String? refresh = 'refresh-old-0123456789',
    int? expiresAt,
  }) {
    final dio = Dio()..httpClientAdapter = adapter;
    return AuraWebApi(
      baseUrl: _base,
      clientId: 'cid.access',
      clientSecret: 'csecret',
      accessToken: access,
      refreshToken: refresh,
      accessExpiresAt: expiresAt,
      onTokensRefreshed: (t) async => saved.add(t),
      onAuthExpired: () async => expiries++,
      dio: dio,
      clock: () => now,
      cacheDir: () async => artDir,
    );
  }

  setUp(() {
    adapter = FakeAdapter();
    saved = [];
    expiries = 0;
    now = DateTime.fromMillisecondsSinceEpoch(1796440000000);
    artDir = Directory.systemTemp.createTempSync('aura_art');
    addTearDown(() => artDir.deleteSync(recursive: true));
  });

  group('AuraWebSetup.parse', () {
    String encode(Map<String, dynamic> json, {bool pad = false}) {
      final b64 = base64Url.encode(utf8.encode(jsonEncode(json)));
      return 'aura1:${pad ? b64 : b64.replaceAll('=', '')}';
    }

    const valid = {
      'v': 1,
      'url': 'https://books.example.com/',
      'clientId': 'abc.access',
      'clientSecret': 's3cret',
      'code': 'K7QX-M2PD',
    };

    test('decodes unpadded base64url and trims the trailing slash', () {
      final setup = AuraWebSetup.parse(encode(valid));
      expect(setup.url, 'https://books.example.com');
      expect(setup.clientId, 'abc.access');
      expect(setup.clientSecret, 's3cret');
      expect(setup.code, 'K7QX-M2PD');
    });

    test('tolerates padding and whitespace from wrapped pastes', () {
      final raw = encode(valid, pad: true);
      final wrapped = '  ${raw.substring(0, 20)}\n${raw.substring(20)}  ';
      expect(AuraWebSetup.parse(wrapped).code, 'K7QX-M2PD');
    });

    test('rejects strings that are not setup strings', () {
      expect(() => AuraWebSetup.parse('https://books.example.com'), throwsFormatException);
      expect(() => AuraWebSetup.parse('aura1:!!!not-base64!!!'), throwsFormatException);
      expect(() => AuraWebSetup.parse('aura1:${base64Url.encode(utf8.encode('[1,2]'))}'),
          throwsFormatException);
    });

    test('rejects other versions and missing fields', () {
      expect(() => AuraWebSetup.parse(encode({...valid, 'v': 2})), throwsFormatException);
      expect(() => AuraWebSetup.parse(encode({...valid}..remove('clientSecret'))),
          throwsFormatException);
      expect(() => AuraWebSetup.parse(encode({...valid, 'url': 'ftp://x'})), throwsFormatException);
    });
  });

  group('auth headers', () {
    test('every API request carries the service token and the bearer token', () async {
      adapter.on('GET', '/api/v1/genres', 200, {
        'genres': [
          {'name': 'Sci-Fi', 'count': 3},
          {'name': 'biography', 'count': 1},
        ]
      });
      final api = build();
      expect(await api.getGenres('books'), ['biography', 'Sci-Fi']);

      final req = adapter.seen.single;
      expect(req.headers['CF-Access-Client-Id'], 'cid.access');
      expect(req.headers['CF-Access-Client-Secret'], 'csecret');
      expect(req.headers['Authorization'], 'Bearer at1.old');
      expect(req.uri.queryParameters['library'], 'books');
    });

    test('cover and stream headers carry all three, and track URLs carry no token', () {
      final api = build();
      for (final headers in [api.coverHeaders, api.streamHeaders!]) {
        expect(headers, {
          'CF-Access-Client-Id': 'cid.access',
          'CF-Access-Client-Secret': 'csecret',
          'Authorization': 'Bearer at1.old',
        });
      }
      final session = api.sessionFromDetail(bookDetail());
      final url = api.trackUrl(session.audioTracks.first);
      expect(url, '$_base/api/v1/tracks/t1/audio');
      expect(url, isNot(contains('token')));
    });
  });

  group('pairing', () {
    test('POST /auth/pair sends code and device name, without a bearer token', () async {
      adapter.on('POST', '/api/v1/auth/pair', 200, tokenPair(access: 'at1.new', refresh: 'r1-0123456789abcdefghij'));
      final api = build(access: null, refresh: null);

      final result = await api.pair('K7QX-M2PD', deviceName: 'Pixel 9');

      final req = adapter.seen.single;
      expect(req.data, {'code': 'K7QX-M2PD', 'deviceName': 'Pixel 9'});
      expect(req.headers['Authorization'], isNull);
      expect(req.headers['CF-Access-Client-Id'], 'cid.access');
      expect(result.user.id, 'u1');
      expect(result.user.displayName, 'Sam');
      expect(result.tokens.expiresAt, now.millisecondsSinceEpoch + 900 * 1000);
      expect(api.accessToken, 'at1.new');
    });
  });

  group('refresh', () {
    test('a 401 refreshes via JSON body, persists, then retries with the new token', () async {
      final order = <String>[];
      adapter.handle('GET', '/api/v1/me/stats', (o) {
        order.add('stats ${o.headers['Authorization']}');
        return o.headers['Authorization'] == 'Bearer at1.new'
            ? FakeAdapter.json(statsJson())
            : FakeAdapter.json({'error': {'code': 'unauthorized', 'message': 'expired'}}, 401);
      });
      adapter.handle('POST', '/api/v1/auth/refresh', (o) {
        order.add('refresh');
        return FakeAdapter.json(tokenPair(access: 'at1.new', refresh: 'refresh-new-0123456789'));
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final api = AuraWebApi(
        baseUrl: _base,
        clientId: 'cid.access',
        clientSecret: 'csecret',
        accessToken: 'at1.old',
        refreshToken: 'refresh-old-0123456789',
        onTokensRefreshed: (t) async {
          order.add('saved ${t.refreshToken}');
          saved.add(t);
        },
        dio: dio,
        clock: () => now,
      );

      final stats = await api.getListeningStats();
      expect(stats.todaySeconds, 1800);

      expect(order, [
        'stats Bearer at1.old',
        'refresh',
        'saved refresh-new-0123456789',
        'stats Bearer at1.new',
      ]);
      final refreshReq = adapter.requestsTo('/api/v1/auth/refresh').single;
      expect(refreshReq.data, {'refreshToken': 'refresh-old-0123456789'});
      expect(refreshReq.headers['Authorization'], isNull,
          reason: 'the refresh call sends only the service-token headers');
      expect(refreshReq.headers['CF-Access-Client-Secret'], 'csecret');
      expect(saved.single.accessToken, 'at1.new');
    });

    test('concurrent 401s share ONE refresh (a second would replay the token)', () async {
      adapter.handle('GET', '/api/v1/genres', (o) => o.headers['Authorization'] == 'Bearer at1.new'
          ? FakeAdapter.json({'genres': []})
          : FakeAdapter.json({'error': {'code': 'unauthorized', 'message': 'expired'}}, 401));
      adapter.handle('POST', '/api/v1/auth/refresh',
          (_) => FakeAdapter.json(tokenPair(access: 'at1.new', refresh: 'refresh-new-0123456789')));
      final api = build();

      await Future.wait([for (var i = 0; i < 5; i++) api.getGenres('books')]);

      expect(adapter.requestsTo('/api/v1/auth/refresh'), hasLength(1));
      expect(saved, hasLength(1));
    });

    test('a 401 from refresh signs the device out, once', () async {
      adapter.on('GET', '/api/v1/genres', 401, {'error': {'code': 'unauthorized', 'message': 'expired'}});
      adapter.on('POST', '/api/v1/auth/refresh', 401, {'error': {'code': 'unauthorized', 'message': 'revoked'}});
      final api = build();

      await expectLater(
          api.getGenres('books'),
          throwsA(isA<DioException>()
              .having((e) => e.error, 'error', isA<AbsAuthExpiredException>())));
      await expectLater(api.getGenres('books'), throwsA(anything));

      expect(expiries, 1);
      expect(adapter.requestsTo('/api/v1/auth/refresh'), hasLength(1),
          reason: 'a dead device never asks again');
    });

    test('a rate-limited refresh keeps the session', () async {
      adapter.on('GET', '/api/v1/genres', 401, {'error': {'code': 'unauthorized', 'message': 'expired'}});
      adapter.on('POST', '/api/v1/auth/refresh', 429, {'error': {'code': 'rate_limited', 'message': 'slow down'}});
      final api = build();

      await expectLater(api.getGenres('books'), throwsA(anything));
      await expectLater(api.getGenres('books'), throwsA(anything));

      expect(expiries, 0);
      expect(adapter.requestsTo('/api/v1/auth/refresh'), hasLength(1),
          reason: 'no second refresh inside the one-minute backoff');
    });

    test('ensureFreshToken refreshes only near expiry', () async {
      adapter.on('POST', '/api/v1/auth/refresh', 200,
          tokenPair(access: 'at1.new', refresh: 'refresh-new-0123456789'));
      final ms = now.millisecondsSinceEpoch;

      final fresh = build(expiresAt: ms + const Duration(minutes: 10).inMilliseconds);
      await fresh.prepareForStreaming();
      expect(adapter.requestsTo('/api/v1/auth/refresh'), isEmpty);

      final stale = build(expiresAt: ms + const Duration(minutes: 1).inMilliseconds);
      await stale.prepareForStreaming();
      expect(adapter.requestsTo('/api/v1/auth/refresh'), hasLength(1));
      expect(stale.streamHeaders!['Authorization'], 'Bearer at1.new');
    });
  });

  group('service token rejection', () {
    test('a 403 forbidden signs the device out', () async {
      adapter.on('GET', '/api/v1/home', 403, {'error': {'code': 'forbidden', 'message': 'Unknown service token'}});
      final api = build();
      await expectLater(
          api.getPersonalized('books'),
          throwsA(isA<DioException>()
              .having((e) => e.error, 'error', isA<AuraWebServiceTokenRejected>())));
      expect(expiries, 1);
    });

    test('a non-JSON answer (Access login page) signs the device out', () async {
      adapter.handle(
          'GET',
          '/api/v1/home',
          (_) => ResponseBody.fromString('<html>Sign in</html>', 200, headers: {
                Headers.contentTypeHeader: ['text/html'],
              }));
      final api = build();
      await expectLater(api.getPersonalized('books'), throwsA(isA<DioException>()));
      await Future<void>.delayed(Duration.zero);
      expect(expiries, 1);
    });
  });

  group('catalog mapping', () {
    test('libraries are always books + podcasts', () async {
      final libs = await build().getLibraries();
      expect(libs.map((l) => (l.id, l.isPodcast)), [('books', false), ('podcasts', true)]);
    });

    test('item summary maps onto LibraryItem', () {
      final api = build();
      final item = api.mapItem(bookSummary());
      expect(item.id, 'b1');
      expect(item.libraryId, 'books');
      expect(item.isPodcast, isFalse);
      expect(item.metadata.title, 'Project Hail Mary');
      expect(item.metadata.authorName, 'Andy Weir, Jane Doe');
      expect(item.metadata.authors.first.id, 'p1');
      expect(item.metadata.narratorName, 'Ray Porter');
      expect(item.metadata.narrators.single.id, 'p9');
      expect(item.metadata.series.single.sequence, '1');
      expect(item.metadata.genres, ['Sci-Fi']);
      expect(item.media.duration, 58000);
      expect(item.addedAt, 1700000000000);
      expect(item.playable, isTrue);
      // The versioned cover URL is learned and reused.
      expect(api.coverUrl('b1'), '$_base/api/v1/items/b1/cover?v=abc123');
      expect(api.coverUrl('unknown'), '$_base/api/v1/items/unknown/cover');
    });

    test('unsupported items are not playable', () {
      final item = build().mapItem({...bookSummary(), 'status': 'unsupported'});
      expect(item.playable, isFalse);
      expect(() => build().sessionFromDetail({...bookDetail(), 'status': 'unsupported'}),
          throwsStateError);
    });

    test('detail maps chapters and podcast episodes; feed-only episodes are unavailable', () {
      final api = build();
      final book = api.mapItem(bookDetail());
      expect(book.media.chapters.map((c) => (c.id, c.start, c.title)),
          [(0, 0.0, 'Opening'), (1, 1200.0, 'Two')]);
      expect(book.media.numTracks, 2);
      expect(book.metadata.description, '<p>Alone.</p>');

      final show = api.mapItem(podcastDetail());
      expect(show.isPodcast, isTrue);
      final eps = show.media.episodes;
      expect(eps.map((e) => (e.id, e.audioAvailable, e.status)),
          [('e1', true, 'downloaded'), ('e2', false, 'available')]);
      expect(eps.first.publishedAt, 1790000000000);
      expect(eps.first.libraryItemId, 'pod1');
    });

    test('listItems maps query, sort, order and cursor paging', () async {
      adapter.on('GET', '/api/v1/items', 200, {
        'items': [bookSummary()],
        'total': 61,
        'nextCursor': 'c2',
      });
      final page = await build().listItems(
          'books', const ItemQuery(sort: ItemSort.addedAt, desc: true, narrator: 'Ray Porter', narratorId: 'p9'),
          cursor: 'c1', limit: 48);

      final q = adapter.seen.single.uri.queryParameters;
      expect(q, {
        'library': 'books',
        'sort': 'added',
        'order': 'desc',
        'narrator': 'p9',
        'cursor': 'c1',
        'limit': '48',
      });
      expect(page.items.single.id, 'b1');
      expect(page.total, 61);
      expect(page.nextCursor, 'c2');
    });

    test('filters map to AuraWeb query parameters, one at a time', () {
      Map<String, dynamic> params(ItemQuery q) => AuraWebApi.itemQueryParameters('books', q);
      expect(params(const ItemQuery(authorId: 'p1'))['author'], 'p1');
      expect(params(const ItemQuery(seriesId: 's1'))['series'], 's1');
      expect(params(const ItemQuery(genre: 'Sci-Fi'))['genre'], 'Sci-Fi');
      expect(params(const ItemQuery(status: ListeningStatus.notStarted))['status'], 'not-started');
      expect(params(const ItemQuery(sort: ItemSort.author))['sort'], 'author');
      expect(params(const ItemQuery())['order'], 'asc');
      expect(params(const ItemQuery()).containsKey('cursor'), isFalse);
    });

    test('home maps to ABS shelf ids per library', () async {
      adapter.on('GET', '/api/v1/home', 200, homeJson());
      final api = build();

      final books = await api.getPersonalized('books');
      expect(books.map((s) => (s.id, s.items.length)),
          [('continue-listening', 1), ('continue-series', 0), ('recently-added', 1)]);

      final pods = await api.getPersonalized('podcasts');
      expect(pods.map((s) => s.id), ['continue-listening', 'newest-episodes']);
      // Two new episodes of one show collapse to one card for the show.
      final newest = pods[1].items;
      expect(newest.single.id, 'pod1');
      expect(newest.single.metadata.title, 'The Show');
      expect(api.coverUrl('pod1'), '$_base/api/v1/items/pod1/cover?v=p1');
    });

    test('search keeps narrator ids for filtering', () async {
      adapter.on('GET', '/api/v1/search', 200, {
        'items': [bookSummary()],
        'people': [
          {'id': 'p1', 'name': 'Andy Weir', 'roles': ['author'], 'itemCount': 3},
          {'id': 'p9', 'name': 'Ray Porter', 'roles': ['narrator'], 'itemCount': 5},
        ],
        'series': [
          {'id': 's1', 'name': 'Hail Mary', 'itemCount': 1},
        ],
      });
      final results = await build().search('books', 'hail');

      expect(adapter.seen.single.uri.queryParameters, {'q': 'hail', 'library': 'books'});
      expect(results.items.single.id, 'b1');
      expect(results.authors.single.name, 'Andy Weir');
      expect(results.narrators, ['Ray Porter']);
      expect(results.narratorRefs.single.id, 'p9');
      expect(results.series.single.id, 's1');
    });
  });

  group('playback', () {
    test('a book session is built from item detail tracks', () async {
      adapter.on('GET', '/api/v1/items/b1', 200, bookDetail());
      final session = await build().play('b1', deviceId: 'dev');

      expect(session.id, 'auraweb:b1');
      expect(session.libraryItemId, 'b1');
      expect(session.episodeId, isNull);
      expect(session.displayTitle, 'Project Hail Mary');
      expect(session.displayAuthor, 'Andy Weir, Jane Doe');
      expect(session.currentTime, 1234.5, reason: 'resume at the saved progress');
      expect(session.duration, 58000);
      // Tracks come back out of order; the timeline needs index order.
      expect(session.audioTracks.map((t) => (t.index, t.startOffset, t.contentUrl, t.filename)), [
        (0, 0.0, '/api/v1/tracks/t1/audio', '01.mp3'),
        (1, 30000.0, '/api/v1/tracks/t2/audio', '02.m4b'),
      ]);
      expect(session.chapters, hasLength(2));
    });

    test('an episode session is one track at offset 0', () {
      final session = build().sessionFromDetail(podcastDetail(), episodeId: 'e1');
      expect(session.id, 'auraweb:pod1:e1');
      expect(session.episodeId, 'e1');
      expect(session.mediaType, 'podcast');
      expect(session.displayAuthor, 'The Show');
      expect(session.currentTime, 60);
      expect(session.audioTracks.single.contentUrl, '/api/v1/episodes/e1/audio');
      expect(session.audioTracks.single.startOffset, 0);
    });

    test('an episode not downloaded to the server cannot be played', () {
      expect(() => build().sessionFromDetail(podcastDetail(), episodeId: 'e2'), throwsStateError);
    });

    test('session ids round-trip', () {
      expect(AuraWebApi.parseSessionId('auraweb:b1'), ('b1', null));
      expect(AuraWebApi.parseSessionId('auraweb:pod1:e1'), ('pod1', 'e1'));
    });
  });

  group('progress', () {
    test('writeProgress PUTs the full body to the book or episode path', () async {
      adapter.on('PUT', '/api/v1/progress/b1', 200, progressJson());
      adapter.on('PUT', '/api/v1/progress/pod1/episodes/e1', 200, progressJson());
      final api = build();

      await api.writeProgress(
        itemId: 'b1',
        currentTime: 1300,
        duration: 58000,
        clientUpdatedAt: 1796440000000,
        listenedSeconds: 15,
        reportId: 'report-0001',
        localDate: '2026-12-04',
      );
      expect(adapter.seen.last.data, {
        'position': 1300.0,
        'duration': 58000.0,
        'listenedSeconds': 15.0,
        'localDate': '2026-12-04',
        'reportId': 'report-0001',
        'clientUpdatedAt': 1796440000000,
      });

      await api.writeProgress(
          itemId: 'pod1', episodeId: 'e1', currentTime: 900, duration: 900, isFinished: true, clientUpdatedAt: 1);
      final body = adapter.seen.last.data as Map<String, dynamic>;
      expect(adapter.seen.last.uri.path, '/api/v1/progress/pod1/episodes/e1');
      expect(body['isFinished'], isTrue);
      expect((body['reportId'] as String).length, greaterThanOrEqualTo(8),
          reason: 'a report id is generated when the caller has none');
      expect(body['localDate'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    });

    test('report ids are unique UUIDs', () {
      final ids = {for (var i = 0; i < 200; i++) AuraWebApi.newReportId()};
      expect(ids, hasLength(200));
      expect(ids.first, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    });

    test('Progress maps onto MediaProgress', () {
      final p = AuraWebApi.mapProgress(progressJson(episodeId: 'e1'));
      expect(p.id, 'pod1|e1');
      expect(p.libraryItemId, 'pod1');
      expect(p.episodeId, 'e1');
      expect(p.currentTime, 1234.5);
      expect(p.duration, 58000);
      expect(p.progress, closeTo(0.0213, 0.0001));
      expect(p.lastUpdate, 1796440001000);
      expect(p.isFinished, isFalse);
      expect(AuraWebApi.mapProgress(progressJson()).id, 'pod1|');
    });

    test('polling asks only for changes since the last server time', () async {
      adapter.on('GET', '/api/v1/progress', 200, {
        'progress': [progressJson()],
        'serverTime': 5000,
      });
      final api = build();
      final initial = await api.getAllProgress();
      expect(initial.single.currentTime, 1234.5);

      adapter.scripts.clear();
      adapter.on('GET', '/api/v1/progress', 200, {
        'progress': [progressJson(position: 2000)],
        'serverTime': 6000,
      });
      final updates = <MediaProgress>[];
      final sub = api.progressUpdates.listen(updates.add);
      addTearDown(sub.cancel);

      await api.syncProgressNow();
      expect(adapter.seen.last.uri.queryParameters, {'since': '5000'});
      await Future<void>.delayed(Duration.zero); // broadcast delivery
      expect(updates.single.currentTime, 2000);

      await api.syncProgressNow();
      expect(adapter.seen.last.uri.queryParameters, {'since': '6000'});
    });

    test('no polling while nobody listens, or in the background', () async {
      final api = AuraWebApi(
        baseUrl: _base,
        clientId: 'c',
        clientSecret: 's',
        accessToken: 'a',
        dio: Dio()..httpClientAdapter = adapter,
        pollInterval: const Duration(milliseconds: 20),
      );
      adapter.on('GET', '/api/v1/progress', 200, {'progress': [], 'serverTime': 1});
      await api.getAllProgress();
      adapter.seen.clear();

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(adapter.seen, isEmpty, reason: 'no listener, no polling');

      final sub = api.progressUpdates.listen((_) {});
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(adapter.seen, isNotEmpty, reason: 'polls while listened to');

      api.setForeground(false);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      adapter.seen.clear();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(adapter.seen, isEmpty, reason: 'paused in the background');
      await sub.cancel();
    });
  });

  group('stats', () {
    test('Stats maps onto ListeningStats with the server streak', () {
      final stats = AuraWebApi.mapStats(statsJson());
      expect(stats.todaySeconds, 1800);
      expect(stats.totalTimeSeconds, 360000);
      expect(stats.days, {'2026-12-03': 600.0, '2026-12-04': 1800.0});
      expect(stats.itemsFinished, 7);
      expect(stats.streakDays(DateTime(2026, 12, 4)), 12,
          reason: 'the server streak wins over the 14-day window');
    });
  });

  group('downloads and artwork', () {
    test('downloadTo refreshes a near-expired token first and sends the headers', () async {
      adapter.on('POST', '/api/v1/auth/refresh', 200,
          tokenPair(access: 'at1.new', refresh: 'refresh-new-0123456789'));
      adapter.handle('GET', '/api/v1/tracks/t1/audio',
          (_) => ResponseBody.fromBytes([1, 2, 3], 200, headers: {
                Headers.contentTypeHeader: ['audio/mpeg'],
              }));
      final api = build(expiresAt: now.millisecondsSinceEpoch + 1000);
      final dir = Directory.systemTemp.createTempSync('aura_dl');
      addTearDown(() => dir.deleteSync(recursive: true));

      await api.downloadTo('$_base/api/v1/tracks/t1/audio', '${dir.path}/track_000.mp3');

      final req = adapter.requestsTo('/api/v1/tracks/t1/audio').single;
      expect(req.headers['Authorization'], 'Bearer at1.new');
      expect(req.headers['CF-Access-Client-Id'], 'cid.access');
      expect(File('${dir.path}/track_000.mp3').readAsBytesSync(), [1, 2, 3]);
    });

    test('artwork is cached to a file:// URI for the lock screen and car', () async {
      adapter.handle('GET', '/api/v1/items/b1/cover',
          (_) => ResponseBody.fromBytes([9, 9, 9], 200, headers: {
                Headers.contentTypeHeader: ['image/jpeg'],
              }));
      final api = build()..mapItem(bookSummary());

      final uri = await api.artworkUri('b1', forCar: true);
      expect(uri!.scheme, 'file');
      expect(File.fromUri(uri).readAsBytesSync(), [9, 9, 9]);
      expect(adapter.requestsTo('/api/v1/items/b1/cover').single.headers['Authorization'],
          'Bearer at1.old');

      // Cached: a second ask doesn't refetch.
      await api.artworkUri('b1');
      expect(adapter.requestsTo('/api/v1/items/b1/cover'), hasLength(1));
    });
  });

  group('podcast feed checks', () {
    test('mapItem parses feed metadata and treats null feed as absent', () {
      final withFeed = build().mapItem(podcastDetail(lastError: 'HTTP 500'));
      expect(withFeed.hasFeed, isTrue);
      expect(withFeed.media.feed?.feedUrl, 'https://feeds.example.com/show.xml');
      expect(withFeed.media.feed?.autoDownload, isTrue);
      expect(withFeed.media.feed?.lastCheckedAt, 1796440000000);
      expect(withFeed.media.feed?.lastError, 'HTTP 500');

      final withoutFeed = build().mapItem(podcastDetail(withFeed: false));
      expect(withoutFeed.hasFeed, isFalse);
      expect(withoutFeed.media.feed, isNull);
    });

    test('canCheckPodcastFeed reads podcast.subscribe from GET /me', () async {
      adapter.on('GET', '/api/v1/me', 200, {
        'user': {'id': 'u1', 'email': 'a@b.c', 'name': null, 'role': 'power_user', 'timezone': null},
        'permissions': ['listen', 'podcast.subscribe'],
        'via': 'device',
        'deviceId': 'dev1',
      });
      expect(await build().canCheckPodcastFeed(), isTrue);

      adapter.scripts.clear();
      adapter.on('GET', '/api/v1/me', 200, {
        'user': {'id': 'u1', 'email': 'a@b.c', 'name': null, 'role': 'listener', 'timezone': null},
        'permissions': ['listen'],
        'via': 'device',
        'deviceId': 'dev1',
      });
      expect(await build().canCheckPodcastFeed(), isFalse);
    });

    test('checkPodcastFeed POSTs to /podcasts/:id/check with auth headers', () async {
      adapter.on('POST', '/api/v1/podcasts/pod1/check', 200, {
        'newEpisodes': 3,
        'queuedDownloads': 2,
      });
      final result = await build().checkPodcastFeed('pod1');
      expect(result.newEpisodes, 3);
      expect(result.queuedDownloads, 2);
      expect(result.summary, '3 new episodes, downloading 2');

      final req = adapter.seen.single;
      expect(req.headers['CF-Access-Client-Id'], 'cid.access');
      expect(req.headers['CF-Access-Client-Secret'], 'csecret');
      expect(req.headers['Authorization'], 'Bearer at1.old');
    });

    test('checkPodcastFeed refreshes once and retries on 401', () async {
      adapter.handle('POST', '/api/v1/podcasts/pod1/check', (o) {
        return o.headers['Authorization'] == 'Bearer at1.new'
            ? FakeAdapter.json({'newEpisodes': 1, 'queuedDownloads': 0})
            : FakeAdapter.json({'error': {'code': 'unauthorized', 'message': 'expired'}}, 401);
      });
      adapter.on('POST', '/api/v1/auth/refresh', 200,
          tokenPair(access: 'at1.new', refresh: 'refresh-new-0123456789'));

      final result = await build().checkPodcastFeed('pod1');
      expect(result.newEpisodes, 1);
      expect(result.queuedDownloads, 0);
      expect(adapter.requestsTo('/api/v1/auth/refresh'), hasLength(1));
    });

    test('role-denied 403 does not sign out the device', () async {
      adapter.on('POST', '/api/v1/podcasts/pod1/check', 403, {
        'error': {'code': 'forbidden', 'message': "You don't have permission to do that"}
      });
      await expectLater(
        build().checkPodcastFeed('pod1'),
        throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 403)),
      );
      expect(expiries, 0);
    });

    test('service-token 403 and HTML 403 still sign out the device', () async {
      adapter.on('POST', '/api/v1/podcasts/pod1/check', 403, {
        'error': {'code': 'forbidden', 'message': 'Unknown service token'}
      });
      await expectLater(
        build().checkPodcastFeed('pod1'),
        throwsA(isA<DioException>()
            .having((e) => e.error, 'error', isA<AuraWebServiceTokenRejected>())),
      );
      expect(expiries, 1);

      adapter.scripts.clear();
      expiries = 0;
      adapter.handle(
        'POST',
        '/api/v1/podcasts/pod1/check',
        (_) => ResponseBody.fromString('<html>Forbidden</html>', 403, headers: {
          Headers.contentTypeHeader: ['text/html'],
        }),
      );
      await expectLater(
        build().checkPodcastFeed('pod1'),
        throwsA(isA<DioException>()
            .having((e) => e.error, 'error', isA<AuraWebServiceTokenRejected>())),
      );
      expect(expiries, 1);
    });

    test('502 preserves the server error message', () async {
      adapter.on('POST', '/api/v1/podcasts/pod1/check', 502, {
        'error': {'code': 'unavailable', 'message': 'Feed returned HTTP 500'}
      });
      await expectLater(
        build().checkPodcastFeed('pod1'),
        throwsA(isA<DioException>().having(
          (e) => (e.response?.data as Map)['error']['message'],
          'message',
          'Feed returned HTTP 500',
        )),
      );
      expect(expiries, 0);
    });
  });

  test('AuraWebApi reports itself as a sessionless AuraWeb backend', () {
    final AuraBackend api = build();
    expect(api.kind, BackendKind.auraweb);
    expect(api.hasServerSessions, isFalse);
  });
}
