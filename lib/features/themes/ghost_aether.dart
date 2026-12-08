// Reproductor estilo "Constelación" (inspirado en AETHER): negro, blanco,
// tipografía con serifa, dial tipo reloj para el progreso, portadas tratadas
// (mono, semitono, ASCII, píxel) y letras en tres formas: Verso,
// Constelaciones y Línea escrita a mano.
//
// Código propio de GhostMusic: solo se tomaron las ideas visuales.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/cached_artwork_image_provider.dart';
import '../../services/player/player_service.dart';
import '../music/domain/entities/lyrics_document.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/widgets/source_image.dart';
import '../sound/ghost_ios_back.dart';
import '../sound/ghost_lyrics_translate_kit.dart';
import '../sound/ghost_license.dart';
import '../sound/ghost_speed.dart';
import 'ghost_themes.dart';

const _serif = 'EB Garamond';
const _script = 'Pinyon Script';
const _sans = 'Montserrat';
const _signal = Color(0xFFFF3B30);
const _grey = Color(0xFF9A9A9A);
const _dim = Color(0xFF5E5E5E);

// ---------------------------------------------------------------------------
// Preferencias
// ---------------------------------------------------------------------------

enum GhostCoverTreatment {
  original('Original'),
  mono('Mono'),
  halftone('Semitono'),
  ascii('ASCII'),
  pixel('Píxel');

  const GhostCoverTreatment(this.label);
  final String label;
}

enum GhostLyricsStyle {
  classic('Clásico', 'Las letras de siempre de GhostMusic'),
  verse('Verso', 'Página de letras: cada palabra se ilumina al cantarse'),
  constellations(
    'Constelaciones',
    'Cada palabra es una estrella en un cielo nocturno',
  ),
  line('Línea', 'La canción escrita a mano, en una línea blanca');

  const GhostLyricsStyle(this.label, this.description);
  final String label;
  final String description;
}

class GhostAetherPrefs {
  GhostAetherPrefs._();

  static final ValueNotifier<GhostCoverTreatment> cover =
      ValueNotifier(GhostCoverTreatment.original);
  static final ValueNotifier<GhostLyricsStyle> lyrics =
      ValueNotifier(GhostLyricsStyle.classic);

  static const _coverKey = 'ghost_aether_cover_v1';
  static const _lyricsKey = 'ghost_aether_lyrics_v1';
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final c = prefs.getString(_coverKey);
      final l = prefs.getString(_lyricsKey);
      cover.value = GhostCoverTreatment.values.firstWhere(
        (e) => e.name == c,
        orElse: () => GhostCoverTreatment.original,
      );
      lyrics.value = GhostLyricsStyle.values.firstWhere(
        (e) => e.name == l,
        orElse: () => GhostLyricsStyle.classic,
      );
    } catch (_) {}
  }

  static Future<void> setCover(GhostCoverTreatment value) async {
    cover.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_coverKey, value.name);
    } catch (_) {}
  }

  static Future<void> setLyrics(GhostLyricsStyle value) async {
    lyrics.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lyricsKey, value.name);
    } catch (_) {}
  }
}

/// Abre las letras con el estilo elegido (Verso / Constelaciones / Línea).
Future<void> openGhostAetherLyrics(BuildContext context) {
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 380),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (context, animation, secondary) =>
          const GhostAetherLyricsPage(),
      transitionsBuilder: (context, animation, secondary, child) =>
          FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
            child: child,
          ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Reloj de reproducción: avanza suave entre los avisos del reproductor.
// ---------------------------------------------------------------------------

class _SongClock {
  Duration _base = Duration.zero;
  int _baseAtUs = 0;
  bool _playing = false;

  void update(Duration position, bool playing, int nowUs) {
    if (position != _base || playing != _playing) {
      _base = position;
      _baseAtUs = nowUs;
      _playing = playing;
    }
  }

  /// Canción nueva: empieza desde lo que diga el reproductor, sin arrastrar
  /// el avance de la anterior.
  void reset(Duration position, bool playing, int nowUs) {
    _base = position;
    _baseAtUs = nowUs;
    _playing = playing;
  }

  int msAt(int nowUs) {
    if (!_playing) return _base.inMilliseconds;
    // Solo se adelanta un poco entre avisos del reproductor: si el audio se
    // detiene o cambia de canción, la aguja no sigue corriendo sola.
    final elapsed = ((nowUs - _baseAtUs) ~/ 1000).clamp(0, 1500);
    return _base.inMilliseconds + elapsed;
  }
}

int _nowUs() => DateTime.now().microsecondsSinceEpoch;

// ---------------------------------------------------------------------------
// Diseño del reproductor
// ---------------------------------------------------------------------------

class GhostAetherPlayerLayout extends ConsumerStatefulWidget {
  const GhostAetherPlayerLayout({
    super.key,
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.hasTrack,
    required this.onCollapse,
    required this.onToggleQueue,
    required this.onOpenLyrics,
    this.onOpenArtist,
    this.artworkWrapper,
    this.videoBehind = false,
  });

  /// Hay un video (Canvas / Video de YouTube) a pantalla completa detrás:
  /// el fondo negro se vuelve un velo para que se vea.
  final bool videoBehind;
  final PlayerSnapshot snapshot;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final bool hasTrack;
  final VoidCallback? onCollapse;
  final VoidCallback onToggleQueue;
  final VoidCallback onOpenLyrics;
  final VoidCallback? onOpenArtist;
  final Widget Function(Widget child)? artworkWrapper;

  @override
  ConsumerState<GhostAetherPlayerLayout> createState() =>
      _GhostAetherPlayerLayoutState();
}

