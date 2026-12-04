// User and authentication models for the AudioBookShelf API.
//
// ABS v2.26+ uses JWT auth: a short-lived `accessToken` (~12h) plus a
// long-lived `refreshToken`. Logging in with the `x-return-tokens: true`
// header returns both in the body (mobile clients can't use HTTP-only
// cookies). The legacy `token` field may still be present on older servers
// and is used as a fallback.
import 'media_progress.dart';

/// The authenticated ABS user, as returned by POST /login or GET /api/me.
class AbsUser {
  const AbsUser({
    required this.id,
    required this.username,
    required this.type,
    this.accessToken,
    this.refreshToken,
    this.legacyToken,
    this.mediaProgress = const [],
  });

  factory AbsUser.fromJson(Map<String, dynamic> json) {
    return AbsUser(
      id: json['id'] as String,
      username: json['username'] as String? ?? '',
      type: json['type'] as String? ?? 'user',
      accessToken: json['accessToken'] as String?,
      refreshToken: json['refreshToken'] as String?,
      legacyToken: json['token'] as String?,
      mediaProgress: (json['mediaProgress'] as List<dynamic>? ?? [])
          .map((e) => MediaProgress.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  final String id;
  final String username;

  /// 'root', 'admin', 'user', or 'guest'.
  final String type;

  /// Short-lived JWT (ABS >= 2.26). Preferred credential for requests.
  final String? accessToken;

  /// Long-lived token used to mint new access tokens via POST /auth/refresh.
  final String? refreshToken;

  /// Pre-2.26 permanent API token; fallback for older servers.
  final String? legacyToken;

  /// Per-item listening progress for this user (from GET /api/me).
  final List<MediaProgress> mediaProgress;

  /// The best token available for Authorization headers.
  String? get bearerToken => accessToken ?? legacyToken;
}

/// Result of a successful login: the user plus their default library.
class LoginResult {
  const LoginResult({required this.user, this.defaultLibraryId});

  factory LoginResult.fromJson(Map<String, dynamic> json) => LoginResult(
        user: AbsUser.fromJson(json['user'] as Map<String, dynamic>),
        defaultLibraryId: json['userDefaultLibraryId'] as String?,
      );

  final AbsUser user;
  final String? defaultLibraryId;
}
