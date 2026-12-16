import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../sound/ghost_dislikes.dart';
import '../../../sound/ghost_qr.dart';
import '../../../personalize/ghost_screen_awake.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../services/player/player_service.dart';
import '../../domain/entities/download_result.dart';
import '../../domain/entities/track_info.dart';
import 'gradient_progress_bar.dart';
import 'glass_popup_menu_button.dart';
import 'now_playing_equalizer.dart';
import 'queue_actions.dart';
import 'playlist_artwork.dart';
import 'source_image.dart';
import 'track_play_button.dart';
import '../providers/music_providers.dart';
import '../providers/track_selection_controller.dart';

enum _TrackResultAction {
  playNext,
  addToQueue,
  download,
  addToPlaylist,
  qr,
  dislike,
}

class TrackResultTile extends ConsumerStatefulWidget {
  const TrackResultTile({
    required this.track,
    required this.onOpenPlayer,
    this.queue,
    this.queueSourceId,
    this.onPlayTrack,
    this.preferCatalogArtwork = true,
    this.selectionScope,
    this.surfaceOpacity = 1,
    super.key,
  });

  final TrackInfo track;
  final VoidCallback onOpenPlayer;
  final List<TrackInfo>? queue;
  final String? queueSourceId;
  final Future<void> Function(TrackInfo track)? onPlayTrack;
  final bool preferCatalogArtwork;
  final Object? selectionScope;

  /// Multiplies the shared card fill opacity for local presentation contexts.
  final double surfaceOpacity;

  @override
  ConsumerState<TrackResultTile> createState() => _TrackResultTileState();
}

