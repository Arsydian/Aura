// The offline queue's AuraWeb mode: every report is kept (each carries
// listening time for stats, and the server dedupes by report id), while ABS
// entries keep their one-per-item behavior untouched alongside them.
import 'dart:convert';

import 'package:aura/data/offline_progress_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late OfflineProgressQueue queue;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    queue = OfflineProgressQueue(await SharedPreferences.getInstance());
  });

  PendingProgress report(String id, double seconds, int at, {String itemId = 'b1'}) => PendingProgress(
        itemId: itemId,
        currentTime: seconds,
        duration: 1000,
        isFinished: false,
        recordedAt: at,
        listenedSeconds: 15,
        reportId: id,
        localDate: '2026-12-04',
        serverId: 'w:u1',
      );

  PendingProgress absEntry(String itemId, double seconds, int at) => PendingProgress(
        itemId: itemId,
        currentTime: seconds,
        duration: 1000,
        isFinished: false,
        recordedAt: at,
        serverId: 'a:u1',
      );

  test('every AuraWeb report for the same item is kept, in order', () async {
    await queue.enqueue(report('r1', 15, 1000));
    await queue.enqueue(report('r2', 30, 2000));
    await queue.enqueue(report('r3', 45, 3000));

    final loaded = queue.load();
    expect(loaded.map((e) => e.reportId), ['r1', 'r2', 'r3']);
    expect(loaded.first.listenedSeconds, 15);
    expect(loaded.first.localDate, '2026-12-04');
    expect(loaded.first.serverId, 'w:u1');
  });

  test('re-queuing the same report id is a no-op', () async {
    await queue.enqueue(report('r1', 15, 1000));
    await queue.enqueue(report('r1', 15, 1000));
    expect(queue.load(), hasLength(1));
  });

  test('removeReport drops exactly one report', () async {
    await queue.enqueue(report('r1', 15, 1000));
    await queue.enqueue(report('r2', 30, 2000));
    await queue.removeReport('r1');
    expect(queue.load().single.reportId, 'r2');
  });

  test('ABS remove(key) never touches AuraWeb reports for the same key', () async {
    await queue.enqueue(report('r1', 15, 1000));
    await queue.enqueue(absEntry('b1', 100, 1500));

    await queue.remove('b1');

    final left = queue.load();
    expect(left.single.reportId, 'r1');
  });

  test('ABS replace-newest logic ignores AuraWeb reports', () async {
    await queue.enqueue(report('r1', 15, 5000));
    await queue.enqueue(absEntry('b1', 100, 1000));
    await queue.enqueue(absEntry('b1', 200, 2000));

    final abs = queue.load().where((e) => e.reportId == null).toList();
    expect(abs.single.currentTime, 200,
        reason: 'a newer AuraWeb report must not block or be replaced by an ABS write');
    expect(queue.load(), hasLength(2));
  });

  test('the queue is capped, dropping the oldest reports first', () async {
    // Seed storage directly: enqueuing 5000 entries one by one would
    // re-encode the queue every time.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'aura.pendingProgress',
        jsonEncode([
          absEntry('other', 1, 1).toJson(),
          for (var i = 0; i < OfflineProgressQueue.maxReports; i++) report('r$i', 1, i).toJson(),
        ]));

    await queue.enqueue(report('newest', 1, 999999));

    final loaded = queue.load();
    expect(loaded.where((e) => e.reportId != null), hasLength(OfflineProgressQueue.maxReports));
    expect(loaded.any((e) => e.reportId == 'r0'), isFalse);
    expect(loaded.last.reportId, 'newest');
    expect(loaded.first.itemId, 'other', reason: 'ABS entries are never dropped by the cap');
  });

  test('entries queued by older builds still load', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'aura.pendingProgress',
        jsonEncode([
          {
            'itemId': 'b1',
            'episodeId': null,
            'currentTime': 120,
            'duration': 1000,
            'isFinished': false,
            'recordedAt': 1000,
          }
        ]));

    final legacy = queue.load().single;
    expect(legacy.reportId, isNull);
    expect(legacy.serverId, isNull);
    expect(legacy.listenedSeconds, 0);
    expect(legacy.currentTime, 120);
  });

  test('ABS entries serialize without the AuraWeb-only fields', () {
    final json = const PendingProgress(
            itemId: 'b1', currentTime: 1, duration: 2, isFinished: false, recordedAt: 3)
        .toJson();
    expect(json.keys, ['itemId', 'episodeId', 'currentTime', 'duration', 'isFinished', 'recordedAt']);
  });
}
