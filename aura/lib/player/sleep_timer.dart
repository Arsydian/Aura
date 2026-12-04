// Sleep timer model.
//
// Two modes:
//   * Duration mode — stop after N minutes.
//   * End-of-chapter mode — stop when the current chapter finishes.
// When the timer fires the player fades volume out over a few seconds before
// pausing (handled by the PlayerController), so sleepers aren't startled.

/// What kind of sleep timer is armed.
enum SleepTimerMode { off, duration, endOfChapter }

/// Immutable sleep-timer state held by the player controller.
class SleepTimerState {
  const SleepTimerState.off()
      : mode = SleepTimerMode.off,
        remaining = Duration.zero;

  const SleepTimerState.duration(this.remaining) : mode = SleepTimerMode.duration;

  const SleepTimerState.endOfChapter()
      : mode = SleepTimerMode.endOfChapter,
        remaining = Duration.zero;

  final SleepTimerMode mode;

  /// Time left (duration mode only; ticked once a second by the controller).
  final Duration remaining;

  bool get isActive => mode != SleepTimerMode.off;

  /// One-second tick for duration mode; returns the successor state.
  SleepTimerState tick() {
    if (mode != SleepTimerMode.duration) return this;
    final next = remaining - const Duration(seconds: 1);
    return next <= Duration.zero ? const SleepTimerState.off() : SleepTimerState.duration(next);
  }

  /// True when a one-second tick should trigger the fade-out-and-pause.
  bool get firesOnNextTick =>
      mode == SleepTimerMode.duration && remaining <= const Duration(seconds: 1);
}

/// Preset durations offered in the sleep-timer sheet.
const sleepTimerPresets = [
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(minutes: 45),
  Duration(minutes: 60),
];
