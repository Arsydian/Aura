// Token-refresh discipline.
//
// These guard a production incident: a stale refresh token made the app
// machine-gun POST /auth/refresh until the ABS server's rate limiter locked
// the account out. Two causes, both covered here — the error interceptor
// refreshing in response to the refresh call itself (unbounded recursion),
// and one refresh per concurrently-failing request (a stampede against a
// server that rotates refresh tokens).
//
// The second group covers the follow-up fix: a PERMANENTLY failed refresh
// (401/403 — the token is dead or revoked) must report auth expiry so the app
// signs out to /login, while a TRANSIENT one (429, timeout, connection error,
// 5xx) must leave the session alone.
import 'dart:convert';
import 'dart:typed_data';

import 'package:aura/api/abs_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Serves 401 to any request not carrying [validToken], and counts how many
/// times /auth/refresh is hit.
class _AuthAdapter implements HttpClientAdapter {
  _AuthAdapter({this.refreshStatus = 200, this.refreshFailsWith});

  /// Status the refresh endpoint answers with (401/403 = dead or revoked
  /// refresh token, 429 = the server rate-limiting us, 5xx = a hiccup).
  final int refreshStatus;

  /// When set, the refresh call never gets an answer — it fails at the
  /// transport layer (timeout, dropped connection).
  final DioExceptionType? refreshFailsWith;

  int refreshCalls = 0;
  int dataCalls = 0;
  static const validToken = 'fresh-access';

  ResponseBody _json(Object body, int status) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? _,
      Future<void>? _) async {
    if (options.path == '/auth/refresh') {
      refreshCalls++;
      final transportFailure = refreshFailsWith;
      if (transportFailure != null) {
        throw DioException(requestOptions: options, type: transportFailure);
      }
      if (refreshStatus != 200) return _json({'error': 'nope'}, refreshStatus);
      return _json({
        'user': {
          'id': 'u1',
          'username': 'kay',
          'accessToken': validToken,
          'refreshToken': 'rotated-refresh',
        },
      }, 200);
    }
    dataCalls++;
    return options.headers['Authorization'] == 'Bearer $validToken'
        ? _json({'libraries': <dynamic>[]}, 200)
        : _json({'error': 'expired'}, 401);
  }

  @override
  void close({bool force = false}) {}
}

AbsApi _api(_AuthAdapter adapter, {AuthExpired? onAuthExpired}) {
  final dio = Dio()..httpClientAdapter = adapter;
  return AbsApi(
    baseUrl: 'http://abs.test',
    accessToken: 'stale-access',
    refreshToken: 'stored-refresh',
    onAuthExpired: onAuthExpired,
    dio: dio,
  );
}

