// ServerConfig.kind migration and AuraWeb secret storage: servers saved
// before AuraWeb support (no "kind" key) must load as Audiobookshelf, ABS
// token entries must be written exactly as before, and an AuraWeb server's
// service token and token expiry live only in secure storage.
import 'dart:convert';

import 'package:aura/api/aura_backend.dart';
import 'package:aura/data/server_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_secure_storage.dart';

void main() {
  late FakeSecureStorage secure;

  Future<ServerRepository> repoWith(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    return ServerRepository(await SharedPreferences.getInstance(), secure);
  }

  setUp(() => secure = FakeSecureStorage());

  group('ServerConfig.kind', () {
    test('a registry saved before AuraWeb support loads as ABS', () async {
      // Exactly what older builds wrote: no "kind" key.
      final repo = await repoWith({
        'aura.servers': jsonEncode([
          {
            'id': 'abs.example.com:u1',
            'name': 'Home',
            'url': 'https://abs.example.com',
            'username': 'kay',
            'defaultLibraryId': 'lib1',
          }
        ]),
        'aura.activeServerId': 'abs.example.com:u1',
      });

      final server = repo.getActiveServer()!;
      expect(server.kind, BackendKind.abs);
      expect(server.username, 'kay');
      expect(server.defaultLibraryId, 'lib1');
    });

    test('unknown or malformed kinds fall back to ABS', () {
      ServerConfig parse(Object? kind) => ServerConfig.fromJson(
          {'id': 'x', 'name': 'X', 'url': 'https://x.test', 'username': 'u', 'kind': kind});
      expect(parse('auraweb').kind, BackendKind.auraweb);
      expect(parse('abs').kind, BackendKind.abs);
      expect(parse('jellyfin').kind, BackendKind.abs);
      expect(parse(42).kind, BackendKind.abs);
      expect(parse(null).kind, BackendKind.abs);
    });

    test('an AuraWeb server round-trips through the registry', () async {
      final repo = await repoWith({});
      await repo.upsertServer(const ServerConfig(
        id: 'books.example.com:u1',
        name: 'books.example.com',
        url: 'https://books.example.com',
        username: 'Sam',
        kind: BackendKind.auraweb,
      ));

      final reloaded = (await repoWith({
        'aura.servers': (await SharedPreferences.getInstance()).getString('aura.servers')!,
      }))
          .getServers()
          .single;
      expect(reloaded.kind, BackendKind.auraweb);
      expect(reloaded.url, 'https://books.example.com');
    });

    test('copyWith keeps the kind', () {
      const server = ServerConfig(
          id: 'a', name: 'A', url: 'https://a.test', username: 'u', kind: BackendKind.auraweb);
      expect(server.copyWith(name: 'Renamed').kind, BackendKind.auraweb);
      expect(server.copyWith(defaultLibraryId: 'podcasts').kind, BackendKind.auraweb);
    });

    test('nothing secret is written to SharedPreferences', () async {
      final repo = await repoWith({});
      await repo.upsertServer(const ServerConfig(
          id: 'w:u1', name: 'W', url: 'https://w.test', username: 'Sam', kind: BackendKind.auraweb));
      await repo.saveTokens('w:u1', 'at1.secret', 'refresh-secret', expiresAt: 123);
      await repo.saveAccessCredentials(
          'w:u1', const AccessCredentials(clientId: 'cid', clientSecret: 'csecret'));

      final prefs = await SharedPreferences.getInstance();
      final everything = prefs.getKeys().map((k) => '${prefs.get(k)}').join();
      for (final secret in ['at1.secret', 'refresh-secret', 'csecret']) {
        expect(everything, isNot(contains(secret)));
      }
    });
  });

  group('secure storage', () {
    test('ABS token entries are written exactly as before (no expiresAt key)', () async {
      final repo = await repoWith({});
      await repo.saveTokens('a:u1', 'access', 'refresh');
      expect(jsonDecode(secure.data['aura.tokens.a:u1']!), {'access': 'access', 'refresh': 'refresh'});
      expect((await repo.getTokens('a:u1'))!.expiresAt, isNull);
    });

    test('AuraWeb token expiry round-trips', () async {
      final repo = await repoWith({});
      await repo.saveTokens('w:u1', 'at1.a', 'r1', expiresAt: 1796440900000);
      final tokens = (await repo.getTokens('w:u1'))!;
      expect(tokens.accessToken, 'at1.a');
      expect(tokens.refreshToken, 'r1');
      expect(tokens.expiresAt, 1796440900000);
    });

    test('service-token credentials round-trip under their own key', () async {
      final repo = await repoWith({});
      await repo.saveAccessCredentials(
          'w:u1', const AccessCredentials(clientId: 'cid.access', clientSecret: 'csecret'));
      final creds = (await repo.getAccessCredentials('w:u1'))!;
      expect(creds.clientId, 'cid.access');
      expect(creds.clientSecret, 'csecret');
      expect(secure.data.keys, ['aura.access.w:u1']);
      expect(await repo.getAccessCredentials('other'), isNull);
    });

    test('clearing tokens also drops the service token, keeping the server', () async {
      final repo = await repoWith({});
      await repo.upsertServer(const ServerConfig(
          id: 'w:u1', name: 'W', url: 'https://w.test', username: 'Sam', kind: BackendKind.auraweb));
      await repo.saveTokens('w:u1', 'at1.a', 'r1', expiresAt: 1);
      await repo.saveAccessCredentials('w:u1', const AccessCredentials(clientId: 'c', clientSecret: 's'));

      await repo.clearTokens('w:u1');

      expect(secure.data, isEmpty);
      expect(repo.getServers().single.kind, BackendKind.auraweb);
    });
  });
}