class _GhostAetherPlayerLayoutState
    extends ConsumerState<GhostAetherPlayerLayout> {
  String? _treatmentHint;
  Timer? _hintTimer;

  @override
  void dispose() {
    _hintTimer?.cancel();
    super.dispose();
  }

  void _cycleCover() {
    HapticFeedback.selectionClick();
    final values = GhostCoverTreatment.values;
    final next = values[(GhostAetherPrefs.cover.value.index + 1) % values.length];
    unawaited(GhostAetherPrefs.setCover(next));
    setState(() => _treatmentHint = next.label);
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _treatmentHint = null);
    });
  }

  void _openConstellationSphere() {
    HapticFeedback.mediumImpact();
    final queueState = ref.read(playbackQueueProvider);
    if (queueState.entries.isEmpty) {
      setState(() => _treatmentHint = 'Sin más canciones en la cola');
      _hintTimer?.cancel();
      _hintTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(() => _treatmentHint = null);
      });
      return;
    }
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Esfera de constelación',
      barrierColor: Colors.black.withValues(alpha: 0.72),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, _, _) => _ConstellationQueueSphereOverlay(
        queueState: queueState,
        currentArtwork: widget.artworkSource,
        currentFallbackArtwork: widget.artworkFallbackSource,
        onSelectIndex: (index) {
          Navigator.of(dialogContext).pop();
          HapticFeedback.lightImpact();
          unawaited(
            ref.read(playerControllerProvider.notifier).playQueueIndex(index),
          );
        },
        onClose: () => Navigator.of(dialogContext).pop(),
      ),
      transitionBuilder: (context, anim, _, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.78, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ghostTheme = ref.watch(ghostVisualThemeProvider);
    final bgAsset = ghostIllustratedBackdropAsset(
      ghostTheme,
      playerVisible: true,
      homeTabVisible: false,
    );
    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Builder(
          builder: (ctx) => _buildAether(
            ctx,
            ghostTheme: ghostTheme,
            hasCustomBg: bgAsset != null || widget.videoBehind,
          ),
        ),
      ),
    );
    if (widget.videoBehind) {
      return ColoredBox(color: const Color(0x8C000000), child: content);
    }
    if (bgAsset != null) {
      final scrim = ghostTheme == GhostVisualTheme.phantom
          ? const Color(0x38060D0F)
          : const Color(0x6E070B10);
      return Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF0A1416)),
          Image.asset(
            bgAsset,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: MediaQuery.sizeOf(context).shortestSide < 650 ? 720 : null,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
          ),
          ColoredBox(color: scrim),
          content,
        ],
      );
    }
    // En PC la ventana es ancha: el reproductor queda centrado como columna.
    return ColoredBox(color: Colors.black, child: content);
  }

  Widget _buildAether(
    BuildContext context, {
    required GhostVisualTheme ghostTheme,
    required bool hasCustomBg,
  }) {
    final phantom = ghostTheme == GhostVisualTheme.phantom;
    final pixel = ghostTheme == GhostVisualTheme.pixel;
    final ghostBall = ghostTheme == GhostVisualTheme.ghostBall;
    final controller = ref.read(playerControllerProvider.notifier);
    final s = widget.snapshot;
    final playing = s.status == PlayerStatus.playing;
    final loading = s.status == PlayerStatus.loading;
    final padding = MediaQuery.paddingOf(context);
    final title = (s.title ?? '').trim();
    final artist = (s.artist ?? '').trim();
    final album = (s.album ?? '').trim();

    return ColoredBox(
      color: hasCustomBg ? Colors.transparent : Colors.black,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final dialHeight = math.min(w * 0.5, 210.0);
          return Padding(
            padding: EdgeInsets.only(top: padding.top + 6),
            child: Column(
              children: [
                // Encabezado.
                SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      _RoundIcon(
                        icon: Icons.keyboard_arrow_down_rounded,
                        onTap: widget.onCollapse,
                        label: 'Cerrar',
                      ),
                      // iPhone: la velocidad va a la par del botón de cerrar.
                      if (ghostIsIos) ...[
                        const SizedBox(width: 6),
                        const GhostSpeedButton(
                          color: Colors.white,
                          compact: true,
                        ),
                      ],
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'REPRODUCIENDO',
                              style: const TextStyle(
                                fontFamily: _sans,
                                fontSize: 10,
                                letterSpacing: 2.2,
                                fontWeight: FontWeight.w600,
                                color: _grey,
                              ),
                            ),
                            if (album.isNotEmpty)
                              Text(
                                album,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: _serif,
                                  fontStyle: FontStyle.italic,
                                  fontSize: 12,
                                  color: _dim,
                                ),
                              ),
                            const GhostRemoteDevicePill(),
                          ],
                        ),
                      ),
                      _RoundIcon(
                        icon: Icons.queue_music_rounded,
                        onTap: widget.onToggleQueue,
                        label: 'Cola',
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
                // Portada.
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 14, 22, 10),
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: GestureDetector(
                          onTap: _cycleCover,
                          onLongPress: _openConstellationSphere,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              (() {
                                final cover = GhostArtworkFrame(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: SizedBox.expand(
                                      child: ValueListenableBuilder<GhostCoverTreatment>(
                                        valueListenable: GhostAetherPrefs.cover,
                                        builder: (context, treatment, _) =>
                                            GhostTreatedArtwork(
                                              source: widget.artworkSource,
                                              fallbackSource:
                                                  widget.artworkFallbackSource,
                                              treatment: treatment,
                                            ),
                                      ),
                                    ),
                                  ),
                                );
                                return widget.artworkWrapper?.call(cover) ?? cover;
                              })(),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 44,
                                child: AnimatedOpacity(
                                  opacity: _treatmentHint == null ? 0 : 1,
                                  duration: const Duration(milliseconds: 220),
                                  child: Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.6),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: Colors.white24,
                                          width: 0.6,
                                        ),
                                      ),
                                      child: Text(
                                        (_treatmentHint ?? '').toUpperCase(),
                                        style: const TextStyle(
                                          fontFamily: _sans,
                                          fontSize: 10,
                                          letterSpacing: 2,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // Título y artista.
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    children: [
                      Text(
                        title.isEmpty ? 'SIN REPRODUCCIÓN' : title.toUpperCase(),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: _serif,
                          fontSize: 21,
                          height: 1.15,
                          letterSpacing: 1.6,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: widget.onOpenArtist,
                        child: Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: _serif,
                            fontStyle: FontStyle.italic,
                            fontSize: 16,
                            color: _grey,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // Controles.
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _RoundIcon(
                      icon: Icons.shuffle_rounded,
                      lit: s.shuffleEnabled,
                      onTap: widget.hasTrack ? controller.toggleShuffle : null,
                      label: 'Aleatorio',
                    ),
                    const SizedBox(width: 18),
                    _RoundIcon(
                      icon: Icons.auto_awesome_outlined,
                      onTap: widget.hasTrack ? widget.onOpenLyrics : null,
                      label: 'Letras',
                    ),
                    const SizedBox(width: 18),
                    GestureDetector(
                      onTap: widget.hasTrack
                          ? () {
                              HapticFeedback.lightImpact();
                              unawaited(controller.togglePlayPause());
                            }
                          : null,
                      child: Container(
                        width: 62,
                        height: 62,
                        decoration: BoxDecoration(
                          color: phantom
                              ? const Color(0xFFE6FFF6)
                              : (pixel
                                    ? const Color(0xFFFFE066)
                                    : (ghostBall
                                          ? const Color(0xFFFFCA28)
                                          : Colors.white)),
                          shape: BoxShape.circle,
                          boxShadow: phantom
                              ? const [
                                  BoxShadow(
                                    color: Color(0x668CFFDA),
                                    blurRadius: 18,
                                    spreadRadius: 1,
                                  ),
                                ]
                              : (pixel
                                    ? const [
                                        BoxShadow(
                                          color: Color(0x77FFD54F),
                                          blurRadius: 18,
                                          spreadRadius: 1,
                                        ),
                                      ]
                                    : (ghostBall
                                          ? const [
                                              BoxShadow(
                                                color: Color(0x88FF8F00),
                                                blurRadius: 20,
                                                spreadRadius: 1,
                                              ),
                                            ]
                                          : null)),
                        ),
                        child: loading
                            ? const Padding(
                                padding: EdgeInsets.all(20),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black,
                                ),
                              )
                            : Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 34,
                                color: Colors.black,
                              ),
                      ),
                    ),
                    const SizedBox(width: 18),
                    _RoundIcon(
                      icon: Icons.lyrics_outlined,
                      onTap: widget.hasTrack
                          ? () => _showLyricsStylePicker(context)
                          : null,
                      label: 'Estilo de letras',
                    ),
                    const SizedBox(width: 18),
                    _RoundIcon(
                      icon: s.repeatMode == PlaybackRepeatMode.one
                          ? Icons.repeat_one_rounded
                          : Icons.repeat_rounded,
                      lit: s.repeatMode != PlaybackRepeatMode.off,
                      onTap: widget.hasTrack ? controller.cycleRepeatMode : null,
                      label: 'Repetir',
                    ),
                  ],
                ),
                // Dial.
                SizedBox(
                  height: dialHeight + padding.bottom,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: padding.bottom),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          left: 46,
                          right: 46,
                          // El segundo actual se lee aquí directo del
                          // reproductor (cada ~0,5 s): la pantalla del
                          // reproductor no se redibuja con cada segundo, y por
                          // eso la aguja se quedaba pegada o volvía a cero.
                          child: Consumer(
                            builder: (context, ref, _) {
                              final live = ref.watch(
                                currentPlaybackPositionProvider,
                              );
                              return GhostClockDial(
                                trackKey:
                                    '${s.trackId}|${s.queueEntryId}|${s.title}',
                                position: live,
                                duration: s.duration ?? Duration.zero,
                                playing: playing,
                                theme: ghostTheme,
                                onSeek: (d) => unawaited(controller.seek(d)),
                              );
                            },
                          ),
                        ),
                        Positioned(
                          left: 6,
                          bottom: 10,
                          child: _RoundIcon(
                            icon: Icons.skip_previous_rounded,
                            size: 30,
                            onTap: widget.hasTrack
                                ? () => unawaited(controller.playPrevious())
                                : null,
                            label: 'Anterior',
                          ),
                        ),
                        Positioned(
                          right: 6,
                          bottom: 10,
                          child: _RoundIcon(
                            icon: Icons.skip_next_rounded,
                            size: 30,
                            onTap: widget.hasTrack
                                ? () => unawaited(controller.playNext())
                                : null,
                            label: 'Siguiente',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

Future<void> _showLyricsStylePicker(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF0D0D0D),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => const GhostLyricsStylePicker(),
  );
}

