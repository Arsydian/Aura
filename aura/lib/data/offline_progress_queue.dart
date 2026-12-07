// Progress recorded while the server was unreachable.
//
// Downloaded books play with no network, but their progress still belongs on
// the server. Each write that fails (or happens offline) is parked here and
// replayed the next time a request succeeds.
//
// Two retention rules, by server kind:
//   * ABS entries are keyed per item and only the NEWEST position survives —
//     replaying an old position would drag the listener backwards on their
//     other devices.
//   * AuraWeb entries (they carry a [PendingProgress.reportId]) are ALL kept,
//     each as the full PUT body first recorded. AuraWeb resolves positions by
//     last-write-wins on clientUpdatedAt, so old entries can't drag anyone
//     backwards, and each still carries listening time for stats; the report
//     id stops a replay from counting twice.
// Entries remember which server they belong to, so switching servers never
// replays one server's progress against another.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One pending progress write.
class PendingProgress {
  const PendingProgress({
    required this.itemId,
    this.episodeId,
    required this.currentTime,
    required this.duration,
    required this.isFinished,
    required this.recordedAt,
    this.listenedSeconds = 0,
    this.reportId,
    this.localDate,
    this.serverId,
  });

  factory PendingProgress.fromJson(Map<String, dynamic> json) => PendingProgress(
        itemId: json['itemId'] as String,
        episodeId: json['episodeId'] as String?,
        currentTime: (json['currentTime'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        isFinished: json['isFinished'] as bool? ?? false,
        recordedAt: (json['recordedAt'] as num?)?.toInt() ?? 0,
        listenedSeconds: (json['listenedSeconds'] as num?)?.toDouble() ?? 0,
        reportId: json['reportId'] as String?,
        localDate: json['localDate'] as String?,
        serverId: json['serverId'] as String?,
      );

  final String itemId;
  final String? episodeId;
  final double currentTime;
  final double duration;
  final bool isFinished;

  /// Epoch millis — decides which of two writes for the same item wins
  /// (sent to AuraWeb as `clientUpdatedAt`).
  final int recordedAt;

  /// Seconds listened since the previous report (AuraWeb stats; ABS ignores).
  final double listenedSeconds;

  /// AuraWeb report id: a replay with the same id is counted once. Null for
  /// ABS entries, which instead keep only the newest write per item.
  final String? reportId;

  /// The listener's local date ("YYYY-MM-DD") for [listenedSeconds].
  final String? localDate;

  /// Saved server this write belongs to. Null on entries queued before
  /// servers were tracked; those replay against any ABS server, as they
  /// always did.
  final String? serverId;

  /// Key identifying the thing being listened to (book, or podcast episode).
  String get key => episodeId == null ? itemId : '$itemId|$episodeId';

  double get fraction =>
      duration > 0 ? (currentTime / duration).clamp(0.0, 1.0) : 0;

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'episodeId': episodeId,
        'currentTime': currentTime,
        'duration': duration,
        'isFinished': isFinished,
        'recordedAt': recordedAt,
        if (listenedSeconds > 0) 'listenedSeconds': listenedSeconds,
        'reportId': ?reportId,
        'localDate': ?localDate,
        'serverId': ?serverId,
      };
}

/// Persisted store of pending progress writes.
class OfflineProgressQueue {
  OfflineProgressQueue(this._prefs);

  static const _key = 'aura.pendingProgress';

  final SharedPreferences _prefs;

  List<PendingProgress> load() {
    final raw = _prefs.getString(_key);
    if (raw == null) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(PendingProgress.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save(List<PendingProgress> entries) =>
      _prefs.setString(_key, jsonEncode([for (final e in entries) e.toJson()]));

  /// The most AuraWeb reports kept. Every 15-second report is kept (see the
  /// header) — 240 per hour of playback — so this bounds the stored queue at
  /// roughly a megabyte, about 20 hours of offline listening; beyond that the
  /// oldest reports (and only their listening time) are dropped.
  static const maxReports = 5000;

  /// Parks a write. ABS writes replace any older one for the same item —
  /// keeping one entry per item bounds the queue no matter how long the
  /// device is offline. AuraWeb writes (with a report id) are all appended.
  Future<void> enqueue(PendingProgress entry) async {
    final entries = [...load()];
    if (entry.reportId != null) {
      if (entries.any((e) => e.reportId == entry.reportId)) return;
      entries.add(entry);
      final reports = entries.where((e) => e.reportId != null).length;
      if (reports > maxReports) {
        final oldest = entries.indexWhere((e) => e.reportId != null);
        entries.removeAt(oldest);
      }
      await _save(entries);
      return;
    }
    final existing =
        entries.indexWhere((e) => e.reportId == null && e.key == entry.key);
    if (existing >= 0) {
      if (entries[existing].recordedAt > entry.recordedAt) return;
      entries[existing] = entry;
    } else {
      entries.add(entry);
    }
    await _save(entries);
  }

  /// Drops the ABS entry for [key] (book or episode).
  Future<void> remove(String key) async {
    final entries = load()..removeWhere((e) => e.reportId == null && e.key == key);
    await _save(entries);
  }

  /// Drops one AuraWeb report once the server has accepted (or refused) it.
  Future<void> removeReport(String reportId) async {
    final entries = load()..removeWhere((e) => e.reportId == reportId);
    await _save(entries);
  }

  Future<void> clear() => _prefs.remove(_key);

  bool get isEmpty => load().isEmpty;
}
