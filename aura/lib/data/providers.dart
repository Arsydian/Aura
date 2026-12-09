// Riverpod wiring for the data layer.
//
// The dependency chain:
//   SharedPreferences (overridden at startup)
//     → ServerRepository / SettingsRepository
//       → AuthController (owns the AuraBackend for the active server:
//         AbsApi for Audiobookshelf, AuraWebApi for AuraWeb)
//         → backend.progressUpdates (live progress: ABS socket / AuraWeb poll)
//
// Switching servers = ServerRepository.activeServerId changes → the
// AuthController rebuilds with the new server's tokens → everything watching
// the API refreshes automatically.
import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/abs_client.dart';
import '../api/aura_backend.dart';
import '../api/aura_web_api.dart';
import '../api/models/user.dart';
import '../core/platform/device_platform.dart';
import '../core/utils/aura_log.dart';
import 'offline_progress_queue.dart';
import 'server_repository.dart';
import 'settings_repository.dart';

/// Overridden in main() with the real instance before the app starts.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('Overridden in main()'),
);

final serverRepositoryProvider = Provider<ServerRepository>(
  (ref) => ServerRepository(ref.watch(sharedPreferencesProvider)),
);

/// Progress recorded while offline, waiting to reach the server.
final offlineProgressQueueProvider = Provider<OfflineProgressQueue>(
  (ref) => OfflineProgressQueue(ref.watch(sharedPreferencesProvider)),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(sharedPreferencesProvider)),
);

/// Stable per-install device id, reported to ABS in playback sessions so the
/// server can tell this device's sessions apart from other clients.
final deviceIdProvider = Provider<String>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  var id = prefs.getString('aura.deviceId');
  if (id == null) {
    final rand = Random();
    id = 'aura-${List.generate(16, (_) => rand.nextInt(16).toRadixString(16)).join()}';
    prefs.setString('aura.deviceId', id);
  }
  return id;
});

// ── Settings ───────────────────────────────────────────────────────────────

/// Global app settings with persistence on every change.
class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(settingsRepositoryProvider).load();

  Future<void> setPlaybackSpeed(double speed) async {
    state = state.copyWith(playbackSpeed: speed);
    await ref.read(settingsRepositoryProvider).save(state);
  }

  Future<void> setSmartResumeMaxSeconds(int seconds) async {
    state = state.copyWith(smartResumeMaxSeconds: seconds.clamp(0, 60));
    await ref.read(settingsRepositoryProvider).save(state);
  }

  Future<void> setDebugLogging(bool enabled) async {
    state = state.copyWith(debugLogging: enabled);
    AuraLog.debugEnabled = enabled;
    await ref.read(settingsRepositoryProvider).save(state);
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);

// ── Auth / active server session ──────────────────────────────────────────

/// The signed-in state for the active server: its API client and user.
class AuraSession {
  const AuraSession({required this.server, required this.api, this.user});
  final ServerConfig server;
  final AuraBackend api;

  /// The ABS user, right after an ABS username/password login (null after a
  /// restore, and always for AuraWeb).
  final AbsUser? user;
}

/// True when the last session ended because the server rejected our stored
/// refresh token, rather than because the user signed out. The login screen
/// reads it to explain why they are back there; a login attempt clears it.
class SessionExpiredController extends Notifier<bool> {
  @override
  bool build() => false;

  void mark() => state = true;
  void clear() => state = false;
}

final sessionExpiredProvider =
    NotifierProvider<SessionExpiredController, bool>(SessionExpiredController.new);

/// Owns login/pairing/logout/server-switching and builds the backend client
/// for the active server from stored credentials on startup.
class AuthController extends AsyncNotifier<AuraSession?> {
  @override
  Future<AuraSession?> build() async {
    final repo = ref.watch(serverRepositoryProvider);
    final server = repo.getActiveServer();
    if (server == null) return null;
    final tokens = await repo.getTokens(server.id);
    if (tokens == null) return null;
    if (server.kind == BackendKind.auraweb) {
      final credentials = await repo.getAccessCredentials(server.id);
      // Tokens without the service token can't get past Cloudflare Access.
      if (credentials == null) return null;
      return AuraSession(server: server, api: _auraWebApi(server, credentials, tokens));
    }
    final api = AbsApi(
      baseUrl: server.url,
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      onTokensRefreshed: (access, refresh) => repo.saveTokens(server.id, access, refresh),
      onAuthExpired: () => handleAuthExpired(server.id),
    );
    return AuraSession(server: server, api: api);
  }

  /// An AuraWeb client bound to a saved server: rotated tokens are persisted
  /// (with their expiry) before any request retries, and a rejected device
  /// signs out exactly like a dead ABS refresh token.
  AuraWebApi _auraWebApi(ServerConfig server, AccessCredentials credentials, ServerTokens tokens) {
    final repo = ref.read(serverRepositoryProvider);
    return AuraWebApi(
      baseUrl: server.url,
      clientId: credentials.clientId,
      clientSecret: credentials.clientSecret,
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      accessExpiresAt: tokens.expiresAt,
      onTokensRefreshed: (t) =>
          repo.saveTokens(server.id, t.accessToken, t.refreshToken, expiresAt: t.expiresAt),
      onAuthExpired: () => handleAuthExpired(server.id),
    );
  }

