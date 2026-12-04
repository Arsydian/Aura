// Tests for the multi-server registry: persistence, active switching, and
// token storage (with an in-memory fake for the platform keychain).
import 'package:aura/data/server_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_secure_storage.dart';

void main() {
  late ServerRepository repo;
  late FakeSecureStorage secure;

  const serverA = ServerConfig(
      id: 'a:u1', name: 'Home', url: 'http://a.test', username: 'kay');
  const serverB = ServerConfig(
      id: 'b:u1', name: 'Remote', url: 'https://b.test', username: 'kay');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    secure = FakeSecureStorage();
    repo = ServerRepository(await SharedPreferences.getInstance(), secure);
  });

  test('upsert adds a server and makes it active', () async {
    await repo.upsertServer(serverA);
    expect(repo.getServers().single.name, 'Home');
    expect(repo.getActiveServerId(), 'a:u1');
  });

  test('upsert with the same id replaces instead of duplicating', () async {
    await repo.upsertServer(serverA);
    await repo.upsertServer(serverA.copyWith(name: 'Renamed'));
    expect(repo.getServers(), hasLength(1));
    expect(repo.getServers().single.name, 'Renamed');
  });

  test('quick switching changes the active server', () async {
    await repo.upsertServer(serverA);
    await repo.upsertServer(serverB); // now active
    expect(repo.getActiveServer()?.id, 'b:u1');
    await repo.setActiveServerId('a:u1');
    expect(repo.getActiveServer()?.name, 'Home');
  });

  test('tokens round-trip through secure storage', () async {
    await repo.saveTokens('a:u1', 'access', 'refresh');
    final tokens = await repo.getTokens('a:u1');
    expect(tokens?.accessToken, 'access');
    expect(tokens?.refreshToken, 'refresh');
    expect(secure.data.keys.single, 'aura.tokens.a:u1');
  });

  test('clearing tokens keeps the server in the registry', () async {
    // What an expired session does: the entry survives so signing back in
    // only costs a password.
    await repo.upsertServer(serverA);
    await repo.saveTokens('a:u1', 'access', 'refresh');

    await repo.clearTokens('a:u1');

    expect(await repo.getTokens('a:u1'), isNull);
    expect(repo.getServers().single.id, 'a:u1');
    expect(repo.getActiveServerId(), 'a:u1');
  });

  test('removing a server clears tokens and falls back to another', () async {
    await repo.upsertServer(serverA);
    await repo.upsertServer(serverB);
    await repo.saveTokens('b:u1', 'access', null);
    await repo.removeServer('b:u1'); // was active
    expect(repo.getServers().single.id, 'a:u1');
    expect(repo.getActiveServerId(), 'a:u1');
    expect(await repo.getTokens('b:u1'), isNull);
  });
}
