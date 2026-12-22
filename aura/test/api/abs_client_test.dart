// Behavioral tests for AbsApi: auth headers, the refresh-on-401 retry, and
// response parsing — run against a canned HttpClientAdapter (no network).
import 'dart:convert';
import 'dart:typed_data';

import 'package:aura/api/abs_client.dart';
import 'package:aura/api/models/playback_session.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// A scriptable dio adapter: maps "METHOD path" to a queue of responses and
/// records every request it sees.
class FakeAdapter implements HttpClientAdapter {
  final Map<String, List<ResponseBody>> scripts = {};
  final List<RequestOptions> seen = [];

  void on(String method, String path, int status, Object body) {
    scripts.putIfAbsent('$method $path', () => []).add(
          ResponseBody.fromString(jsonEncode(body), status,
              headers: {Headers.contentTypeHeader: ['application/json']}),
        );
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    seen.add(options);
    final queue = scripts['${options.method} ${options.path}'];
    if (queue == null || queue.isEmpty) {
      return ResponseBody.fromString('{"error":"unscripted"}', 404,
          headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return queue.removeAt(0);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late FakeAdapter adapter;

  AbsApi buildApi({String? access, String? refresh, TokensRefreshed? onRefresh}) {
    final dio = Dio();
    adapter = FakeAdapter();
    dio.httpClientAdapter = adapter;
    return AbsApi(
      baseUrl: 'http://abs.test',
      accessToken: access,
      refreshToken: refresh,
      onTokensRefreshed: onRefresh,
      dio: dio,
    );
  }

  group('login', () {
    test('sends x-return-tokens and captures the token pair', () async {
      final api = buildApi();
      adapter.on('POST', '/login', 200, {
        'user': {'id': 'u1', 'username': 'kay', 'accessToken': 'at', 'refreshToken': 'rt'},
        'userDefaultLibraryId': 'lib1',
      });

      final result = await api.login('kay', 'pw');

      expect(adapter.seen.single.headers['x-return-tokens'], 'true');
      expect(result.user.username, 'kay');
      expect(result.defaultLibraryId, 'lib1');
      expect(api.accessToken, 'at');
    });
  });

  group('auth header + refresh-on-401', () {
    test('requests carry the bearer token', () async {
      final api = buildApi(access: 'token-1');
      adapter.on('GET', '/api/libraries', 200, {'libraries': []});

      await api.getLibraries();

      expect(adapter.seen.single.headers['Authorization'], 'Bearer token-1');
    });

    test('a 401 triggers /auth/refresh and a single retry', () async {
      String? savedAccess;
      final api = buildApi(
        access: 'expired',
        refresh: 'refresh-1',
        onRefresh: (a, r) async => savedAccess = a,
      );
      adapter.on('GET', '/api/libraries', 401, {'error': 'expired'});
      adapter.on('POST', '/auth/refresh', 200, {
        'user': {'id': 'u1', 'accessToken': 'fresh', 'refreshToken': 'refresh-2'},
      });
      adapter.on('GET', '/api/libraries', 200, {
        'libraries': [
          {'id': 'lib1', 'name': 'Books', 'mediaType': 'book'},
        ],
      });

      final libs = await api.getLibraries();

      expect(libs.single.name, 'Books');
      expect(savedAccess, 'fresh'); // new pair was persisted
      // refresh call passed the refresh token header, not the stale bearer
      final refreshReq = adapter.seen.firstWhere((r) => r.path == '/auth/refresh');
      expect(refreshReq.headers['x-refresh-token'], 'refresh-1');
      // the retried request used the fresh token
      expect(adapter.seen.last.headers['Authorization'], 'Bearer fresh');
    });

    test('failed refresh surfaces the original 401', () async {
      final api = buildApi(access: 'expired', refresh: 'dead');
      adapter.on('GET', '/api/libraries', 401, {'error': 'expired'});
      adapter.on('POST', '/auth/refresh', 401, {'error': 'nope'});

      expect(api.getLibraries(), throwsA(isA<DioException>()));
    });
  });

  group('search parsing', () {
    test('unwraps libraryItem entries across books and podcasts', () async {
      final api = buildApi(access: 't');
      adapter.on('GET', '/api/libraries/lib1/search', 200, {
        'book': [
          {
            'libraryItem': {
              'id': 'bk1',
              'mediaType': 'book',
              'media': {'metadata': {'title': 'Hit'}},
            },
          },
        ],
        'podcast': [],
        'series': [{'irrelevant': true}],
      });

      final results = await api.search('lib1', 'hit');
      expect(results.items.single.id, 'bk1');
      expect(results.authors, isEmpty);
      expect(results.narrators, isEmpty);
    });

    test('surfaces author and narrator name matches from their sections', () async {
      final api = buildApi(access: 't');
      adapter.on('GET', '/api/libraries/lib1/search', 200, {
        'book': [],
        'podcast': [],
        'authors': [
          {'id': 'aut1', 'name': 'Neal Stephenson', 'imagePath': null},
          {'name': 'No Id - dropped'},
        ],
        'narrators': [
          {'name': 'Scott Brick', 'numBooks': 3},
        ],
      });

      final results = await api.search('lib1', 'brick');
      expect(results.items, isEmpty);
      expect(results.isEmpty, isFalse);
      expect(results.authors.single.id, 'aut1');
      expect(results.authors.single.name, 'Neal Stephenson');
      expect(results.narrators.single, 'Scott Brick');
    });

    test('unwraps series matches from their wrapper entries', () async {
      final api = buildApi(access: 't');
      adapter.on('GET', '/api/libraries/lib1/search', 200, {
        'book': [],
        'podcast': [],
        'series': [
          {
            'series': {'id': 'ser1', 'name': 'The Metaverse Saga'},
            'books': [{'ignored': true}],
          },
          {'malformed': true},
        ],
      });

      final results = await api.search('lib1', 'metaverse');
      expect(results.isEmpty, isFalse);
      expect(results.series.single.id, 'ser1');
      expect(results.series.single.name, 'The Metaverse Saga');
    });
  });

  group('library items + facets', () {
    test('getGenres reads, filters, and sorts the filterdata genres', () async {
      final api = buildApi(access: 't');
      adapter.on('GET', '/api/libraries/lib1/filterdata', 200, {
        'genres': ['Sci-Fi', 'Classic', '', 'Horror'],
      });

      final genres = await api.getGenres('lib1');

      expect(genres, ['Classic', 'Horror', 'Sci-Fi']); // empty dropped, sorted
    });

    test('getLibraryItems forwards sort, desc, and filter query params', () async {
      final api = buildApi(access: 't');
      adapter.on('GET', '/api/libraries/lib1/items', 200, {
        'results': [
          {'id': 'bk1', 'mediaType': 'book', 'media': {'metadata': {'title': 'A'}}},
        ],
        'total': 7,
      });

      final (items, total) = await api.getLibraryItems(
        'lib1',
        page: 2,
        sort: 'media.metadata.authorName',
        desc: true,
        filter: 'progress.aW4tcHJvZ3Jlc3M=',
      );

      expect(items.single.id, 'bk1');
      expect(total, 7);
      final q = adapter.seen.single.queryParameters;
      expect(q['sort'], 'media.metadata.authorName');
      expect(q['desc'], 1);
      expect(q['page'], 2);
      expect(q['filter'], 'progress.aW4tcHJvZ3Jlc3M=');
    });
  });

  group('trackUrl', () {
    test('appends the token query param to relative content urls', () {
      final api = buildApi(access: 'tok');
      const track = AudioTrack(index: 0, startOffset: 0, duration: 10, contentUrl: '/hls/s1/out.m3u8');
      expect(api.trackUrl(track), 'http://abs.test/hls/s1/out.m3u8?token=tok');
    });

    test('uses & when the url already has a query', () {
      final api = buildApi(access: 'tok');
      const track =
          AudioTrack(index: 0, startOffset: 0, duration: 10, contentUrl: '/file?x=1');
      expect(api.trackUrl(track), 'http://abs.test/file?x=1&token=tok');
    });
  });

  group('podcast feed checks', () {
    test('canCheckPodcastFeed allows only admin and root users', () async {
      for (final (type, allowed) in [
        ('admin', true),
        ('root', true),
        ('user', false),
        ('guest', false),
      ]) {
        final api = buildApi(access: 'tok');
        adapter.on('GET', '/api/me', 200, {'id': 'u1', 'username': 'u', 'type': type});
        expect(await api.canCheckPodcastFeed(), allowed, reason: 'type=$type');
      }
    });

    test('checkPodcastFeed calls GET /api/podcasts/:id/checknew and maps episodes', () async {
      final api = buildApi(access: 'tok');
      adapter.on('GET', '/api/podcasts/pod1/checknew', 200, {'episodes': []});
      final empty = await api.checkPodcastFeed('pod1');
      expect(empty.newEpisodes, 0);
      expect(empty.queuedDownloads, 0);
      expect(empty.summary, 'No new episodes');

      adapter.on('GET', '/api/podcasts/pod1/checknew', 200, {
        'episodes': [
          {'title': 'Ep 1'},
          {'title': 'Ep 2'},
        ],
      });
      final found = await api.checkPodcastFeed('pod1');
      expect(found.newEpisodes, 2);
      expect(found.queuedDownloads, 2);
      expect(found.summary, '2 new episodes, downloading 2');
    });
  });
}
