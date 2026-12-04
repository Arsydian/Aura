// Global app settings, persisted in SharedPreferences.
//
// Per the product decisions: playback speed is a GLOBAL setting (not
// per-book), and smart-resume rewind is user-configurable 0–60s.
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  const AppSettings({
    this.playbackSpeed = 1.0,
    this.smartResumeMaxSeconds = 15,
    this.debugLogging = false,
  });

  /// Global playback speed for everything (0.5–3.0).
  final double playbackSpeed;

  /// Upper bound of the smart-resume rewind, in seconds (0 disables).
  /// The actual rewind scales with how long playback was paused, capped here.
  final int smartResumeMaxSeconds;

  /// Whether verbose diagnostics are captured to the on-device log file
  /// (errors are always captured regardless).
  final bool debugLogging;

  AppSettings copyWith({
    double? playbackSpeed,
    int? smartResumeMaxSeconds,
    bool? debugLogging,
  }) =>
      AppSettings(
        playbackSpeed: playbackSpeed ?? this.playbackSpeed,
        smartResumeMaxSeconds: smartResumeMaxSeconds ?? this.smartResumeMaxSeconds,
        debugLogging: debugLogging ?? this.debugLogging,
      );
}

class SettingsRepository {
  SettingsRepository(this._prefs);

  static const _speedKey = 'aura.playbackSpeed';
  static const _rewindKey = 'aura.smartResumeMaxSeconds';
  static const _debugLogKey = 'aura.debugLogging';

  final SharedPreferences _prefs;

  AppSettings load() => AppSettings(
        playbackSpeed: _prefs.getDouble(_speedKey) ?? 1.0,
        smartResumeMaxSeconds: _prefs.getInt(_rewindKey) ?? 15,
        debugLogging: _prefs.getBool(_debugLogKey) ?? false,
      );

  Future<void> save(AppSettings settings) async {
    await _prefs.setDouble(_speedKey, settings.playbackSpeed);
    await _prefs.setInt(_rewindKey, settings.smartResumeMaxSeconds);
    await _prefs.setBool(_debugLogKey, settings.debugLogging);
  }
}
