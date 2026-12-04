// Download manifests: the contract that makes a downloaded book playable
// with no server contact at all.
import 'dart:io';

import 'package:aura/api/models/library_item.dart';
import 'package:aura/data/download_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late DownloadRepository repo;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('aura_dl_test');
    repo = DownloadRepository(root);
  });

  tearDown(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  /// Writes a download with real (tiny) track files on disk.
  Future<DownloadedBook> seed(String itemId, {int tracks = 2}) async {
    final dir = await repo.prepare(itemId);
    final saved = <DownloadedTrack>[];
    for (var i = 0; i < tracks; i++) {
      final path = '${dir.path}/track_${i.toString().padLeft(3, '0')}.mp3';
      await File(path).writeAsBytes(List.filled(1024, 0));
      saved.add(DownloadedTrack(
          path: path, startOffset: i * 60.0, duration: 60));
    }
    final book = DownloadedBook(
      itemId: itemId,
      title: 'Snow Crash',
      author: 'Neal Stephenson',
      duration: Duration(seconds: 60 * tracks),
      tracks: saved,
      chapters: const [
        Chapter(id: 0, start: 0, end: 60, title: 'Chapter 1'),
        Chapter(id: 1, start: 60, end: 120, title: 'Chapter 2'),
      ],
      bytes: 1024 * tracks,
      downloadedAt: DateTime(2026, 8, 10),
    );
    await repo.writeManifest(book);
    return book;
  }

  test('a manifest round-trips everything the player needs', () async {
    await seed('bk1');

    final read = repo.read('bk1')!;
    expect(read.title, 'Snow Crash');
    expect(read.author, 'Neal Stephenson');
    expect(read.duration, const Duration(seconds: 120));
    expect(read.chapters.map((c) => c.title), ['Chapter 1', 'Chapter 2']);
    // Track offsets drive the global timeline, so they must survive exactly.
    expect(read.tracks.map((t) => t.startOffset), [0.0, 60.0]);
    expect(read.audioTracks.map((t) => t.startOffset), [0.0, 60.0]);
    expect(read.trackUris.every((u) => u.scheme == 'file'), isTrue);
    expect(read.isComplete, isTrue);
  });

  test('track paths are rebuilt from the directory, not stored absolute',
      () async {
    await seed('bk1');
    // Simulating an app-container move: the manifest is still valid because
    // it stores bare filenames.
    final json = File('${repo.dirFor('bk1').path}/manifest.json').readAsStringSync();
    expect(json, isNot(contains(root.path)),
        reason: 'absolute paths would break after an OS/app data migration');
  });

  test('a download with a missing track file is not playable', () async {
    await seed('bk1');
    File(repo.read('bk1')!.tracks.last.path).deleteSync();

    expect(repo.read('bk1'), isNull,
        reason: 'a truncated download must never be offered for playback');
  });

  test('readAll lists complete downloads newest first, and totals bytes',
      () async {
    await seed('older');
    await seed('newer');
    // Make one clearly newer.
    final newer = repo.read('newer')!;
    await repo.writeManifest(DownloadedBook(
      itemId: newer.itemId,
      title: newer.title,
      author: newer.author,
      duration: newer.duration,
      tracks: newer.tracks,
      chapters: newer.chapters,
      bytes: newer.bytes,
      downloadedAt: DateTime(2026, 9, 1),
    ));

    expect(repo.readAll().map((b) => b.itemId), ['newer', 'older']);
    expect(repo.totalBytes(), 4096);
  });

  test('delete removes the book and its files', () async {
    await seed('bk1');
    await repo.delete('bk1');

    expect(repo.read('bk1'), isNull);
    expect(repo.dirFor('bk1').existsSync(), isFalse);
    expect(repo.readAll(), isEmpty);
  });

  test('a corrupt manifest is ignored rather than crashing the library',
      () async {
    final dir = await repo.prepare('bad');
    await File('${dir.path}/manifest.json').writeAsString('{not json');

    expect(repo.read('bad'), isNull);
    expect(repo.readAll(), isEmpty);
  });
}
