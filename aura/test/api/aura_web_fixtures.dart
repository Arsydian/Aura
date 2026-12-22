// JSON fixtures for the AuraWeb client tests. Shapes follow AuraWeb's
// shared/schemas.ts and were checked against a local AuraWeb dev server
// (ItemSummary/ItemDetail, EpisodeWithShow, Progress, Stats, token pairs).
// Values are made up.

Map<String, dynamic> tokenPair({required String access, required String refresh}) => {
      'accessToken': access,
      'refreshToken': refresh,
      'expiresIn': 900,
      'deviceId': 'dev1',
      'user': {
        'id': 'u1',
        'email': 'sam@example.com',
        'name': 'Sam',
        'role': 'listener',
        'timezone': 'America/New_York',
      },
    };

Map<String, dynamic> bookSummary() => {
      'id': 'b1',
      'libraryId': 'books',
      'mediaType': 'book',
      'title': 'Project Hail Mary',
      'subtitle': null,
      'authors': [
        {'id': 'p1', 'name': 'Andy Weir'},
        {'id': 'p2', 'name': 'Jane Doe'},
      ],
      'narrators': [
        {'id': 'p9', 'name': 'Ray Porter'},
      ],
      'series': [
        {'id': 's1', 'name': 'Hail Mary', 'sequence': '1'},
      ],
      'genres': ['Sci-Fi'],
      'duration': 58000,
      'coverUrl': '/api/v1/items/b1/cover?v=abc123',
      'addedAt': 1700000000000,
      'status': 'ready',
      'progress': null,
    };

Map<String, dynamic> progressJson({String? episodeId, double position = 1234.5}) => {
      'itemId': 'pod1',
      'episodeId': episodeId,
      'position': position,
      'duration': 58000,
      'progress': 1234.5 / 58000,
      'isFinished': false,
      'startedAt': 1796000000000,
      'finishedAt': null,
      'clientUpdatedAt': 1796440000500,
      'updatedAt': 1796440001000,
    };

Map<String, dynamic> bookDetail() => {
      ...bookSummary(),
      'progress': {
        ...progressJson(),
        'itemId': 'b1',
      },
      'description': '<p>Alone.</p>',
      'translators': [],
      'publisher': null,
      'publishedYear': '2021',
      'publishedDate': null,
      'language': 'English',
      'isbn': null,
      'asin': null,
      'explicit': false,
      'abridged': false,
      'tags': [],
      'size': 1000,
      'updatedAt': 1796000000000,
      'lockedFields': [],
      'statusDetail': null,
      'folder': 'audiobooks/Andy Weir/Project Hail Mary/',
      // Deliberately out of order: the client sorts by index.
      'tracks': [
        {
          'id': 't2',
          'index': 1,
          'title': 'Part 2',
          'filename': '02.m4b',
          'duration': 28000,
          'startOffset': 30000,
          'mime': 'audio/mp4',
          'size': 500,
          'url': '/api/v1/tracks/t2/audio',
        },
        {
          'id': 't1',
          'index': 0,
          'title': 'Part 1',
          'filename': '01.mp3',
          'duration': 30000,
          'startOffset': 0,
          'mime': 'audio/mpeg',
          'size': 500,
          'url': '/api/v1/tracks/t1/audio',
        },
      ],
      'chapters': [
        {'index': 0, 'start': 0, 'end': 1200, 'title': 'Opening'},
        {'index': 1, 'start': 1200, 'end': 58000, 'title': 'Two'},
      ],
      'listenedSeconds': 3600,
    };

Map<String, dynamic> _episode(String id, {required String? audioUrl, required String status, Object? progress}) => {
      'id': id,
      'itemId': 'pod1',
      'title': 'Episode $id',
      'description': null,
      'pubDate': id == 'e1' ? 1790000000000 : 1789000000000,
      'season': null,
      'episode': null,
      'duration': 900,
      'status': status,
      'error': null,
      'audioUrl': audioUrl,
      'mime': 'audio/mpeg',
      'size': 1000,
      'chapters': [],
      'progress': progress,
    };

Map<String, dynamic> podcastDetail({
  bool withFeed = true,
  int? lastCheckedAt = 1796440000000,
  String? lastError,
}) =>
    {
      'id': 'pod1',
      'libraryId': 'podcasts',
      'mediaType': 'podcast',
      'title': 'The Show',
      'subtitle': null,
      'authors': [],
      'narrators': [],
      'series': [],
      'genres': [],
      'duration': 1800,
      'coverUrl': '/api/v1/items/pod1/cover?v=p1',
      'addedAt': 1700000000000,
      'status': 'ready',
      'progress': null,
      'episodeCount': 2,
      'latestEpisodeAt': 1790000000000,
      'description': null,
      'tracks': [],
      'chapters': [],
      'listenedSeconds': 0,
      'feed': withFeed
          ? {
              'feedUrl': 'https://feeds.example.com/show.xml',
              'autoDownload': true,
              'keepLatest': 5,
              'lastCheckedAt': lastCheckedAt,
              'lastError': lastError,
            }
          : null,
      'episodes': [
        _episode('e1',
            audioUrl: '/api/v1/episodes/e1/audio',
            status: 'downloaded',
            progress: {...progressJson(episodeId: 'e1', position: 60)}),
        // Known from the feed but not downloaded to the server yet.
        _episode('e2', audioUrl: null, status: 'available'),
      ],
    };

Map<String, dynamic> homeJson() {
  Map<String, dynamic> withShow(Map<String, dynamic> ep) => {
        ...ep,
        'showTitle': 'The Show',
        'coverUrl': '/api/v1/items/pod1/cover?v=p1',
      };
  return {
    'continueListening': [
      {...bookSummary(), 'progress': progressJson()},
    ],
    'continueSeries': [],
    'recentlyAdded': [
      {...bookSummary(), 'id': 'b2', 'coverUrl': null},
    ],
    'newEpisodes': [
      withShow(_episode('e1', audioUrl: '/api/v1/episodes/e1/audio', status: 'downloaded')),
      withShow(_episode('e3', audioUrl: '/api/v1/episodes/e3/audio', status: 'downloaded')),
    ],
    'continueEpisodes': [],
  };
}

Map<String, dynamic> statsJson() => {
      'todaySeconds': 1800,
      'weekSeconds': 2400,
      'allTimeSeconds': 360000,
      'currentStreakDays': 12,
      'longestStreakDays': 20,
      'days': [
        {'date': '2026-12-03', 'seconds': 600},
        {'date': '2026-12-04', 'seconds': 1800},
      ],
      'booksFinished': 5,
      'episodesFinished': 2,
      'topItems': [],
      'topAuthors': [],
      'timezone': 'America/New_York',
    };
