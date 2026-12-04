// Real-server screenshot tour: like screenshot_tour_test.dart but for an
// arbitrary live library — uses positional finders (no hard-coded titles),
// a configurable search term, and STOPS before stats so an existing stats
// screenshot is preserved. Credentials come from --dart-define-from-file so
// they never appear in the widget tree that gets captured.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:aura/features/item_detail/item_detail_screen.dart';
import 'package:aura/features/library/widgets/item_card.dart';
import 'package:aura/main.dart' as app;

const _url = String.fromEnvironment('ABS_URL');
const _user = String.fromEnvironment('ABS_USER');
const _pass = String.fromEnvironment('ABS_PASS');
const _search = String.fromEnvironment('SEARCH_TERM', defaultValue: 'the');

Future<void> waitFor(WidgetTester tester, Finder finder,
    {Duration timeout = const Duration(seconds: 40)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out after $timeout waiting for $finder');
}

Future<void> shot(WidgetTester tester, String name) async {
  // ignore: avoid_print
  print('SHOT:$name');
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real store screenshot tour', (tester) async {
    await app.main();

    await waitFor(tester,
        find.byWidgetPredicate((w) => w is Text && (w.data == 'Connect' || w.data == 'Search')));
    if (find.text('Connect').evaluate().isNotEmpty) {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), _url);
      await tester.enterText(fields.at(1), _user);
      await tester.enterText(fields.at(2), _pass);
      await tester.pump();
      await tester.tap(find.text('Connect'));
    }

    // 1 — Library home (real Continue Listening + shelves).
    await waitFor(tester, find.byType(ItemCard));
    await shot(tester, '01-library');

    // 2 — Book detail: first shelf book.
    final firstCard = find.byType(ItemCard).first;
    await tester.ensureVisible(firstCard);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(firstCard);
    final playButton = find.textContaining(RegExp(r'^(Play|Resume)$'));
    await waitFor(tester, playButton);
    await shot(tester, '02-book-detail');

    // 3 — Now Playing.
    final detailPlay = find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: playButton,
    );
    await tester.ensureVisible(detailPlay);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(detailPlay);
    await waitFor(tester, find.byIcon(Icons.pause_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await shot(tester, '03-player');

    // Stop streaming so we barely touch the real account's progress.
    await tester.tap(find.byIcon(Icons.pause_rounded).first);
    await tester.pump(const Duration(milliseconds: 500));

    // 4 — Search with a term known to surface a series + titles.
    await tester.binding.handlePopRoute(); // player
    await waitFor(tester, playButton);
    await tester.binding.handlePopRoute(); // detail
    await waitFor(tester, find.byIcon(Icons.search_rounded).hitTestable());
    await tester.tap(find.byIcon(Icons.search_rounded).hitTestable().first);
    await waitFor(tester, find.byType(TextField).hitTestable());
    await tester.enterText(find.byType(TextField).hitTestable().first, _search);
    // Debounce (350ms) + network; no fixed title to wait on.
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await SystemChannels.textInput.invokeMethod('TextInput.hide');
    await tester.pump(const Duration(milliseconds: 600));
    await shot(tester, '04-search');
    // Deliberately no stats shot — the existing one is kept.
  });
}
