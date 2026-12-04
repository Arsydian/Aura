// The signed-in app shell: four top-level tabs (Library, Search, Stats,
// Settings) hosted in the AdaptiveScaffold — floating glass bottom bar on
// phones, navigation rail on tablets. Tabs live in an IndexedStack so each
// keeps its scroll position. The player's mini-bar docks into the shell once
// something is playing (Phase 5 injects it).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/widgets/adaptive_scaffold.dart';
import '../../core/widgets/aura_background.dart';
import '../library/library_home_screen.dart';
import '../player/widgets/mini_player.dart';
import '../search/search_screen.dart';
import '../settings/settings_screen.dart';
import '../stats/stats_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    // Android 13+ requires a runtime grant for POST_NOTIFICATIONS; without
    // it the media notification — which IS the lock-screen player and the
    // foreground-service anchor — is silently suppressed, and the OS can
    // freeze the app (stopping playback) minutes after the screen sleeps.
    // iOS needs no permission for its lock-screen now-playing controls.
    if (Platform.isAndroid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Permission.notification.request();
      });
    }
  }

  static const _destinations = [
    AuraDestination(icon: Icons.grid_view_rounded, label: 'Library'),
    AuraDestination(icon: Icons.search_rounded, label: 'Search'),
    AuraDestination(icon: Icons.insights_rounded, label: 'Stats'),
    AuraDestination(icon: Icons.settings_rounded, label: 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    return AuraBackground(
      child: AdaptiveScaffold(
        destinations: _destinations,
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        miniPlayer: const MiniPlayer(),
        body: IndexedStack(
          index: _tab,
          children: const [
            LibraryHomeScreen(),
            SearchScreen(),
            StatsScreen(),
            SettingsScreen(),
          ],
        ),
      ),
    );
  }
}
