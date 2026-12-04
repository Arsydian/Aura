// The full-screen Now Playing view, matching the now_playing mockups:
//   * Environmental Aura background tinted by the cover's palette
//   * Large glowing cover art
//   * Title + narrator, current chapter label
//   * Liquid scrubber with glowing thumb and time labels
//   * Transport: previous chapter / -10s / play-pause orb / +30s / next chapter
//   * Bottom action row: speed, sleep timer, chapters
//
// Layouts: single column (phone & tablet portrait), two-pane (tablet
// landscape: cover left, controls right) per the iPad mockups.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/responsive/breakpoints.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_theme.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/aura_background.dart';
import '../../core/widgets/frosted_container.dart';
import '../../data/providers.dart';
import '../../player/sleep_timer.dart';
import '../library/widgets/cover_image.dart';
import 'cover_palette.dart';
import 'player_providers.dart';

class NowPlayingScreen extends ConsumerWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nowPlaying = ref.watch(playerControllerProvider);
    if (nowPlaying == null) {
      return Scaffold(
        body: AuraBackground(
          child: Center(
            child: Text('Nothing playing yet.', style: AuraTypography.bodyMdDim),
          ),
        ),
      );
    }

    final layout = AuraLayout.of(context);
    final palette = ref.watch(coverPaletteProvider(nowPlaying.coverItemId)).value ??
        AuraColors.activeGradient;

    return Scaffold(
      body: AuraBackground(
        colors: palette,
        intensity: 0.45,
        child: SafeArea(
          child: layout.isTabletLandscape
              ? Row(children: [
                  // Two-pane landscape: art on the left, controls right.
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(AuraSpacing.xl),
                      child: Center(child: _GlowingCover(nowPlaying: nowPlaying, palette: palette)),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(AuraSpacing.xl),
                      child: _ControlsColumn(nowPlaying: nowPlaying, palette: palette),
                    ),
                  ),
                ])
              : Padding(
                  padding: EdgeInsets.symmetric(horizontal: layout.screenMargin),
                  child: Column(children: [
                    const _CollapseRow(),
                    Expanded(
                      flex: 5,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: layout.isTablet ? 460 : 340),
                          child: _GlowingCover(nowPlaying: nowPlaying, palette: palette),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: _ControlsColumn(nowPlaying: nowPlaying, palette: palette),
                    ),
                  ]),
                ),
        ),
      ),
    );
  }
}

/// Collapse chevron at the top of the portrait layout.
class _CollapseRow extends StatelessWidget {
  const _CollapseRow();

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      IconButton(
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.expand_more_rounded, color: AuraColors.silverText, size: 30),
      ),
    ]);
  }
}

/// Cover art floating on a palette-tinted glow.
class _GlowingCover extends StatelessWidget {
  const _GlowingCover({required this.nowPlaying, required this.palette});

  final NowPlaying nowPlaying;
  final List<Color> palette;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AuraShapes.radiusLg),
          boxShadow: [
            BoxShadow(color: palette.first.withValues(alpha: 0.35), blurRadius: 70, spreadRadius: 6),
            if (palette.length > 1)
              BoxShadow(color: palette[1].withValues(alpha: 0.22), blurRadius: 110, spreadRadius: 16),
          ],
        ),
        child: CoverImage(itemId: nowPlaying.coverItemId, radius: AuraShapes.radiusLg),
      ),
    );
  }
}

/// Title, scrubber, transport, and the speed/sleep/chapters action row.
class _ControlsColumn extends ConsumerWidget {
  const _ControlsColumn({required this.nowPlaying, required this.palette});

  final NowPlaying nowPlaying;
  final List<Color> palette;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final playing = ref.watch(playerPlayingProvider).value ?? false;
    final buffering = ref.watch(playerBufferingProvider).value ?? false;
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final handlerChapter = nowPlaying.chapters.isEmpty
        ? null
        : nowPlaying.chapters
            .where((c) =>
                position.inMilliseconds / 1000.0 >= c.start &&
                position.inMilliseconds / 1000.0 < c.end)
            .firstOrNull;

    // The scrubber works in CHAPTER coordinates when chapters exist (seek
    // within the current chapter); otherwise across the whole book.
    final scrubStart = handlerChapter?.startDuration ?? Duration.zero;
    final scrubDuration = handlerChapter != null
        ? Duration(
            milliseconds:
                ((handlerChapter.end - handlerChapter.start) * 1000).round())
        : nowPlaying.duration;
    var scrubPosition = position - scrubStart;
    if (scrubPosition < Duration.zero) scrubPosition = Duration.zero;
    if (scrubPosition > scrubDuration) scrubPosition = scrubDuration;

