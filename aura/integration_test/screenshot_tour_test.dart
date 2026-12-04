// Store-screenshot tour: drives the app to each marquee screen and parks
// there for a few seconds so a host-side watcher can capture the frame
// (`simctl io screenshot` / `adb screencap`) when it sees the SHOT marker.
//
// Run with the mock up:
//   flutter test integration_test/screenshot_tour_test.dart -d <device> \
//     --dart-define=ABS_URL=<url>
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:aura/features/item_detail/item_detail_screen.dart';
import 'package:aura/main.dart' as app;

const _serverUrl = String.fromEnvironment(
  'ABS_URL',
  defaultValue: 'http://127.0.0.1:13378',
);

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

/// Prints the capture marker, then keeps pumping real frames so ambient
/// animations render while the host takes the screenshot.
Future<void> shot(WidgetTester tester, String name) async {
  // ignore: avoid_print
  print('SHOT:$name');
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('store screenshot tour', (tester) async {
    await app.main();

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

    // 1 — Library home: Continue Listening carousel, genres, shelves.
    await waitFor(tester, find.textContaining('Snow Crash'));
    await shot(tester, '01-library');

    // 2 — Book detail: cover, series link, chapters.
    final snowCrash = find.textContaining('Snow Crash').first;
    await tester.ensureVisible(snowCrash);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(snowCrash);
    final playButton = find.textContaining(RegExp(r'^(Play|Resume)$'));
    await waitFor(tester, playButton);
    await shot(tester, '02-book-detail');

    // 3 — Now Playing: the signature player screen.
    final detailPlay = find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: playButton,
    );
    await tester.ensureVisible(detailPlay);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(detailPlay);
    await waitFor(tester, find.byIcon(Icons.pause_rounded));
    // Let the cover palette + aura settle before capturing.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await shot(tester, '03-player');

    // 4 — Search: people/series chips + title results. Navigate tabs by nav
    // icon (the text labels also appear as screen headers elsewhere).
    await tester.binding.handlePopRoute(); // player
    await waitFor(tester, playButton);
    await tester.binding.handlePopRoute(); // detail
    await waitFor(tester, find.byIcon(Icons.search_rounded).hitTestable());
    await tester.tap(find.byIcon(Icons.search_rounded).hitTestable().first);
    await waitFor(tester, find.byType(TextField).hitTestable());
    await tester.enterText(find.byType(TextField).hitTestable().first, 'stephenson');
    await waitFor(tester, find.text('Neal Stephenson'));
    // Dismiss the keyboard (and any OS keyboard-tutorial overlay) so the
    // results own the frame.
    await SystemChannels.textInput.invokeMethod('TextInput.hide');
    await tester.pump(const Duration(milliseconds: 600));
    await shot(tester, '04-search');

    // 5 — Stats dashboard.
    await waitFor(tester, find.byIcon(Icons.insights_rounded).hitTestable());
    await tester.tap(find.byIcon(Icons.insights_rounded).hitTestable().first);
    await waitFor(tester, find.text('FINISHED'));
    await shot(tester, '05-stats');
  });
}
