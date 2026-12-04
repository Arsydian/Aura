// Aura — a Neural Expressive client for self-hosted AudioBookShelf servers.
//
// Entry point. Initializes (in order):
//   1. SharedPreferences   — settings + server registry storage
//   2. audio_service       — the background audio handler that owns playback
//      and the lock-screen / notification media controls
//   3. Riverpod            — with both injected via provider overrides
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/utils/aura_log.dart';
import 'data/providers.dart';
import 'data/settings_repository.dart';
import 'features/player/player_providers.dart';
import 'player/aura_audio_handler.dart';
import 'data/download_repository.dart';
import 'features/downloads/download_providers.dart';
import 'player/car_browse.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();

  // On-device diagnostics: file-backed so production users (no adb) can
  // share logs from Settings. Honors the persisted "Debug logging" toggle.
  final supportDir = await getApplicationSupportDirectory();
  await AuraLog.init(supportDir);
  AuraLog.debugEnabled = SettingsRepository(prefs).load().debugLogging;

  // audio_service must be initialized before runApp so the media session
  // exists when playback starts (and survives the UI being backgrounded).
  final audioHandler = await AudioService.init(
    builder: AuraAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'org.proverbs31.aura.channel.audio',
      androidNotificationChannelName: 'Aura playback',
      // Must be false when androidStopForegroundOnPause is false (plugin
      // assertion); the live foreground service keeps the notification
      // non-dismissible during playback regardless.
      androidNotificationOngoing: false,
      // The foreground service must SURVIVE pauses. Dropping it on pause
      // (the previous setting) meant every interruption auto-resume had to
      // restart it from the background — which Android 14+ DENIES (verified
      // live on a Pixel 9a: "BFGS denied: true, code:DENIED"), and Android
      // 16's hardening then op-mutes the focus-holding-but-backgrounded app,
      // so playback resumed SILENTLY. Manual taps worked only because user
      // interaction grants a 10s foreground-start exemption.
      androidStopForegroundOnPause: false,
      // Android Auto lays folders out as a grid and books as a list.
      androidBrowsableRootExtras: carBrowsableRootExtras,
      // Match the in-app transport so the car / lock-screen / CarPlay skip
      // buttons move by the same amounts the player's own buttons do
      // (the plugin defaults to 10s each way).
      fastForwardInterval: Duration(seconds: 30),
      rewindInterval: Duration(seconds: 10),
    ),
  );

  // One container shared by the UI and the media service. Android Auto can
  // bind the MediaBrowserService with no UI running (headless start), so the
  // browse/play hooks must be live from main() — not from first playback.
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      audioHandlerProvider.overrideWithValue(audioHandler),
      // Offline downloads live beside the app's own data (private storage).
      downloadRepositoryProvider.overrideWithValue(
          DownloadRepository(Directory('${supportDir.path}/downloads'))),
    ],
  );
  final carBrowse = CarBrowse(container);
  audioHandler
    ..browseChildren = carBrowse.children
    ..playMediaId = (mediaId) =>
        container.read(playerControllerProvider.notifier).playItem(mediaId);

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const AuraApp(),
    ),
  );
}
