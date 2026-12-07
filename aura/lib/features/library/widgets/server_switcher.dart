// Server switcher: a circular avatar button (initial of the server name)
// that opens a frosted bottom sheet listing saved servers, with quick
// switching and an "Add server" action.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/aura_colors.dart';
import '../../../core/theme/aura_theme.dart';
import '../../../core/theme/aura_typography.dart';
import '../../../api/aura_backend.dart';
import '../../../core/widgets/frosted_container.dart';
import '../../../data/providers.dart';

class ServerSwitcherButton extends ConsumerWidget {
  const ServerSwitcherButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authProvider).value;
    final initial =
        (session?.server.name.isNotEmpty ?? false) ? session!.server.name[0].toUpperCase() : '?';
    return InkWell(
      onTap: () => _showSwitcher(context),
      customBorder: const CircleBorder(),
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(colors: AuraColors.activeGradient),
          // Ring sits outside a black gap so it reads as an avatar frame.
          border: Border.all(color: AuraColors.deepCanvas, width: 2),
        ),
        child: Text(initial,
            style: AuraTypography.labelMd.copyWith(color: AuraColors.deepCanvas)),
      ),
    );
  }

  void _showSwitcher(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => const _ServerSheet(),
    );
  }
}

class _ServerSheet extends ConsumerWidget {
  const _ServerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(serverRepositoryProvider);
    final servers = repo.getServers();
    final activeId = repo.getActiveServerId();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FrostedContainer(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('SERVERS', style: AuraTypography.labelSmDim, textAlign: TextAlign.center),
              const SizedBox(height: AuraSpacing.md),
              for (final server in servers)
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  leading: Icon(
                    server.id == activeId ? Icons.cloud_done_rounded : Icons.cloud_outlined,
                    color: server.id == activeId
                        ? AuraColors.geminiCyan
                        : AuraColors.onSurfaceVariant,
                  ),
                  title: Text(server.name, style: AuraTypography.bodyMd),
                  // Servers of both kinds can be saved side by side; say
                  // which is which.
                  subtitle: Text(
                      server.kind == BackendKind.auraweb
                          ? '${server.username} • AuraWeb'
                          : server.username,
                      style: AuraTypography.labelSmDim),
                  onTap: () async {
                    // Quick switch, then close the sheet.
                    await ref.read(authProvider.notifier).switchServer(server.id);
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
              const SizedBox(height: AuraSpacing.sm),
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  context.push('/login');
                },
                icon: const Icon(Icons.add_rounded, color: AuraColors.geminiCyan),
                label: Text('Add server',
                    style: AuraTypography.labelMd.copyWith(color: AuraColors.geminiCyan)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
