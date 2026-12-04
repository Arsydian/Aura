// The offline progress queue: what keeps a plane-mode listen from being lost,
// without ever dragging the listener backwards on their other devices.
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

  PendingProgress entry(String itemId, double seconds, int at,
          {String? episodeId, bool finished = false}) =>
      PendingProgress(
        itemId: itemId,
        episodeId: episodeId,
        currentTime: seconds,
        duration: 1000,
        isFinished: finished,
        recordedAt: at,
      );

  test('entries survive a round trip through storage', () async {
    await queue.enqueue(entry('bk1', 120, 1000));

    final loaded = queue.load().single;
    expect(loaded.itemId, 'bk1');
    expect(loaded.currentTime, 120);
    expect(loaded.duration, 1000);
    expect(loaded.fraction, closeTo(0.12, 0.0001));
  });

  test('one entry per book — a newer position replaces an older one', () async {
    await queue.enqueue(entry('bk1', 100, 1000));
    await queue.enqueue(entry('bk1', 200, 2000));

    // Unbounded growth over a long offline stretch would be its own bug.
    expect(queue.load(), hasLength(1));
    expect(queue.load().single.currentTime, 200);
  });

  test('an older write never overwrites a newer one', () async {
    await queue.enqueue(entry('bk1', 500, 5000));
    await queue.enqueue(entry('bk1', 100, 1000)); // late-arriving, stale

    expect(queue.load().single.currentTime, 500,
        reason: 'replaying a stale position would rewind other devices');
  });

  test('podcast episodes queue independently of their parent item', () async {
    await queue.enqueue(entry('pc1', 10, 1000, episodeId: 'ep1'));
    await queue.enqueue(entry('pc1', 20, 1000, episodeId: 'ep2'));
    await queue.enqueue(entry('pc1', 30, 1000));

    expect(queue.load(), hasLength(3));
    expect(queue.load().map((e) => e.key).toSet(),
        {'pc1|ep1', 'pc1|ep2', 'pc1'});
  });

  test('remove drops just the flushed entry', () async {
    await queue.enqueue(entry('bk1', 100, 1000));
    await queue.enqueue(entry('bk2', 200, 1000));

    await queue.remove('bk1');

    expect(queue.load().map((e) => e.itemId), ['bk2']);
    expect(queue.isEmpty, isFalse);
  });

  test('finished flags are preserved for offline completions', () async {
    await queue.enqueue(entry('bk1', 999, 1000, finished: true));
    expect(queue.load().single.isFinished, isTrue);
  });

  test('corrupt stored data degrades to an empty queue', () async {
    SharedPreferences.setMockInitialValues(
        {'aura.pendingProgress': 'not json at all'});
    final broken = OfflineProgressQueue(await SharedPreferences.getInstance());

    expect(broken.load(), isEmpty);
  });
}
