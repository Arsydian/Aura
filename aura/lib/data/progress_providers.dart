// User listening-progress state.
//
// A single map of "itemId|episodeId" → MediaProgress, seeded from the server
// (ABS: GET /api/me; AuraWeb: GET /progress) and kept live by the backend's
// progress updates — Socket.IO pushes on ABS, polling on AuraWeb — plus local
// writes from the player.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/models/media_progress.dart';
import 'providers.dart';

/// Builds the canonical progress-map key.
String progressKey(String libraryItemId, [String? episodeId]) =>
    episodeId == null || episodeId.isEmpty ? libraryItemId : '$libraryItemId|$episodeId';

class ProgressController extends AsyncNotifier<Map<String, MediaProgress>> {
  @override
  Future<Map<String, MediaProgress>> build() async {
    final api = ref.watch(absApiProvider);
    if (api == null) return const {};

    // Live updates: merge progress changed by other clients into the map.
    // Listening is what starts them (socket connect / poll timer), and
    // cancelling on dispose stops them.
    final sub = api.progressUpdates.listen(upsert);
    ref.onDispose(sub.cancel);

    final progress = await api.getAllProgress();
    return {
      for (final p in progress) progressKey(p.libraryItemId, p.episodeId): p,
    };
  }

  /// Inserts/updates one progress row (from live updates or the player),
  /// keeping whichever side is newest.
  void upsert(MediaProgress progress) {
    final current = state.value ?? const {};
    final key = progressKey(progress.libraryItemId, progress.episodeId);
    final existing = current[key];
    if (existing != null && existing.lastUpdate > progress.lastUpdate) return;
    state = AsyncData({...current, key: progress});
  }

  /// Merges a fresh server snapshot into the map, row by row, newest side
  /// winning — so a position this device hasn't reported yet is kept. Unlike
  /// invalidating, it leaves live updates connected. For catching up after
  /// time in the background, when pushes may have been missed.
  Future<void> refreshFromServer() async {
    final api = ref.read(absApiProvider);
    if (api == null || state.value == null) return;
    final List<MediaProgress> fresh;
    try {
      fresh = await api.getAllProgress();
    } catch (_) {
      return; // unreachable: keep what we have
    }
    final merged = {...?state.value};
    for (final p in fresh) {
      final key = progressKey(p.libraryItemId, p.episodeId);
      final existing = merged[key];
      if (existing == null || existing.lastUpdate <= p.lastUpdate) merged[key] = p;
    }
    state = AsyncData(merged);
  }
}

final progressProvider =
    AsyncNotifierProvider<ProgressController, Map<String, MediaProgress>>(ProgressController.new);

/// Convenience lookup for one item/episode (null when never started).
final itemProgressProvider =
    Provider.family<MediaProgress?, (String, String?)>((ref, args) {
  final (itemId, episodeId) = args;
  return ref.watch(progressProvider).value?[progressKey(itemId, episodeId)];
});
