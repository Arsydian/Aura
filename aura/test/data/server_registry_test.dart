// Server identity + registry behavior: two ABS instances on one host
// (different ports) must be distinct servers, and re-adding the same
// account must replace rather than duplicate.
import 'package:aura/data/providers.dart';
import 'package:aura/data/server_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('server identity', () {
    test('same host on different ports yields distinct ids', () {
      final a = AuthController.serverIdFor('http://10.0.0.5:13378', 'user-1');
      final b = AuthController.serverIdFor('http://10.0.0.5:13379', 'user-1');
      expect(a, isNot(b));
    });

    test('display name keeps a non-standard port, drops a default one', () {
      expect(AuthController.displayNameFor('http://10.0.0.5:13378'), '10.0.0.5:13378');
      expect(AuthController.displayNameFor('https://abs.example.com'), 'abs.example.com');
    });
  });

  group('ServerRepository.upsertServer', () {
    ServerConfig config(String id, String url, [String user = 'kay']) =>
        ServerConfig(id: id, name: url, url: url, username: user);

    test('keeps servers on the same host with different ports', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = ServerRepository(await SharedPreferences.getInstance());

      await repo.upsertServer(config('10.0.0.5:13378:u1', 'http://10.0.0.5:13378'));
      await repo.upsertServer(config('10.0.0.5:13379:u1', 'http://10.0.0.5:13379'));

      expect(repo.getServers(), hasLength(2));
      expect(repo.getActiveServerId(), '10.0.0.5:13379:u1');
    });

    test('replaces an entry saved under an older id scheme (same url+user)', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = ServerRepository(await SharedPreferences.getInstance());

      // Old format: host-only id.
      await repo.upsertServer(config('10.0.0.5:u1', 'http://10.0.0.5:13378'));
      // New format for the same account: replaces, not duplicates.
      await repo.upsertServer(config('10.0.0.5:13378:u1', 'http://10.0.0.5:13378'));

      final servers = repo.getServers();
      expect(servers, hasLength(1));
      expect(servers.single.id, '10.0.0.5:13378:u1');
    });

    test('same url with different accounts stay separate', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = ServerRepository(await SharedPreferences.getInstance());

      await repo.upsertServer(config('h:u1', 'http://10.0.0.5:13378', 'kay'));
      await repo.upsertServer(config('h:u2', 'http://10.0.0.5:13378', 'lee'));

      expect(repo.getServers(), hasLength(2));
    });
  });
}
