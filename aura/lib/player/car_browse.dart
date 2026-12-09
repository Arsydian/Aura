// The browse tree Android Auto (and any MediaBrowser client — Bluetooth head
// units, Assistant, Wear) sees when it binds to our MediaBrowserService.
//
// Shape, deliberately shallow for driving safety — two taps to audio:
//   root
//     ├── Continue Listening  → in-progress books (playable)
//     └── Recently Added      → newest books      (playable)
// Plus AudioService.recentRootId, which Android Auto queries on connect to
// offer "resume where you left off" without any tapping.
//
// This runs in whatever isolate the media service started, which may be a
// HEADLESS launch (car connected, app never opened) — so every lookup awaits
// the provider futures rather than assuming warm state.
import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/models/library_item.dart';
import '../core/utils/aura_log.dart';
import '../data/progress_providers.dart';
import '../data/providers.dart';
import '../features/library/library_providers.dart';

/// Media ids for the browsable folders. Item ids are raw ABS library item ids
/// so [playFromMediaId] can pass them straight to the player.
abstract final class CarMediaIds {
  static const root = AudioService.browsableRootId; // 'root'
  static const recentRoot = AudioService.recentRootId; // 'recent'
  static const continueListening = 'aura:continue';
  static const recentlyAdded = 'aura:recently-added';
}

/// Root extras telling Android Auto how to lay the tree out: folders as a
/// grid, books as a list with progress-aware subtitles.
const carBrowsableRootExtras = <String, dynamic>{
  'android.media.browse.CONTENT_STYLE_SUPPORTED': true,
  'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT': 2, // grid
  'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT': 1, // list
};

/// Builds the car browse tree from the signed-in session.
class CarBrowse {
  CarBrowse(this._container);

  final ProviderContainer _container;

  /// How many books to expose per folder — long lists are unusable (and
  /// blocked) while driving.
  static const _maxItems = 24;

  Future<List<MediaItem>> children(String parentMediaId) async {
    switch (parentMediaId) {
      case CarMediaIds.root:
        return const [
          MediaItem(
            id: CarMediaIds.continueListening,
            title: 'Continue Listening',
            playable: false,
          ),
          MediaItem(
            id: CarMediaIds.recentlyAdded,
            title: 'Recently Added',
            playable: false,
          ),
        ];
      case CarMediaIds.continueListening:
        return _books(inProgress: true);
      case CarMediaIds.recentlyAdded:
        return _books(inProgress: false);
      case CarMediaIds.recentRoot:
        // Resume-on-connect: just the single most recent in-progress book.
        final recent = await _books(inProgress: true);
        return recent.take(1).toList();
      default:
        return const [];
    }
  }

  /// One book as a car-ready MediaItem, with listened-percent as the subtitle
  /// so the driver can tell entries apart at a glance.
  MediaItem? _toMediaItem(LibraryItem item, Uri? artUri, double progress) {
    if (item.id.isEmpty) return null;
    final percent = (progress * 100).round();
    return MediaItem(
      id: item.id,
      title: item.metadata.title,
      artist: item.metadata.authorName,
      album: percent > 0 && percent < 100 ? '$percent% listened' : null,
      artUri: artUri,
      playable: true,
    );
  }

  /// Books for a folder: either the in-progress shelf or recently added.
  Future<List<MediaItem>> _books({required bool inProgress}) async {
    // Headless start: wait for the stored session, libraries, and shelves.
    final session = await _container.read(authProvider.future);
    if (session == null) return const [];
    final libraries = await _container.read(librariesProvider.future);
    if (libraries.isEmpty) return const [];
    final active = _container.read(activeLibraryProvider) ?? libraries.first;
    final shelves =
        await _container.read(personalizedShelvesProvider(active.id).future);

    final shelf = shelves
        .where((s) => inProgress
            ? s.id.contains('continue')
            : (s.id.contains('recently-added') || s.id.contains('recent')))
        .where((s) => s.items.isNotEmpty)
        .firstOrNull;
    // Fall back to any populated shelf so the folder is never mysteriously
    // empty when a server labels its shelves differently.
    final items = (shelf ?? shelves.where((s) => s.items.isNotEmpty).firstOrNull)?.items ??
        const <LibraryItem>[];

    final api = session.api;
    final progressMap = _container.read(progressProvider).value ?? const {};
    final out = <MediaItem>[];
    for (final item in items.take(_maxItems)) {
      final fraction = progressMap[progressKey(item.id)]?.progress ?? 0;
      // Finished books don't belong in "Continue Listening".
      if (inProgress && fraction >= 0.99) continue;
      // Car hosts fetch artwork themselves, without our headers: ABS hands
      // them a ?token= URL, AuraWeb a locally cached file.
      final media =
          _toMediaItem(item, await api.artworkUri(item.id, forCar: true), fraction);
      if (media != null) out.add(media);
    }
    AuraLog.debug('aura-car',
        'browse ${inProgress ? 'continue' : 'recent'} -> ${out.length} items');
    return out;
  }
}
