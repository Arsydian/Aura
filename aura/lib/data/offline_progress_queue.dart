// Progress recorded while the server was unreachable.
//
// Downloaded books play with no network, but their progress still belongs on
// the server. Each write that fails (or happens offline) is parked here and
// replayed the next time a request succeeds. Entries are keyed per item and
// only the NEWEST position survives — replaying an old position would drag
// the listener backwards on their other devices.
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
  });

  factory PendingProgress.fromJson(Map<String, dynamic> json) => PendingProgress(
        itemId: json['itemId'] as String,
        episodeId: json['episodeId'] as String?,
        currentTime: (json['currentTime'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        isFinished: json['isFinished'] as bool? ?? false,
        recordedAt: (json['recordedAt'] as num?)?.toInt() ?? 0,
      );

  final String itemId;
  final String? episodeId;
  final double currentTime;
  final double duration;
  final bool isFinished;

  /// Epoch millis — decides which of two writes for the same item wins.
  final int recordedAt;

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

  /// Parks a write, replacing any older one for the same item. Keeping one
  /// entry per item bounds the queue no matter how long the device is offline.
  Future<void> enqueue(PendingProgress entry) async {
    final entries = [...load()];
    final existing = entries.indexWhere((e) => e.key == entry.key);
    if (existing >= 0) {
      if (entries[existing].recordedAt > entry.recordedAt) return;
      entries[existing] = entry;
    } else {
      entries.add(entry);
    }
    await _save(entries);
  }

  Future<void> remove(String key) async {
    final entries = load()..removeWhere((e) => e.key == key);
    await _save(entries);
  }

  Future<void> clear() => _prefs.remove(_key);

  bool get isEmpty => load().isEmpty;
}
