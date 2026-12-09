// Root widget: theme + router + auth-driven redirects.
//
// Routing rules:
//   * While the stored session is loading → splash.
//   * No session → /login.
//   * Session present and at splash or login → /home.
// The router refreshes whenever the auth state changes (login, logout,
// server switch), driven by a listenable bridged from Riverpod.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/theme/aura_colors.dart';
import 'core/theme/aura_theme.dart';
import 'core/widgets/aura_background.dart';
import 'api/aura_backend.dart';
import 'data/progress_providers.dart';
import 'data/providers.dart';
import 'features/item_detail/item_detail_screen.dart';
import 'features/library/library_browse_screen.dart';
import 'features/library/library_providers.dart';
import 'features/downloads/downloads_screen.dart';
import 'features/onboarding/login_screen.dart';
import 'features/player/now_playing_screen.dart';
import 'features/shell/home_shell.dart';

/// GoRouter wired to the auth state.
final routerProvider = Provider<GoRouter>((ref) {
  // Bump a ValueNotifier on every auth change so GoRouter re-evaluates
  // redirects without rebuilding the whole router.
  final refresh = ValueNotifier(0);
  ref.listen(authProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    refreshListenable: refresh,
    initialLocation: '/',
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final loggingIn = state.matchedLocation == '/login';
      final atSplash = state.matchedLocation == '/';

      // While auth is resolving, stay put on splash or login (a login
      // submission flips authProvider to loading — yanking the user off
      // /login mid-attempt would destroy the form and swallow errors).
      if (auth.isLoading) return (atSplash || loggingIn) ? null : '/';
      final signedIn = auth.value != null;

      if (!signedIn && !loggingIn) return '/login';
      if (signedIn && (atSplash || loggingIn)) {
        // Allow staying on /login when adding a *second* server: only
        // redirect when the user landed there implicitly (splash/startup).
        if (atSplash) return '/home';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const _SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/home', builder: (_, _) => const HomeShell()),
      GoRoute(
        path: '/item/:id',
        builder: (_, state) => ItemDetailScreen(itemId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/browse',
        builder: (_, state) => LibraryBrowseScreen(
          genre: state.uri.queryParameters['genre'],
          authorId: state.uri.queryParameters['authorId'],
          authorName: state.uri.queryParameters['author'],
          narrator: state.uri.queryParameters['narrator'],
          narratorId: state.uri.queryParameters['narratorId'],
          seriesId: state.uri.queryParameters['seriesId'],
          seriesName: state.uri.queryParameters['series'],
        ),
      ),
      GoRoute(path: '/player', builder: (_, _) => const NowPlayingScreen()),
      GoRoute(path: '/downloads', builder: (_, _) => const DownloadsScreen()),
    ],
  );
});

/// The root MaterialApp.
///
/// Also tells the active backend when the app comes and goes from the
/// foreground: AuraWeb polls for progress changes only while visible, and
/// catches up the moment the app is resumed. (ABS's socket ignores this.)
///
/// On resume the home shelves are refetched too, and on ABS the progress map
/// is caught up: the audio service can keep Aura's process alive for days,
/// and anything listened elsewhere in the meantime — or pushed over a socket
/// that dropped while in the background — would otherwise never show up in
/// Continue Listening.
class AuraApp extends ConsumerStatefulWidget {
  const AuraApp({super.key});

  @override
  ConsumerState<AuraApp> createState() => _AuraAppState();
}

class _AuraAppState extends ConsumerState<AuraApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: _catchUp,
      onHide: () => ref.read(absApiProvider)?.setForeground(false),
    );
  }

  void _catchUp() {
    final api = ref.read(absApiProvider);
    if (api == null) return;
    api.setForeground(true); // AuraWeb: catches up its own progress
    ref.invalidate(personalizedShelvesProvider);
    if (api.kind == BackendKind.abs) {
      ref.read(progressProvider.notifier).refreshFromServer();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Aura',
      debugShowCheckedModeBanner: false,
      theme: buildAuraTheme(),
      routerConfig: ref.watch(routerProvider),
    );
  }
}

/// Minimal splash shown while the stored session is restored at startup.
class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: AuraBackground(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The launch logo carries over from the native splash so the
              // brand stays on screen while the stored session is restored.
              Image(
                image: AssetImage('assets/branding/aura_logo.png'),
                width: 160,
                height: 160,
                filterQuality: FilterQuality.medium,
              ),
              SizedBox(height: 32),
              SizedBox(
                width: 32,
                height: 32,
                child:
                    CircularProgressIndicator(strokeWidth: 2.5, color: AuraColors.geminiCyan),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
