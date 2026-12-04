// On-device diagnostic log.
//
// Production users can't run adb, so diagnostics are captured to a small
// rotating file that Settings can share via the system share sheet.
//
// Two levels:
//   * warn()  — errors and notable recovery events. Always recorded.
//   * debug() — chatty breadcrumbs (interruption events, API requests).
//     Recorded only while the "Debug logging" toggle in Settings is on.
//
// Lines also go to the console (visible in logcat) so adb-based debugging
// keeps working during development.
import 'dart:io';

/// Static logger: initialized once in main(), safe to call from anywhere
/// (calls before init or on platforms without a directory just print).
abstract final class AuraLog {
  /// Mirrors the "Debug logging" setting; flipped by SettingsController.
  static bool debugEnabled = false;

  static const _maxBytes = 512 * 1024; // per file; one rotated file kept

  static File? _file;
  static File? _rotated;
  static int _approxSize = 0;

  /// Serializes appends so concurrent log calls can't interleave.
  static Future<void> _pending = Future.value();

  /// Points the logger at its directory (the app-support dir in main()).
  static Future<void> init(Directory dir) async {
    _file = File('${dir.path}/aura_log.txt');
    _rotated = File('${dir.path}/aura_log_old.txt');
    _approxSize = _file!.existsSync() ? _file!.lengthSync() : 0;
  }

  /// Always-recorded: errors and recovery events worth having in any report.
  static void warn(String tag, String message) => _emit('W', tag, message);

  /// Recorded only while debug logging is enabled in Settings.
  static void debug(String tag, String message) {
    if (!debugEnabled) return;
    _emit('D', tag, message);
  }

  static void _emit(String level, String tag, String message) {
    final line = '${DateTime.now().toIso8601String()} $level $tag: $message';
    // ignore: avoid_print
    print('$tag: $message');
    final file = _file;
    if (file == null) return;
    _approxSize += line.length + 1;
    final rotate = _approxSize > _maxBytes;
    if (rotate) _approxSize = 0;
    _pending = _pending.then((_) async {
      try {
        if (rotate && file.existsSync()) {
          if (_rotated!.existsSync()) _rotated!.deleteSync();
          file.renameSync(_rotated!.path);
        }
        await file.writeAsString('$line\n', mode: FileMode.append, flush: false);
      } catch (_) {
        // Logging must never take the app down.
      }
    });
  }

  /// Paths of the existing log files (newest last), for the share sheet.
  static Future<List<String>> filesForSharing() async {
    await _pending; // make sure buffered lines are on disk
    return [
      if (_rotated?.existsSync() ?? false) _rotated!.path,
      if (_file?.existsSync() ?? false) _file!.path,
    ];
  }

  /// Wipes both log files (Settings "Clear logs").
  static Future<void> clear() async {
    await _pending;
    try {
      if (_file?.existsSync() ?? false) _file!.deleteSync();
      if (_rotated?.existsSync() ?? false) _rotated!.deleteSync();
    } catch (_) {/* best effort */}
    _approxSize = 0;
  }
}
