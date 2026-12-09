// Offline downloads: on-disk layout and manifests.
//
// Layout (inside the app's support directory, private to the app):
//   downloads/<itemId>/manifest.json
//   downloads/<itemId>/track_000.<ext>
//   downloads/<itemId>/cover.img
//
// The manifest is what makes a download self-sufficient: it carries the
// track offsets, chapters, title/author and duration, so a downloaded book
// plays with no server contact at all. Everything the player needs to build
// a session is in there.
import 'dart:convert';
import 'dart:io';

import '../api/models/library_item.dart';
import '../api/models/playback_session.dart';
import '../core/utils/aura_log.dart';

/// A downloaded book (or podcast episode) on this device.
class DownloadedBook {
  const DownloadedBook({
    required this.itemId,
    this.episodeId,
    required this.title,
    required this.author,
    required this.duration,
    required this.tracks,
    required this.chapters,
    required this.bytes,
    required this.downloadedAt,
    this.coverPath,
  });

  factory DownloadedBook.fromJson(Map<String, dynamic> json, String dir) {
    List<T> list<T>(String key, T Function(Map<String, dynamic>) build) =>
        (json[key] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(build)
            .toList();
    final cover = json['cover'] as String?;
    return DownloadedBook(
      itemId: json['itemId'] as String,
      episodeId: json['episodeId'] as String?,
      title: json['title'] as String? ?? 'Untitled',
      author: json['author'] as String? ?? '',
      duration: Duration(milliseconds: (json['durationMs'] as num?)?.toInt() ?? 0),
      // Track paths are stored as bare filenames so the whole directory can
      // move (app updates, OS migrations) without invalidating the manifest.
      tracks: list('tracks', (t) => DownloadedTrack.fromJson(t, dir)),
      chapters: list('chapters', Chapter.fromJson),
      bytes: (json['bytes'] as num?)?.toInt() ?? 0,
      downloadedAt: DateTime.fromMillisecondsSinceEpoch(
          (json['downloadedAt'] as num?)?.toInt() ?? 0),
      coverPath: cover == null ? null : '$dir/$cover',
    );
  }

  final String itemId;
  final String? episodeId;
  final String title;
  final String author;
  final Duration duration;
  final List<DownloadedTrack> tracks;
  final List<Chapter> chapters;

  /// Total bytes on disk, for the storage readout in the Downloads screen.
  final int bytes;
  final DateTime downloadedAt;
  final String? coverPath;

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'episodeId': episodeId,
        'title': title,
        'author': author,
        'durationMs': duration.inMilliseconds,
        'tracks': [for (final t in tracks) t.toJson()],
        'chapters': [
          for (final c in chapters)
            {'id': c.id, 'start': c.start, 'end': c.end, 'title': c.title},
        ],
        'bytes': bytes,
        'downloadedAt': downloadedAt.millisecondsSinceEpoch,
        'cover': coverPath?.split('/').last,
      };

  /// The tracks as the player's timeline model, pointing at local files.
  List<AudioTrack> get audioTracks => [
        for (final (i, t) in tracks.indexed)
          AudioTrack(
            index: i,
            startOffset: t.startOffset,
            duration: t.duration,
            contentUrl: t.path,
          ),
      ];

  List<Uri> get trackUris => [for (final t in tracks) Uri.file(t.path)];

  /// True only when every track file is still on disk — a half-deleted
  /// download must never be treated as playable.
  bool get isComplete =>
      tracks.isNotEmpty && tracks.every((t) => File(t.path).existsSync());
}

class DownloadedTrack {
  const DownloadedTrack({
    required this.path,
    required this.startOffset,
    required this.duration,
  });

  factory DownloadedTrack.fromJson(Map<String, dynamic> json, String dir) =>
      DownloadedTrack(
        path: '$dir/${json['file']}',
        startOffset: (json['startOffset'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
      );

  /// Absolute path on this device.
  final String path;
  final double startOffset;
  final double duration;

  Map<String, dynamic> toJson() => {
        'file': path.split('/').last,
        'startOffset': startOffset,
        'duration': duration,
      };
}

/// Reads and writes the downloads directory.
class DownloadRepository {
  DownloadRepository(this._root);

  /// `<appSupport>/downloads`
  final Directory _root;

  Directory dirFor(String itemId) => Directory('${_root.path}/$itemId');

  File manifestFor(String itemId) => File('${dirFor(itemId).path}/manifest.json');

  Future<Directory> prepare(String itemId) async {
    final dir = dirFor(itemId);
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> writeManifest(DownloadedBook book) async {
    await prepare(book.itemId);
    await manifestFor(book.itemId)
        .writeAsString(jsonEncode(book.toJson()), flush: true);
  }

  /// The download for [itemId], or null when absent or incomplete.
  DownloadedBook? read(String itemId) {
    final file = manifestFor(itemId);
    if (!file.existsSync()) return null;
    try {
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final book = DownloadedBook.fromJson(json, dirFor(itemId).path);
      return book.isComplete ? book : null;
    } catch (error) {
      AuraLog.warn('aura-dl', 'unreadable manifest for $itemId: $error');
      return null;
    }
  }

  /// Every complete download, newest first.
  List<DownloadedBook> readAll() {
    if (!_root.existsSync()) return const [];
    final books = <DownloadedBook>[];
    for (final entry in _root.listSync().whereType<Directory>()) {
      // listSync joins with the platform separator — `\` on Windows — so
      // take the folder name after either separator.
      final book = read(entry.path.split(RegExp(r'[/\\]')).last);
      if (book != null) books.add(book);
    }
    books.sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return books;
  }

  /// Removes a download and everything in it. Also used to clean up a failed
  /// or cancelled download, so partial files never linger.
  Future<void> delete(String itemId) async {
    final dir = dirFor(itemId);
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  int totalBytes() =>
      readAll().fold<int>(0, (sum, book) => sum + book.bytes);
}
