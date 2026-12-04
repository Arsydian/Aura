// Android Auto browse tree, exercised the way a car actually hits it.
//
// The interesting case is a HEADLESS start: the car binds our
// MediaBrowserService with no UI running, so a brand-new ProviderContainer
// has to restore the stored session, load libraries and shelves, and answer
// getChildren — all without a widget tree. This test logs in through the UI
// once, then throws that state away and browses from a cold container,
// exactly as main() wires it for the media service.
//
//   flutter test integration_test/car_browse_test.dart -d <device> \
//     --dart-define=ABS_URL=http://10.0.2.2:13378
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aura/data/providers.dart';
import 'package:aura/main.dart' as app;
import 'package:aura/player/car_browse.dart';

const _serverUrl = String.fromEnvironment(
  'ABS_URL',
  defaultValue: 'http://127.0.0.1:13378',
);

Future<void> waitFor(WidgetTester tester, Finder finder,
    {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out after $timeout waiting for $finder');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('car browse tree serves real books from a cold start',
      (tester) async {
    await app.main();

    // Sign in (or reuse a restored session) so there is something to browse.
    await waitFor(
        tester,
        find.byWidgetPredicate(
            (w) => w is Text && (w.data == 'Connect' || w.data == 'Search')));
    if (find.text('Connect').evaluate().isNotEmpty) {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), _serverUrl);
      await tester.enterText(fields.at(1), 'tester');
      await tester.enterText(fields.at(2), 'secret');
      await tester.pump();
      await tester.tap(find.text('Connect'));
    }
    await waitFor(tester, find.textContaining('Snow Crash'));

    // ── Cold container: what the media service gets on a headless start ──
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider
          .overrideWithValue(await SharedPreferences.getInstance()),
    ]);
    addTearDown(container.dispose);
    final browse = CarBrowse(container);

    // Root: the two folders, browsable (not playable).
    final root = await browse.children(CarMediaIds.root);
    expect(root.map((m) => m.id),
        [CarMediaIds.continueListening, CarMediaIds.recentlyAdded]);

    // Continue Listening: real in-progress books, none finished, each
    // playable with artwork the car can fetch (token in the URL).
    final continuing = await browse.children(CarMediaIds.continueListening);
    expect(continuing, isNotEmpty,
        reason: 'the mock library has in-progress books');
    for (final item in continuing) {
      expect(item.playable, isTrue);
      expect(item.title, isNotEmpty);
      expect(item.artUri.toString(), contains('token='),
          reason: 'car artwork cannot send auth headers');
    }
    // The mock marks "The Hollow Choir" finished — it must not appear here.
    expect(continuing.where((m) => m.title.contains('Hollow Choir')), isEmpty);

    // Recently Added: also real, playable books.
    final recent = await browse.children(CarMediaIds.recentlyAdded);
    expect(recent, isNotEmpty);
    expect(recent.every((m) => m.playable == true), isTrue);

    // Resume-on-connect: exactly one item, the most recent in progress.
    final resume = await browse.children(AudioService.recentRootId);
    expect(resume, hasLength(1));
    expect(resume.single.id, continuing.first.id);

    // Unknown ids degrade quietly rather than erroring the car UI.
    expect(await browse.children('aura:bogus'), isEmpty);
  });
}
