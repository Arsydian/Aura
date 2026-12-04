// Tests for the smart-resume rewind tiers (see lib/player/smart_resume.dart).
import 'package:aura/player/smart_resume.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('smartResumeRewind', () {
    test('disabled when max is 0', () {
      expect(
        smartResumeRewind(pauseLength: const Duration(hours: 5), maxSeconds: 0),
        Duration.zero,
      );
    });

    test('no rewind for very short pauses (<10s)', () {
      expect(
        smartResumeRewind(pauseLength: const Duration(seconds: 5), maxSeconds: 15),
        Duration.zero,
      );
    });

    test('25% of max under a minute', () {
      expect(
        smartResumeRewind(pauseLength: const Duration(seconds: 30), maxSeconds: 60),
        const Duration(seconds: 15),
      );
    });

    test('50% of max under ten minutes', () {
      expect(
        smartResumeRewind(pauseLength: const Duration(minutes: 5), maxSeconds: 60),
        const Duration(seconds: 30),
      );
    });

    test('75% of max under an hour', () {
      expect(
        smartResumeRewind(pauseLength: const Duration(minutes: 30), maxSeconds: 60),
        const Duration(seconds: 45),
      );
    });

    test('100% of max after an hour or more', () {
      expect(
        smartResumeRewind(pauseLength: const Duration(hours: 2), maxSeconds: 60),
        const Duration(seconds: 60),
      );
    });

    test('default 15s max yields ~4s after a 30s pause', () {
      expect(
        smartResumeRewind(pauseLength: const Duration(seconds: 30), maxSeconds: 15),
        const Duration(milliseconds: 3750),
      );
    });
  });
}
