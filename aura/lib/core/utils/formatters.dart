// Small formatting helpers shared across features.

/// Formats a duration as "H:MM:SS" (or "M:SS" under an hour) — used by the
/// player scrubber and chapter lists.
String formatClock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// Formats a duration in human words, e.g. "12h 41m" — used on detail pages
/// and the stats dashboard.
String formatHoursMinutes(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h == 0) return '${m}m';
  return '${h}h ${m}m';
}

/// Percentage label for progress indicators ("63%").
String formatPercent(double fraction) =>
    '${(fraction * 100).clamp(0, 100).round()}%';
