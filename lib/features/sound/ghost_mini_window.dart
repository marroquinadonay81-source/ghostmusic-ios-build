import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../services/spotify_canvas/youtube_clip_canvas.dart';
import '../music/domain/entities/local_track.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/providers/spotify_canvas_provider.dart';
import '../music/presentation/widgets/playlist_artwork.dart';
import '../music/presentation/widgets/source_image.dart';
import '../radio/ghost_live.dart';
import 'ghost_clip_video.dart';
import 'ghost_device_library.dart';
import 'ghost_sound.dart';
import 'ghost_video_audio.dart';

/// Mini reproductor flotante (Windows): la ventana de GhostMusic se encoge a
/// un cuadrito que queda encima de las demás aplicaciones, con la canción o
/// su video. La X la devuelve a su tamaño.
class GhostMiniWindow {
  GhostMiniWindow._();

  static const _channel = MethodChannel('ghost/desktop_window');
  static bool _busy = false;

  static bool get supported => !kIsWeb && Platform.isWindows;

  static Future<void> open() async {
    if (!supported || _busy || ghostMiniWindowOpen.value) return;
    _busy = true;
    try {
      // Primero se esconde la app grande (guardando su tamaño) y luego se
      // encoge la ventana: así no se reacomoda todo por gusto.
      ghostMiniWindowOpen.value = true;
      await WidgetsBinding.instance.endOfFrame;
      await _channel.invokeMethod<void>('enterMini', <String, Object>{
        'width': 380.0,
        'height': 380.0,
      });
    } on Object catch (error) {
      debugPrint('Mini reproductor: $error');
      ghostMiniWindowOpen.value = false;
    } finally {
      _busy = false;
    }
  }

  static Future<void> close() async {
    if (_busy || !ghostMiniWindowOpen.value) return;
    _busy = true;
    try {
      await _channel.invokeMethod<void>('exitMini');
      await WidgetsBinding.instance.endOfFrame;
    } on Object catch (error) {
      debugPrint('Mini reproductor: $error');
    } finally {
      ghostMiniWindowOpen.value = false;
      _busy = false;
    }
  }

  static void _native(String method) {
    unawaited(
      _channel.invokeMethod<void>(method).catchError((Object error) {
        debugPrint('Mini reproductor: $error');
      }),
    );
  }

  static void startDrag() => _native('miniDrag');
  static void startResize() => _native('miniResize');
}

/// Envuelve la app: con el mini reproductor abierto la app grande queda
/// escondida (sin perder dónde estabas) y se muestra el cuadrito.
class GhostMiniWindowHost extends StatefulWidget {
  const GhostMiniWindowHost({required this.child, super.key});

  final Widget child;

  @override
  State<GhostMiniWindowHost> createState() => _GhostMiniWindowHostState();
}

class _GhostMiniWindowHostState extends State<GhostMiniWindowHost> {
  Size? _fullSize;

  @override
  void initState() {
    super.initState();
    ghostMiniWindowOpen.addListener(_changed);
  }

  @override
  void dispose() {
    ghostMiniWindowOpen.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!GhostMiniWindow.supported) return widget.child;
    final open = ghostMiniWindowOpen.value;
    final media = MediaQuery.of(context);
    if (!open) _fullSize = media.size;
    final size = _fullSize ?? media.size;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: open,
          child: TickerMode(
            enabled: !open,
            child: ExcludeFocus(
              excluding: open,
              child: MediaQuery(
                data: media.copyWith(size: size),
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: size.width,
                  maxWidth: size.width,
                  minHeight: size.height,
                  maxHeight: size.height,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
        if (open)
          Positioned.fill(
            child: Overlay.wrap(child: const _GhostMiniPlayer()),
          ),
      ],
    );
  }
}

