// End-to-end smoke test against the mock ABS server (tool/mock_abs_server.py).
//
// Drives the real app on a device/simulator: login -> library home ->
// item detail -> start playback. Used to verify platform integration
// (secure storage, audio_service, just_audio) where no external UI
// automation is available (e.g. the iOS Simulator).
//
// Run with the mock server up:
//   python3 tool/mock_abs_server.py
//   flutter test integration_test/e2e_smoke_test.dart -d <device-id> \
//     --dart-define=ABS_URL=http://127.0.0.1:13378
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:aura/features/item_detail/item_detail_screen.dart';
import 'package:aura/features/library/library_browse_screen.dart';
import 'package:aura/main.dart' as app;

const _serverUrl = String.fromEnvironment(
  'ABS_URL',
  defaultValue: 'http://127.0.0.1:13378',
);

/// Pumps frames until [finder] matches or [timeout] elapses. The app's
/// ambient animations never settle, so pumpAndSettle() is unusable here.
Future<void> waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out after $timeout waiting for $finder');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('login, browse, and start playback', (tester) async {
    await app.main();

    // Fresh installs land on the login card; reinstalls over an existing
    // session restore straight to home and can skip login.
    await waitFor(tester,
        find.byWidgetPredicate((w) => w is Text && (w.data == 'Connect' || w.data == 'Search')));
    if (find.text('Connect').evaluate().isNotEmpty) {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), _serverUrl);
      await tester.enterText(fields.at(1), 'tester');
      await tester.enterText(fields.at(2), 'secret');
      await tester.pump();
      await tester.tap(find.text('Connect'));
    }

    // Library home: shelves from the mock library.
    await waitFor(tester, find.textContaining('Snow Crash'));

    // Search: the server matches the book section by TITLE only; author and
    // narrator name matches arrive in their own sections and must surface
    // as tappable people chips that open filtered browse grids.
    await tester.tap(find.text('Search'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), 'scott brick');
    await waitFor(tester, find.text('Scott Brick'));
    await tester.tap(find.text('Scott Brick'));
    await waitFor(
        tester,
        find.descendant(
          of: find.byType(LibraryBrowseScreen),
          matching: find.textContaining('Dune'),
        ));
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 300));

    // Series name matches surface the same way.
    await tester.enterText(find.byType(TextField), 'metaverse');
    await waitFor(tester, find.text('The Metaverse Saga'));
    await tester.tap(find.text('The Metaverse Saga'));
    await waitFor(
        tester,
        find.descendant(
          of: find.byType(LibraryBrowseScreen),
          matching: find.textContaining('The Diamond Age'),
        ));
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Library'));
    await waitFor(tester, find.textContaining('Snow Crash'));

    // The home now leads with a side-scrolling "Continue Listening" carousel
    // and a "View all" gateway in place of the old "Listen Again" shelf.
    expect(find.text('Continue Listening'), findsWidgets);
    expect(find.text('View all'), findsOneWidget);

    // "View all" opens the whole-library grid with sort + filter controls.
    // It sits at the foot of the home list, so scroll it clear of the nav bar.
    final viewAll = find.text('View all');
    await tester.ensureVisible(viewAll);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(viewAll);
    await waitFor(
        tester,
        find.descendant(
          of: find.byType(LibraryBrowseScreen),
          matching: find.textContaining('The Hollow Choir'),
        ));

    // Sort sheet opens and offers the sort fields. A system-back pop closes
    // the modal sheet reliably (tapping the scrim is hit-test fragile).
    await tester.tap(find.byTooltip('Sort'));
    await waitFor(tester, find.text('Sort by'));
    await tester.tap(find.text('Author'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.binding.handlePopRoute();
    await waitFor(tester, find.byType(LibraryBrowseScreen));
    await tester.pump(const Duration(milliseconds: 300));

    // Filtering to "Finished" leaves only the finished title in the grid.
    await tester.tap(find.byTooltip('Filter'));
    await waitFor(tester, find.text('Finished'));
    await tester.tap(find.text('Finished'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 600));
    await waitFor(
        tester,
        find.descendant(
          of: find.byType(LibraryBrowseScreen),
          matching: find.textContaining('The Hollow Choir'),
        ));
    expect(
        find.descendant(
          of: find.byType(LibraryBrowseScreen),
          matching: find.textContaining('Dune'),
        ),
        findsNothing);
    await tester.pageBack();
    await waitFor(tester, find.textContaining('Snow Crash'));

    // Open a book ("Play" on first run, "Resume" once progress has synced).
    final snowCrash = find.textContaining('Snow Crash').first;
    await tester.ensureVisible(snowCrash);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(snowCrash);
    final playButton = find.textContaining(RegExp(r'^(Play|Resume)$'));
    await waitFor(tester, playButton);
    expect(find.textContaining('Neal Stephenson'), findsWidgets);

    // The author line links to an author-filtered browse grid. The home
    // screen's shelf cards carry the same author text and stay built under
    // the detail route, so scope the finder to the detail screen.
    await tester.tap(find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: find.text('Neal Stephenson'),
    ));
    await waitFor(tester, find.textContaining('The Diamond Age'));
    await tester.pageBack();
    await waitFor(tester, playButton);

    // The series row ("The Metaverse Saga · Book 1") links to the series'
    // full book list, where the next book is discoverable.
    await tester.tap(find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: find.textContaining('Book 1'),
    ));
    await waitFor(
        tester,
        find.descendant(
          of: find.byType(LibraryBrowseScreen),
          matching: find.textContaining('The Diamond Age'),
        ));
    await tester.pageBack();
    await waitFor(tester, playButton);

    // Genre chips link to a genre-filtered browse grid. Assert on a book
    // that is in the genre but NOT by this author, scoped to the browse
    // screen (the home hero underneath shows the same title).
    await tester.tap(find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: find.text('Sci-Fi & Cyberpunk'),
    ));
    await waitFor(
        tester,
        find.descendant(
          of: find.byType(LibraryBrowseScreen),
          matching: find.textContaining('The Quantum Echoes'),
        ));
    await tester.pageBack();
    await waitFor(tester, playButton);

    // Start playback; the player UI shows a pause control once audio
    // is actually rolling. Scope to the detail screen (the home hero
    // underneath also has a Resume button) and make sure it's on screen.
    final detailPlay = find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: playButton,
    );
    await tester.ensureVisible(detailPlay);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(detailPlay);
    await waitFor(tester, find.byIcon(Icons.pause_rounded));

    // Let it stream for a few seconds and confirm it is still playing
    // (no crash, no stall back to a play arrow).
    await tester.pump(const Duration(seconds: 5));
    expect(find.byIcon(Icons.pause_rounded), findsWidgets);

    // Stats: tapping the FINISHED card opens a sheet listing finished titles.
    // Return to the shell first (player -> detail -> home). The player and
    // detail screens use custom back controls (no Material/Cupertino back
    // button), so pop them with a system-back instead of pageBack().
    await tester.binding.handlePopRoute();
    await waitFor(tester, playButton);
    await tester.binding.handlePopRoute();
    await waitFor(tester, find.text('Stats'));
    await tester.tap(find.text('Stats'));
    await waitFor(tester, find.text('FINISHED'));
    await tester.tap(find.text('FINISHED'));
    // The mock marks "The Hollow Choir" finished; it must appear in the sheet.
    await waitFor(tester, find.textContaining('The Hollow Choir'));
  });
}
