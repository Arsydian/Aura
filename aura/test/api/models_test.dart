// Parsing tests for the ABS API models, covering the shape differences
// between minified (list) and expanded (detail) payloads.
import 'package:aura/api/aura_backend.dart';
import 'package:aura/api/models/library_item.dart';
import 'package:aura/api/models/listening_stats.dart';
import 'package:aura/api/models/media_progress.dart';
import 'package:aura/api/models/user.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MediaMetadata', () {
    test('minified shape: flat name strings', () {
      final meta = MediaMetadata.fromJson(const {
        'title': 'Dune',
        'authorName': 'Frank Herbert',
        'narratorName': 'Scott Brick',
        'seriesName': 'Dune #1',
        'genres': ['Sci-Fi'],
      });
      expect(meta.authorName, 'Frank Herbert');
      expect(meta.narratorName, 'Scott Brick');
      expect(meta.seriesName, 'Dune #1');
    });

    test('expanded shape: structured lists are joined', () {
      final meta = MediaMetadata.fromJson(const {
        'title': 'Dune',
        'authors': [
          {'id': 'a1', 'name': 'Frank Herbert'},
          {'id': 'a2', 'name': 'Someone Else'},
        ],
        'narrators': ['Scott Brick'],
      });
      expect(meta.authorName, 'Frank Herbert, Someone Else');
      expect(meta.narratorName, 'Scott Brick');
      // Structured refs are kept so the UI can link to author-filtered views.
      expect(meta.authors.map((a) => (a.id, a.name)),
          [('a1', 'Frank Herbert'), ('a2', 'Someone Else')]);
    });

    test('expanded shape: structured series refs keep id and sequence', () {
      final meta = MediaMetadata.fromJson(const {
        'title': 'Snow Crash',
        'series': [
          {'id': 'ser1', 'name': 'The Metaverse Saga', 'sequence': '1'},
          {'name': 'No Id — dropped'},
        ],
      });
      expect(meta.series.map((s) => (s.id, s.name, s.sequence)),
          [('ser1', 'The Metaverse Saga', '1')]);
      // Display string still joins every named series.
      expect(meta.seriesName, 'The Metaverse Saga, No Id — dropped');
    });

    test('series as a single MAP (series-filtered minified items) parses', () {
      // Real ABS returns metadata.series as one object — not a list — in the
      // minified items of a series-filtered listing. This crashed the parser
      // and made series browsing show "Nothing matches this filter".
      final meta = MediaMetadata.fromJson(const {
        'title': 'Snow Crash',
        'series': {'id': 'ser1', 'name': 'The Metaverse Saga', 'sequence': '1'},
      });
      expect(meta.series.single.id, 'ser1');
      expect(meta.series.single.sequence, '1');
      expect(meta.seriesName, 'The Metaverse Saga');
    });

    test('authors without ids or names are dropped from structured refs', () {
      final meta = MediaMetadata.fromJson(const {
        'title': 'X',
        'authors': [
          {'id': 'a1', 'name': 'Kept'},
          {'name': 'No Id'},
          {'id': 'a3'},
        ],
      });
      expect(meta.authors.map((a) => a.name), ['Kept']);
      // Display string still includes every named author.
      expect(meta.authorName, 'Kept, No Id');
    });

    test('podcast shape: plain author string', () {
      final meta = MediaMetadata.fromJson(const {
        'title': 'Deep Signal',
        'author': 'Radio Antarktis',
      });
      expect(meta.authorName, 'Radio Antarktis');
    });

    test('missing fields fall back to safe defaults', () {
      final meta = MediaMetadata.fromJson(const {});
      expect(meta.title, 'Untitled');
      expect(meta.authorName, '');
      expect(meta.genres, isEmpty);
    });
  });

  group('PersonalizedShelf', () {
    test('book shelves parse their items', () {
      final shelf = PersonalizedShelf.fromJson({
        'id': 'continue-listening',
        'label': 'Continue Listening',
        'type': 'book',
        'entities': [
          {
            'id': 'bk1',
            'libraryId': 'lib1',
            'mediaType': 'book',
            'media': {
              'metadata': {'title': 'A Book'},
              'duration': 3600,
            },
          },
        ],
      });
      expect(shelf, isNotNull);
      expect(shelf!.items.single.metadata.title, 'A Book');
      expect(shelf.items.single.duration, const Duration(hours: 1));
    });

    test('non-item shelf types (series/authors) are skipped', () {
      expect(
        PersonalizedShelf.fromJson(const {'id': 's', 'label': 'Series', 'type': 'series', 'entities': []}),
        isNull,
      );
    });
  });

  group('AbsUser / tokens', () {
    test('prefers accessToken, falls back to legacy token', () {
      final modern = AbsUser.fromJson(const {'id': 'u1', 'accessToken': 'new', 'token': 'old'});
      expect(modern.bearerToken, 'new');
      final legacy = AbsUser.fromJson(const {'id': 'u1', 'token': 'old'});
      expect(legacy.bearerToken, 'old');
    });
  });

  group('MediaProgress', () {
    test('parses and exposes a position Duration', () {
      final p = MediaProgress.fromJson(const {
        'id': 'p1',
        'libraryItemId': 'bk1',
        'currentTime': 51.5,
        'progress': 0.42,
        'duration': 120.0,
        'lastUpdate': 1750000000000,
      });
      expect(p.position, const Duration(milliseconds: 51500));
      expect(p.isFinished, isFalse);
    });
  });

  group('ListeningStats streak', () {
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    test('counts consecutive days ending today', () {
      final now = DateTime(2026, 6, 9, 12);
      final stats = ListeningStats(days: {
        key(DateTime(2026, 6, 9)): 600,
        key(DateTime(2026, 6, 8)): 600,
        key(DateTime(2026, 6, 7)): 600,
        // gap on the 6th
        key(DateTime(2026, 6, 5)): 600,
      });
      expect(stats.streakDays(now), 3);
    });

    test('a quiet today does not break the streak', () {
      final now = DateTime(2026, 6, 9, 8);
      final stats = ListeningStats(days: {
        key(DateTime(2026, 6, 8)): 600,
        key(DateTime(2026, 6, 7)): 600,
      });
      expect(stats.streakDays(now), 2);
    });

    test('no listening at all yields zero', () {
      expect(const ListeningStats().streakDays(DateTime(2026, 6, 9)), 0);
    });
  });

  group('podcast feed metadata', () {
    test('parses feedUrl, feedURL, autoDownloadEpisodes, and lastEpisodeCheck', () {
      final lower = Media.fromJson(const {
        'metadata': {'title': 'Show A', 'feedUrl': '  https://example.com/a.xml  '},
        'autoDownloadEpisodes': true,
        'lastEpisodeCheck': 1750000000000,
      });
      expect(lower.feed?.feedUrl, 'https://example.com/a.xml');
      expect(lower.feed?.autoDownload, isTrue);
      expect(lower.feed?.lastCheckedAt, 1750000000000);

      final upper = Media.fromJson(const {
        'metadata': {'title': 'Show B', 'feedURL': 'https://example.com/b.xml'},
        'autoDownloadEpisodes': false,
        'lastEpisodeCheck': 0,
      });
      expect(upper.feed?.feedUrl, 'https://example.com/b.xml');
      expect(upper.feed?.autoDownload, isFalse);
      expect(upper.feed?.lastCheckedAt, isNull);

      final blank = Media.fromJson(const {
        'metadata': {'title': 'Show C', 'feedUrl': '   '},
      });
      expect(blank.feed, isNull);
    });

    test('PodcastEpisode.isServerFetching is true only for queued/downloading unavailable episodes', () {
      expect(
        const PodcastEpisode(id: '1', libraryItemId: 'p', title: 'q', audioAvailable: false, status: 'queued')
            .isServerFetching,
        isTrue,
      );
      expect(
        const PodcastEpisode(id: '2', libraryItemId: 'p', title: 'd', audioAvailable: false, status: 'downloading')
            .isServerFetching,
        isTrue,
      );
      expect(
        const PodcastEpisode(id: '3', libraryItemId: 'p', title: 'a', audioAvailable: false, status: 'available')
            .isServerFetching,
        isFalse,
      );
      expect(
        const PodcastEpisode(id: '4', libraryItemId: 'p', title: 'f', audioAvailable: false, status: 'failed')
            .isServerFetching,
        isFalse,
      );
      expect(
        const PodcastEpisode(id: '5', libraryItemId: 'p', title: 'ok', audioAvailable: true, status: 'queued')
            .isServerFetching,
        isFalse,
      );
    });

    test('PodcastCheckResult.summary formats singular, plural, and download counts', () {
      expect(const PodcastCheckResult(newEpisodes: 0, queuedDownloads: 0).summary, 'No new episodes');
      expect(const PodcastCheckResult(newEpisodes: 1, queuedDownloads: 0).summary, '1 new episode');
      expect(
        const PodcastCheckResult(newEpisodes: 1, queuedDownloads: 1).summary,
        '1 new episode, downloading 1',
      );
      expect(
        const PodcastCheckResult(newEpisodes: 3, queuedDownloads: 2).summary,
        '3 new episodes, downloading 2',
      );
    });
  });
}