/// Botoncito para abrir el mini reproductor (solo en Windows).
class GhostMiniWindowButton extends StatelessWidget {
  const GhostMiniWindowButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!GhostMiniWindow.supported) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.only(left: 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color(0x99000000),
          shape: BoxShape.circle,
        ),
        child: _MiniButton(
          label: 'Mini reproductor',
          icon: Icons.picture_in_picture_alt_rounded,
          size: 17,
          onTap: GhostMiniWindow.open,
        ),
      ),
    );
  }
}

String _clock(Duration value) {
  final total = value.inSeconds < 0 ? 0 : value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = (total % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$seconds'
      : '$minutes:$seconds';
}

class _GhostMiniPlayer extends ConsumerStatefulWidget {
  const _GhostMiniPlayer();

  @override
  ConsumerState<_GhostMiniPlayer> createState() => _GhostMiniPlayerState();
}

class _GhostMiniPlayerState extends ConsumerState<_GhostMiniPlayer> {
  bool _hover = false;
  bool _volume = false;

  LocalTrack? _localTrack(String? trackId, String? sourceUrl) {
    final tracks =
        ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[];
    for (final track in tracks) {
      if (trackId != null && track.id == trackId) return track;
    }
    if (sourceUrl == null || sourceUrl.isEmpty) return null;
    for (final track in tracks) {
      if (track.sourceUrl == sourceUrl) return track;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // Sin la posición: esa cambia a cada rato y solo le importa a la barra.
    final song = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot =
            player.value ?? const PlayerSnapshot(status: PlayerStatus.idle);
        return (
          playing: snapshot.status == PlayerStatus.playing,
          title: snapshot.title ?? '',
          artist: snapshot.artist ?? '',
          trackId: snapshot.trackId,
          sourceUrl: snapshot.sourceUrl,
          thumbnail: snapshot.thumbnailUrl,
          duration: snapshot.duration ?? Duration.zero,
          external: snapshot.isExternal,
          shuffle: snapshot.shuffleEnabled,
          repeat: snapshot.repeatMode,
          direct: ghostIsDirectAudio(snapshot),
        );
      }),
    );
    final controller = ref.read(playerControllerProvider.notifier);
    final local = _localTrack(song.trackId, song.sourceUrl);
    final artwork = local == null
        ? null
        : preferredLocalTrackArtworkSource(local);
    final favorites = ref.watch(favoriteTrackIdsProvider);
    final externalId = song.external
        ? ghostExternalLibraryId(controller.ghostCurrentExternalTrack)
        : null;
    final favorite =
        favorites.contains(song.trackId) ||
        (local != null && favorites.contains(local.id)) ||
        (externalId != null && favorites.contains(externalId));

    return ListenableBuilder(
      listenable: GhostSoundSettings.instance,
      builder: (context, _) {
        final wantsVideo =
            GhostSoundSettings.instance.watchMode == GhostWatchMode.video &&
            !song.direct;
        return Material(
          color: Colors.black,
          child: MouseRegion(
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() {
              _hover = false;
              _volume = false;
            }),
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // Se arrastra desde cualquier parte.
                    onPanStart: (_) => GhostMiniWindow.startDrag(),
                    onDoubleTap: () => unawaited(GhostMiniWindow.close()),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  SourceImage(
                                    source: artwork?.source ?? song.thumbnail,
                                    fallbackSource:
                                        artwork?.fallbackSource ??
                                        song.thumbnail,
                                    cacheWidth: 800,
                                    fallback: const ColoredBox(
                                      color: Color(0xFF161616),
                                      child: Center(
                                        child: Icon(
                                          Icons.music_note_rounded,
                                          size: 64,
                                          color: Colors.white24,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (wantsVideo)
                                    _MiniVideo(
                                      track: SpotifyCanvasTrack(
                                        song.title,
                                        song.artist,
                                        song.duration,
                                      ),
                                      playing: song.playing,
                                    ),
                                  IgnorePointer(
                                    ignoring: !_hover,
                                    child: AnimatedOpacity(
                                      opacity: _hover ? 1 : 0,
                                      duration: const Duration(
                                        milliseconds: 160,
                                      ),
                                      child: _controls(
                                        controller,
                                        playing: song.playing,
                                        shuffle: song.shuffle,
                                        repeat: song.repeat,
                                        canVideo: !song.direct,
                                        video: wantsVideo,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        _MiniTimeline(showTimes: _hover),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 2, 10, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      song.title.isEmpty
                                          ? 'Nada sonando'
                                          : song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        height: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      song.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white60,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              _MiniButton(
                                label: 'Me gusta',
                                icon: favorite
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 24,
                                color: favorite
                                    ? Theme.of(context).colorScheme.primary
                                    : Colors.white,
                                onTap: song.title.isEmpty
                                    ? null
                                    : () => unawaited(
                                        controller.toggleCurrentFavorite(),
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Esquina para cambiarle el tamaño.
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpLeftDownRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => GhostMiniWindow.startResize(),
                      child: const SizedBox.square(dimension: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _controls(
    PlayerController controller, {
    required bool playing,
    required bool shuffle,
    required PlaybackRepeatMode repeat,
    required bool canVideo,
    required bool video,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: const BoxDecoration(color: Color(0xA6000000)),
      child: Stack(
        children: [
          Positioned(
            top: 4,
            left: 6,
            right: 4,
            child: Row(
              children: [
                if (canVideo)
                  _MiniButton(
                    label: video ? 'Ver la portada' : 'Ver el video',
                    icon: video
                        ? Icons.music_note_rounded
                        : Icons.smart_display_rounded,
                    onTap: () => GhostSoundSettings.instance.setWatchMode(
                      video ? GhostWatchMode.music : GhostWatchMode.video,
                    ),
                  )
                else
                  const SizedBox(width: 36),
                const Expanded(
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: 18,
                    color: Colors.white54,
                  ),
                ),
                _MiniButton(
                  label: 'Volver a la ventana grande',
                  icon: Icons.close_rounded,
                  onTap: () => unawaited(GhostMiniWindow.close()),
                ),
              ],
            ),
          ),
          Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MiniButton(
                    label: 'Volumen',
                    icon: Icons.volume_up_rounded,
                    color: _volume ? accent : Colors.white,
                    onTap: () => setState(() => _volume = !_volume),
                  ),
                  _MiniButton(
                    label: 'Aleatorio',
                    icon: Icons.shuffle_rounded,
                    color: shuffle ? accent : Colors.white70,
                    onTap: controller.toggleShuffle,
                  ),
                  _MiniButton(
                    label: 'Anterior',
                    icon: Icons.skip_previous_rounded,
                    size: 32,
                    onTap: () => unawaited(controller.playPrevious()),
                  ),
                  const SizedBox(width: 4),
                  Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => unawaited(controller.togglePlayPause()),
                      child: SizedBox.square(
                        dimension: 58,
                        child: Icon(
                          playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 36,
                          color: Colors.black,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  _MiniButton(
                    label: 'Siguiente',
                    icon: Icons.skip_next_rounded,
                    size: 32,
                    onTap: () => unawaited(controller.playNext()),
                  ),
                  _MiniButton(
                    label: 'Repetir',
                    icon: repeat == PlaybackRepeatMode.one
                        ? Icons.repeat_one_rounded
                        : Icons.repeat_rounded,
                    color: repeat == PlaybackRepeatMode.off
                        ? Colors.white70
                        : accent,
                    onTap: controller.cycleRepeatMode,
                  ),
                ],
              ),
            ),
          ),
          if (_volume)
            const Positioned(
              left: 24,
              right: 24,
              bottom: 12,
              child: _MiniVolume(),
            ),
        ],
      ),
    );
  }
}

/// El video de la canción dentro del cuadrito.
class _MiniVideo extends ConsumerWidget {
  const _MiniVideo({required this.track, required this.playing});

  final SpotifyCanvasTrack track;
  final bool playing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(spotifyCanvasUrlProvider(track));
    final url = result.value;
    if (url == null || !YouTubeClipCanvasResolver.isClip(url)) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          margin: const EdgeInsets.all(10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xB3000000),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            result.isLoading
                ? 'Buscando el video…'
                : 'Esta canción no tiene video',
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ),
      );
    }
    return ColoredBox(
      color: Colors.black,
      child: GhostClipVideo(
        key: ValueKey('mini-${url.removeFragment()}'),
        url: url,
        isPlaying: playing,
        mode: GhostClipMode.video,
        fit: BoxFit.contain,
        withSound: true,
      ),
    );
  }
}

class _MiniTimeline extends ConsumerStatefulWidget {
  const _MiniTimeline({required this.showTimes});

  final bool showTimes;

  @override
  ConsumerState<_MiniTimeline> createState() => _MiniTimelineState();
}

class _MiniTimelineState extends ConsumerState<_MiniTimeline> {
  double? _scrub;

  @override
  Widget build(BuildContext context) {
    final time = ref.watch(
      playerControllerProvider.select(
        (player) => (
          position: player.value?.position ?? Duration.zero,
          duration: player.value?.duration ?? Duration.zero,
        ),
      ),
    );
    final total = time.duration.inMilliseconds.toDouble();
    final current = _scrub ?? time.position.inMilliseconds.toDouble();
    final value = total <= 0 ? 0.0 : current.clamp(0.0, total).toDouble();
    const style = TextStyle(color: Colors.white70, fontSize: 11);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: Row(
        children: [
          if (widget.showTimes)
            Text(_clock(Duration(milliseconds: value.round())), style: style),
          Expanded(
            child: SizedBox(
              height: 16,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white24,
                  disabledActiveTrackColor: Colors.white24,
                  disabledInactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  overlayShape: SliderComponentShape.noOverlay,
                  thumbShape: widget.showTimes
                      ? const RoundSliderThumbShape(enabledThumbRadius: 6)
                      : SliderComponentShape.noThumb,
                ),
                child: Slider(
                  max: total <= 0 ? 1 : total,
                  value: value,
                  onChanged: total <= 0
                      ? null
                      : (next) => setState(() => _scrub = next),
                  onChangeEnd: (next) {
                    unawaited(
                      ref
                          .read(playerControllerProvider.notifier)
                          .seek(Duration(milliseconds: next.round()))
                          .whenComplete(() {
                            if (mounted) setState(() => _scrub = null);
                          }),
                    );
                  },
                ),
              ),
            ),
          ),
          if (widget.showTimes) Text(_clock(time.duration), style: style),
        ],
      ),
    );
  }
}

class _MiniVolume extends ConsumerWidget {
  const _MiniVolume();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songVolume = ref.watch(
      playerControllerProvider.select((player) => player.value?.volume ?? 1.0),
    );
    void change(double value) => unawaited(
      ref.read(playerControllerProvider.notifier).setVolume(value),
    );
    return ValueListenableBuilder<double?>(
      valueListenable: GhostVideoAudio.volume,
      builder: (context, videoVolume, _) {
        final value = (videoVolume ?? songVolume).clamp(0.0, 1.0).toDouble();
        return Listener(
          // También con la ruedita del mouse.
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              final step = event.scrollDelta.dy > 0 ? -0.05 : 0.05;
              change((value + step).clamp(0.0, 1.0).toDouble());
            }
          },
          child: SizedBox(
            height: 24,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white30,
                thumbColor: Colors.white,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              ),
              child: Slider(value: value, onChanged: change),
            ),
          ),
        );
      },
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.size = 22,
    this.color = Colors.white,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Material(
        type: MaterialType.transparency,
        child: InkResponse(
          onTap: onTap,
          radius: 20,
          child: SizedBox.square(
            dimension: size > 28 ? 42 : 36,
            child: Icon(icon, size: size, color: color),
          ),
        ),
      ),
    );
  }
}
