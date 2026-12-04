// Smart resume: when playback resumes after a pause, rewind a little so the
// listener regains context — more after long pauses.
//
// The user setting is the *maximum* rewind (default 15s, configurable 0–60s
// where 0 disables the feature). The actual rewind scales with how long
// playback was paused, in tiers:
//
//   paused < 10 seconds   → no rewind (quick toggle, no context lost)
//   paused < 1 minute     → 25% of max
//   paused < 10 minutes   → 50% of max
//   paused < 1 hour       → 75% of max
//   paused ≥ 1 hour       → 100% of max
//
// Kept as a pure function so it's trivially unit-testable.

/// Computes the rewind to apply when resuming after [pauseLength].
Duration smartResumeRewind({required Duration pauseLength, required int maxSeconds}) {
  if (maxSeconds <= 0) return Duration.zero;
  final double fraction;
  if (pauseLength < const Duration(seconds: 10)) {
    fraction = 0;
  } else if (pauseLength < const Duration(minutes: 1)) {
    fraction = 0.25;
  } else if (pauseLength < const Duration(minutes: 10)) {
    fraction = 0.5;
  } else if (pauseLength < const Duration(hours: 1)) {
    fraction = 0.75;
  } else {
    fraction = 1.0;
  }
  return Duration(milliseconds: (maxSeconds * 1000 * fraction).round());
}
