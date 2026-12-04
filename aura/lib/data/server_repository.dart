// Multi-server registry.
//
// Aura supports several ABS servers with quick switching. Non-secret config
// (id, name, URL, username, default library) lives in SharedPreferences as
// JSON; the token pair for each server lives in the platform keychain/
// keystore via flutter_secure_storage, keyed by server id.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Saved connection details for one ABS server (no secrets).
class ServerConfig {
  const ServerConfig({
    required this.id,
    required this.name,
    required this.url,
    required this.username,
    this.defaultLibraryId,
  });

  factory ServerConfig.fromJson(Map<String, dynamic> json) => ServerConfig(
        id: json['id'] as String,
        name: json['name'] as String,
        url: json['url'] as String,
        username: json['username'] as String? ?? '',
        defaultLibraryId: json['defaultLibraryId'] as String?,
      );

  final String id;

  /// Display name (defaults to the host, editable later in settings).
  final String name;

  /// Normalized base URL, no trailing slash.
  final String url;
  final String username;

  /// Library to open on launch for this server.
  final String? defaultLibraryId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'username': username,
        'defaultLibraryId': defaultLibraryId,
      };

  ServerConfig copyWith({String? name, String? defaultLibraryId}) => ServerConfig(
        id: id,
        name: name ?? this.name,
        url: url,
        username: username,
        defaultLibraryId: defaultLibraryId ?? this.defaultLibraryId,
      );
}

/// A server's secret token pair, stored in secure storage.
class ServerTokens {
  const ServerTokens({required this.accessToken, this.refreshToken});
  final String accessToken;
  final String? refreshToken;
}

class ServerRepository {
  ServerRepository(this._prefs, [FlutterSecureStorage? storage])
      : _secure = storage ?? const FlutterSecureStorage();

  static const _serversKey = 'aura.servers';
  static const _activeKey = 'aura.activeServerId';

  final SharedPreferences _prefs;
  final FlutterSecureStorage _secure;

  // ── Server list ───────────────────────────────────────────────────────────

  List<ServerConfig> getServers() {
    final raw = _prefs.getString(_serversKey);
    if (raw == null) return const [];
    return (jsonDecode(raw) as List<dynamic>)
        .map((e) => ServerConfig.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _saveServers(List<ServerConfig> servers) async {
    await _prefs.setString(_serversKey, jsonEncode([for (final s in servers) s.toJson()]));
  }

  /// Adds (or replaces) a server and makes it active. Matches by id, and
  /// also by URL+username so entries saved under an older id scheme are
  /// replaced instead of duplicated when the same account is re-added.
  Future<void> upsertServer(ServerConfig config) async {
    final servers = [...getServers()]
      ..removeWhere((s) =>
          s.id == config.id || (s.url == config.url && s.username == config.username));
    servers.add(config);
    await _saveServers(servers);
    await setActiveServerId(config.id);
  }

  Future<void> removeServer(String id) async {
    await _saveServers(getServers().where((s) => s.id != id).toList());
    await clearTokens(id);
    if (getActiveServerId() == id) {
      final remaining = getServers();
      await setActiveServerId(remaining.isEmpty ? null : remaining.first.id);
    }
  }

  // ── Active server ─────────────────────────────────────────────────────────

  String? getActiveServerId() => _prefs.getString(_activeKey);

  Future<void> setActiveServerId(String? id) async {
    if (id == null) {
      await _prefs.remove(_activeKey);
    } else {
      await _prefs.setString(_activeKey, id);
    }
  }

  ServerConfig? getActiveServer() {
    final id = getActiveServerId();
    if (id == null) return null;
    for (final s in getServers()) {
      if (s.id == id) return s;
    }
    return null;
  }

  // ── Tokens (secure storage) ───────────────────────────────────────────────

  Future<void> saveTokens(String serverId, String accessToken, String? refreshToken) async {
    await _secure.write(
      key: 'aura.tokens.$serverId',
      value: jsonEncode({'access': accessToken, 'refresh': refreshToken}),
    );
  }

  /// Drops a server's tokens but keeps it in the registry. Used when the
  /// server rejects the refresh token: the entry (URL, username, default
  /// library) survives so signing back in only costs a password.
  Future<void> clearTokens(String serverId) async {
    await _secure.delete(key: 'aura.tokens.$serverId');
  }

  Future<ServerTokens?> getTokens(String serverId) async {
    final raw = await _secure.read(key: 'aura.tokens.$serverId');
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final access = json['access'] as String?;
    if (access == null) return null;
    return ServerTokens(accessToken: access, refreshToken: json['refresh'] as String?);
  }
}
