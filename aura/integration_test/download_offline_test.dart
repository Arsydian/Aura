// Offline downloads, end to end, in one run.
//
// The proof obligation: after the server has gone dark, a downloaded book must
// still play, and the progress accrued while dark must reach the server once
// it returns. The mock is switched to 503-everything mid-test (via its own
// /__mock/offline control), so if audio keeps playing it can only be coming
// off the local disk — the same request that would stream it is being refused.
//
//   flutter test integration_test/download_offline_test.dart -d <device> \
//     --dart-define=ABS_URL=http://10.0.2.2:13378
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:aura/features/item_detail/item_detail_screen.dart';
import 'package:aura/features/library/widgets/item_card.dart';
import 'package:aura/main.dart' as app;

const _serverUrl = String.fromEnvironment(
  'ABS_URL',
  defaultValue: 'http://127.0.0.1:13378',
);

Future<void> waitFor(WidgetTester tester, Finder finder,
    {Duration timeout = const Duration(seconds: 60)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out after $timeout waiting for $finder');
}

/// Keeps the UI ticking (ambient animations never settle) for [seconds].
Future<void> idle(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Flips the mock server between serving and refusing everything.
Future<void> setServerReachable(bool reachable) async {
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(Uri.parse('$_serverUrl/__mock/${reachable ? 'online' : 'offline'}'));
    final response = await request.close();
    await response.drain<void>();
    // ignore: avoid_print
    print('TEST: server reachable=$reachable');
  } finally {
    client.close();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a downloaded book plays with the server down, then syncs',
      (tester) async {
    await setServerReachable(true);
    await app.main();

    // ── Sign in ───────────────────────────────────────────────────────────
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

    // ── Download a book ───────────────────────────────────────────────────
    await waitFor(tester, find.byType(ItemCard));
    final card = find.byType(ItemCard).first;
    await tester.ensureVisible(card);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(card);
    await waitFor(tester, find.textContaining(RegExp(r'^(Play|Resume)$')));

    final startDownload = find.descendant(
      of: find.byType(ItemDetailScreen),
      matching: find.byIcon(Icons.download_for_offline_outlined),
    );
    await tester.ensureVisible(startDownload);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(startDownload);
    // The icon only flips once every track file is on disk.
    await waitFor(tester, find.byIcon(Icons.download_done_rounded));
    expect(find.byIcon(Icons.error_outline_rounded), findsNothing,
        reason: 'the download must not have failed');

    // ── Kill the server ───────────────────────────────────────────────────
    await setServerReachable(false);
    await idle(tester, 2);

    // Play it. Every server request now 503s, including the audio stream, so
    // playback proves the local files are being used.
    await tester.binding.handlePopRoute(); // leave the detail page
    await waitFor(tester, find.byIcon(Icons.settings_rounded).hitTestable());
    await tester.tap(find.byIcon(Icons.settings_rounded).hitTestable().first);
    await waitFor(tester, find.text('Downloads'));
    await tester.tap(find.text('Downloads'));
    await waitFor(tester, find.textContaining('on this device'));

    await tester.tap(find.byIcon(Icons.play_arrow_rounded).hitTestable().first);
    await waitFor(tester, find.byIcon(Icons.pause_rounded));

    // Listen through a sync tick (15s) with no server: progress is queued.
    await idle(tester, 20);
    expect(find.byIcon(Icons.pause_rounded), findsWidgets,
        reason: 'offline playback must keep running with the server refusing '
            'every request');

    // ── Server returns: the queued progress must reach it ─────────────────
    await setServerReachable(true);
    // Next tick writes the live position and flushes anything parked. The
    // host asserts on the mock's own log ("PROGRESS <item> -> …s").
    await idle(tester, 22);
    expect(find.byIcon(Icons.pause_rounded), findsWidgets);
  });
}
