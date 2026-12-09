// Continue Listening must keep up with listening that happens after the home
// screen first loaded.
//
// The home shelves are fetched from the server, and Aura's process can stay
// alive for days (the audio service keeps it running through pauses). Two
// ways a just-listened book used to go missing from the carousel:
//   1. starting a book that wasn't in Continue Listening yet, here, on this
//      device — the shelf was never refetched after the server recorded it;
//   2. listening on another device, then coming back to Aura — same cause.
//
//   flutter test integration_test/continue_listening_refresh_test.dart \
//     -d <device> --dart-define=ABS_URL=http://10.0.2.2:13378
//
// Uninstall the app first so the run starts at the login screen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:aura/features/item_detail/item_detail_screen.dart';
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

/// The Continue Listening carousel on the home screen (a private widget).
final _carousel = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_ContinueListeningCarousel');

Finder inCarousel(String title) =>
    find.descendant(of: _carousel, matching: find.text(title));

/// Records progress for [itemId] straight on the server, as another device
/// listening to it would.
Future<void> listenElsewhere(String itemId, double seconds) async {
  final client = HttpClient();
  try {
    final request =
        await client.openUrl('PATCH', Uri.parse('$_serverUrl/api/me/progress/$itemId'));
    final body = utf8.encode(jsonEncode(
        {'currentTime': seconds, 'progress': seconds / 120, 'duration': 120}));
    request.headers
      ..set('Authorization', 'Bearer other-device')
      ..contentType = ContentType.json
      // A fixed length, not chunked: the mock only reads Content-Length bodies.
      ..contentLength = body.length;
    request.add(body);
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode != 200) {
      throw StateError('mock refused the progress write: ${response.statusCode}');
    }
  } finally {
    client.close();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Continue Listening picks up books listened to after it loaded',
      (tester) async {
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

    await waitFor(tester, _carousel);
    expect(inCarousel('Snow Crash'), findsNothing,
        reason: 'fixture: Snow Crash has never been started');

    // ── 1. Start a new book here ─────────────────────────────────────────
    final row = find.text('Snow Crash').first;
    await tester.ensureVisible(row);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(row);
    final play = find.descendant(
        of: find.byType(ItemDetailScreen), matching: find.text('Play'));
    await waitFor(tester, play);
    await tester.tap(play);
    await waitFor(tester, find.byIcon(Icons.pause_rounded));

    // Past the first 15 s sync, so the server has recorded the book.
    await idle(tester, 18);

    await tester.binding.handlePopRoute(); // player → book page
    await idle(tester, 1);
    await tester.binding.handlePopRoute(); // book page → home
    await waitFor(tester, _carousel);
    await tester.scrollUntilVisible(_carousel, -200,
        scrollable: find.byType(Scrollable).first);

    await waitFor(tester, inCarousel('Snow Crash'),
        timeout: const Duration(seconds: 15));

    // ── 2. Listen on "another device", then come back to Aura ────────────
    expect(inCarousel('The Diamond Age'), findsNothing,
        reason: 'fixture: The Diamond Age has never been started');
    await listenElsewhere('bk6', 30);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    // No pumping in between: a paused app schedules no frames, so a pump
    // here would wait forever.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await waitFor(tester, inCarousel('The Diamond Age'),
        timeout: const Duration(seconds: 15));
  });
}
