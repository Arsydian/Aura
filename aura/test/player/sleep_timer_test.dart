// Tests for the sleep-timer state machine.
import 'package:aura/player/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SleepTimerState', () {
    test('off state is inactive and ticks to itself', () {
      const off = SleepTimerState.off();
      expect(off.isActive, isFalse);
      expect(off.tick().mode, SleepTimerMode.off);
    });

    test('duration mode counts down by one second per tick', () {
      const t = SleepTimerState.duration(Duration(seconds: 3));
      final after = t.tick();
      expect(after.mode, SleepTimerMode.duration);
      expect(after.remaining, const Duration(seconds: 2));
    });

    test('duration mode turns off when it reaches zero', () {
      const t = SleepTimerState.duration(Duration(seconds: 1));
      expect(t.firesOnNextTick, isTrue);
      expect(t.tick().mode, SleepTimerMode.off);
    });

    test('end-of-chapter mode is active but does not count down', () {
      const t = SleepTimerState.endOfChapter();
      expect(t.isActive, isTrue);
      expect(t.firesOnNextTick, isFalse);
      expect(t.tick().mode, SleepTimerMode.endOfChapter);
    });
  });
}