/// Selector de estilo de letras (también se usa en Ajustes).
class GhostLyricsStylePicker extends StatelessWidget {
  const GhostLyricsStylePicker({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
        child: ValueListenableBuilder<GhostLyricsStyle>(
          valueListenable: GhostAetherPrefs.lyrics,
          builder: (context, current, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Cómo se dibujan las letras',
                style: TextStyle(
                  fontFamily: _serif,
                  fontSize: 22,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              for (final style in GhostLyricsStyle.values)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    unawaited(GhostAetherPrefs.setLyrics(style));
                  },
                  leading: Icon(
                    current == style
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    color: current == style ? Colors.white : _dim,
                  ),
                  title: Text(
                    style.label,
                    style: const TextStyle(
                      fontFamily: _serif,
                      fontSize: 18,
                      color: Colors.white,
                    ),
                  ),
                  subtitle: Text(
                    style.description,
                    style: const TextStyle(fontSize: 12, color: _grey),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.icon,
    required this.onTap,
    required this.label,
    this.lit = false,
    this.size = 22,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String label;
  final bool lit;
  final double size;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        radius: 26,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(
            icon,
            size: size,
            color: !enabled
                ? _dim
                : lit
                ? Colors.white
                : Colors.white.withValues(alpha: 0.78),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dial tipo reloj
// ---------------------------------------------------------------------------

class GhostClockDial extends StatefulWidget {
  const GhostClockDial({
    super.key,
    required this.position,
    required this.duration,
    required this.playing,
    required this.onSeek,
    this.trackKey,
    this.theme = GhostVisualTheme.none,
  });

  final Duration position;
  final Duration duration;
  final bool playing;
  final ValueChanged<Duration> onSeek;
  final String? trackKey;
  final GhostVisualTheme theme;

  @override
  State<GhostClockDial> createState() => _GhostClockDialState();
}

class _GhostClockDialState extends State<GhostClockDial>
    with SingleTickerProviderStateMixin {
  static ui.Image? _snoopyImage;
  static bool _snoopyLoading = false;

  final _clock = _SongClock();
  late final Ticker _ticker;
  final _progress = ValueNotifier<double>(0);
  double? _scrub;
  int _lastMark = -1;
  int _lastSecond = -1;
  int _lastTickUs = 0;

  void _ensureSnoopyImage() {
    if (widget.theme != GhostVisualTheme.comic ||
        _snoopyImage != null ||
        _snoopyLoading) {
      return;
    }
    _snoopyLoading = true;
    unawaited(() async {
      try {
        final data = await rootBundle.load('assets/themes/comic_snoopy_dial.png');
        final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(),
          targetWidth: 420,
        );
        final frame = await codec.getNextFrame();
        _snoopyImage = frame.image;
        if (mounted) setState(() {});
      } catch (_) {
        _snoopyLoading = false;
      }
    }());
  }

  @override
  void initState() {
    super.initState();
    _ensureSnoopyImage();
    _clock.update(widget.position, widget.playing, _nowUs());
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant GhostClockDial oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.theme != widget.theme) {
      _ensureSnoopyImage();
    }
    if (oldWidget.trackKey != widget.trackKey) {
      _scrub = null;
      _clock.reset(widget.position, widget.playing, _nowUs());
      _progress.value = widget.duration.inMilliseconds <= 0
          ? 0
          : (widget.position.inMilliseconds / widget.duration.inMilliseconds)
                .clamp(0.0, 1.0);
      return;
    }
    _clock.update(widget.position, widget.playing, _nowUs());
  }

  void _onTick(Duration _) {
    final now = _nowUs();
    // 12 cuadros por segundo bastan para la aguja: ahorra batería.
    if (now - _lastTickUs < 83000 && _scrub == null) return;
    _lastTickUs = now;
    final total = widget.duration.inMilliseconds;
    final value = _scrub ??
        (total <= 0 ? 0.0 : (_clock.msAt(now) / total).clamp(0.0, 1.0));
    _progress.value = value;
    final second = (value * total) ~/ 1000;
    if (second != _lastSecond) {
      _lastSecond = second;
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _progress.dispose();
    super.dispose();
  }

  double? _fractionAt(Offset local, Size size) {
    final geo = _DialGeometry(size);
    final v = local - geo.pivot;
    final d = v.distance;
    if (d < geo.radius * 0.55 || d > geo.radius * 1.25) return null;
    var a = math.atan2(-v.dy, v.dx);
    if (a < 0) a = v.dx < 0 ? math.pi : 0;
    return (1 - a / math.pi).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration;
    final shownMs = ((_scrub ?? _progress.value) * total.inMilliseconds).round();
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) {
            final f = _fractionAt(d.localPosition, size);
            if (f == null || total <= Duration.zero) return;
            HapticFeedback.lightImpact();
            setState(() => _scrub = f);
          },
          onPanUpdate: (d) {
            if (_scrub == null) return;
            final f = _fractionAt(d.localPosition, size);
            if (f == null) return;
            final mark = (f * 12).floor();
            if (mark != _lastMark) {
              _lastMark = mark;
              HapticFeedback.selectionClick();
            }
            setState(() => _scrub = f);
            _progress.value = f;
          },
          onPanEnd: (_) {
            final f = _scrub;
            if (f == null) return;
            HapticFeedback.lightImpact();
            widget.onSeek(Duration(milliseconds: (f * total.inMilliseconds).round()));
            _clock.update(
              Duration(milliseconds: (f * total.inMilliseconds).round()),
              widget.playing,
              _nowUs(),
            );
            setState(() => _scrub = null);
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _DialPainter(
                      _progress,
                      scrubbing: _scrub != null,
                      theme: widget.theme,
                      snoopyImage: _snoopyImage,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 26,
                child: Column(
                  children: [
                    Text(
                      _clockText(Duration(milliseconds: shownMs)),
                      style: TextStyle(
                        fontFamily: _serif,
                        fontSize: 24,
                        color: Colors.white.withValues(
                          alpha: _scrub != null ? 1 : 0.92,
                        ),
                      ),
                    ),
                    Text(
                      total > Duration.zero
                          ? '−${_clockText(total - Duration(milliseconds: shownMs))}'
                          : '',
                      style: const TextStyle(
                        fontFamily: _sans,
                        fontSize: 11,
                        color: _grey,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

String _clockText(Duration d) {
  if (d.isNegative) d = Duration.zero;
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

class _DialGeometry {
  _DialGeometry(Size size)
    : pivot = Offset(size.width / 2, size.height - 6),
      radius = math.max(
        1.0,
        math.min(size.width / 2 - 14, size.height - 6 - 14),
      );

  final Offset pivot;
  final double radius;
}

class _DialPainter extends CustomPainter {
  _DialPainter(
    this.progress, {
    required this.scrubbing,
    this.theme = GhostVisualTheme.none,
    this.snoopyImage,
  }) : super(repaint: progress);

  final ValueListenable<double> progress;
  final bool scrubbing;
  final GhostVisualTheme theme;
  final ui.Image? snoopyImage;
  static const _marks = 60;

  @override
  void paint(Canvas canvas, Size size) {
    final geo = _DialGeometry(size);
    final r = geo.radius;
    final pivot = geo.pivot;
    final shown = progress.value;
    if (theme == GhostVisualTheme.phantom) {
      paintPhantomPumpkinDial(
        canvas,
        pivot,
        r,
        shown,
        scrubbing: scrubbing,
      );
      return;
    }
    if (theme == GhostVisualTheme.pixel) {
      paintPixelCoinDial(
        canvas,
        pivot,
        r,
        shown,
        scrubbing: scrubbing,
      );
      return;
    }
    if (theme == GhostVisualTheme.ghostBall) {
      paintGhostBallDragonDial(
        canvas,
        pivot,
        r,
        shown,
        scrubbing: scrubbing,
      );
      return;
    }
    if (theme == GhostVisualTheme.comic) {
      _paintComicSnoopyDial(
        canvas,
        pivot,
        r,
        shown,
        image: snoopyImage,
        scrubbing: scrubbing,
      );
      return;
    }
    final minor = Paint()
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    final major = Paint()
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i <= _marks; i += 1) {
      final f = i / _marks;
      final a = math.pi * (1 - f);
      final dir = Offset(math.cos(a), -math.sin(a));
      final isMajor = i % 5 == 0;
      final from = pivot + dir * (r - (isMajor ? 13 : 6));
      final to = pivot + dir * r;
      final passed = f <= shown;
      final paint = isMajor ? major : minor;
      paint.color = Colors.white.withValues(
        alpha: isMajor ? (passed ? 0.92 : 0.4) : (passed ? 0.58 : 0.18),
      );
      canvas.drawLine(from, to, paint);
    }
    final inner = r - 13 - 7;
    canvas.drawArc(
      Rect.fromCircle(center: pivot, radius: inner),
      math.pi,
      math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.08),
    );
    // La aguja roja.
    final a = math.pi * (1 - shown);
    final dir = Offset(math.cos(a), -math.sin(a));
    final foot = pivot + dir * (r * 0.74);
    canvas.drawLine(
      foot,
      pivot + dir * (r + 7),
      Paint()
        ..color = _signal
        ..strokeWidth = scrubbing ? 2.4 : 1.8
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(foot, 2.6, Paint()..color = _signal);
  }

  @override
  bool shouldRepaint(covariant _DialPainter old) =>
      old.scrubbing != scrubbing ||
      old.theme != theme ||
      old.snoopyImage != snoopyImage;
}

void _paintComicSnoopyDial(
  Canvas canvas,
  Offset pivot,
  double r,
  double shown, {
  required ui.Image? image,
  required bool scrubbing,
}) {
  final clamped = shown.clamp(0.0, 1.0);
  final innerR = math.max(12.0, r - 18.0);
  final domeRect = Rect.fromCircle(center: pivot, radius: innerR);
  final domePath = Path()
    ..moveTo(pivot.dx - innerR, pivot.dy)
    ..arcTo(domeRect, math.pi, math.pi, false)
    ..close();

  // Rectángulo destino que encaja la cara de Snoopy limpia dentro del semicírculo.
  final destRect = Rect.fromLTRB(
    pivot.dx - innerR * 1.02,
    pivot.dy - innerR * 1.04,
    pivot.dx + innerR * 1.02,
    pivot.dy + innerR * 0.08,
  );

  // 1. Base tenue con silueta de Snoopy esperando completarse.
  canvas.drawPath(
    domePath,
    Paint()
      ..shader = ui.Gradient.radial(
        pivot - Offset(0, innerR * 0.4),
        innerR * 1.15,
        const [Color(0x4038BDF8), Color(0x550F2940), Color(0x7807111C)],
        const [0.0, 0.65, 1.0],
      ),
  );
  if (image != null) {
    final srcRect = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas.save();
    canvas.clipPath(domePath);
    canvas.drawImageRect(
      image,
      srcRect,
      destRect,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Colors.white.withValues(alpha: 0.22),
    );
    canvas.restore();
  }
  canvas.drawArc(
    domeRect,
    math.pi,
    math.pi,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x457DD3FC),
  );

  // 2. Cuña progresiva que va completando la cara de Snoopy conforme camina la aguja.
  if (clamped > 0.002) {
    final sweep = math.pi * clamped;
    final wedgePath = Path()
      ..moveTo(pivot.dx, pivot.dy)
      ..arcTo(
        Rect.fromCircle(center: pivot, radius: innerR + 14),
        math.pi,
        sweep,
        false,
      )
      ..close();

    canvas.save();
    canvas.clipPath(domePath);
    canvas.clipPath(wedgePath);
    if (image != null) {
      final srcRect = Rect.fromLTWH(
        0,
        0,
        image.width.toDouble(),
        image.height.toDouble(),
      );
      canvas.drawImageRect(
        image,
        srcRect,
        destRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
    } else {
      canvas.drawPath(
        domePath,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, pivot.dy - innerR),
            Offset(0, pivot.dy),
            const [Color(0xFF7DD3FC), Color(0xFFFEF08A)],
          ),
      );
    }

    // Sombra sutil en la base para que el tiempo (2:53 / -0:05) siempre se lea nítido.
    canvas.drawRect(
      Rect.fromLTWH(
        pivot.dx - innerR,
        pivot.dy - innerR * 0.44,
        innerR * 2,
        innerR * 0.46,
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, pivot.dy - innerR * 0.44),
          Offset(0, pivot.dy),
          const [Color(0x0007121E), Color(0xC807121E)],
        ),
    );
    canvas.restore();

    // Arco celeste-dorado luminoso siguiendo la aguja.
    canvas.drawArc(
      domeRect,
      math.pi,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x667DD3FC)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawArc(
      domeRect,
      math.pi,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFAFEF08A),
    );
  }

  // 3. Marcas del reloj.
  const marks = 60;
  final minor = Paint()
    ..strokeWidth = 1.0
    ..strokeCap = StrokeCap.round;
  final major = Paint()
    ..strokeWidth = 1.5
    ..strokeCap = StrokeCap.round;
  for (var i = 0; i <= marks; i += 1) {
    final f = i / marks;
    final a = math.pi * (1 - f);
    final dir = Offset(math.cos(a), -math.sin(a));
    final isMajor = i % 5 == 0;
    final from = pivot + dir * (r - (isMajor ? 13 : 6));
    final to = pivot + dir * r;
    final passed = f <= clamped;
    final paint = isMajor ? major : minor;
    paint.color = passed
        ? (isMajor ? const Color(0xFAFEF08A) : const Color(0xC27DD3FC))
        : Colors.white.withValues(alpha: isMajor ? 0.36 : 0.18);
    canvas.drawLine(from, to, paint);
  }

  // 4. Aguja celeste y dorada brillante.
  final a = math.pi * (1 - clamped);
  final dir = Offset(math.cos(a), -math.sin(a));
  final foot = pivot + dir * (r * 0.72);
  final tip = pivot + dir * (r + 7);
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0x997DD3FC)
      ..strokeWidth = scrubbing ? 6.0 : 4.5
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = scrubbing ? 2.5 : 1.9
      ..strokeCap = StrokeCap.round,
  );
  canvas.drawCircle(
    foot,
    4.6,
    Paint()
      ..color = const Color(0x99FDE047)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawCircle(foot, 2.8, Paint()..color = const Color(0xFFFFFFFF));
}

// ---------------------------------------------------------------------------
// Portadas tratadas: Original, Mono, Semitono, ASCII y Píxel.
// ---------------------------------------------------------------------------

class GhostTreatedArtwork extends StatefulWidget {
  const GhostTreatedArtwork({
    super.key,
    required this.source,
    required this.fallbackSource,
    required this.treatment,
  });

  final String? source;
  final String? fallbackSource;
  final GhostCoverTreatment treatment;

  @override
  State<GhostTreatedArtwork> createState() => _GhostTreatedArtworkState();
}

class _LumaGrid {
  _LumaGrid(this.size, this.values);
  final int size;
  final Float32List values;
  double at(int x, int y) => values[y * size + x];
}

class _GhostTreatedArtworkState extends State<GhostTreatedArtwork> {
  static final Map<String, _LumaGrid> _cache = {};
  _LumaGrid? _grid;
  String? _loadingKey;
  bool _built = false;

  @override
  void initState() {
    super.initState();
    _ensureGrid();
  }

  @override
  void didUpdateWidget(covariant GhostTreatedArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.treatment != widget.treatment) {
      _ensureGrid();
    }
  }

  ImageProvider<Object>? _provider(String? source) {
    final s = source?.trim();
    if (s == null || s.isEmpty) return null;
    if (s.startsWith('http://') || s.startsWith('https://')) {
      return CachedArtworkImageProvider(s);
    }
    if (s.startsWith('/') || s.startsWith('file:')) {
      final path = s.startsWith('file:') ? Uri.parse(s).toFilePath() : s;
      return FileImage(File(path));
    }
    return null;
  }

  void _ensureGrid() {
    final t = widget.treatment;
    if (t == GhostCoverTreatment.original || t == GhostCoverTreatment.mono) {
      return;
    }
    final source = widget.source ?? widget.fallbackSource;
    final cells = 96;
    final key = '${source ?? ''}#$cells';
    final cached = _cache[key];
    if (cached != null) {
      if (_grid != cached) {
        _grid = cached;
        if (_built) setState(() {});
      }
      return;
    }
    if (_loadingKey == key) return;
    _loadingKey = key;
    final provider = _provider(source);
    if (provider == null) return;
    unawaited(() async {
      final grid = await _sample(provider, cells);
      if (!mounted || _loadingKey != key) return;
      if (grid != null) {
        _cache[key] = grid;
        if (_cache.length > 24) _cache.remove(_cache.keys.first);
      }
      setState(() => _grid = grid);
    }());
  }

  static Future<_LumaGrid?> _sample(ImageProvider<Object> provider, int cells) async {
    final completer = Completer<ui.Image?>();
    final stream = ResizeImage(
      provider,
      width: 192,
      policy: ResizeImagePolicy.fit,
    ).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info.image.clone());
        stream.removeListener(listener);
      },
      onError: (_, __) {
        if (!completer.isCompleted) completer.complete(null);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    final image = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => null,
    );
    if (image == null) return null;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final w = image.width;
      final h = image.height;
      final side = math.min(w, h);
      final ox = (w - side) ~/ 2;
      final oy = (h - side) ~/ 2;
      final out = Float32List(cells * cells);
      for (var y = 0; y < cells; y += 1) {
        for (var x = 0; x < cells; x += 1) {
          final px = ox + ((x + 0.5) * side / cells).floor();
          final py = oy + ((y + 0.5) * side / cells).floor();
          final i = (py * w + px) * 4;
          final r = data.getUint8(i);
          final g = data.getUint8(i + 1);
          final b = data.getUint8(i + 2);
          var l = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
          // Contraste suave alrededor del gris medio.
          l = ((l - 0.5) * 1.18 + 0.5).clamp(0.0, 1.0);
          out[y * cells + x] = l;
        }
      }
      return _LumaGrid(cells, out);
    } finally {
      image.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    _built = true;
    final original = SourceImage(
      source: widget.source,
      fallbackSource: widget.fallbackSource,
      fit: BoxFit.cover,
      fallback: const ColoredBox(color: Color(0xFF161616)),
    );
    switch (widget.treatment) {
      case GhostCoverTreatment.original:
        return original;
      case GhostCoverTreatment.mono:
        return ColorFiltered(
          colorFilter: const ColorFilter.matrix(<double>[
            0.30, 0.66, 0.10, 0, -18, //
            0.30, 0.66, 0.10, 0, -18,
            0.30, 0.66, 0.10, 0, -18,
            0, 0, 0, 1, 0,
          ]),
          child: original,
        );
      case GhostCoverTreatment.halftone:
      case GhostCoverTreatment.ascii:
      case GhostCoverTreatment.pixel:
        final grid = _grid;
        if (grid == null) {
          return ColorFiltered(
            colorFilter: const ColorFilter.matrix(<double>[
              0.30, 0.66, 0.10, 0, -18, //
              0.30, 0.66, 0.10, 0, -18,
              0.30, 0.66, 0.10, 0, -18,
              0, 0, 0, 1, 0,
            ]),
            child: original,
          );
        }
        return ColoredBox(
          color: Colors.black,
          child: CustomPaint(
            painter: _TreatmentPainter(grid, widget.treatment),
            size: Size.infinite,
          ),
        );
    }
  }
}

class _TreatmentPainter extends CustomPainter {
  _TreatmentPainter(this.grid, this.treatment);

  final _LumaGrid grid;
  final GhostCoverTreatment treatment;

  static const _ramp = ' .:-=+*#%@';

  @override
  void paint(Canvas canvas, Size size) {
    switch (treatment) {
      case GhostCoverTreatment.halftone:
        _halftone(canvas, size);
      case GhostCoverTreatment.ascii:
        _ascii(canvas, size);
      case GhostCoverTreatment.pixel:
        _pixel(canvas, size);
      default:
        break;
    }
  }

  void _halftone(Canvas canvas, Size size) {
    const cells = 56;
    final step = size.width / cells;
    final path = Path();
    for (var y = 0; y < cells; y += 1) {
      final shift = (y.isOdd ? 0.5 : 0.0);
      for (var x = 0; x < cells; x += 1) {
        final gx = math.min(grid.size - 1, ((x + shift) * grid.size / cells).floor());
        final gy = math.min(grid.size - 1, (y * grid.size / cells).floor());
        final l = grid.at(gx, gy);
        final radius = math.sqrt(l) * step * 0.62;
        if (radius < 0.35) continue;
        path.addOval(
          Rect.fromCircle(
            center: Offset((x + 0.5 + shift) * step, (y + 0.5) * step),
            radius: radius,
          ),
        );
      }
    }
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  void _ascii(Canvas canvas, Size size) {
    const cols = 44;
    final cell = size.width / cols;
    final style = TextStyle(
      fontFamily: 'Space Mono',
      fontSize: cell * 1.18,
      height: 1,
      color: Colors.white,
      letterSpacing: 0,
    );
    for (var y = 0; y < cols; y += 1) {
      final buffer = StringBuffer();
      for (var x = 0; x < cols; x += 1) {
        final gx = (x * grid.size / cols).floor();
        final gy = (y * grid.size / cols).floor();
        final l = grid.at(gx, gy);
        buffer.write(_ramp[(l * (_ramp.length - 1)).round()]);
      }
      final painter = TextPainter(
        text: TextSpan(text: buffer.toString(), style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final scaleX = size.width / math.max(1, painter.width);
      canvas.save();
      canvas.translate(0, y * cell);
      canvas.scale(scaleX, 1);
      painter.paint(canvas, Offset.zero);
      canvas.restore();
    }
  }

  static int _bayer(int x, int y) {
    // Matriz de Bayer 4x4.
    const m = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
    return m[(y % 4) * 4 + (x % 4)];
  }

  void _pixel(Canvas canvas, Size size) {
    final cells = grid.size;
    final step = size.width / cells;
    final path = Path();
    for (var y = 0; y < cells; y += 1) {
      for (var x = 0; x < cells; x += 1) {
        final l = grid.at(x, y);
        if (l * 16 > _bayer(x, y) + 0.5) {
          path.addRect(Rect.fromLTWH(x * step, y * step, step + 0.3, step + 0.3));
        }
      }
    }
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _TreatmentPainter old) =>
      old.grid != grid || old.treatment != treatment;
}

// ---------------------------------------------------------------------------
// Letras: Verso, Constelaciones y Línea
// ---------------------------------------------------------------------------

class _TimedLine {
  _TimedLine(this.text, this.startMs, this.endMs, this.words, {this.src = -1});
  final String text;

  /// Línea original de la letra (para su traducción).
  final int src;
  final int startMs;
  final int endMs;
  final List<_TimedWord> words;
}

class _TimedWord {
  _TimedWord(this.text, this.startMs);
  final String text;
  final int startMs;
}

List<_TimedLine> _timeLines(LyricsDocument doc) {
  final lines = doc.lines;
  final out = <_TimedLine>[];
  for (var i = 0; i < lines.length; i += 1) {
    final text = lines[i].text.trim();
    if (text.isEmpty) continue;
    final start = lines[i].timestamp.inMilliseconds;
    var end = i + 1 < lines.length
        ? lines[i + 1].timestamp.inMilliseconds
        : start + 5000;
    end = math.max(start + 600, math.min(end, start + 9000));
    final parts = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final totalChars = parts.fold<int>(0, (a, w) => a + w.length + 1);
    final span = (end - start) * 0.86;
    var acc = 0;
    final words = <_TimedWord>[];
    for (final w in parts) {
      words.add(_TimedWord(w, start + (span * acc / totalChars).round()));
      acc += w.length + 1;
    }
    out.add(_TimedLine(text, start, end, words, src: i));
  }
  return out;
}

class GhostAetherLyricsPage extends ConsumerStatefulWidget {
  const GhostAetherLyricsPage({super.key});

  @override
  ConsumerState<GhostAetherLyricsPage> createState() =>
      _GhostAetherLyricsPageState();
}

class _GhostAetherLyricsPageState extends ConsumerState<GhostAetherLyricsPage> {
  LyricsDocument? _doc;
  List<_TimedLine> _lines = const [];

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(playerControllerProvider).value;
    final doc = ref.watch(currentLyricsDocumentProvider);
    if (!identical(doc, _doc)) {
      _doc = doc;
      _lines = doc == null ? const [] : _timeLines(doc);
    }
    final playing = snapshot?.status == PlayerStatus.playing;
    final position = snapshot?.position ?? Duration.zero;
    final padding = MediaQuery.paddingOf(context);
    final translated = ghostWatchTranslation(ref);
    // Traducción de la línea que se está cantando.
    String? currentTranslation;
    if (translated != null && _lines.isNotEmpty) {
      final ms = position.inMilliseconds;
      _TimedLine? current;
      for (final l in _lines) {
        if (l.startMs <= ms) {
          current = l;
        } else {
          break;
        }
      }
      if (current != null) {
        final t = ghostTranslatedLine(translated, current.src);
        if (t != null && t != current.text.trim()) currentTranslation = t;
      }
    }

    Widget body;
    if (doc == null) {
      body = const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white54),
        ),
      );
    } else if (doc.instrumental) {
      body = const _Quiet(title: 'Instrumental', body: 'Sin letra: solo escuchá.');
    } else if (_lines.isEmpty) {
      final plain = (doc.plainLyrics ?? '').trim();
      body = plain.isEmpty
          ? const _Quiet(title: 'Sin letra', body: 'No encontramos letra para esta canción.')
          : _PlainLyrics(
              text: plain,
              translation: translated?.plainLyrics?.trim(),
            );
    } else {
      body = ValueListenableBuilder<GhostLyricsStyle>(
        valueListenable: GhostAetherPrefs.lyrics,
        builder: (context, style, _) => switch (style) {
          GhostLyricsStyle.line => _LineLyrics(
            lines: _lines,
            position: position,
            playing: playing,
          ),
          GhostLyricsStyle.verse => _VerseLyrics(
            lines: _lines,
            position: position,
            playing: playing,
            onSeek: (d) => unawaited(
              ref.read(playerControllerProvider.notifier).seek(d),
            ),
          ),
          _ => _ConstellationLyrics(
            lines: _lines,
            position: position,
            playing: playing,
          ),
        },
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: GhostIosBackSwipe(
        onBack: () => Navigator.of(context).maybePop(),
        child: Stack(
          children: [
            Positioned.fill(child: body),
            Positioned(
              top: padding.top + 4,
              left: 8,
              right: 8,
              child: Row(
                children: [
                  _RoundIcon(
                    icon: Icons.keyboard_arrow_down_rounded,
                    onTap: () => Navigator.of(context).maybePop(),
                    label: 'Cerrar',
                  ),
                  Expanded(
                    child: Text(
                      (snapshot?.title ?? '').toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: _sans,
                        fontSize: 10,
                        letterSpacing: 2,
                        color: _grey,
                      ),
                    ),
                  ),
                  _RoundIcon(
                    icon: Icons.tune_rounded,
                    onTap: () => _showLyricsStylePicker(context),
                    label: 'Estilo de letras',
                  ),
                ],
              ),
            ),
            // Traducción de la línea actual, como subtítulo.
            if (currentTranslation != null)
              Positioned(
                left: 28,
                right: 28,
                bottom: padding.bottom + 96,
                child: IgnorePointer(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 320),
                    child: Text(
                      currentTranslation,
                      key: ValueKey(currentTranslation),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: _serif,
                        fontStyle: FontStyle.italic,
                        fontSize: 18,
                        height: 1.35,
                        color: Colors.white.withValues(alpha: 0.82),
                        shadows: const [
                          Shadow(color: Colors.black, blurRadius: 12),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (doc != null)
              Positioned(
                right: 16,
                bottom: padding.bottom + 36,
                child: const GhostTranslateFab(),
              ),
            if (doc != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: padding.bottom + 14,
                child: Text(
                  'LETRA: ${doc.provider.toUpperCase()}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: _sans,
                    fontSize: 9,
                    letterSpacing: 1.8,
                    color: _dim,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Quiet extends StatelessWidget {
  const _Quiet({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(size: const Size(56, 56), painter: _CrossPainter(1)),
            const SizedBox(height: 18),
            Text(
              title,
              style: const TextStyle(fontFamily: _serif, fontSize: 28, color: Colors.white),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: _grey),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlainLyrics extends StatelessWidget {
  const _PlainLyrics({required this.text, this.translation});
  final String text;
  final String? translation;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: _serif,
      fontSize: 21,
      height: 1.45,
      color: Colors.white.withValues(alpha: 0.85),
    );
    final other = translation;
    if (other == null || other.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 110, 32, 110),
        child: Text(text, textAlign: TextAlign.center, style: style),
      );
    }
    final a = text.split('\n');
    final b = other.split('\n');
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 110, 32, 150),
      child: Column(
        children: [
          for (var k = 0; k < a.length; k += 1) ...[
            Text(a[k], textAlign: TextAlign.center, style: style),
            if (k < b.length &&
                b[k].trim().isNotEmpty &&
                b[k].trim() != a[k].trim())
              GhostTranslatedText(
                b[k].trim(),
                fontSize: 16,
                textAlign: TextAlign.center,
              ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}

/// Cruz de luz (estrella).
class _CrossPainter extends CustomPainter {
  _CrossPainter(this.intensity);
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    _drawStar(canvas, size.center(Offset.zero), size.shortestSide, intensity);
  }

  @override
  bool shouldRepaint(covariant _CrossPainter old) => old.intensity != intensity;
}

void _drawStar(Canvas canvas, Offset c, double extent, double alpha) {
  if (alpha <= 0.004 || extent <= 0.5) return;
  final r = extent / 2;
  canvas.drawCircle(
    c,
    r * 0.42,
    Paint()
      ..shader = ui.Gradient.radial(c, r * 0.42, [
        Colors.white.withValues(alpha: 0.55 * alpha),
        Colors.white.withValues(alpha: 0),
      ]),
  );
  final h = Paint()
    ..shader = ui.Gradient.linear(
      c - Offset(r, 0),
      c + Offset(r, 0),
      [
        Colors.white.withValues(alpha: 0),
        Colors.white.withValues(alpha: alpha),
        Colors.white.withValues(alpha: 0),
      ],
      const [0, 0.5, 1],
    )
    ..strokeWidth = math.max(0.8, extent * 0.025);
  canvas.drawLine(c - Offset(r, 0), c + Offset(r, 0), h);
  final v = Paint()
    ..shader = ui.Gradient.linear(
      c - Offset(0, r * 0.8),
      c + Offset(0, r * 0.8),
      [
        Colors.white.withValues(alpha: 0),
        Colors.white.withValues(alpha: alpha),
        Colors.white.withValues(alpha: 0),
      ],
      const [0, 0.5, 1],
    )
    ..strokeWidth = math.max(0.8, extent * 0.025);
  canvas.drawLine(c - Offset(0, r * 0.8), c + Offset(0, r * 0.8), v);
  canvas.drawCircle(c, math.max(1.0, extent * 0.04), Paint()..color = Colors.white.withValues(alpha: alpha));
}

/// Base para letras animadas: reloj suave con un Ticker.
abstract class _AnimatedLyricsState<T extends StatefulWidget> extends State<T>
    with SingleTickerProviderStateMixin {
  final clock = _SongClock();
  late final Ticker _ticker;
  final frame = ValueNotifier<int>(0);
  int lastUs = 0;
  double dt = 0;
  double seconds = 0;

  Duration get position;
  bool get playing;

  @override
  void initState() {
    super.initState();
    clock.update(position, playing, _nowUs());
    lastUs = _nowUs();
    _ticker = createTicker((_) {
      final now = _nowUs();
      dt = ((now - lastUs) / 1e6).clamp(0.0, 0.1);
      lastUs = now;
      seconds += dt;
      onFrame(clock.msAt(now));
      frame.value++;
    })..start();
  }

  void onFrame(int ms) {}

  void syncClock() => clock.update(position, playing, _nowUs());

  @override
  void dispose() {
    _ticker.dispose();
    frame.dispose();
    super.dispose();
  }
}

// ----- Constelaciones -----

class _Star {
  _Star(this.at, this.word, this.startMs);
  final Offset at;
  final String word;
  final int startMs;
}

class _Figure {
  _Figure(this.centre, this.stars, this.startMs, this.endMs);
  final Offset centre;
  final List<_Star> stars;
  final int startMs;
  final int endMs;
}

List<_Figure> _chartSky(List<_TimedLine> lines, double w, double h) {
  final figures = <_Figure>[];
  var centre = Offset.zero;
  var heading = 0.0;
  for (var i = 0; i < lines.length; i += 1) {
    final line = lines[i];
    final rnd = math.Random(i * 7919 + 17);
    if (figures.isNotEmpty) {
      heading = (heading + (rnd.nextDouble() - 0.5) * 2.1).clamp(-1.25, 1.25);
      centre += Offset(math.cos(heading), math.sin(heading) * 0.85) * (w * 0.95);
    }
    final k = line.words.length;
    final spread = math.min(w * 0.74, k * w * 0.15);
    var y = 0.0;
    final stars = <_Star>[];
    for (var j = 0; j < k; j += 1) {
      final x = k == 1
          ? 0.0
          : -spread / 2 + spread * j / (k - 1) + (rnd.nextDouble() - 0.5) * w * 0.05;
      y = (y + (rnd.nextDouble() - 0.5) * h * 0.16).clamp(-h * 0.17, h * 0.17);
      stars.add(_Star(centre + Offset(x, y), line.words[j].text, line.words[j].startMs));
    }
    figures.add(_Figure(centre, stars, line.startMs, line.endMs));
  }
  return figures;
}

double _spring(int ms, double response) {
  if (ms <= 0) return 0;
  final t = ms / 1000.0;
  final k = 2 * math.pi / response;
  return (1 - math.exp(-k * t) * (1 + k * t)).clamp(0.0, 1.0);
}

// Signos del zodiaco que se dibujan mientras suena la música sin letra
// (intro, partes instrumentales y final). Coordenadas de -1 a 1.
class _Zodiac {
  const _Zodiac(this.name, this.stars, this.edges, this.magnitudes);
  final String name;
  final List<Offset> stars;
  final List<(int, int)> edges;

  /// Brillo/tamaño relativo de cada estrella (1 = estrella principal).
  final List<double> magnitudes;
}

// Trazado fiel de cada constelación (tomado de la carta del zodiaco):
// estrellas en su sitio real, mismas uniones y tamaño según su brillo.
const List<_Zodiac> _zodiac = [
  _Zodiac('ARIES', [
    Offset(-1.000, -0.474), Offset(0.312, -0.212), Offset(0.907, 0.090), Offset(1.000, 0.474),
  ], [
    (0, 1), (1, 2), (2, 3),
  ], [0.72, 1.0, 0.72, 0.5]),
  _Zodiac('TAURO', [
    Offset(-1.000, -0.299), Offset(-0.732, -0.803), Offset(-0.302, -0.355), Offset(-0.228, 0.191), Offset(-0.138, -0.109), Offset(-0.130, 0.033), Offset(-0.080, 0.243), Offset(0.022, 0.021), Offset(0.100, 0.243), Offset(0.342, 0.453), Offset(0.946, 0.655), Offset(1.000, 0.803),
  ], [
    (0, 3), (1, 2), (2, 4), (3, 5), (6, 8), (7, 8), (8, 9), (9, 10), (3, 6), (10, 11),
  ], [0.72, 1.0, 0.72, 0.72, 0.5, 0.5, 0.5, 0.5, 0.5, 1.0, 0.72, 0.5]),
  _Zodiac('GÉMINIS', [
    Offset(-1.000, -0.383), Offset(-0.783, -0.804), Offset(-0.537, -0.767), Offset(-0.513, 0.071), Offset(-0.141, 0.176), Offset(0.360, -0.325), Offset(0.432, 0.804), Offset(0.534, 0.455), Offset(0.709, 0.094), Offset(0.779, -0.162), Offset(1.000, -0.173), Offset(-0.921, -0.127), Offset(-0.315, -0.697),
  ], [
    (0, 1), (1, 2), (3, 4), (4, 7), (5, 9), (5, 10), (6, 7), (7, 8), (8, 9), (9, 10), (0, 11), (11, 3), (2, 12), (12, 5),
  ], [0.5, 0.72, 0.5, 0.5, 0.5, 0.5, 0.72, 0.72, 0.5, 0.5, 0.5, 0.5, 0.5]),
  _Zodiac('CÁNCER', [
    Offset(-1.000, -0.957), Offset(-0.510, -0.269), Offset(-0.393, 0.957), Offset(-0.342, 0.048), Offset(1.000, 0.547),
  ], [
    (0, 1), (1, 3), (2, 3), (3, 4),
  ], [0.72, 0.5, 0.72, 1.0, 0.72]),
  _Zodiac('LEO', [
    Offset(-1.000, 0.741), Offset(-0.511, 0.152), Offset(-0.460, 0.575), Offset(0.437, -0.360), Offset(0.437, -0.078), Offset(0.790, -0.741), Offset(0.795, 0.063), Offset(0.890, 0.483), Offset(1.000, -0.616),
  ], [
    (0, 1), (0, 2), (1, 4), (2, 7), (3, 4), (3, 5), (4, 6), (5, 8), (6, 7),
  ], [1.0, 0.5, 0.5, 0.5, 0.72, 0.72, 0.5, 1.0, 0.5]),
  _Zodiac('VIRGO', [
    Offset(-0.501, 0.811), Offset(-0.397, -0.396), Offset(-0.061, 1.000), Offset(-0.022, 0.199), Offset(-0.013, -0.291), Offset(0.220, 0.809), Offset(0.283, -0.368), Offset(0.310, 0.073), Offset(0.351, -1.000), Offset(0.356, -0.635), Offset(0.501, 0.365), Offset(-0.259, 0.376), Offset(0.081, 0.770),
  ], [
    (1, 4), (3, 4), (3, 10), (4, 6), (5, 10), (6, 7), (6, 9), (7, 10), (8, 9), (0, 11), (11, 3), (2, 12), (12, 5),
  ], [0.72, 0.72, 0.5, 0.5, 0.72, 0.5, 0.5, 0.5, 0.72, 0.5, 0.72, 0.5, 0.5]),
  _Zodiac('LIBRA', [
    Offset(-0.675, -0.159), Offset(-0.385, -0.159), Offset(-0.289, -0.389), Offset(-0.045, -1.000), Offset(0.025, 0.722), Offset(0.037, 1.000), Offset(0.557, 0.425), Offset(0.675, -0.466),
  ], [
    (0, 1), (1, 2), (2, 3), (3, 6), (3, 7), (4, 5), (4, 6), (6, 7),
  ], [0.5, 0.5, 0.5, 0.72, 0.5, 0.5, 0.72, 1.0]),
  _Zodiac('ESCORPIO', [
    Offset(-1.000, 0.737), Offset(-0.930, 0.505), Offset(-0.770, 0.857), Offset(-0.727, 0.348), Offset(-0.412, 0.859), Offset(-0.104, 0.780), Offset(-0.049, 0.496), Offset(-0.008, 0.186), Offset(0.244, -0.173), Offset(0.397, -0.321), Offset(0.585, -0.411), Offset(0.934, -0.859), Offset(0.989, -0.531), Offset(0.991, -0.256), Offset(1.000, 0.015),
  ], [
    (0, 1), (0, 2), (1, 3), (2, 4), (4, 5), (5, 6), (6, 7), (7, 8), (8, 9), (9, 10), (10, 12), (11, 12), (12, 13), (13, 14),
  ], [0.5, 1.0, 0.72, 0.72, 0.72, 0.72, 0.5, 0.72, 0.5, 1.0, 0.5, 0.5, 1.0, 0.72, 0.5]),
  _Zodiac('SAGITARIO', [
    Offset(-1.000, 0.053), Offset(-0.918, -0.081), Offset(-0.709, 0.486), Offset(-0.649, -0.319), Offset(-0.629, -0.834), Offset(-0.546, 0.754), Offset(-0.433, -0.679), Offset(-0.278, 0.603), Offset(-0.268, -0.236), Offset(-0.227, -0.636), Offset(-0.204, 0.834), Offset(-0.175, -0.133), Offset(-0.093, -0.762), Offset(-0.087, -0.352), Offset(0.113, -0.277), Offset(0.340, -0.411), Offset(0.394, 0.127), Offset(0.485, -0.123), Offset(0.505, -0.758), Offset(0.546, 0.279), Offset(0.682, -0.131), Offset(1.000, -0.319),
  ], [
    (0, 2), (1, 3), (2, 5), (3, 8), (4, 6), (5, 7), (5, 10), (6, 9), (7, 10), (8, 13), (8, 14), (8, 15), (9, 12), (9, 13), (11, 13), (11, 14), (13, 14), (14, 15), (15, 17), (15, 18), (16, 17), (16, 19), (17, 20), (17, 21), (20, 21),
  ], [0.5, 0.5, 0.72, 0.72, 0.5, 0.72, 0.5, 0.72, 0.5, 0.72, 1.0, 0.5, 0.5, 1.0, 0.72, 0.5, 1.0, 0.5, 0.72, 0.5, 1.0, 0.5]),
  _Zodiac('CAPRICORNIO', [
    Offset(-0.966, 0.872), Offset(-0.660, 0.601), Offset(-0.287, 0.836), Offset(-0.268, 0.518), Offset(0.135, 1.000), Offset(0.280, 0.193), Offset(0.491, 0.862), Offset(0.871, -0.722), Offset(0.873, 0.808), Offset(0.878, -1.000), Offset(0.966, 0.495),
  ], [
    (0, 1), (0, 2), (1, 3), (2, 4), (3, 5), (4, 6), (5, 7), (6, 8), (7, 9), (7, 10), (8, 10),
  ], [1.0, 0.5, 0.72, 0.72, 0.72, 0.72, 0.5, 0.72, 1.0, 1.0, 0.72]),
  _Zodiac('ACUARIO', [
    Offset(-0.706, 0.164), Offset(-0.657, 0.373), Offset(-0.499, -0.117), Offset(-0.485, 0.151), Offset(-0.226, 1.000), Offset(-0.128, 0.680), Offset(0.044, 0.139), Offset(0.106, -0.562), Offset(0.229, 0.569), Offset(0.352, 0.705), Offset(0.423, 0.043), Offset(0.664, 0.953), Offset(0.706, -1.000),
  ], [
    (0, 1), (0, 3), (1, 4), (2, 3), (2, 6), (2, 7), (4, 5), (5, 8), (6, 10), (7, 12), (9, 11), (8, 9),
  ], [0.5, 0.5, 1.0, 0.5, 0.72, 0.5, 0.5, 0.5, 0.5, 0.5, 0.72, 1.0, 1.0]),
  _Zodiac('PISCIS', [
    Offset(-0.979, -0.185), Offset(-0.910, 0.067), Offset(-0.666, 0.041), Offset(-0.344, 0.362), Offset(-0.087, 0.620), Offset(0.100, 1.000), Offset(0.118, 0.620), Offset(0.190, 0.170), Offset(0.234, -0.010), Offset(0.450, -0.491), Offset(0.607, -0.956), Offset(0.697, -0.602), Offset(0.889, -1.000), Offset(0.979, -0.807),
  ], [
    (0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7), (8, 9), (9, 10), (9, 11), (10, 12), (11, 13), (7, 8), (12, 13),
  ], [1.0, 0.5, 0.5, 0.72, 0.5, 1.0, 0.5, 0.72, 0.5, 1.0, 0.72, 0.5, 0.5, 0.5]),
];

class _ConstellationLyrics extends StatefulWidget {
  const _ConstellationLyrics({
    required this.lines,
    required this.position,
    required this.playing,
  });

  final List<_TimedLine> lines;
  final Duration position;
  final bool playing;

  @override
  State<_ConstellationLyrics> createState() => _ConstellationLyricsState();
}

class _ConstellationLyricsState extends _AnimatedLyricsState<_ConstellationLyrics> {
  @override
  Duration get position => widget.position;
  @override
  bool get playing => widget.playing;

  List<_Figure> _figures = const [];
  Size _skySize = Size.zero;
  Offset _camera = Offset.zero;
  Offset _velocity = Offset.zero;
  double _zoom = 1;
  int _ms = 0;
  final Map<String, TextPainter> _labels = {};

  @override
  void didUpdateWidget(covariant _ConstellationLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncClock();
    if (!identical(oldWidget.lines, widget.lines)) {
      _skySize = Size.zero;
      _labels.clear();
    }
  }

  @override
  void onFrame(int ms) {
    _ms = ms;
    if (_figures.isEmpty) return;
    var current = 0;
    for (var i = 0; i < _figures.length; i += 1) {
      if (_figures[i].startMs <= ms) current = i;
    }
    final target = _figures[current].centre;
    // Resorte críticamente amortiguado para la cámara.
    const omega = 2 * math.pi / 1.15;
    final displacement = _camera - target;
    final accel = displacement * (-omega * omega) - _velocity * (2 * omega * 0.78);
    _velocity += accel * dt;
    _camera += _velocity * dt;
    final speed = _velocity.distance;
    final zoomTarget = 1 - (speed / (_skySize.width * 3.2)).clamp(0.0, 0.14);
    _zoom += (zoomTarget - _zoom) * (1 - math.exp(-dt * 6));
  }

  TextPainter _label(String word, {required bool big}) {
    return _labels.putIfAbsent((big ? 'B' : 's') + word, () {
      return TextPainter(
        text: TextSpan(
          text: word,
          style: big
              ? const TextStyle(
                  fontFamily: _serif,
                  fontSize: 34,
                  height: 1.1,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                )
              : const TextStyle(
                  fontFamily: _sans,
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: _grey,
                ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        if (size != _skySize) {
          _skySize = size;
          _figures = _chartSky(widget.lines, size.width, size.height);
          if (_figures.isNotEmpty) {
            _camera = _figures.first.centre;
            _velocity = Offset.zero;
          }
        }
        return CustomPaint(
          size: size,
          painter: _SkyPainter(this),
        );
      },
    );
  }
}

class _Dust {
  _Dust(this.x, this.y, this.r, this.a, this.phase);
  final double x, y, r, a, phase;
}

final List<_Dust> _skyDust = () {
  final rnd = math.Random(2026);
  return List.generate(
    150,
    (_) => _Dust(
      rnd.nextDouble(),
      rnd.nextDouble(),
      0.6 + rnd.nextDouble() * 1.2,
      0.08 + rnd.nextDouble() * 0.32,
      rnd.nextDouble() * 6.28,
    ),
  );
}();

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.state) : super(repaint: state.frame);
  final _ConstellationLyricsState state;

  @override
  void paint(Canvas canvas, Size size) {
    final cam = state._camera;
    final t = state._ms;
    final dust = Paint();
    for (final d in _skyDust) {
      final px = ((d.x * size.width - cam.dx * 0.25) % size.width + size.width) % size.width;
      final py = ((d.y * size.height - cam.dy * 0.25) % size.height + size.height) % size.height;
      final tw = 0.62 + 0.38 * math.sin(state.seconds * 0.9 + d.phase);
      dust.color = Colors.white.withValues(alpha: d.a * tw);
      canvas.drawCircle(Offset(px, py), d.r, dust);
    }
    final figures = state._figures;
    if (figures.isEmpty) return;
    final focus = Offset(size.width / 2, size.height * 0.47);
    final origin = focus - cam;
    var current = -1;
    for (var i = 0; i < figures.length; i += 1) {
      if (figures[i].startMs <= t) current = i;
    }
    // Sin letra sonando (intro, parte instrumental o final): se dibuja un
    // signo del zodiaco y las letras se apagan hasta que vuelva la voz.
    final gapStart = current < 0 ? 0 : figures[current].endMs;
    final gapEnd = current + 1 < figures.length
        ? figures[current + 1].startMs
        : 1 << 40;
    var zodiac = 0.0;
    if (gapEnd - gapStart >= 3500 && t >= gapStart && t < gapEnd) {
      final fadeIn = _spring(t - gapStart - 250, 0.9);
      final fadeOut = ((gapEnd - t) / 700).clamp(0.0, 1.0);
      zodiac = math.min(fadeIn, fadeOut);
    }
    final lyricAlpha = 1 - zodiac;
    canvas.save();
    canvas.translate(focus.dx, focus.dy);
    canvas.scale(state._zoom);
    canvas.translate(-focus.dx, -focus.dy);
    final from = math.max(0, current - 3);
    final to = math.min(figures.length - 1, math.max(current, 0));
    for (var fi = from; fi <= to; fi += 1) {
      final f = figures[fi];
      final double alpha;
      if (fi == current) {
        alpha = 1;
      } else if (fi == current - 1) {
        alpha = 1 - 0.72 * _spring(t - figures[current].startMs, 0.95);
      } else if (fi < current) {
        alpha = 0.28 / (current - fi);
      } else {
        alpha = current < 0 ? 0.35 : 0;
      }
      if (alpha * lyricAlpha <= 0.01) continue;
      _drawFigure(canvas, f, fi == current, t, alpha * lyricAlpha, origin);
    }
    canvas.restore();
    if (zodiac > 0.01) {
      final seed = (current + 1 + figures.length * 31).abs();
      _drawZodiac(canvas, size, _zodiac[seed % _zodiac.length], t - gapStart, zodiac);
    }
  }

  void _drawZodiac(Canvas canvas, Size size, _Zodiac sign, int since, double alpha) {
    final centre = Offset(size.width / 2, size.height * 0.45);
    final scale = math.min(size.width, size.height) * 0.34;
    // Gira y respira muy despacio mientras dura la parte sin letra.
    final angle = math.sin(state.seconds * 0.12) * 0.06;
    final breathe = 1 + 0.025 * math.sin(state.seconds * 0.7);
    Offset place(Offset p) {
      final x = p.dx * math.cos(angle) - p.dy * math.sin(angle);
      final y = p.dx * math.sin(angle) + p.dy * math.cos(angle);
      return centre + Offset(x, y) * scale * breathe;
    }

    const step = 260; // ms entre estrella y estrella
    final glow = Paint()
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final hair = Paint()
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    for (final (a, b) in sign.edges) {
      final ready = math.max(a, b) * step + 180;
      final reach = _spring(since - ready, 0.6);
      if (reach <= 0.001) continue;
      final from = place(sign.stars[a]);
      final to = place(sign.stars[b]);
      final end = from + (to - from) * reach;
      glow.color = Colors.white.withValues(alpha: 0.07 * alpha);
      hair.color = Colors.white.withValues(alpha: 0.55 * alpha);
      canvas.drawLine(from, end, glow);
      canvas.drawLine(from, end, hair);
    }
    for (var i = 0; i < sign.stars.length; i += 1) {
      final born = _spring(since - i * step, 0.45);
      if (born <= 0.001) continue;
      final at = place(sign.stars[i]);
      final twinkle = 0.75 + 0.25 * math.sin(state.seconds * 1.7 + i * 1.3);
      canvas.drawCircle(
        at,
        34,
        Paint()
          ..shader = ui.Gradient.radial(at, 34, [
            Colors.white.withValues(alpha: 0.08 * alpha * born),
            Colors.white.withValues(alpha: 0),
          ]),
      );
      final mag = i < sign.magnitudes.length ? sign.magnitudes[i] : 0.6;
      _drawStar(canvas, at, (6 + 12 * mag + 30 * (1 - born)) * twinkle, alpha * born);
    }
    final formed = sign.stars.length * step + 500;
    final title = _spring(since - formed, 0.8) * alpha;
    if (title > 0.01) {
      final painter = state._label(sign.name, big: false);
      final scaleText = 1.6;
      final top = centre + Offset(0, scale * 1.08);
      canvas.save();
      canvas.translate(top.dx, top.dy);
      canvas.scale(scaleText);
      final topLeft = Offset(-painter.width / 2, 0);
      canvas.saveLayer(
        (topLeft & Size(painter.width, painter.height)).inflate(4),
        Paint()..color = Colors.white.withValues(alpha: title),
      );
      painter.paint(canvas, topLeft);
      canvas.restore();
      canvas.restore();
    }
  }

  void _drawFigure(Canvas canvas, _Figure f, bool live, int t, double alpha, Offset origin) {
    final shown = live ? f.stars.where((s) => s.startMs <= t).length : f.stars.length;
    if (shown == 0) return;
    final glow = Paint()
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.07 * alpha);
    final hair = Paint()
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.5 * alpha);
    for (var j = 1; j < shown; j += 1) {
      final a = origin + f.stars[j - 1].at;
      final b = origin + f.stars[j].at;
      final reach = live ? _spring(t - f.stars[j].startMs, 0.5) : 1.0;
      final end = a + (b - a) * reach;
      canvas.drawLine(a, end, glow);
      canvas.drawLine(a, end, hair);
    }
    for (var j = 0; j < shown; j += 1) {
      final s = f.stars[j];
      final at = origin + s.at;
      final over = j + 1 < shown
          ? f.stars[j + 1].startMs
          : (live && t >= f.endMs ? f.endMs : 1 << 50);
      final singing = live && t < over;
      if (singing) {
        final since = t - s.startMs;
        final pop = _spring(since, 0.52);
        final bloom = _spring(since, 0.38);
        final seen = _spring(since, 0.34);
        canvas.drawCircle(
          at,
          95,
          Paint()
            ..shader = ui.Gradient.radial(at, 95, [
              Colors.white.withValues(alpha: 0.075 * seen),
              Colors.white.withValues(alpha: 0),
            ]),
        );
        _drawStar(canvas, at, 42 * (1.6 - 0.6 * bloom), 1);
        final big = state._label(s.word, big: true);
        final grow = 0.72 + 0.28 * pop;
        final rise = (1 - pop) * 10;
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.scale(grow);
        canvas.translate(-at.dx, -at.dy);
        final topLeft = at + Offset(-big.width / 2, -big.height - 14 + rise);
        canvas.saveLayer(
          (topLeft & Size(big.width, big.height)).inflate(4),
          Paint()..color = Colors.white.withValues(alpha: seen),
        );
        big.paint(canvas, topLeft);
        canvas.restore();
        canvas.restore();
      } else {
        final since = over >= (1 << 50) ? 1 << 30 : t - over;
        final settled = _spring(since, 0.34);
        _drawStar(canvas, at, 17 + 20 * (1 - settled), 0.68 * alpha);
        if (settled < 0.999 && live) {
          final big = state._label(s.word, big: true);
          final shrink = 1 - 0.45 * settled;
          canvas.save();
          canvas.translate(at.dx, at.dy);
          canvas.scale(shrink);
          canvas.translate(-at.dx, -at.dy);
          final topLeft = at + Offset(-big.width / 2, -big.height - 14);
          canvas.saveLayer(
            (topLeft & Size(big.width, big.height)).inflate(4),
            Paint()..color = Colors.white.withValues(alpha: (1 - settled) * alpha),
          );
          big.paint(canvas, topLeft);
          canvas.restore();
          canvas.restore();
        }
        final small = state._label(s.word, big: false);
        canvas.saveLayer(
          (at + const Offset(5, 4)) & Size(small.width, small.height),
          Paint()..color = Colors.white.withValues(alpha: 0.9 * alpha * settled),
        );
        small.paint(canvas, at + const Offset(5, 4));
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SkyPainter oldDelegate) => true;
}

// ----- Verso -----

class _VerseLyrics extends StatefulWidget {
  const _VerseLyrics({
    required this.lines,
    required this.position,
    required this.playing,
    required this.onSeek,
  });

  final List<_TimedLine> lines;
  final Duration position;
  final bool playing;
  final ValueChanged<Duration> onSeek;

  @override
  State<_VerseLyrics> createState() => _VerseLyricsState();
}

class _VerseLyricsState extends _AnimatedLyricsState<_VerseLyrics> {
  @override
  Duration get position => widget.position;
  @override
  bool get playing => widget.playing;

  final _scroll = ScrollController();
  final List<GlobalKey> _keys = [];
  int _current = -1;
  int _ms = 0;

  @override
  void didUpdateWidget(covariant _VerseLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncClock();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void onFrame(int ms) {
    _ms = ms;
    var current = -1;
    for (var i = 0; i < widget.lines.length; i += 1) {
      if (widget.lines[i].startMs <= ms) current = i;
    }
    if (current != _current) {
      _current = current;
      if (current >= 0 && current < _keys.length) {
        final ctx = _keys[current].currentContext;
        if (ctx != null) {
          unawaited(
            Scrollable.ensureVisible(
              ctx,
              alignment: 0.35,
              duration: const Duration(milliseconds: 520),
              curve: Curves.easeOutCubic,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    while (_keys.length < widget.lines.length) {
      _keys.add(GlobalKey());
    }
    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
        stops: [0, 0.18, 0.82, 1],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.symmetric(
          horizontal: 26,
          vertical: MediaQuery.sizeOf(context).height * 0.38,
        ),
        itemCount: widget.lines.length,
        itemBuilder: (context, i) {
          final line = widget.lines[i];
          return GestureDetector(
            key: _keys[i],
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onSeek(Duration(milliseconds: line.startMs));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: ValueListenableBuilder<int>(
                valueListenable: frame,
                builder: (context, _, __) {
                  final live = i == _current;
                  final past = i < _current;
                  return AnimatedScale(
                    scale: live ? 1.0 : 0.94,
                    alignment: Alignment.centerLeft,
                    duration: const Duration(milliseconds: 380),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          for (final w in line.words)
                            TextSpan(
                              text: '${w.text} ',
                              style: TextStyle(
                                color: live
                                    ? (w.startMs <= _ms
                                          ? Colors.white
                                          : Colors.white.withValues(alpha: 0.32))
                                    : Colors.white.withValues(
                                        alpha: past ? 0.22 : 0.3,
                                      ),
                                shadows: live && w.startMs <= _ms
                                    ? const [
                                        Shadow(color: Colors.white38, blurRadius: 14),
                                      ]
                                    : null,
                              ),
                            ),
                        ],
                      ),
                      style: const TextStyle(
                        fontFamily: _serif,
                        fontSize: 30,
                        height: 1.18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

// ----- Línea escrita a mano -----

class _LineLyrics extends StatefulWidget {
  const _LineLyrics({
    required this.lines,
    required this.position,
    required this.playing,
  });

  final List<_TimedLine> lines;
  final Duration position;
  final bool playing;

  @override
  State<_LineLyrics> createState() => _LineLyricsState();
}

class _LineLyricsState extends _AnimatedLyricsState<_LineLyrics> {
  @override
  Duration get position => widget.position;
  @override
  bool get playing => widget.playing;

  int ms = 0;
  final Map<int, TextPainter> _painters = {};
  double _width = 0;

  @override
  void didUpdateWidget(covariant _LineLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncClock();
    if (!identical(oldWidget.lines, widget.lines)) _painters.clear();
  }

  @override
  void onFrame(int value) => ms = value;

  TextPainter painterFor(int index, double width) {
    if (width != _width) {
      _width = width;
      _painters.clear();
    }
    return _painters.putIfAbsent(index, () {
      return TextPainter(
        text: TextSpan(
          text: widget.lines[index].text,
          style: const TextStyle(
            fontFamily: _script,
            fontSize: 46,
            height: 1.25,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width);
    });
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.infinite,
      painter: _InkPainter(this),
    );
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.state) : super(repaint: state.frame);
  final _LineLyricsState state;

  @override
  void paint(Canvas canvas, Size size) {
    final lines = state.widget.lines;
    if (lines.isEmpty) return;
    final t = state.ms;
    var current = -1;
    for (var i = 0; i < lines.length; i += 1) {
      if (lines[i].startMs <= t) current = i;
    }
    final left = 30.0;
    final width = size.width - 60;
    final baseY = size.height * 0.44;
    // Líneas anteriores: suben y se apagan.
    var y = baseY;
    for (var back = 0; back <= 2; back += 1) {
      final i = current - back;
      if (i < 0) break;
      final painter = state.painterFor(i, width);
      final line = lines[i];
      final progress = back == 0
          ? ((t - line.startMs) / math.max(1, (line.endMs - line.startMs) * 0.9))
                .clamp(0.0, 1.0)
          : 1.0;
      if (back > 0) y -= painter.height + 18;
      final top = back == 0 ? baseY : y;
      final alpha = back == 0 ? 1.0 : (0.42 / back);
      _paintWritten(canvas, painter, Offset(left, top), progress, alpha);
      if (back == 0) {
        y = baseY;
      }
    }
    // Trazo continuo: un hilo de tinta que corre bajo la frase actual.
    if (current >= 0) {
      final painter = state.painterFor(current, width);
      final line = lines[current];
      final p = ((t - line.startMs) / math.max(1, (line.endMs - line.startMs) * 0.9))
          .clamp(0.0, 1.0);
      final yLine = baseY + painter.height + 10;
      final path = Path()..moveTo(left - 10, yLine);
      final end = left + (width + 20) * p;
      for (var x = left - 10; x <= end; x += 6) {
        path.lineTo(x, yLine + math.sin(x / 26 + current) * 4);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(alpha: 0.7),
      );
      canvas.drawCircle(
        Offset(end, yLine + math.sin(end / 26 + current) * 4),
        2.4,
        Paint()..color = Colors.white,
      );
    }
  }

  void _paintWritten(Canvas canvas, TextPainter painter, Offset at, double p, double alpha) {
    final text = painter.text!.toPlainText();
    final n = text.length;
    if (n == 0) return;
    final exact = p * n;
    final full = exact.floor();
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: math.min(n, full + 1)),
    );
    if (boxes.isEmpty) return;
    final clip = Path();
    for (var i = 0; i < boxes.length; i += 1) {
      var r = boxes[i].toRect().inflate(6).shift(at);
      if (i == boxes.length - 1 && full < n) {
        // El último carácter se escribe a medias.
        final frac = exact - full;
        final charBoxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: full, extentOffset: full + 1),
        );
        if (charBoxes.isNotEmpty) {
          final cb = charBoxes.last.toRect().shift(at);
          r = Rect.fromLTRB(r.left, r.top, cb.left + cb.width * frac + 2, r.bottom);
        }
      }
      clip.addRect(r);
    }
    canvas.save();
    canvas.clipPath(clip);
    canvas.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: alpha));
    painter.paint(canvas, at);
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InkPainter oldDelegate) => true;
}

// ---------------------------------------------------------------------------
// Esfera orbital de Constelación (mantener presionada la carátula)
// ---------------------------------------------------------------------------

class _ConstellationQueueSphereOverlay extends StatefulWidget {
  const _ConstellationQueueSphereOverlay({
    required this.queueState,
    required this.currentArtwork,
    required this.currentFallbackArtwork,
    required this.onSelectIndex,
    required this.onClose,
  });

  final PlaybackQueueState queueState;
  final String? currentArtwork;
  final String? currentFallbackArtwork;
  final ValueChanged<int> onSelectIndex;
  final VoidCallback onClose;

  @override
  State<_ConstellationQueueSphereOverlay> createState() =>
      _ConstellationQueueSphereOverlayState();
}

class _ConstellationQueueSphereOverlayState
    extends State<_ConstellationQueueSphereOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;
  double _manualAngle = 0;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 44),
    )..repeat();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  List<({int queueIndex, PlaybackQueueEntry entry})> _upcomingEntries() {
    final entries = widget.queueState.entries;
    final current = widget.queueState.currentIndex
        .clamp(0, math.max(0, entries.length - 1))
        .toInt();
    final result = <({int queueIndex, PlaybackQueueEntry entry})>[];
    for (var i = current + 1; i < entries.length; i++) {
      result.add((queueIndex: i, entry: entries[i]));
    }
    for (var i = 0; i < current; i++) {
      result.add((queueIndex: i, entry: entries[i]));
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final all = _upcomingEntries();
    const pageSize = 14;
    final totalPages = math.max(1, (all.length / pageSize).ceil());
    final safePage = _page.clamp(0, totalPages - 1);
    final slice = all
        .skip(safePage * pageSize)
        .take(pageSize)
        .toList(growable: false);
    final innerRing = slice.take(6).toList(growable: false);
    final outerRing = slice.skip(6).toList(growable: false);

    return Material(
      type: MaterialType.transparency,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
          onPanUpdate: (details) {
            setState(() {
              _manualAngle += (details.delta.dx - details.delta.dy) * 0.008;
            });
          },
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final side = math.min(
                  constraints.maxWidth,
                  constraints.maxHeight - 120,
                );
                final center = Offset(
                  constraints.maxWidth / 2,
                  constraints.maxHeight / 2,
                );
                final innerRadius = side * 0.27;
                final outerRadius = side * 0.43;

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      top: 14,
                      left: 20,
                      right: 20,
                      child: Column(
                        children: [
                          const Text(
                            'ESFERA DE CONSTELACIÓN',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2.2,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            all.isEmpty
                                ? 'No hay más canciones en esta playlist'
                                : 'Toca una carátula para reproducir · Arrastra para girar',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedBuilder(
                      animation: _spin,
                      builder: (context, _) {
                        final baseAngle =
                            _spin.value * 2 * math.pi + _manualAngle;
                        final nodes = <Widget>[];

                        void addRing(
                          List<({int queueIndex, PlaybackQueueEntry entry})> ring,
                          double radius,
                          double orbSize,
                          double phaseOffset,
                          double speedFactor,
                        ) {
                          if (ring.isEmpty) return;
                          for (var i = 0; i < ring.length; i++) {
                            final item = ring[i];
                            final angle =
                                phaseOffset +
                                baseAngle * speedFactor +
                                (i / ring.length) * 2 * math.pi;
                            final dx = center.dx + math.cos(angle) * radius;
                            final dy = center.dy + math.sin(angle) * radius;
                            final title = item.entry.title;
                            final thumb = item.entry.thumbnailUrl;

                            nodes.add(
                              Positioned(
                                left: dx - orbSize / 2 - 12,
                                top: dy - orbSize / 2,
                                width: orbSize + 24,
                                child: GestureDetector(
                                  onTap: () =>
                                      widget.onSelectIndex(item.queueIndex),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: orbSize,
                                        height: orbSize,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white.withValues(
                                              alpha: 0.72,
                                            ),
                                            width: 1.5,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.white.withValues(
                                                alpha: 0.24,
                                              ),
                                              blurRadius: 14,
                                            ),
                                          ],
                                        ),
                                        child: ClipOval(
                                          child: SourceImage(
                                            source: thumb,
                                            fit: BoxFit.cover,
                                            fallback: Container(
                                              color: const Color(0xFF1A1E2C),
                                              child: const Icon(
                                                Icons.music_note_rounded,
                                                color: Colors.white54,
                                                size: 20,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.62,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }
                        }

                        addRing(innerRing, innerRadius, 52, -math.pi / 2, 1.0);
                        addRing(
                          outerRing,
                          outerRadius,
                          44,
                          -math.pi / 3,
                          -0.65,
                        );

                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _ConstellationOrbitsPainter(
                                  center: center,
                                  innerRadius: innerRadius,
                                  outerRadius: outerRadius,
                                  innerCount: innerRing.length,
                                  outerCount: outerRing.length,
                                  baseAngle: baseAngle,
                                ),
                              ),
                            ),
                            ...nodes,
                          ],
                        );
                      },
                    ),
                    Positioned(
                      left: center.dx - 44,
                      top: center.dy - 44,
                      child: GestureDetector(
                        onTap: widget.onClose,
                        child: Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2.2),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.white.withValues(alpha: 0.35),
                                blurRadius: 24,
                              ),
                            ],
                          ),
                          child: ClipOval(
                            child: SourceImage(
                              source: widget.currentArtwork,
                              fallbackSource: widget.currentFallbackArtwork,
                              fit: BoxFit.cover,
                              fallback: Container(
                                color: const Color(0xFF141824),
                                child: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (totalPages > 1)
                      Positioned(
                        bottom: 18,
                        left: 20,
                        right: 20,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: safePage > 0
                                  ? () => setState(() => _page = safePage - 1)
                                  : null,
                              icon: const Icon(
                                Icons.chevron_left_rounded,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'Órbita ${safePage + 1} / $totalPages',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            IconButton(
                              onPressed: safePage + 1 < totalPages
                                  ? () => setState(() => _page = safePage + 1)
                                  : null,
                              icon: const Icon(
                                Icons.chevron_right_rounded,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ConstellationOrbitsPainter extends CustomPainter {
  const _ConstellationOrbitsPainter({
    required this.center,
    required this.innerRadius,
    required this.outerRadius,
    required this.innerCount,
    required this.outerCount,
    required this.baseAngle,
  });

  final Offset center;
  final double innerRadius;
  final double outerRadius;
  final int innerCount;
  final int outerCount;
  final double baseAngle;

  @override
  void paint(Canvas canvas, Size size) {
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: 0.16);
    if (innerCount > 0) canvas.drawCircle(center, innerRadius, ringPaint);
    if (outerCount > 0) canvas.drawCircle(center, outerRadius, ringPaint);

    final rayPaint = Paint()
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.18);
    for (var i = 0; i < innerCount; i++) {
      final a = -math.pi / 2 + baseAngle + (i / innerCount) * 2 * math.pi;
      final pt = Offset(
        center.dx + math.cos(a) * innerRadius,
        center.dy + math.sin(a) * innerRadius,
      );
      canvas.drawLine(center, pt, rayPaint);
    }
    for (var i = 0; i < outerCount; i++) {
      final a =
          -math.pi / 3 - baseAngle * 0.65 + (i / outerCount) * 2 * math.pi;
      final pt = Offset(
        center.dx + math.cos(a) * outerRadius,
        center.dy + math.sin(a) * outerRadius,
      );
      canvas.drawLine(center, pt, rayPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ConstellationOrbitsPainter oldDelegate) =>
      oldDelegate.baseAngle != baseAngle ||
      oldDelegate.innerCount != innerCount ||
      oldDelegate.outerCount != outerCount;
}
