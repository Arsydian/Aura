// User listening-progress state.
//
// A single map of "itemId|episodeId" → MediaProgress, seeded from
// GET /api/me and kept live by Socket.IO pushes (progress changes made by
// other clients) plus local writes from the player.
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

    // Live updates: merge any socket-pushed progress into the map.
    final socket = ref.watch(absSocketProvider);
    if (socket != null) {
      final sub = socket.progressUpdates.listen(upsert);
      ref.onDispose(sub.cancel);
    }

    final me = await api.getMe();
    return {
      for (final p in me.mediaProgress) progressKey(p.libraryItemId, p.episodeId): p,
    };
  }

  /// Inserts/updates one progress row (from socket events or the player),
  /// keeping whichever side is newest.
  void upsert(MediaProgress progress) {
    final current = state.value ?? const {};
    final key = progressKey(progress.libraryItemId, progress.episodeId);
    final existing = current[key];
    if (existing != null && existing.lastUpdate > progress.lastUpdate) return;
    state = AsyncData({...current, key: progress});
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
