// Riverpod providers for library browsing: libraries, home shelves, item
// details, and search. All of them derive from the active session's backend
// (ABS or AuraWeb), so switching servers automatically refreshes every screen.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/models/library.dart';
import '../../api/models/library_item.dart';
import '../../data/providers.dart';

/// All libraries on the active server, sorted by display order.
final librariesProvider = FutureProvider<List<AbsLibrary>>((ref) async {
  final api = ref.watch(absApiProvider);
  if (api == null) return const [];
  return api.getLibraries();
});

/// Which library the user is currently browsing. Defaults to the server's
/// user-default library, falling back to the first one.
class ActiveLibraryController extends Notifier<AbsLibrary?> {
  @override
  AbsLibrary? build() {
    final libraries = ref.watch(librariesProvider).value;
    if (libraries == null || libraries.isEmpty) return null;
    final defaultId = ref.watch(authProvider).value?.server.defaultLibraryId;
    return libraries.where((l) => l.id == defaultId).firstOrNull ?? libraries.first;
  }

  void select(AbsLibrary library) => state = library;
}

final activeLibraryProvider =
    NotifierProvider<ActiveLibraryController, AbsLibrary?>(ActiveLibraryController.new);

/// Personalized home shelves (Continue Listening, Recently Added, …) for a
/// library.
final personalizedShelvesProvider =
    FutureProvider.family<List<PersonalizedShelf>, String>((ref, libraryId) async {
  final api = ref.watch(absApiProvider);
  if (api == null) return const [];
  return api.getPersonalized(libraryId);
});

/// Genre facets for a library, used to build the View-all filter sheet.
final genresProvider = FutureProvider.family<List<String>, String>((ref, libraryId) async {
  final api = ref.watch(absApiProvider);
  if (api == null) return const [];
  return api.getGenres(libraryId);
});

/// Expanded library item (chapters/episodes included).
final itemDetailProvider = FutureProvider.family<LibraryItem, String>((ref, itemId) async {
  final api = ref.watch(absApiProvider);
  if (api == null) throw StateError('Not signed in');
  return api.getItem(itemId);
});

/// Search results for (libraryId, query). Empty query short-circuits.
final searchProvider =
    FutureProvider.family<SearchResults, (String libraryId, String query)>((ref, args) async {
  final (libraryId, query) = args;
  final api = ref.watch(absApiProvider);
  if (api == null || query.trim().length < 2) return const SearchResults();
  return api.search(libraryId, query.trim());
});

/// Whether the signed-in user may trigger a manual RSS feed check on
/// podcasts (AuraWeb: `podcast.subscribe`; ABS: admin/root). Auto-disposed
/// so server-side role changes take effect on the next visit.
final canCheckPodcastFeedProvider = FutureProvider.autoDispose<bool>((ref) async {
  final api = ref.watch(absApiProvider);
  if (api == null) return false;
  try {
    return await api.canCheckPodcastFeed();
  } catch (_) {
    return false;
  }
});
