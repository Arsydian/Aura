// Listening statistics (GET /api/me/listening-stats).
//
// The server aggregates listening sessions; we surface total time, per-day
// minutes (for the activity chart and streak math), and today's total.
class ListeningStats {
  const ListeningStats({
    this.totalTimeSeconds = 0,
    this.todaySeconds = 0,
    this.days = const {},
    this.itemsFinished = 0,
    this.serverStreakDays,
  });

  factory ListeningStats.fromJson(Map<String, dynamic> json) {
    final daysRaw = json['days'] as Map<String, dynamic>? ?? const {};
    return ListeningStats(
      totalTimeSeconds: (json['totalTime'] as num?)?.toDouble() ?? 0,
      todaySeconds: (json['today'] as num?)?.toDouble() ?? 0,
      days: daysRaw.map((k, v) => MapEntry(k, (v as num).toDouble())),
      // `items` maps itemId -> aggregate; finished count isn't in this
      // endpoint, so callers derive it from media progress instead.
      itemsFinished: 0,
    );
  }

  final double totalTimeSeconds;
  final double todaySeconds;

  /// "YYYY-MM-DD" -> seconds listened that day.
  final Map<String, double> days;
  final int itemsFinished;

  /// Current streak as computed by the server in the listener's own time
  /// zone (AuraWeb). Null on ABS, where [streakDays] works it out from [days].
  final int? serverStreakDays;

  Duration get totalTime => Duration(seconds: totalTimeSeconds.round());

  /// Current consecutive-day streak ending today (or yesterday, so an
  /// unfinished today doesn't break the streak).
  int streakDays(DateTime now) {
    final fromServer = serverStreakDays;
    if (fromServer != null) return fromServer;
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    var cursor = DateTime(now.year, now.month, now.day);
    // Allow the streak to start yesterday if nothing listened yet today.
    if ((days[key(cursor)] ?? 0) <= 0) cursor = cursor.subtract(const Duration(days: 1));
    var streak = 0;
    while ((days[key(cursor)] ?? 0) > 0) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }
}
