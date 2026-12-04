// Settings tab: global playback speed, smart-resume rewind, server
// management, and sign-out. (Sleep-timer default and more arrive with the
// player in Phase 5.)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/responsive/breakpoints.dart';
import '../../core/utils/aura_log.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_theme.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/widgets/frosted_container.dart';
import '../../data/providers.dart';

/// The installed app version, straight from the platform package info so it
/// can never drift from the real build (a hardcoded string did).
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return 'v${info.version} (${info.buildNumber})';
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = AuraLayout.of(context);
    final settings = ref.watch(settingsProvider);
    final session = ref.watch(authProvider).value;

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.symmetric(horizontal: layout.screenMargin)
            .copyWith(top: 8, bottom: 140),
        children: [
          Text('Settings', style: AuraTypography.headlineLgMobile),
          const SizedBox(height: AuraSpacing.lg),

          // ── Playback ────────────────────────────────────────────────────
          Text('PLAYBACK', style: AuraTypography.labelSmDim),
          const SizedBox(height: AuraSpacing.md),
          FrostedContainer(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Playback speed — ${settings.playbackSpeed.toStringAsFixed(2)}x',
                    style: AuraTypography.bodyMd),
                Slider(
                  value: settings.playbackSpeed,
                  min: 0.5,
                  max: 3.0,
                  divisions: 25, // 0.1 steps
                  onChanged: (v) =>
                      ref.read(settingsProvider.notifier).setPlaybackSpeed(v),
                ),
                Text('Applies to everything you play.', style: AuraTypography.labelSmDim),
                const SizedBox(height: AuraSpacing.lg),
                Text(
                  settings.smartResumeMaxSeconds == 0
                      ? 'Smart resume — off'
                      : 'Smart resume — up to ${settings.smartResumeMaxSeconds}s',
                  style: AuraTypography.bodyMd,
                ),
                Slider(
                  value: settings.smartResumeMaxSeconds.toDouble(),
                  min: 0,
                  max: 60,
                  divisions: 60,
                  onChanged: (v) => ref
                      .read(settingsProvider.notifier)
                      .setSmartResumeMaxSeconds(v.round()),
                ),
                Text(
                  'Rewinds a little when you resume — more after long pauses, '
                  'up to this limit.',
                  style: AuraTypography.labelSmDim,
                ),
              ],
            ),
          ),
          const SizedBox(height: AuraSpacing.sectionGap),

          // ── Account ─────────────────────────────────────────────────────
          Text('SERVER', style: AuraTypography.labelSmDim),
          const SizedBox(height: AuraSpacing.md),
          FrostedContainer(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(children: [
              if (session != null)
                ListTile(
                  leading: const Icon(Icons.cloud_done_rounded, color: AuraColors.geminiCyan),
                  title: Text(session.server.name, style: AuraTypography.bodyMd),
                  subtitle: Text('${session.server.username} • ${session.server.url}',
                      style: AuraTypography.labelSmDim),
                ),
              ListTile(
                leading: const Icon(Icons.add_rounded, color: AuraColors.silverText),
                title: Text('Add another server', style: AuraTypography.bodyMd),
                onTap: () => context.push('/login'),
              ),
              ListTile(
                leading: const Icon(Icons.logout_rounded, color: AuraColors.geminiPink),
                title: Text('Sign out',
                    style: AuraTypography.bodyMd.copyWith(color: AuraColors.geminiPink)),
                onTap: () async {
                  await ref.read(authProvider.notifier).logout();
                },
              ),
            ]),
          ),
          const SizedBox(height: AuraSpacing.sectionGap),

          // ── Offline ─────────────────────────────────────────────────────
          Text('OFFLINE', style: AuraTypography.labelSmDim),
          const SizedBox(height: AuraSpacing.md),
          FrostedContainer(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ListTile(
              leading: const Icon(Icons.download_for_offline_outlined,
                  color: AuraColors.geminiCyan),
              title: Text('Downloads', style: AuraTypography.bodyMd),
              subtitle: Text(
                'Books kept on this device for offline listening',
                style: AuraTypography.labelSmDim,
              ),
              trailing: const Icon(Icons.chevron_right_rounded,
                  color: AuraColors.onSurfaceVariant),
              onTap: () => context.push('/downloads'),
            ),
          ),
          const SizedBox(height: AuraSpacing.sectionGap),

          // ── Diagnostics ─────────────────────────────────────────────────
          Text('DIAGNOSTICS', style: AuraTypography.labelSmDim),
          const SizedBox(height: AuraSpacing.md),
          FrostedContainer(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(children: [
              SwitchListTile(
                value: settings.debugLogging,
                activeThumbColor: AuraColors.geminiCyan,
                title: Text('Debug logging', style: AuraTypography.bodyMd),
                subtitle: Text(
                  'Records playback and server events to a log you can '
                  'share when reporting a problem. Errors are always recorded. '
                  'Logs include your server address and book identifiers — '
                  'never passwords or tokens.',
                  style: AuraTypography.labelSmDim,
                ),
                onChanged: (v) =>
                    ref.read(settingsProvider.notifier).setDebugLogging(v),
              ),
              ListTile(
                leading: const Icon(Icons.ios_share_rounded, color: AuraColors.silverText),
                title: Text('Share debug logs', style: AuraTypography.bodyMd),
                onTap: () async {
                  final files = await AuraLog.filesForSharing();
                  if (!context.mounted) return;
                  if (files.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('No logs recorded yet.')));
                    return;
                  }
                  await SharePlus.instance.share(ShareParams(
                    files: [for (final f in files) XFile(f, mimeType: 'text/plain')],
                    subject: 'Aura debug logs',
                  ));
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: AuraColors.onSurfaceVariant),
                title: Text('Clear logs', style: AuraTypography.bodyMd),
                onTap: () async {
                  await AuraLog.clear();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Logs cleared.')));
                  }
                },
              ),
            ]),
          ),
          const SizedBox(height: AuraSpacing.sectionGap),
          Center(
            child: Text(
              'Aura ${ref.watch(appVersionProvider).value ?? ''}',
              style: AuraTypography.labelSmDim,
            ),
          ),
        ],
      ),
    );
  }
}