void main() {
  test('a dead refresh token causes exactly ONE refresh attempt', () async {
    // Before the fix the interceptor saw the refresh call's own 401 and
    // refreshed again — recursing until the server rate-limited the account.
    final adapter = _AuthAdapter(refreshStatus: 401);
    final api = _api(adapter);

    await expectLater(api.getLibraries(), throwsA(isA<DioException>()));

    expect(adapter.refreshCalls, 1,
        reason: 'refreshing must never be triggered by the refresh call');
  });

  test('concurrent 401s share a single refresh, then all succeed', () async {
    final adapter = _AuthAdapter();
    final api = _api(adapter);

    // Startup shape: several calls in flight when the access token expires.
    await Future.wait([
      api.getLibraries(),
      api.getLibraries(),
      api.getLibraries(),
      api.getLibraries(),
      api.getLibraries(),
    ]);

    expect(adapter.refreshCalls, 1,
        reason: 'ABS rotates refresh tokens — a stampede spends the token '
            'once and the rest fail, which is what tripped the limiter');
  });

  test('a rate-limited (429) refresh backs off instead of retrying', () async {
    final adapter = _AuthAdapter(refreshStatus: 429);
    final api = _api(adapter);

    await expectLater(api.getLibraries(), throwsA(isA<DioException>()));
    expect(adapter.refreshCalls, 1);

    // Further traffic must not keep poking a server that is throttling us.
    await expectLater(api.getLibraries(), throwsA(isA<DioException>()));
    await expectLater(api.getMe(), throwsA(isA<DioException>()));
    expect(adapter.refreshCalls, 1,
        reason: 'still inside the backoff window');
  });

  test('a successful refresh retries the original request transparently',
      () async {
    final adapter = _AuthAdapter();
    final api = _api(adapter);

    await api.getLibraries();

    expect(adapter.refreshCalls, 1);
    expect(adapter.dataCalls, 2, reason: 'the 401, then the retry');
    expect(api.accessToken, _AuthAdapter.validToken);
  });

  // ── Permanent vs transient refresh failure ────────────────────────────────
  //
  // Getting this boundary wrong is a bug in either direction: keeping a dead
  // session strands the user on "could not load" with no way out, and signing
  // out on a blip throws away a perfectly good login over a bad tunnel.
  group('auth expiry', () {
    /// Runs one failing-refresh scenario, returning how many times the client
    /// reported the session as unrecoverable.
    Future<int> expiriesFor(_AuthAdapter adapter) async {
      var expiries = 0;
      final api = _api(adapter, onAuthExpired: () async => expiries++);
      await expectLater(api.getLibraries(), throwsA(isA<DioException>()));
      return expiries;
    }

    test('a 401 from /auth/refresh reports the session as expired', () async {
      expect(await expiriesFor(_AuthAdapter(refreshStatus: 401)), 1);
    });

    test('a 403 from /auth/refresh reports the session as expired', () async {
      // Revoked tokens (and API-key style rejections) come back 403.
      expect(await expiriesFor(_AuthAdapter(refreshStatus: 403)), 1);
    });

    test('the failing request carries AbsAuthExpiredException', () async {
      final api = _api(_AuthAdapter(refreshStatus: 401));
      await expectLater(
        api.getLibraries(),
        throwsA(isA<DioException>()
            .having((e) => e.error, 'error', isA<AbsAuthExpiredException>())),
        reason: 'auth expiry must be distinguishable from a failed load',
      );
    });

    test('expiry is reported once and stops all further refresh traffic',
        () async {
      final adapter = _AuthAdapter(refreshStatus: 401);
      var expiries = 0;
      final api = _api(adapter, onAuthExpired: () async => expiries++);

      await expectLater(api.getLibraries(), throwsA(isA<DioException>()));
      // Whatever was still in flight when the session died keeps arriving.
      await expectLater(api.getLibraries(), throwsA(isA<DioException>()));
      await expectLater(api.getMe(), throwsA(isA<DioException>()));

      expect(expiries, 1, reason: 'one sign-out, not one per failed request');
      expect(adapter.refreshCalls, 1,
          reason: 'a dead token must never be presented again');
    });

    test('a 429 keeps the session — the server is throttling, not rejecting',
        () async {
      final adapter = _AuthAdapter(refreshStatus: 429);
      var expiries = 0;
      final api = _api(adapter, onAuthExpired: () async => expiries++);

      await expectLater(api.getLibraries(), throwsA(isA<DioException>()));
      // Requests landing inside the backoff window skip the refresh call
      // altogether — that short-circuit must not read as a dead session
      // either (it used to throw AbsAuthExpiredException).
      await expectLater(api.getLibraries(), throwsA(isA<DioException>()));

      expect(expiries, 0, reason: 'throttled now, fine in two minutes');
      expect(adapter.refreshCalls, 1, reason: 'still inside the backoff window');
    });

    test('a timeout keeps the session', () async {
      expect(
        await expiriesFor(
            _AuthAdapter(refreshFailsWith: DioExceptionType.receiveTimeout)),
        0,
      );
    });

    test('a connection error keeps the session', () async {
      expect(
        await expiriesFor(
            _AuthAdapter(refreshFailsWith: DioExceptionType.connectionError)),
        0,
      );
    });

    test('a 5xx keeps the session', () async {
      expect(await expiriesFor(_AuthAdapter(refreshStatus: 502)), 0);
    });

    test('a transient failure leaves refresh available for the next try',
        () async {
      // A timed-out refresh must not poison the client: the very next request
      // is allowed to try again (unlike the 401 case above).
      final adapter =
          _AuthAdapter(refreshFailsWith: DioExceptionType.connectionError);
      final api = _api(adapter);

      await expectLater(api.getLibraries(), throwsA(isA<DioException>()));
      await expectLater(api.getLibraries(), throwsA(isA<DioException>()));

      expect(adapter.refreshCalls, 2);
    });
  });
}
