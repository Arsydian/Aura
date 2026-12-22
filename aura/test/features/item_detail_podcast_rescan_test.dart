// Widget tests for manual podcast re-scan ("Check for new episodes") on
// ItemDetailScreen: permission/feed visibility gating, in-flight button state
// and duplicate-tap suppression, post-check refresh and shelf invalidation,
// error reporting (including role-403 revocation), background download polling,
// and tablet-landscape layout parity.
import 'dart:async';
import 'dart:io';

import 'package:aura/api/aura_backend.dart';
import 'package:aura/api/models/library_item.dart';
import 'package:aura/api/models/media_progress.dart';
import 'package:aura/core/theme/aura_theme.dart';
import 'package:aura/data/download_repository.dart';
import 'package:aura/data/providers.dart';
import 'package:aura/features/downloads/download_providers.dart';
import 'package:aura/features/item_detail/item_detail_screen.dart';
import 'package:aura/features/library/library_providers.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeBackend extends Fake implements AuraBackend {
  _FakeBackend({
    required this.item,
    this.canCheck = true,
  });

  LibraryItem item;
  bool canCheck;
  int canCheckCalls = 0;
  int getItemCalls = 0;
  int checkCalls = 0;
  int personalizedCalls = 0;
  Future<PodcastCheckResult> Function(String itemId)? onCheck;
  final _progressController = StreamController<MediaProgress>.broadcast();

  void dispose() {
    unawaited(_progressController.close());
  }

  @override
  BackendKind get kind => BackendKind.auraweb;

  @override
  String coverUrl(String itemId) => '';

  @override
  Map<String, String> get coverHeaders => const {};

  @override
  Future<List<MediaProgress>> getAllProgress() async => const [];

  @override
  Stream<MediaProgress> get progressUpdates => _progressController.stream;

  @override
  Future<void> syncProgressNow() async {}

  @override
  Future<List<PersonalizedShelf>> getPersonalized(String libraryId) async {
    personalizedCalls++;
    return const [];
  }

  @override
  Future<LibraryItem> getItem(String itemId) async {
    getItemCalls++;
    return item;
  }

  @override
  Future<bool> canCheckPodcastFeed() async {
    canCheckCalls++;
    return canCheck;
  }

  @override
  Future<PodcastCheckResult> checkPodcastFeed(String itemId) async {
    checkCalls++;
    if (onCheck != null) return onCheck!(itemId);
    return const PodcastCheckResult(newEpisodes: 0, queuedDownloads: 0);
  }
}

LibraryItem _podcast({
  bool withFeed = true,
  String? lastError,
  int? lastCheckedAt,
  List<PodcastEpisode>? episodes,
}) =>
    LibraryItem(
      id: 'pod1',
      libraryId: 'podcasts',
      mediaType: 'podcast',
      media: Media(
        metadata: const MediaMetadata(title: 'The Show'),
        feed: withFeed
            ? PodcastFeedInfo(
                feedUrl: 'https://feeds.example.com/show.xml',
                autoDownload: true,
                lastCheckedAt: lastCheckedAt,
                lastError: lastError,
              )
            : null,
        episodes: episodes ??
            const [
              PodcastEpisode(
                id: 'e1',
                libraryItemId: 'pod1',
                title: 'Episode One',
                publishedAt: 1790000000000,
                duration: 900,
                audioAvailable: true,
                status: 'downloaded',
              ),
            ],
      ),
    );

LibraryItem _book() => const LibraryItem(
      id: 'bk1',
      libraryId: 'books',
      mediaType: 'book',
      media: Media(
        metadata: MediaMetadata(title: 'Dune', authorName: 'Frank Herbert'),
        duration: 36000,
      ),
    );

DioException _dioResponse(String path, int status, Object data) {
  final req = RequestOptions(path: path);
  return DioException(
    requestOptions: req,
    type: DioExceptionType.badResponse,
    response: Response<Object>(
      requestOptions: req,
      statusCode: status,
      data: data,
    ),
  );
}