class _TrackResultTileState extends ConsumerState<TrackResultTile> {
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    GhostScreenAwake.glassSongs.addListener(_onGlassChanged);
  }

  @override
  void dispose() {
    GhostScreenAwake.glassSongs.removeListener(_onGlassChanged);
    super.dispose();
  }

  void _onGlassChanged() {
    if (mounted) setState(() {});
  }

  TrackInfo get track => widget.track;
  VoidCallback get onOpenPlayer => widget.onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final downloadState = ref.watch(
      downloadControllerProvider.select((tasks) => tasks[track.url]),
    );
    final strings = ref.watch(appStringsProvider);
    final scope = widget.selectionScope;
    final selection = scope == null
        ? null
        : ref.watch(trackSelectionProvider(scope));
    final selecting = selection?.active == true;
    final selected = selection?.contains(track) == true;
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          trackId: snapshot?.trackId,
          sourceUrl: snapshot?.sourceUrl,
          status: snapshot?.status,
        );
      }),
    );
    final matchesCurrent =
        playback.trackId == track.id || playback.sourceUrl == track.url;
    final isCurrent =
        matchesCurrent &&
        (playback.status == PlayerStatus.loading ||
            playback.status == PlayerStatus.playing ||
            playback.status == PlayerStatus.paused);
    final isPlaying = isCurrent && playback.status == PlayerStatus.playing;
    final identity = track.id.trim().isNotEmpty ? track.id : track.url;
    final colors = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(appCardRadius);
    final cardSurface = AppColors.cardSurfaceFor(context);
    final baseColor = cardSurface.withValues(
      alpha: cardSurface.a * widget.surfaceOpacity.clamp(0.0, 1.0).toDouble(),
    );
    final surfaceColor = selected
        ? Color.alphaBlend(colors.primary.withValues(alpha: 0.13), baseColor)
        : isCurrent || _hovered
        ? Color.alphaBlend(
            colors.onSurface.withValues(alpha: _hovered ? 0.09 : 0.075),
            baseColor,
          )
        : baseColor;
    final borderColor = selected || isCurrent || _hovered
        ? colors.primary
        : AppColors.cardBorderFor(context, solidInLiquidGlass: true);
    final artwork = preferredRemoteTrackArtworkSource(
      track,
      preferCatalogArtwork: widget.preferCatalogArtwork,
    );
    final glass = GhostScreenAwake.glassSongs.value;

    return GhostQueueSwipe(
      swipeKey: ValueKey('track-result-swipe-$identity'),
      enabled: AppPlatform.isMobile && !selecting,
      onAddToQueue: () => unawaited(
        ghostEnqueue(context, ref, remote: [track], playNext: false),
      ),
      onPlayNext: () => unawaited(
        ghostEnqueue(context, ref, remote: [track], playNext: true),
      ),
      child: MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AppCardGradientBorder(
        solidInLiquidGlass: true,
        emphasized: selected || isCurrent || _hovered,
        width: _hovered ? 1.4 : 1,
        child: AnimatedContainer(
          key: ValueKey(
            'track-result-surface-${track.id.isNotEmpty ? track.id : track.url}',
          ),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          clipBehavior: Clip.antiAlias,
          decoration: glass
              // Efecto vidrio (como AuraMusic): transparente, con un brillo
              // en diagonal y borde claro. Sin desenfoque: no pesa al
              // deslizar listas largas.
              ? BoxDecoration(
                  borderRadius: borderRadius,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: isCurrent ? 0.20 : 0.15),
                      Colors.white.withValues(alpha: 0.04),
                      Colors.white.withValues(alpha: 0.09),
                    ],
                    stops: const [0, 0.55, 1],
                  ),
                  border: Border.all(
                    color: selected || isCurrent
                        ? colors.primary
                        : Colors.white.withValues(alpha: 0.22),
                    width: _hovered ? 1.4 : 1,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x22000000),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                )
              : BoxDecoration(
                  color: surfaceColor,
                  borderRadius: borderRadius,
                  border: Border.all(color: borderColor, width: _hovered ? 1.4 : 1),
                ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: borderRadius,
              onLongPress: selection == null || selection.busy
                  ? null
                  : () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      selection.select(track);
                    },
              onTap: selecting
                  ? selection!.busy
                        ? null
                        : () => selection.toggle(track)
                  : () => _play(ref, openPlayer: true),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    Stack(
                      children: [
                        _Thumbnail(
                          url: artwork?.source,
                          fallbackUrl: artwork?.fallbackSource,
                        ),
                        if (isCurrent || _hovered)
                          NowPlayingEqualizerOverlay(
                            key: ValueKey('track-result-now-playing-$identity'),
                            isPlaying: isPlaying,
                            width: 46,
                            height: 18,
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MarqueeText(
                            track.title,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: isCurrent
                                      ? FontWeight.w800
                                      : FontWeight.w700,
                                  color: AppColors.contentTitleFor(context),
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${track.artist}  -  ${formatDuration(track.duration)}',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: AppColors.contentSubtitleFor(context),
                                ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (downloadState != null) ...[
                            const SizedBox(height: 5),
                            GradientProgressBar(
                              value: _visibleProgress(downloadState),
                              indeterminate: _isIndeterminate(downloadState),
                              height: 4,
                              colors: _progressColors(
                                context,
                                downloadState.status,
                              ),
                            ),
                            if (downloadState.errorMessage?.trim().isNotEmpty ==
                                true) ...[
                              const SizedBox(height: 4),
                              Text(
                                downloadState.errorMessage!.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                    ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (selecting)
                      Checkbox(
                        key: ValueKey('track-result-selection-$identity'),
                        value: selected,
                        onChanged: selection!.busy
                            ? null
                            : (_) => selection.toggle(track),
                      )
                    else ...[
                      TrackPlayButton(
                        key: ValueKey('track-result-play-$identity'),
                        tooltip: isPlaying ? strings.pause : strings.play,
                        isPlaying: isPlaying,
                        onPressed: () => _togglePlayback(ref),
                      ),
                      _TrackResultMenu(
                        key: ValueKey('track-result-menu-$identity'),
                        track: track,
                        strings: strings,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }

  Future<void> _play(WidgetRef ref, {bool openPlayer = false}) async {
    final Future<void> playFuture;
    if (widget.onPlayTrack case final onPlayTrack?) {
      playFuture = onPlayTrack(track);
    } else {
      final queue = widget.queue ?? [track];
      playFuture = ref
          .read(playerControllerProvider.notifier)
          .playRemote(track, queue: queue, queueSourceId: widget.queueSourceId);
    }
    if (openPlayer) {
      onOpenPlayer();
    }
    await playFuture;
  }

  Future<void> _togglePlayback(WidgetRef ref) async {
    final snapshot = ref.read(playerControllerProvider).value;
    final isCurrent =
        snapshot?.trackId == track.id || snapshot?.sourceUrl == track.url;
    final player = ref.read(playerControllerProvider.notifier);
    if (isCurrent && snapshot?.status == PlayerStatus.playing) {
      await player.pause();
      return;
    }
    if (isCurrent && snapshot?.status == PlayerStatus.paused) {
      await player.resume();
      return;
    }
    await _play(ref);
  }

  List<Color> _progressColors(
    BuildContext context,
    DownloadProgressStatus status,
  ) {
    return switch (status) {
      DownloadProgressStatus.failed => [
        Theme.of(context).colorScheme.error,
        const Color(0xFFFFA2A2),
      ],
      DownloadProgressStatus.completed => AppColors.downloadGradientFor(
        context,
      ),
      _ => AppColors.downloadGradientFor(context),
    };
  }

  double _visibleProgress(DownloadTaskState state) {
    return switch (state.status) {
      DownloadProgressStatus.queued => 0,
      DownloadProgressStatus.running => (state.progress ?? 0).clamp(0, 0.98),
      DownloadProgressStatus.completed => 1,
      DownloadProgressStatus.failed => (state.progress ?? 0).clamp(0, 1),
    };
  }

  bool _isIndeterminate(DownloadTaskState state) {
    return state.status == DownloadProgressStatus.queued ||
        (state.status == DownloadProgressStatus.running &&
            state.progress == null);
  }
}

class _TrackResultMenu extends ConsumerWidget {
  const _TrackResultMenu({
    required this.track,
    required this.strings,
    super.key,
  });

  final TrackInfo track;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compactMobile = AppPlatform.isMobile;
    final buttonSize = compactMobile ? 48.0 : 52.0;
    final buttonWidth = compactMobile ? 36.0 : 40.0;
    final iconSize = compactMobile ? 32.0 : 24.0;
    final menuIconColor = AppColors.menuIconFor(context);
    final downloadTask = ref.watch(
      downloadControllerProvider.select((tasks) => tasks[track.url]),
    );
    final canCancelDownload = downloadTask?.isCancellable == true;
    final disliked = GhostDislikes.instance.isDisliked(
      id: track.id,
      title: track.title,
      artist: track.artist,
    );

    return SizedBox(
      width: buttonWidth,
      height: buttonSize,
      child: GlassPopupMenuButton<_TrackResultAction>(
        tooltip: strings.moreOptions,
        padding: EdgeInsets.zero,
        iconSize: iconSize,
        child: Center(
          child: Icon(
            Icons.more_vert_rounded,
            size: iconSize,
            color: menuIconColor,
          ),
        ),
        onSelected: (action) {
          switch (action) {
            case _TrackResultAction.playNext:
              unawaited(
                ghostEnqueue(context, ref, remote: [track], playNext: true),
              );
            case _TrackResultAction.addToQueue:
              unawaited(
                ghostEnqueue(context, ref, remote: [track], playNext: false),
              );
            case _TrackResultAction.download:
              _toggleDownload(ref);
            case _TrackResultAction.addToPlaylist:
              unawaited(_addToPlaylist(context, ref));
            case _TrackResultAction.qr:
              unawaited(showGhostTrackQr(context, track));
            case _TrackResultAction.dislike:
              unawaited(_toggleDislike(context));
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: _TrackResultAction.playNext,
            child: Row(
              children: [
                Icon(ghostPlayNextIcon, color: menuIconColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    ghostPlayNextLabel(strings),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: _TrackResultAction.addToQueue,
            child: Row(
              children: [
                Icon(ghostAddToQueueIcon, color: menuIconColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    ghostAddToQueueLabel(strings),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: _TrackResultAction.download,
            child: Row(
              children: [
                Icon(
                  canCancelDownload
                      ? Icons.close_rounded
                      : Icons.download_rounded,
                  color: menuIconColor,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    canCancelDownload
                        ? strings.cancelDownload
                        : strings.download,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: _TrackResultAction.addToPlaylist,
            child: Row(
              children: [
                Icon(Icons.playlist_add_rounded, color: menuIconColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    strings.addToPlaylist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: _TrackResultAction.qr,
            child: Row(
              children: [
                Icon(Icons.qr_code_2_rounded, color: menuIconColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    strings.choose('Código QR', 'QR code'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: _TrackResultAction.dislike,
            child: Row(
              children: [
                Icon(
                  disliked
                      ? Icons.thumb_down_rounded
                      : Icons.thumb_down_outlined,
                  color: menuIconColor,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    disliked
                        ? strings.choose('Ya no me disgusta', 'Remove dislike')
                        : strings.choose('No me gusta', 'Dislike'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleDislike(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final nowDisliked = await GhostDislikes.instance.toggle(
      id: track.id,
      title: track.title,
      artist: track.artist,
    );
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            nowDisliked
                ? strings.choose(
                    'Listo, GhostMusic se la va a saltar.',
                    'Got it, GhostMusic will skip it.',
                  )
                : strings.choose('Ya puede volver a sonar.', 'It can play again.'),
          ),
        ),
      );
  }

  void _toggleDownload(WidgetRef ref) {
    final controller = ref.read(downloadControllerProvider.notifier);
    final task = ref.read(downloadControllerProvider)[track.url];
    if (task?.isCancellable == true) {
      unawaited(controller.cancelDownload(track.url));
      return;
    }
    unawaited(controller.downloadAudio(track));
  }

  Future<void> _addToPlaylist(BuildContext context, WidgetRef ref) =>
      ghostAddToPlaylists(context, ref, remote: track);
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.url, this.fallbackUrl});

  final String? url;
  final String? fallbackUrl;

  @override
  Widget build(BuildContext context) {
    // En la búsqueda ya no se muestra la calidad (solo en el reproductor y
    // en Biblioteca).
    return _artwork();
  }

  Widget _artwork() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(appArtworkRadius),
      child: SizedBox(
        width: 56,
        height: 56,
        child: ProportionalArtwork(
          source: url,
          fallbackSource: fallbackUrl,
          cacheWidth: 256,
          fallback: const ColoredBox(
            color: Color(0xFF202520),
            child: Icon(Icons.music_note_rounded),
          ),
        ),
      ),
    );
  }
}
