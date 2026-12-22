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

/// Human-friendly relative timestamp ("just now", "5m ago", "3h ago", "2d ago",
/// or "YYYY-MM-DD" once at least a week old).
String formatRelativeTime(int epochMillis, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMillis);
  final diff = ref.difference(dt);
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}