    // Everything stays on screen — no scrolling. Groups are spaced with
    // spaceEvenly so the gaps compress on short screens instead of pushing
    // the action row off the bottom.
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        // ── Titles ─────────────────────────────────────────────────────────
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text(nowPlaying.title,
              style: AuraTypography.headlineLgMobile,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 6),
          Text(nowPlaying.author, style: AuraTypography.bodyMdDim, maxLines: 1),
          if (handlerChapter != null) ...[
            const SizedBox(height: 6),
            Text(handlerChapter.title.toUpperCase(), style: AuraTypography.labelSmDim),
          ],
        ]),

        // ── Scrubber (chapter-relative) ────────────────────────────────────
        Column(mainAxisSize: MainAxisSize.min, children: [
          _LiquidScrubber(
            position: scrubPosition,
            duration: scrubDuration,
            accent: palette.first,
            onSeek: (d) => controller.seek(scrubStart + d),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(formatClock(scrubPosition), style: AuraTypography.labelSmDim),
                Text('-${formatClock(scrubDuration - scrubPosition)}',
                    style: AuraTypography.labelSmDim),
              ],
            ),
          ),
        ]),

        // ── Transport ──────────────────────────────────────────────────────
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              onPressed: controller.previousChapter,
              icon: const Icon(Icons.skip_previous_rounded,
                  color: AuraColors.silverText, size: 32),
            ),
            IconButton(
              onPressed: controller.skipBack,
              icon: const Icon(Icons.replay_10_rounded,
                  color: AuraColors.silverText, size: 34),
            ),
            const SizedBox(width: 8),
            _PlayOrb(
                playing: playing,
                buffering: buffering,
                accent: palette.first,
                onTap: controller.togglePlayPause),
            const SizedBox(width: 8),
            IconButton(
              onPressed: controller.skipForward,
              icon: const Icon(Icons.forward_30_rounded,
                  color: AuraColors.silverText, size: 34),
            ),
            IconButton(
              onPressed: controller.nextChapter,
              icon: const Icon(Icons.skip_next_rounded,
                  color: AuraColors.silverText, size: 32),
            ),
          ],
        ),

        // ── Action row ─────────────────────────────────────────────────────
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _ActionChip(
              icon: Icons.speed_rounded,
              label: '${ref.watch(settingsProvider).playbackSpeed.toStringAsFixed(2)}x',
              onTap: () => _showSpeedSheet(context, ref),
            ),
            _ActionChip(
              icon: Icons.bedtime_outlined,
              label: switch (nowPlaying.sleepTimer.mode) {
                SleepTimerMode.off => 'Sleep',
                SleepTimerMode.duration =>
                  formatClock(nowPlaying.sleepTimer.remaining),
                SleepTimerMode.endOfChapter => 'Chapter end',
              },
              active: nowPlaying.sleepTimer.isActive,
              onTap: () => _showSleepSheet(context, ref),
            ),
            if (nowPlaying.chapters.isNotEmpty)
              _ActionChip(
                icon: Icons.list_rounded,
                label: 'Chapters',
                onTap: () => _showChaptersSheet(context, ref),
              ),
          ],
        ),
      ],
    );
  }

  void _showSpeedSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _SpeedSheet(),
    );
  }

  void _showSleepSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _SleepSheet(),
    );
  }

  void _showChaptersSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _ChaptersSheet(),
    );
  }
}

/// The big circular play/pause control with a breathing glow ring. While the
/// stream is loading/buffering the glow pulses to show audio is on its way.
class _PlayOrb extends StatefulWidget {
  const _PlayOrb({
    required this.playing,
    required this.buffering,
    required this.accent,
    required this.onTap,
  });

  final bool playing;
  final bool buffering;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_PlayOrb> createState() => _PlayOrbState();
}

class _PlayOrbState extends State<_PlayOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  @override
  void initState() {
    super.initState();
    if (widget.buffering) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_PlayOrb old) {
    super.didUpdateWidget(old);
    if (widget.buffering && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.buffering && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: widget.onTap,
      customBorder: const CircleBorder(),
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, child) {
          // Idle: steady glow. Buffering: the glow breathes between a tight
          // dim ring and a wide bright halo.
          final t = Curves.easeInOut.transform(_pulse.value);
          final alpha = widget.buffering ? 0.25 + 0.45 * t : 0.45;
          final blur = widget.buffering ? 18.0 + 30.0 * t : 30.0;
          final spread = widget.buffering ? 1.0 + 5.0 * t : 2.0;
          return Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AuraColors.surfaceContainerLow,
              border: Border.all(color: AuraColors.glassBorder),
              boxShadow: [
                BoxShadow(
                    color: widget.accent.withValues(alpha: alpha),
                    blurRadius: blur,
                    spreadRadius: spread),
              ],
            ),
            child: child,
          );
        },
        child: Icon(
          widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          color: AuraColors.silverText,
          size: 44,
        ),
      ),
    );
  }
}

/// Scrubber with a gradient track and a glowing circular thumb.
class _LiquidScrubber extends StatelessWidget {
  const _LiquidScrubber({
    required this.position,
    required this.duration,
    required this.accent,
    required this.onSeek,
  });

