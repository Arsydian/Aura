// Signing out cleanly when the stored refresh token is dead.
//
// test/api/auth_refresh_test.dart covers the client half (which HTTP answers
// count as permanent). This covers the app half, end to end over a real
// socket: a restored session whose refresh is rejected must clear that
// server's tokens and leave authProvider with a NULL session — which is what
// the go_router redirect in lib/app.dart turns into a trip to /login.
//
// The regression it guards: the app used to keep the dead AuraSession, so
// every screen showed "could not load" forever with no way back to a login
// form except signing out by hand.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura/data/providers.dart';
import 'package:aura/data/server_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_secure_storage.dart';

/// An ABS stand-in that has forgotten us: every API call 401s (expired access
/// token) and /auth/refresh answers with [refreshStatus].
class _FakeAbs {
  _FakeAbs._(this._server, this.refreshStatus) {
    unawaited(_serve());
  }

  static Future<_FakeAbs> start({required int refreshStatus}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _FakeAbs._(server, refreshStatus);
  }

  final HttpServer _server;
  final int refreshStatus;
  int refreshCalls = 0;

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> _serve() async {
    await for (final request in _server) {
      final isRefresh = request.uri.path == '/auth/refresh';
      if (isRefresh) refreshCalls++;
      request.response
        ..statusCode = isRefresh ? refreshStatus : HttpStatus.unauthorized
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'expired'}));
      await request.response.close();
    }
  }

  Future<void> stop() => _server.close(force: true);
}

const _serverId = '127.0.0.1:u1';

void main() {
  late FakeSecureStorage secure;
  late ServerRepository repo;

  /// A container holding a restored session for [abs], as if the app had just
  /// launched with tokens in the keychain.
  Future<ProviderContainer> restoredSession(_FakeAbs abs) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    secure = FakeSecureStorage();
    repo = ServerRepository(prefs, secure);
    await repo.upsertServer(ServerConfig(
        id: _serverId, name: 'Home', url: abs.url, username: 'kay'));
    await repo.saveTokens(_serverId, 'stale-access', 'stored-refresh');

    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      serverRepositoryProvider.overrideWithValue(repo),
    ]);
    // Stand in for the widget tree so the notifier isn't disposed mid-test.
    container.listen(authProvider, (_, _) {});
    addTearDown(container.dispose);
    return container;
  }

  test('a 401 refresh signs the user out and drops the dead tokens', () async {
    final abs = await _FakeAbs.start(refreshStatus: HttpStatus.unauthorized);
    addTearDown(abs.stop);
    final container = await restoredSession(abs);

    final session = await container.read(authProvider.future);
    expect(session, isNotNull, reason: 'stored tokens restore a session');

    await expectLater(session!.api.getLibraries(), throwsA(anything));

    expect(container.read(authProvider).value, isNull,
        reason: 'a null session is what redirects the router to /login');
    expect(container.read(sessionExpiredProvider), isTrue,
        reason: 'the login screen explains why the user is back there');
    expect(await repo.getTokens(_serverId), isNull, reason: 'dead tokens go');
    expect(repo.getServers().single.id, _serverId,
        reason: 'the server itself is kept so re-login only needs a password');
  });

  test('a 403 refresh signs the user out too', () async {
    final abs = await _FakeAbs.start(refreshStatus: HttpStatus.forbidden);
    addTearDown(abs.stop);
    final container = await restoredSession(abs);

    final session = await container.read(authProvider.future);
    await expectLater(session!.api.getLibraries(), throwsA(anything));

    expect(container.read(authProvider).value, isNull);
    expect(await repo.getTokens(_serverId), isNull);
  });

  test('a rate-limited (429) refresh keeps the user signed in', () async {
    // Signing out here would throw away a perfectly good login: the server is
    // throttling us, and the same tokens will work again in two minutes.
    final abs = await _FakeAbs.start(refreshStatus: HttpStatus.tooManyRequests);
    addTearDown(abs.stop);
    final container = await restoredSession(abs);

    final session = await container.read(authProvider.future);
    await expectLater(session!.api.getLibraries(), throwsA(anything));

    expect(container.read(authProvider).value, same(session),
        reason: 'the session survives a throttled refresh');
    expect(container.read(sessionExpiredProvider), isFalse);
    expect((await repo.getTokens(_serverId))?.refreshToken, 'stored-refresh');
  });

  test('a 5xx refresh keeps the user signed in', () async {
    final abs = await _FakeAbs.start(refreshStatus: HttpStatus.badGateway);
    addTearDown(abs.stop);
    final container = await restoredSession(abs);

    final session = await container.read(authProvider.future);
    await expectLater(session!.api.getLibraries(), throwsA(anything));

    expect(container.read(authProvider).value, same(session));
    expect(await repo.getTokens(_serverId), isNotNull);
  });

  test('an unreachable server keeps the user signed in', () async {
    // Offline/hotel-wifi shape: nothing answers at all.
    final abs = await _FakeAbs.start(refreshStatus: HttpStatus.unauthorized);
    final container = await restoredSession(abs);
    final session = await container.read(authProvider.future);
    await abs.stop(); // the server goes away *after* the session is restored

    await expectLater(session!.api.getLibraries(), throwsA(anything));

    expect(container.read(authProvider).value, same(session));
    expect(await repo.getTokens(_serverId), isNotNull);
  });
}
