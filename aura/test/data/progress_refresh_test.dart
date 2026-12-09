// ProgressController.refreshFromServer: the catch-up run when Aura returns to
// the foreground. It must add what changed elsewhere without clobbering a
// position this device has played but not reported yet.
import 'dart:async';

import 'package:aura/api/aura_backend.dart';
import 'package:aura/api/models/media_progress.dart';
import 'package:aura/data/progress_providers.dart';
import 'package:aura/data/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackend extends Fake implements AuraBackend {
  List<MediaProgress> server = [];
  bool unreachable = false;
  final _live = StreamController<MediaProgress>.broadcast();

  @override
  BackendKind get kind => BackendKind.abs;

  @override
  Stream<MediaProgress> get progressUpdates => _live.stream;

  @override
  Future<List<MediaProgress>> getAllProgress() async {
    if (unreachable) throw Exception('offline');
    return server;
  }
}

MediaProgress _p(String itemId, double seconds, int lastUpdate) => MediaProgress(
      id: 'p-$itemId',
      libraryItemId: itemId,
      duration: 100,
      currentTime: seconds,
      progress: seconds / 100,
      lastUpdate: lastUpdate,
    );

void main() {
  late _FakeBackend backend;
  late ProviderContainer container;

  setUp(() async {
    backend = _FakeBackend()..server = [_p('a', 10, 100)];
    container = ProviderContainer(
        overrides: [absApiProvider.overrideWithValue(backend)]);
    addTearDown(container.dispose);
    await container.read(progressProvider.future);
  });

  Map<String, MediaProgress> map() => container.read(progressProvider).value!;

  test('adds progress recorded on another device', () async {
    backend.server = [_p('a', 10, 100), _p('b', 30, 200)];
    await container.read(progressProvider.notifier).refreshFromServer();

    expect(map()[progressKey('b')]?.currentTime, 30);
  });

  test('keeps a newer local position the server has not seen yet', () async {
    // Played here (mirrored locally) after the server's copy was written.
    container.read(progressProvider.notifier).upsert(_p('a', 55, 300));
    backend.server = [_p('a', 40, 250)];
    await container.read(progressProvider.notifier).refreshFromServer();

    expect(map()[progressKey('a')]?.currentTime, 55);
  });

  test('takes the server copy when it is newer', () async {
    backend.server = [_p('a', 80, 400)];
    await container.read(progressProvider.notifier).refreshFromServer();

    expect(map()[progressKey('a')]?.currentTime, 80);
  });

  test('an unreachable server leaves the map untouched', () async {
    backend.unreachable = true;
    await container.read(progressProvider.notifier).refreshFromServer();

    expect(map().keys, [progressKey('a')]);
    expect(map()[progressKey('a')]?.currentTime, 10);
  });
}