  final Duration position;
  final Duration duration;
  final Color accent;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final max = duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        activeTrackColor: accent,
        inactiveTrackColor: AuraColors.surfaceContainerHighest,
        thumbColor: accent,
        overlayColor: accent.withValues(alpha: 0.2),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8, elevation: 4),
      ),
      child: Slider(
        value: position.inMilliseconds.toDouble().clamp(0.0, max),
        max: max,
        onChanged: (v) => onSeek(Duration(milliseconds: v.round())),
      ),
    );
  }
}

/// Pill action chip in the bottom row (speed / sleep / chapters).
class _ActionChip extends StatelessWidget {
  const _ActionChip(
      {required this.icon, required this.label, required this.onTap, this.active = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final color = active ? AuraColors.geminiCyan : AuraColors.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: active ? AuraColors.geminiCyan : AuraColors.outlineVariant, width: 0.5),
        ),
        child: Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Text(label, style: AuraTypography.labelMd.copyWith(color: color)),
        ]),
      ),
    );
  }
}

// ── Bottom sheets ────────────────────────────────────────────────────────────

class _SpeedSheet extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(settingsProvider).playbackSpeed;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FrostedContainer(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('PLAYBACK SPEED', style: AuraTypography.labelSmDim),
            const SizedBox(height: 8),
            Text('${speed.toStringAsFixed(2)}x', style: AuraTypography.headlineLgMobile),
            Slider(
              value: speed,
              min: 0.5,
              max: 3.0,
              divisions: 25,
              onChanged: (v) =>
                  ref.read(playerControllerProvider.notifier).setSpeed(v),
            ),
            Wrap(spacing: 8, children: [
              for (final preset in [0.75, 1.0, 1.25, 1.5, 2.0])
                ActionChip(
                  backgroundColor: speed == preset
                      ? AuraColors.chipFill(AuraColors.geminiCyan)
                      : Colors.transparent,
                  shape: const StadiumBorder(side: BorderSide(color: AuraColors.outlineVariant)),
                  label: Text('${preset}x',
                      style: AuraTypography.labelMd.copyWith(
                          color: speed == preset
                              ? AuraColors.geminiCyan
                              : AuraColors.silverText)),
                  onPressed: () =>
                      ref.read(playerControllerProvider.notifier).setSpeed(preset),
                ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _SleepSheet extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final timer = ref.watch(playerControllerProvider)?.sleepTimer ??
        const SleepTimerState.off();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FrostedContainer(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('SLEEP TIMER', style: AuraTypography.labelSmDim),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final preset in sleepTimerPresets)
                ActionChip(
                  shape: const StadiumBorder(side: BorderSide(color: AuraColors.outlineVariant)),
                  label: Text('${preset.inMinutes} min', style: AuraTypography.labelMd),
                  onPressed: () {
                    controller.setSleepTimer(SleepTimerState.duration(preset));
                    Navigator.of(context).pop();
                  },
                ),
              ActionChip(
                shape: const StadiumBorder(side: BorderSide(color: AuraColors.outlineVariant)),
                label: Text('End of chapter', style: AuraTypography.labelMd),
                onPressed: () {
                  controller.setSleepTimer(const SleepTimerState.endOfChapter());
                  Navigator.of(context).pop();
                },
              ),
            ]),
            if (timer.isActive) ...[
              const SizedBox(height: 16),
              TextButton(
                onPressed: () {
                  controller.setSleepTimer(const SleepTimerState.off());
                  Navigator.of(context).pop();
                },
                child: Text('Cancel timer',
                    style: AuraTypography.labelMd.copyWith(color: AuraColors.geminiPink)),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _ChaptersSheet extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nowPlaying = ref.watch(playerControllerProvider);
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    if (nowPlaying == null) return const SizedBox.shrink();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FrostedContainer(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: ListView(
            shrinkWrap: true,
            children: [
              Center(child: Text('CHAPTERS', style: AuraTypography.labelSmDim)),
              const SizedBox(height: 8),
              for (final chapter in nowPlaying.chapters)
                Builder(builder: (context) {
                  final posSeconds = position.inMilliseconds / 1000.0;
                  final isCurrent = posSeconds >= chapter.start && posSeconds < chapter.end;
                  return ListTile(
                    dense: true,
                    leading: isCurrent
                        ? const Icon(Icons.graphic_eq_rounded,
                            color: AuraColors.geminiCyan, size: 20)
                        : const SizedBox(width: 20),
                    title: Text(chapter.title,
                        style: AuraTypography.bodyMd.copyWith(
                            color: isCurrent
                                ? AuraColors.geminiCyan
                                : AuraColors.silverText)),
                    trailing: Text(formatClock(chapter.startDuration),
                        style: AuraTypography.labelSmDim),
                    onTap: () {
                      ref
                          .read(playerControllerProvider.notifier)
                          .seek(chapter.startDuration);
                      Navigator.of(context).pop();
                    },
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }
}
