// Tablet layout verification (run on an iPad / tablet device):
//   * portrait → NavigationRail shell (not the phone bottom bar)
//   * landscape Now Playing → two-pane (no portrait collapse chevron)
//
//   flutter test integration_test/tablet_layout_test.dart -d <ipad-udid>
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tablet uses rail in portrait and two-pane player in landscape',
      (tester) async {
    await SystemChrome.setPreferredOrientations(
        [DeviceOrientation.portraitUp]);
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
    await waitFor(tester, find.textContaining('Snow Crash'));

    // Tablet shell: navigation rail, not the phone bottom bar.
    expect(find.byType(NavigationRail), findsOneWidget);

    // Start playback to reach the Now Playing screen.
    await tester.tap(find.textContaining('Snow Crash').first);
    final playButton = find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: find.textContaining(RegExp(r'^(Play|Resume)$')),
    );
    await waitFor(tester, playButton);
    await tester.ensureVisible(playButton);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(playButton);
    await waitFor(tester, find.byIcon(Icons.pause_rounded));

    // Portrait player: single column with the collapse chevron.
    expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);

    // Landscape → two-pane layout (no collapse chevron; the transport
    // controls remain). setPreferredOrientations is a no-op on iPads that
    // support multitasking, so force the view geometry instead — the layout
    // code only sees MediaQuery, which this drives.
    final size = tester.view.physicalSize;
    tester.view.physicalSize = Size(size.height, size.width);
    await tester.pump(const Duration(seconds: 1));
    await waitFor(tester, find.byIcon(Icons.pause_rounded));
    expect(find.byIcon(Icons.expand_more_rounded), findsNothing);
    expect(find.byIcon(Icons.skip_next_rounded), findsOneWidget);

    tester.view.resetPhysicalSize();
  });
}
