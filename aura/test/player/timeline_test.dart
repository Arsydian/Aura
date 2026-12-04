// Tests for the global-timeline math: mapping a book position onto
// (track, in-track position) and chapter lookup.
import 'package:aura/api/models/library_item.dart';
import 'package:aura/api/models/playback_session.dart';
import 'package:aura/player/aura_audio_handler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A book split across three files: 0–100s, 100–250s, 250–400s.
  const tracks = [
    AudioTrack(index: 0, startOffset: 0, duration: 100, contentUrl: '/a'),
    AudioTrack(index: 1, startOffset: 100, duration: 150, contentUrl: '/b'),
    AudioTrack(index: 2, startOffset: 250, duration: 150, contentUrl: '/c'),
  ];

  group('locateTrack', () {
    test('start of book is track 0 at zero', () {
      expect(locateTrack(tracks, Duration.zero), (0, Duration.zero));
    });

    test('mid-first-track stays in track 0', () {
      expect(locateTrack(tracks, const Duration(seconds: 42)),
          (0, const Duration(seconds: 42)));
    });

    test('exact track boundary starts the next track', () {
      expect(locateTrack(tracks, const Duration(seconds: 100)),
          (1, Duration.zero));
    });

    test('position inside a later track subtracts the offset', () {
      expect(locateTrack(tracks, const Duration(seconds: 300)),
          (2, const Duration(seconds: 50)));
    });

    test('fractional seconds survive the round trip', () {
      final (idx, pos) = locateTrack(tracks, const Duration(milliseconds: 100500));
      expect(idx, 1);
      expect(pos, const Duration(milliseconds: 500));
    });
  });

  group('chapterAtPosition', () {
    const chapters = [
      Chapter(id: 0, start: 0, end: 40, title: 'One'),
      Chapter(id: 1, start: 40, end: 80, title: 'Two'),
    ];

    test('finds the chapter containing a position', () {
      expect(chapterAtPosition(chapters, const Duration(seconds: 10))?.title, 'One');
      expect(chapterAtPosition(chapters, const Duration(seconds: 40))?.title, 'Two');
    });

    test('returns null past the last chapter or with no chapters', () {
      expect(chapterAtPosition(chapters, const Duration(seconds: 80)), isNull);
      expect(chapterAtPosition(const [], const Duration(seconds: 10)), isNull);
    });
  });
}