Future<ProviderContainer> _pumpDetail(
  WidgetTester tester,
  _FakeBackend backend, {
  Duration pollInterval = const Duration(milliseconds: 50),
}) async {
  final downloadsDir = Directory.systemTemp.createTempSync('aura_detail_test_');
  addTearDown(() => downloadsDir.deleteSync(recursive: true));
  final container = ProviderContainer(
    overrides: [
      absApiProvider.overrideWithValue(backend),
      downloadRepositoryProvider.overrideWithValue(DownloadRepository(downloadsDir)),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(backend.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildAuraTheme(),
        home: ItemDetailScreen(
          itemId: backend.item.id,
          pollInterval: pollInterval,
        ),
      ),
    ),
  );
  // Allow async itemDetailProvider and canCheckPodcastFeedProvider to resolve.
  await tester.pump();
  await tester.pump();
  return container;
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('visibility gating', () {
    testWidgets('shows button for podcast with feed when permitted', (tester) async {
      final backend = _FakeBackend(item: _podcast(), canCheck: true);
      await _pumpDetail(tester, backend);

      expect(find.byKey(const ValueKey('check-feed-pod1')), findsOneWidget);
      expect(find.text('Check for new episodes'), findsOneWidget);
      expect(backend.canCheckCalls, 1);
    });

    testWidgets('hides button when canCheckPodcastFeed is false', (tester) async {
      final backend = _FakeBackend(item: _podcast(), canCheck: false);
      await _pumpDetail(tester, backend);

      expect(find.byKey(const ValueKey('check-feed-pod1')), findsNothing);
      expect(find.text('Check for new episodes'), findsNothing);
      expect(backend.canCheckCalls, 1);
    });

    testWidgets('hides button when podcast has no feed', (tester) async {
      final backend = _FakeBackend(item: _podcast(withFeed: false), canCheck: true);
      await _pumpDetail(tester, backend);

      expect(find.byKey(const ValueKey('check-feed-pod1')), findsNothing);
      expect(backend.canCheckCalls, 0);
    });

    testWidgets('hides button for books and does not check feed permission', (tester) async {
      final backend = _FakeBackend(item: _book(), canCheck: true);
      await _pumpDetail(tester, backend);

      expect(find.text('Dune'), findsOneWidget);
      expect(find.text('Check for new episodes'), findsNothing);
      expect(backend.canCheckCalls, 0);
    });
  });

  group('manual rescan flow', () {
    testWidgets('shows Checking…, ignores duplicate taps, refreshes item and shelves, and shows SnackBar',
        (tester) async {
      final backend = _FakeBackend(item: _podcast(), canCheck: true);
      final completer = Completer<PodcastCheckResult>();
      backend.onCheck = (_) async {
        backend.item = _podcast(
          lastCheckedAt: DateTime.now().millisecondsSinceEpoch,
          episodes: const [
            PodcastEpisode(
              id: 'e1',
              libraryItemId: 'pod1',
              title: 'Episode One',
              publishedAt: 1790000000000,
              duration: 900,
              audioAvailable: true,
              status: 'downloaded',
            ),
            PodcastEpisode(
              id: 'e2',
              libraryItemId: 'pod1',
              title: 'Episode Two',
              publishedAt: 1791000000000,
              duration: 1200,
              audioAvailable: false,
              status: 'available',
            ),
          ],
        );
        return completer.future;
      };

      final container = await _pumpDetail(tester, backend);
      // Warm personalizedShelvesProvider so invalidation triggers a refetch.
      container.listen(personalizedShelvesProvider('podcasts'), (_, _) {});
      await container.read(personalizedShelvesProvider('podcasts').future);
      expect(backend.personalizedCalls, 1);

      final buttonFinder = find.byKey(const ValueKey('check-feed-pod1'));
      await tester.tap(find.text('Check for new episodes'));
      await tester.pump();

      expect(find.text('Checking…'), findsOneWidget);
      // Second tap while in flight must be ignored.
      await tester.tap(find.text('Checking…'));
      await tester.pump();
      expect(backend.checkCalls, 1);

      completer.complete(const PodcastCheckResult(newEpisodes: 1, queuedDownloads: 1));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.text('Check for new episodes'), findsOneWidget);
      expect(find.text('Episode Two'), findsOneWidget);
      expect(find.text('1 new episode, downloading 1'), findsOneWidget);
      expect(backend.personalizedCalls, 2);

      // Dismiss SnackBar and check the "No new episodes" summary path.
      ScaffoldMessenger.of(tester.element(buttonFinder)).hideCurrentSnackBar();
      await tester.pump();
      backend.onCheck = (_) async => const PodcastCheckResult(newEpisodes: 0, queuedDownloads: 0);
      await tester.tap(find.text('Check for new episodes'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('No new episodes'), findsOneWidget);
    });
  });

  group('error handling', () {
    testWidgets('502 shows server error message and refreshes item to display lastError', (tester) async {
      final backend = _FakeBackend(item: _podcast(), canCheck: true);
      backend.onCheck = (_) async {
        backend.item = _podcast(lastError: 'Feed returned HTTP 500');
        throw _dioResponse('/api/v1/podcasts/pod1/check', 502, {
          'error': {'code': 'unavailable', 'message': 'Feed returned HTTP 500'},
        });
      };

      await _pumpDetail(tester, backend);
      await tester.tap(find.text('Check for new episodes'));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      // Visible both in SnackBar and in the podcast summary after refresh.
      expect(find.text('Feed returned HTTP 500'), findsNWidgets(2));
    });

    testWidgets('403 shows permission message and hides button after re-checking permission',
        (tester) async {
      final backend = _FakeBackend(item: _podcast(), canCheck: true);
      backend.onCheck = (_) async {
        backend.canCheck = false;
        throw _dioResponse('/api/v1/podcasts/pod1/check', 403, {
          'error': {'code': 'forbidden', 'message': "You don't have permission to do that"},
        });
      };

      await _pumpDetail(tester, backend);
      expect(find.byKey(const ValueKey('check-feed-pod1')), findsOneWidget);

      await tester.tap(find.text('Check for new episodes'));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.text("You don't have permission to do that"), findsOneWidget);
      expect(find.byKey(const ValueKey('check-feed-pod1')), findsNothing);
    });
  });

  group('download polling', () {
    testWidgets('polls while an episode is queued and stops + refreshes shelves once ready',
        (tester) async {
      final backend = _FakeBackend(
        item: _podcast(
          episodes: const [
            PodcastEpisode(
              id: 'e1',
              libraryItemId: 'pod1',
              title: 'Episode One',
              publishedAt: 1790000000000,
              duration: 900,
              audioAvailable: false,
              status: 'queued',
            ),
          ],
        ),
        canCheck: true,
      );

      final container = await _pumpDetail(
        tester,
        backend,
        pollInterval: const Duration(milliseconds: 50),
      );
      container.listen(personalizedShelvesProvider('podcasts'), (_, _) {});
      await container.read(personalizedShelvesProvider('podcasts').future);
      expect(backend.personalizedCalls, 1);
      final initialItemCalls = backend.getItemCalls;

      // Transition episode to downloaded on the next poll tick.
      backend.item = _podcast(
        episodes: const [
          PodcastEpisode(
            id: 'e1',
            libraryItemId: 'pod1',
            title: 'Episode One',
            publishedAt: 1790000000000,
            duration: 900,
            audioAvailable: true,
            status: 'downloaded',
          ),
        ],
      );

      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();

      final callsAfterFinish = backend.getItemCalls;
      expect(callsAfterFinish, greaterThan(initialItemCalls));
      expect(backend.personalizedCalls, 2);
      expect(find.byIcon(Icons.play_circle_outline_rounded), findsOneWidget);

      // Polling must stop once no episodes are fetching.
      await tester.pump(const Duration(milliseconds: 150));
      expect(backend.getItemCalls, callsAfterFinish);
    });
  });

  testWidgets('shows rescan button on tablet landscape layout', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = _FakeBackend(item: _podcast(), canCheck: true);
    await _pumpDetail(tester, backend);

    expect(find.byKey(const ValueKey('check-feed-pod1')), findsOneWidget);
    expect(find.text('Check for new episodes'), findsOneWidget);
  });
}