  /// Normalizes user-typed URLs: adds https:// when missing, strips a
  /// trailing slash. (http:// is honored when typed explicitly — LAN use.)
  static String normalizeUrl(String input) {
    var url = input.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  /// Stable identity for a saved server. Uses the URL's authority
  /// (host **and** port) — using just the host made two ABS instances on the
  /// same machine (different ports) collide, so adding the second silently
  /// replaced the first.
  static String serverIdFor(String normalizedUrl, String userId) =>
      '${Uri.parse(normalizedUrl).authority}:$userId';

  /// Default display name for a server: host, plus the port when non-standard
  /// so same-host servers are tellable apart in the switcher.
  static String displayNameFor(String normalizedUrl) =>
      Uri.parse(normalizedUrl).authority;

  /// Adds/logs into a server and makes it the active one.
  Future<void> login({required String url, required String username, required String password}) async {
    final repo = ref.read(serverRepositoryProvider);
    final normalized = normalizeUrl(url);
    // The user is acting on the expiry notice — it has served its purpose.
    ref.read(sessionExpiredProvider.notifier).clear();
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final api = AbsApi(baseUrl: normalized);
      final result = await api.login(username, password);
      final token = result.user.bearerToken;
      if (token == null) {
        throw Exception('Server did not return an auth token.');
      }
      // Server id = authority+user so re-adding the same server replaces it
      // while distinct servers on one host (different ports) stay separate.
      final id = serverIdFor(normalized, result.user.id);
      final config = ServerConfig(
        id: id,
        name: displayNameFor(normalized),
        url: normalized,
        username: result.user.username,
        defaultLibraryId: result.defaultLibraryId,
      );
      await repo.saveTokens(id, token, result.user.refreshToken);
      await repo.upsertServer(config);
      final boundApi = AbsApi(
        baseUrl: normalized,
        accessToken: token,
        refreshToken: result.user.refreshToken,
        onTokensRefreshed: (access, refresh) => repo.saveTokens(id, access, refresh),
        onAuthExpired: () => handleAuthExpired(id),
      );
      return AuraSession(server: config, api: boundApi, user: result.user);
    });
  }

  /// Pairs with an AuraWeb server from a setup string (scanned QR code or
  /// pasted text: "aura1:…") and makes it the active server.
  ///
  /// Throws [FormatException] for a malformed setup string before touching
  /// any state; server errors surface through [state] like [login]'s.
  Future<void> pairAuraWeb(String setupString) async {
    final setup = AuraWebSetup.parse(setupString);
    final repo = ref.read(serverRepositoryProvider);
    ref.read(sessionExpiredProvider.notifier).clear();
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final credentials =
          AccessCredentials(clientId: setup.clientId, clientSecret: setup.clientSecret);
      final pairing = AuraWebApi(
          baseUrl: setup.url, clientId: setup.clientId, clientSecret: setup.clientSecret);
      final result = await pairing.pair(setup.code, deviceName: await DevicePlatform.deviceName());
      // Same identity scheme as ABS: authority + user, so re-pairing the same
      // account replaces its entry and a second account gets its own.
      final id = serverIdFor(setup.url, result.user.id);
      final config = ServerConfig(
        id: id,
        name: displayNameFor(setup.url),
        url: setup.url,
        username: result.user.displayName,
        kind: BackendKind.auraweb,
      );
      final tokens = ServerTokens(
        accessToken: result.tokens.accessToken,
        refreshToken: result.tokens.refreshToken,
        expiresAt: result.tokens.expiresAt,
      );
      await repo.saveAccessCredentials(id, credentials);
      await repo.saveTokens(id, tokens.accessToken, tokens.refreshToken,
          expiresAt: tokens.expiresAt);
      await repo.upsertServer(config);
      final api = _auraWebApi(config, credentials, tokens);
      // Stats days should end at the listener's midnight. Best effort: a
      // failure here must not undo a successful pairing.
      unawaited(() async {
        try {
          final zone = await DevicePlatform.timeZone();
          if (zone != null) await api.updateTimezone(zone);
        } catch (e) {
          AuraLog.warn('aura-auth', 'could not set the AuraWeb time zone: $e');
        }
      }());
      return AuraSession(server: config, api: api);
    });
  }

  /// Called by the backend client when the server rejects our stored refresh
  /// token (ABS: 401/403 from /auth/refresh; AuraWeb: the device was signed
  /// out, or its service token was refused) — the session is unrecoverable.
  ///
  /// Drops the dead tokens (keeping the server in the registry, so signing
  /// back in only costs a password) and clears the session, which the router
  /// turns into a redirect to /login. Transient refresh failures — 429,
  /// timeouts, connection errors, 5xx — never reach here: keeping a good
  /// session through a flaky network matters more than a fast sign-out.
  Future<void> handleAuthExpired(String serverId) async {
    // The API client outlives its provider while requests are in flight, so a
    // late expiry can land after a server switch already disposed us. Nothing
    // is lost by bailing: the next launch restores the same dead tokens and
    // runs this again.
    if (!ref.mounted) return;
    AuraLog.warn('aura-auth', 'refresh token rejected — signing out of $serverId');
    await ref.read(serverRepositoryProvider).clearTokens(serverId);
    if (!ref.mounted) return;
    ref.read(sessionExpiredProvider.notifier).mark();
    state = const AsyncData(null);
  }

  /// Quick-switch to another saved server.
  Future<void> switchServer(String serverId) async {
    await ref.read(serverRepositoryProvider).setActiveServerId(serverId);
    ref.invalidateSelf();
    await future;
  }

  /// Signs out of the active server and removes its saved tokens.
  Future<void> logout() async {
    final session = state.value;
    if (session != null) {
      await session.api.logout();
      await ref.read(serverRepositoryProvider).removeServer(session.server.id);
    }
    ref.invalidateSelf();
    await future;
  }
}

final authProvider = AsyncNotifierProvider<AuthController, AuraSession?>(AuthController.new);

/// Convenience: the backend of the signed-in session (ABS or AuraWeb), or
/// null when logged out. (The name predates AuraWeb support.)
final absApiProvider = Provider<AuraBackend?>((ref) => ref.watch(authProvider).value?.api);
