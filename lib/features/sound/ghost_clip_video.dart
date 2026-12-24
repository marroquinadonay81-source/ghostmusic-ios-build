import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ghost_audio_lab.dart';
import 'ghost_ios_audio.dart';
import 'ghost_video_choice.dart';
import 'ghost_offline.dart' show GhostProxy;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:video_player/video_player.dart';

import '../../services/spotify_canvas/clip_debug_log.dart';
import '../../services/spotify_canvas/youtube_clip_canvas.dart';
import '../music/presentation/providers/music_providers.dart';
import '../themes/ghost_themes.dart' show ghostCanvasShowing;
import 'ghost_sound.dart';

/// Cómo se reproduce el video musical.
enum GhostClipMode {
  /// Canvas: repite un pedazo de ~10 s, sin sonido.
  canvas,

  /// Video: el video completo siguiendo a la canción.
  video,
}

/// GhostMusic: en modo Video el sonido sale del propio video (como Spotify).
/// Así el video nunca va adelantado ni atrasado: la canción sigue por detrás
/// sin volumen y, al volver a Música, sigue en el segundo donde iba el video.
/// Solo un video a la vez es "dueño" del sonido.
class GhostVideoAudio {
  GhostVideoAudio._();

  static Object? _owner;
  static double _savedVolume = 1;

  static bool get active => _owner != null;

  static Future<void> claim(Object owner, ProviderContainer container) async {
    if (_owner == null) {
      final volume = container.read(playerControllerProvider).value?.volume;
      _savedVolume = (volume == null || volume <= 0.01) ? 1 : volume;
      try {
        await container.read(playerControllerProvider.notifier).setVolume(0);
      } on Object {
        // Si no se pudo bajar, el video igual se ve.
      }
    }
    _owner = owner;
  }

  /// Devuelve el sonido a la canción. Con [songPosition] la canción salta a
  /// donde iba el video.
  static Future<void> release(
    Object owner,
    ProviderContainer container, {
    Duration? songPosition,
  }) async {
    if (_owner != owner) return;
    _owner = null;
    final controller = container.read(playerControllerProvider.notifier);
    try {
      if (songPosition != null) {
        final duration = container.read(playerControllerProvider).value?.duration;
        var target = songPosition < Duration.zero ? Duration.zero : songPosition;
        if (duration != null &&
            duration > Duration.zero &&
            target > duration - const Duration(seconds: 1)) {
          target = duration - const Duration(seconds: 1);
        }
        await controller.seek(target);
      }
    } on Object {
      // Sigue donde iba la canción.
    }
    try {
      await controller.setVolume(_savedVolume);
    } on Object {
      // nada
    }
  }
}

/// Video musical de YouTube (sin sonido). En Windows usa mpv; en el celular
/// usa el reproductor de Android (ExoPlayer), que maneja bien estos videos.
class GhostClipVideo extends StatefulWidget {
  const GhostClipVideo({
    required this.url,
    required this.isPlaying,
    required this.mode,
    this.fit = BoxFit.cover,
    this.reportVisibility = false,
    this.zoomLandscape = false,
    this.withSound = false,
    super.key,
  });

  /// GhostMusic: en modo Video, el sonido sale del video (iPhone y Android).
  final bool withSound;

  final Uri url;
  final bool isPlaying;
  final GhostClipMode mode;
  final BoxFit fit;

  /// Fondo a pantalla completa: los videos horizontales se acercan un poco
  /// más para que las franjas negras de cine que traen muchos videos
  /// musicales (arriba y abajo) queden fuera de la pantalla.
  final bool zoomLandscape;

  /// Avisa cuando el video se está viendo (para esconder la portada).
  final bool reportVisibility;

  @override
  State<GhostClipVideo> createState() => _GhostClipVideoState();
}

class _GhostClipVideoState extends State<GhostClipVideo>
    with WidgetsBindingObserver {
  // Windows (mpv)
  mk.Player? _mpv;
  mkv.VideoController? _mpvVideo;
  // Celular (ExoPlayer)
  VideoPlayerController? _exo;

  final List<StreamSubscription<Object?>> _subs = [];
  bool _ready = false;
  bool _active = true;
  bool _seeking = false;
  int _generation = 0;
  Duration _start = Duration.zero;
  Duration _end = Duration.zero;
  Timer? _syncTimer;
  Timer? _stallTimer;
  Duration _lastExoPosition = Duration.zero;

  void _setShowing(bool value) {
    if (widget.reportVisibility && ghostCanvasShowing.value != value) {
      ghostCanvasShowing.value = value;
    }
  }

  void _onBuffering(bool buffering) {
    if (buffering) {
      // Si se traba más de un momento, vuelve la portada.
      _stallTimer ??= Timer(const Duration(milliseconds: 1500), () {
        _stallTimer = null;
        _setShowing(false);
      });
    } else {
      _stallTimer?.cancel();
      _stallTimer = null;
      if (_ready) _setShowing(true);
    }
  }

  static bool _sessionChecked = false;
  VoidCallback? _rateListener;

  bool get _useMpv => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  ProviderContainer? _container;
  bool _videoEndHandled = false;
  String? _openedSongId;

  /// El sonido sale del video (no de la canción).
  bool get _videoSound =>
      widget.withSound &&
      widget.mode == GhostClipMode.video &&
      !_useMpv;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    try {
      _container = ProviderScope.containerOf(context, listen: false);
    } on Object {
      _container = null;
    }
  }

  /// Le devuelve el sonido a la canción, en el segundo donde iba el video.
  void _handBack() {
    final container = _container;
    if (container == null || !GhostVideoAudio.active) return;
    // Solo se mueve la canción si sigue siendo la misma del video.
    final sameSong = _openedSongId != null && _openedSongId == _songIdentity();
    final videoAt = sameSong ? _position : null;
    unawaited(
      GhostVideoAudio.release(
        this,
        container,
        songPosition: videoAt == null
            ? null
            : videoAt - Duration(milliseconds: _songOffsetMs()),
      ),
    );
    final exo = _exo;
    if (exo != null && exo.value.isInitialized) {
      unawaited(exo.setVolume(0));
    }
  }

  /// El video toma el sonido y se pone en el segundo donde va la canción.
  Future<void> _takeSound() async {
    final container = _container;
    if (container == null || !_videoSound) return;
    await GhostVideoAudio.claim(this, container);
    final exo = _exo;
    if (exo != null && exo.value.isInitialized) {
      await exo.setVolume(1);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _active = state == null || state == AppLifecycleState.resumed;
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant GhostClipVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode && widget.mode != GhostClipMode.video) {
      _handBack();
    }
    if (oldWidget.url != widget.url || oldWidget.mode != widget.mode) {
      unawaited(_open());
    } else if (oldWidget.isPlaying != widget.isPlaying) {
      unawaited(_syncPlayback());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasActive = _active;
    _active = state == AppLifecycleState.resumed;
    if (_videoSound && wasActive != _active) {
      if (!_active) {
        // Fuera de la app el video se pausa: la canción vuelve a sonar sola,
        // en el segundo donde iba el video.
        _handBack();
      } else {
        unawaited(() async {
          final song = _songPosition();
          if (song != null) {
            await _seek(song + Duration(milliseconds: _songOffsetMs()));
          }
          await _takeSound();
        }());
      }
    }
    unawaited(_syncPlayback());
  }

  ProviderContainer _containerNow() =>
      _container ?? ProviderScope.containerOf(context, listen: false);

  String? _songIdentity() {
    try {
      final snap = _containerNow().read(playerControllerProvider).value;
      if (snap == null) return null;
      return snap.trackId ?? '${snap.title}\u0000${snap.artist}';
    } on Object {
      return null;
    }
  }

  Duration? _songPosition() {
    try {
      final container = _containerNow();
      return container.read(playerControllerProvider).value?.position;
    } on Object {
      return null;
    }
  }

  /// Ajuste de sincronía guardado para la canción que suena (ms).
  int _songOffsetMs() {
    try {
      final container = _containerNow();
      final snap = container.read(playerControllerProvider).value;
      if (snap == null) return 0;
      return GhostVideoChoices.instance.offsetFor(snap.title ?? '', snap.artist ?? '');
    } on Object {
      return 0;
    }
  }

  /// Velocidad de la canción (el video la sigue).
  double get _songRate => Platform.isAndroid
      ? GhostAudioLab.instance.effectiveSpeed
      : GhostSoundSettings.instance.effectiveRate;

  double _videoRate = 1;

  Future<void> _setVideoRate(double rate) async {
    if ((rate - _videoRate).abs() < 0.004) return;
    _videoRate = rate;
    try {
      final mpv = _mpv;
      if (mpv != null) {
        await mpv.setRate(rate);
        return;
      }
      final exo = _exo;
      if (exo != null && exo.value.isInitialized) {
        await exo.setPlaybackSpeed(rate);
      }
    } on Object {
      // Algunos videos no aceptan cambiar la velocidad.
    }
  }

  // Reloj de la canción: la posición que publica el reproductor llega a
  // saltos; entre saltos se calcula con el tiempo que pasó.
  Duration? _lastSongPos;
  DateTime _lastSongAt = DateTime.now();

  Duration? _songNow() {
    final pos = _songPosition();
    if (pos == null) return null;
    final now = DateTime.now();
    if (pos != _lastSongPos) {
      _lastSongPos = pos;
      _lastSongAt = now;
      return pos;
    }
    if (!widget.isPlaying) return pos;
    var extra = now.difference(_lastSongAt);
    if (extra > const Duration(milliseconds: 1500)) {
      extra = const Duration(milliseconds: 1500);
    }
    return pos + extra * _songRate;
  }

  Future<void> _close() async {
    _setShowing(false);
    _stallTimer?.cancel();
    _stallTimer = null;
    _syncTimer?.cancel();
    _syncTimer = null;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    final mpv = _mpv;
    final exo = _exo;
    _mpv = null;
    _mpvVideo = null;
    _exo = null;
    try {
      await mpv?.dispose();
    } on Object {
      // nada
    }
    exo?.removeListener(_onExoTick);
    try {
      await exo?.dispose();
    } on Object {
      // nada
    }
  }

  Future<void> _open() async {
    final generation = ++_generation;
    if (mounted) setState(() => _ready = false);
    await _close();
    if (!mounted || generation != _generation) return;
    final window = YouTubeClipCanvasResolver.clipWindow(widget.url);
    if (window == null) return;
    _start = window.$1;
    _end = window.$1 + window.$2;
    final source = widget.url.removeFragment();
    final headers =
        YouTubeClipCanvasResolver.headersByUrl[source.toString()] ??
        const <String, String>{};
    final videoMode = widget.mode == GhostClipMode.video;
    _openedSongId = _songIdentity();
    var startAt = videoMode
        ? (_songPosition() ?? Duration.zero) + Duration(milliseconds: _songOffsetMs())
        : _start;
    if (startAt < Duration.zero) startAt = Duration.zero;
    _videoRate = 1;
    try {
      if (_useMpv) {
        await _openMpv(generation, source, headers, startAt, videoMode);
      } else {
        await _openExo(generation, source, headers, startAt);
      }
      if (!mounted || generation != _generation) return;
      if (videoMode && _videoSound) {
        // GhostMusic: el sonido sale del video. Ya no se corrige el video
        // contra la canción (por eso iba adelantado o atrasado); solo se
        // sigue cuando alguien adelanta o regresa la canción.
        _videoEndHandled = false;
        await _takeSound();
        Duration? lastSong;
        var lastAt = DateTime.now();
        _syncTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
          if (!_ready || _seeking) return;
          unawaited(_setVideoRate(_songRate));
          final song = _songPosition();
          final now = DateTime.now();
          if (song != null && lastSong != null && widget.isPlaying) {
            final expected =
                lastSong! + now.difference(lastAt) * _songRate;
            if ((song - expected).abs() > const Duration(milliseconds: 2500)) {
              _seeking = true;
              unawaited(
                _seek(song + Duration(milliseconds: _songOffsetMs()))
                    .whenComplete(() => _seeking = false),
              );
            }
          }
          lastSong = song;
          lastAt = now;
          // Terminó el video antes que la canción: pasa a la siguiente.
          final exo = _exo;
          if (!_videoEndHandled &&
              exo != null &&
              exo.value.isInitialized &&
              exo.value.duration > Duration.zero &&
              exo.value.position >=
                  exo.value.duration - const Duration(milliseconds: 400)) {
            _videoEndHandled = true;
            final container = _container;
            if (container != null) {
              unawaited(
                container.read(playerControllerProvider.notifier).playNext(),
              );
            }
          }
        });
      } else if (videoMode) {
        // Mantiene el video junto a la canción. Desfases chicos se corrigen
        // acelerando o frenando un poquito el video (sin saltos); solo si se
        // va muy lejos se salta al punto correcto.
        var lastSeek = DateTime.fromMillisecondsSinceEpoch(0);
        _syncTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
          if (!_ready || _seeking) return;
          final song = _songNow();
          final position = _position;
          if (song == null || position == null) return;
          final base = _songRate;
          if (!widget.isPlaying || !_active) {
            unawaited(_setVideoRate(base));
            return;
          }
          final target = song + Duration(milliseconds: _songOffsetMs());
          final drift = (position - target).inMilliseconds; // + = video adelantado
          // En el iPhone cada salto por internet tarda; ahí se salta menos.
          final ios = Platform.isIOS;
          final seekLimit = ios ? 2500 : 1500;
          final cooldown = Duration(seconds: ios ? 10 : 3);
          if (drift.abs() > seekLimit) {
            if (DateTime.now().difference(lastSeek) < cooldown) return;
            lastSeek = DateTime.now();
            _seeking = true;
            final lead = Duration(milliseconds: ios ? 350 : 120);
            unawaited(
              _seek(target + lead).whenComplete(() {
                _seeking = false;
                unawaited(_setVideoRate(base));
              }),
            );
            return;
          }
          if (drift.abs() > 90) {
            final nudge = (1 - drift / 4000).clamp(0.92, 1.08);
            unawaited(_setVideoRate(base * nudge));
          } else {
            unawaited(_setVideoRate(base));
          }
        });
      }
    } on Object catch (error) {
      clipLog('Video: ERROR al abrir $error');
      _setShowing(false);
    }
  }

  Future<void> _openMpv(
    int generation,
    Uri source,
    Map<String, String> headers,
    Duration startAt,
    bool videoMode,
  ) async {
    final player = mk.Player(
      configuration: const mk.PlayerConfiguration(
        title: 'GhostMusic Video',
        bufferSize: 32 * 1024 * 1024,
        logLevel: mk.MPVLogLevel.error,
      ),
    );
    final controller = mkv.VideoController(
      player,
    );
    _mpv = player;
    _mpvVideo = controller;
    _subs.add(
      player.stream.log.listen((log) {
        clipLog('mpv ${log.level} ${log.prefix}: ${log.text.trim()}');
      }),
    );
    final dynamic native = player.platform;
    try {
      final dynamic pending = controller.platform;
      final Future<Object?> ready = pending is Completer
          ? pending.future.then((value) => value as Object?)
          : pending is Future
          ? pending.then((value) => value as Object?)
          : Future<Object?>.value(pending);
      await ready.timeout(const Duration(seconds: 5));
    } on Object catch (error) {
      clipLog('Video(mpv): controller $error');
    }
    try {
      // Sin pista de audio ni salida de audio: no pelea con la música ni con
      // el DAC (eso causaba distorsión por ratos).
      await (native.setProperty('aid', 'no') as Future<void>);
      await (native.setProperty('ao', 'null') as Future<void>);
      await (native.setProperty('vid', 'auto') as Future<void>);
      await GhostProxy.applyToMpv(native);
      // El video va a la misma velocidad que la música (PC).
      await player.setRate(GhostSoundSettings.instance.effectiveRate);
      void followRate() {
        final mpv = _mpv;
        if (mpv != null) {
          unawaited(
            mpv.setRate(GhostSoundSettings.instance.effectiveRate)
                .catchError((Object _) {}),
          );
        }
      }
      final previousListener = _rateListener;
      if (previousListener != null) {
        GhostSoundSettings.instance.removeListener(previousListener);
      }
      GhostSoundSettings.instance.addListener(followRate);
      _rateListener = followRate;
    } on Object catch (error) {
      clipLog('Video(mpv): props $error');
    }
    await player
        .open(mk.Media(source.toString(), httpHeaders: headers), play: false)
        .timeout(const Duration(seconds: 12));
    if (!mounted || generation != _generation) return;
    _subs.add(
      player.stream.position.listen((position) {
        if (!_ready && position > Duration.zero) {
          if (mounted) setState(() => _ready = true);
          _setShowing(true);
        }
        _onPosition(position);
      }),
    );
    _subs.add(player.stream.buffering.listen(_onBuffering));
    _subs.add(
      player.stream.completed.listen((done) {
        if (done && widget.mode == GhostClipMode.canvas) {
          unawaited(player.seek(_start).then((_) => player.play()));
        }
      }),
    );
    unawaited(
      player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 20))
          .then((_) async {
            await player.seek(startAt);
            await _syncPlayback();
          })
          .catchError((Object error) {
            clipLog('Video(mpv): sin duración $error');
          }),
    );
  }

  Future<void> _openExo(
    int generation,
    Uri source,
    Map<String, String> headers,
    Duration startAt,
  ) async {
    final controller = VideoPlayerController.networkUrl(
      source,
      httpHeaders: headers,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: !Platform.isIOS),
    );
    _exo = controller;
    await controller.initialize().timeout(const Duration(seconds: 20));
    // Reafirmar la sesión de audio solo la primera vez: hacerlo con cada
    // video (cada canción) podía dejar la música muda a media canción.
    if (!_sessionChecked) {
      _sessionChecked = true;
      unawaited(GhostIosAudio.ensureMusicSession());
    }
    if (!mounted || generation != _generation) {
      await controller.dispose();
      return;
    }
    await controller.setVolume(0);
    await controller.setLooping(false);
    controller.addListener(_onExoTick);
    await controller.seekTo(startAt);
    await _syncPlayback();
    if (mounted) setState(() {});
  }

  void _onExoTick() {
    final controller = _exo;
    if (controller == null || !controller.value.isInitialized) return;
    final position = controller.value.position;
    if (!_ready && controller.value.isPlaying && position > Duration.zero) {
      if (mounted) setState(() => _ready = true);
      _setShowing(true);
    }
    // En el celular "isBuffering" se queda prendido a veces aunque el video
    // avance; se usa si la posición avanza para saber si se está viendo.
    if (position != _lastExoPosition) {
      _lastExoPosition = position;
      _onBuffering(false);
    } else if (controller.value.isPlaying) {
      _onBuffering(true);
    }
    _onPosition(position);
  }

  void _onPosition(Duration position) {
    if (widget.mode != GhostClipMode.canvas || _seeking) return;
    if (position >= _end) {
      _seeking = true;
      unawaited(_seek(_start).whenComplete(() => _seeking = false));
    }
  }

  Duration? get _position {
    if (_mpv != null) return _mpv!.state.position;
    final exo = _exo;
    if (exo != null && exo.value.isInitialized) return exo.value.position;
    return null;
  }

  Future<void> _seek(Duration position) async {
    if (_mpv != null) {
      await _mpv!.seek(position);
    } else if (_exo != null) {
      await _exo!.seekTo(position);
    }
    await _syncPlayback();
  }

  Future<void> _syncPlayback() async {
    final shouldPlay = widget.isPlaying && _active;
    final mpv = _mpv;
    if (mpv != null) {
      if (shouldPlay && !mpv.state.playing) {
        await mpv.play();
      } else if (!shouldPlay && mpv.state.playing) {
        await mpv.pause();
      }
      return;
    }
    final exo = _exo;
    if (exo == null || !exo.value.isInitialized) return;
    if (shouldPlay && !exo.value.isPlaying) {
      await exo.play();
    } else if (!shouldPlay && exo.value.isPlaying) {
      await exo.pause();
    }
  }

  @override
  void dispose() {
    // Al salir del video, la canción vuelve a sonar donde iba el video.
    if (_videoSound) _handBack();
    _generation++;
    final rateListener = _rateListener;
    if (rateListener != null) {
      GhostSoundSettings.instance.removeListener(rateListener);
    }
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget? child;
    final mpvVideo = _mpvVideo;
    final exo = _exo;
    if (mpvVideo != null) {
      child = mkv.Video(
        controller: mpvVideo,
        fit: widget.fit,
        controls: mkv.NoVideoControls,
        fill: Colors.transparent,
      );
    } else if (exo != null && exo.value.isInitialized) {
      final size = exo.value.size;
      Widget fitted = FittedBox(
        fit: widget.fit,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: size.width <= 0 ? 16 : size.width,
          height: size.height <= 0 ? 9 : size.height,
          child: VideoPlayer(exo),
        ),
      );
      final landscape =
          size.width > 0 && size.height > 0 && size.width > size.height * 1.3;
      if (widget.zoomLandscape && landscape) {
        fitted = Transform.scale(scale: 1.32, child: fitted);
      }
      child = SizedBox.expand(child: fitted);
    }
    if (child == null) return const SizedBox.expand();
    return AnimatedOpacity(
      opacity: _ready ? 1 : 0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOut,
      child: ClipRect(child: child),
    );
  }
}

/// Fondo de video a pantalla completa (vertical) para el reproductor:
/// el Canvas repite su pedazo y el modo Video muestra todo el video.
class GhostFullscreenVideoBackground extends StatelessWidget {
  const GhostFullscreenVideoBackground({
    required this.url,
    required this.isPlaying,
    required this.mode,
    super.key,
  });

  final Uri url;
  final bool isPlaying;
  final GhostClipMode mode;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: ghostCanvasShowing,
          builder: (context, showing, _) => AnimatedOpacity(
            opacity: showing || mode == GhostClipMode.video ? 1 : 0,
            duration: const Duration(milliseconds: 380),
            child: const ColoredBox(color: Colors.black),
          ),
        ),
        GhostClipVideo(
          key: ValueKey('bg-${url.removeFragment()}-${mode.name}'),
          url: url,
          isPlaying: isPlaying,
          mode: mode,
          reportVisibility: mode == GhostClipMode.canvas,
          zoomLandscape: true,
        ),
        // Oscurece arriba y abajo para que se lean los textos y botones.
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xAA000000),
                  Color(0x22000000),
                  Color(0x33000000),
                  Color(0xDD000000),
                ],
                stops: [0, 0.25, 0.55, 1],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Modo Video: el video va en una ventanita 16:9 (como YouTube) con sus
/// controles encima; abajo queda la información de la canción. "Ampliar"
/// lo abre en horizontal a pantalla completa.
class GhostVideoModeView extends ConsumerWidget {
  const GhostVideoModeView({
    required this.url,
    this.onCollapse,
    super.key,
  });

  final Uri? url;
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(playerControllerProvider).value;
    final controller = ref.read(playerControllerProvider.notifier);
    final playing = snapshot?.status.name == 'playing';
    final position = snapshot?.position ?? Duration.zero;
    final duration = snapshot?.duration ?? Duration.zero;
    final url = this.url;
    return Material(
      color: Colors.black,
      child: SafeArea(
        bottom: false,
        // En PC la ventana es ancha: el video queda centrado y de tamaño medio.
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
              child: Row(
                children: [
                  if (onCollapse != null)
                    IconButton(
                      color: Colors.white,
                      tooltip: 'Cerrar',
                      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                      onPressed: onCollapse,
                    ),
                  const Spacer(),
                  _PillButton(
                    icon: Icons.music_note_rounded,
                    label: 'Música',
                    onTap: () => GhostSoundSettings.instance
                        .setWatchMode(GhostWatchMode.music),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: url == null
                      ? const ColoredBox(
                          color: Color(0xFF111111),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 26,
                                  height: 26,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                ),
                                SizedBox(height: 10),
                                Text(
                                  'Buscando el video musical…',
                                  style: TextStyle(color: Colors.white70, fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ValueListenableBuilder<bool>(
                          valueListenable: ghostLandscapeOpen,
                          // Mientras está abierta la vista horizontal, este
                          // video se apaga: dos videos HD a la vez trababan todo.
                          builder: (context, landscape, _) => landscape
                              ? const ColoredBox(color: Colors.black)
                              : GhostYoutubeVideoFrame(
                                  url: url,
                                  playing: playing,
                                  position: position,
                                  duration: duration,
                                  onToggle: controller.togglePlayPause,
                                  onSeek: controller.seek,
                                  fullscreen: false,
                                  onFullscreen: () =>
                                      openGhostLandscapeVideo(context, url),
                                ),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    snapshot?.title ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    snapshot?.artist ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 14),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _ChipAction(
                    icon: Icons.skip_previous_rounded,
                    label: 'Anterior',
                    onTap: () => controller.playPrevious(),
                  ),
                  _ChipAction(
                    icon: Icons.skip_next_rounded,
                    label: 'Siguiente',
                    onTap: () => controller.playNext(),
                  ),
                  _ChipAction(
                    icon: Icons.fullscreen_rounded,
                    label: 'Ampliar',
                    onTap: url == null
                        ? null
                        : () => openGhostLandscapeVideo(context, url),
                  ),
                ],
              ),
            ),
            const Spacer(),
          ],
        ),
        ),
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white12,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: Colors.white),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChipAction extends StatelessWidget {
  const _ChipAction({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1C1C1C),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: onTap == null ? Colors.white30 : Colors.white),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: onTap == null ? Colors.white30 : Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Video con controles al estilo YouTube: tocar muestra/oculta los
/// controles, doble toque a los lados salta 10 s, barra roja abajo.
class GhostYoutubeVideoFrame extends StatefulWidget {
  const GhostYoutubeVideoFrame({
    required this.url,
    required this.playing,
    required this.position,
    required this.duration,
    required this.onToggle,
    required this.onSeek,
    required this.fullscreen,
    required this.onFullscreen,
    super.key,
  });

  final Uri url;
  final bool playing;
  final Duration position;
  final Duration duration;
  final Future<void> Function() onToggle;
  final Future<void> Function(Duration) onSeek;
  final bool fullscreen;
  final VoidCallback onFullscreen;

  @override
  State<GhostYoutubeVideoFrame> createState() => _GhostYoutubeVideoFrameState();
}

class _GhostYoutubeVideoFrameState extends State<GhostYoutubeVideoFrame> {
  bool _controls = true;
  Timer? _hide;
  double? _scrub;
  String? _flash;
  Timer? _flashTimer;

  /// Controles bloqueados (como AuraMusic): los toques no hacen nada, solo
  /// aparece el botón para desbloquear.
  bool _locked = false;
  bool _showUnlock = false;
  Timer? _unlockTimer;

  /// Marcas de SponsorBlock del video (partes que no son la canción).
  List<GhostSponsorSegment> _segments = const [];
  String? _segmentsFor;

  @override
  void initState() {
    super.initState();
    _scheduleHide();
    _loadSegments();
  }

  @override
  void didUpdateWidget(covariant GhostYoutubeVideoFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _loadSegments();
  }

  void _loadSegments() {
    final id = YouTubeClipCanvasResolver
        .videoIdByUrl[widget.url.removeFragment().toString()];
    if (id == null || id == _segmentsFor) return;
    _segmentsFor = id;
    _segments = const [];
    unawaited(
      GhostSponsorBlock.segmentsFor(id).then((list) {
        if (mounted && _segmentsFor == id) setState(() => _segments = list);
      }),
    );
  }

  void _tapLocked() {
    setState(() => _showUnlock = true);
    _unlockTimer?.cancel();
    _unlockTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _showUnlock = false);
    });
  }

  void _setLocked(bool locked) {
    HapticFeedback.mediumImpact();
    _unlockTimer?.cancel();
    setState(() {
      _locked = locked;
      _showUnlock = false;
      _controls = !locked;
    });
    if (!locked) _scheduleHide();
  }

  void _cycleSpeed() {
    const rates = <double>[0.75, 1.0, 1.25, 1.5, 2.0];
    final settings = GhostSoundSettings.instance;
    final index = rates.indexWhere((r) => (r - settings.playbackRate).abs() < 0.01);
    settings.setPlaybackRate(rates[(index + 1) % rates.length]);
    HapticFeedback.selectionClick();
    _scheduleHide();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _flashTimer?.cancel();
    _unlockTimer?.cancel();
    super.dispose();
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && widget.playing && _scrub == null) {
        setState(() => _controls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _jump(int seconds) {
    final total = widget.duration;
    var target = widget.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (total > Duration.zero && target > total) target = total;
    unawaited(widget.onSeek(target));
    HapticFeedback.selectionClick();
    setState(() => _flash = seconds > 0 ? '+10 s' : '−10 s');
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  String _time(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
    return '${h > 0 ? '$h:' : ''}$mm:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
    final progress = _scrub ??
        (total <= 0 ? 0.0 : (widget.position.inMilliseconds / total).clamp(0.0, 1.0));
    final shown = Duration(milliseconds: (progress * total).round());
    return LayoutBuilder(
      builder: (context, box) {
        // En PC: mover el mouse muestra los controles; flechas ±10 s y
        // espacio pausa, como en YouTube.
        return Focus(
          autofocus: widget.fullscreen,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            final key = event.logicalKey;
            if (key == LogicalKeyboardKey.arrowRight) {
              _jump(10);
            } else if (key == LogicalKeyboardKey.arrowLeft) {
              _jump(-10);
            } else if (key == LogicalKeyboardKey.space ||
                key == LogicalKeyboardKey.keyK) {
              unawaited(widget.onToggle());
            } else if (key == LogicalKeyboardKey.keyF) {
              widget.onFullscreen();
            } else if (key == LogicalKeyboardKey.escape && widget.fullscreen) {
              Navigator.of(context).maybePop();
            } else {
              return KeyEventResult.ignored;
            }
            return KeyEventResult.handled;
          },
          child: MouseRegion(
          onHover: (_) {
            if (!_controls) setState(() => _controls = true);
            _scheduleHide();
          },
          child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            GhostClipVideo(
              key: ValueKey('yt-${widget.url.removeFragment()}-${widget.fullscreen}'),
              url: widget.url,
              isPlaying: widget.playing,
              mode: GhostClipMode.video,
              fit: BoxFit.contain,
              withSound: true,
            ),
            // Zonas de toque: izquierda / derecha (doble toque = ±10 s).
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleControls,
                    onDoubleTap: () => _jump(-10),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleControls,
                    onDoubleTap: () => _jump(10),
                  ),
                ),
              ],
            ),
            // Bloqueado: tapa todos los toques; solo deja ver el botón para
            // desbloquear.
            if (_locked)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _tapLocked,
                  child: AnimatedOpacity(
                    opacity: _showUnlock ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Center(
                      child: IgnorePointer(
                        ignoring: !_showUnlock,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.black87,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => _setLocked(false),
                          icon: const Icon(Icons.lock_open_rounded),
                          label: const Text('Desbloquear'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_flash != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(_flash!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ),
              ),
            IgnorePointer(
              ignoring: !_controls,
              child: AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      onTap: _toggleControls,
                      child: const ColoredBox(color: Color(0x66000000)),
                    ),
                    // Bloquear los controles (arriba a la izquierda).
                    Positioned(
                      top: widget.fullscreen ? 16 : 6,
                      left: 6,
                      child: IconButton(
                        color: Colors.white,
                        tooltip: 'Bloquear controles',
                        icon: const Icon(Icons.lock_outline_rounded),
                        onPressed: () => _setLocked(true),
                      ),
                    ),
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _YtRoundButton(
                            icon: Icons.replay_10_rounded,
                            size: widget.fullscreen ? 34 : 28,
                            onTap: () {
                              _jump(-10);
                              _scheduleHide();
                            },
                          ),
                          SizedBox(width: widget.fullscreen ? 48 : 32),
                          _YtRoundButton(
                            icon: widget.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: widget.fullscreen ? 52 : 42,
                            onTap: () {
                              HapticFeedback.lightImpact();
                              unawaited(widget.onToggle());
                              _scheduleHide();
                            },
                          ),
                          SizedBox(width: widget.fullscreen ? 48 : 32),
                          _YtRoundButton(
                            icon: Icons.forward_10_rounded,
                            size: widget.fullscreen ? 34 : 28,
                            onTap: () {
                              _jump(10);
                              _scheduleHide();
                            },
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 4,
                      bottom: widget.fullscreen ? 22 : 10,
                      child: Row(
                        children: [
                          Text(
                            '${_time(shown)} / ${_time(widget.duration)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              shadows: [Shadow(blurRadius: 4)],
                            ),
                          ),
                          const Spacer(),
                          // Chip de velocidad (como AuraMusic).
                          ListenableBuilder(
                            listenable: GhostSoundSettings.instance,
                            builder: (context, _) {
                              final rate = GhostSoundSettings.instance.playbackRate;
                              final label = rate == rate.roundToDouble()
                                  ? '${rate.round()}x'
                                  : '${rate}x';
                              return TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                                  minimumSize: const Size(44, 30),
                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: _cycleSpeed,
                                child: Text(
                                  label,
                                  style: const TextStyle(fontWeight: FontWeight.w800),
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            color: Colors.white,
                            tooltip: widget.fullscreen ? 'Salir' : 'Pantalla completa',
                            icon: Icon(
                              widget.fullscreen
                                  ? Icons.fullscreen_exit_rounded
                                  : Icons.fullscreen_rounded,
                            ),
                            onPressed: widget.onFullscreen,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Barra roja de progreso (siempre visible, más gruesa con controles).
            if (!_locked)
            Positioned(
              left: 0,
              right: 0,
              bottom: widget.fullscreen ? 12 : 0,
              height: 22,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (d) {
                  _hide?.cancel();
                  setState(() {
                    _controls = true;
                    _scrub = (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0);
                  });
                },
                onHorizontalDragUpdate: (d) => setState(
                  () => _scrub = (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                ),
                onHorizontalDragEnd: (_) {
                  final f = _scrub;
                  if (f != null && total > 0) {
                    unawaited(widget.onSeek(Duration(milliseconds: (f * total).round())));
                  }
                  setState(() => _scrub = null);
                  _scheduleHide();
                },
                onTapUp: (d) {
                  if (!_controls || total <= 0) {
                    _toggleControls();
                    return;
                  }
                  final f = (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0);
                  unawaited(widget.onSeek(Duration(milliseconds: (f * total).round())));
                  _scheduleHide();
                },
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    height: 14,
                    child: CustomPaint(
                      size: Size(box.maxWidth, 14),
                      painter: _YtBarPainter(
                        progress: progress,
                        thick: _controls || _scrub != null,
                        segments: _segments,
                        totalSeconds: total / 1000,
                      ),
                    ),
                  ),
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
}

class _YtRoundButton extends StatelessWidget {
  const _YtRoundButton({required this.icon, required this.size, required this.onTap});
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black38,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(size * 0.28),
          child: Icon(icon, size: size, color: Colors.white),
        ),
      ),
    );
  }
}

class _YtBarPainter extends CustomPainter {
  _YtBarPainter({
    required this.progress,
    required this.thick,
    this.segments = const [],
    this.totalSeconds = 0,
  });
  final double progress;
  final bool thick;
  final List<GhostSponsorSegment> segments;
  final double totalSeconds;

  @override
  void paint(Canvas canvas, Size size) {
    final h = thick ? 3.5 : 2.5;
    final y = size.height - h;
    canvas.drawRect(
      Rect.fromLTWH(0, y, size.width, h),
      Paint()..color = Colors.white24,
    );
    // Marcas de SponsorBlock (patrocinio, intro, partes sin música…).
    if (totalSeconds > 0) {
      for (final s in segments) {
        final a = (s.start / totalSeconds).clamp(0.0, 1.0);
        final b = (s.end / totalSeconds).clamp(0.0, 1.0);
        if (b <= a) continue;
        canvas.drawRect(
          Rect.fromLTWH(size.width * a, y, size.width * (b - a), h),
          Paint()..color = s.color,
        );
      }
    }
    canvas.drawRect(
      Rect.fromLTWH(0, y, size.width * progress, h),
      Paint()..color = const Color(0xFFFF0033),
    );
    if (thick) {
      canvas.drawCircle(
        Offset(size.width * progress, y + h / 2),
        6.5,
        Paint()..color = const Color(0xFFFF0033),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _YtBarPainter old) =>
      old.progress != progress ||
      old.thick != thick ||
      !identical(old.segments, segments) ||
      old.totalSeconds != totalSeconds;
}

/// Una parte marcada en SponsorBlock (en segundos del video).
class GhostSponsorSegment {
  const GhostSponsorSegment(this.start, this.end, this.category);
  final double start;
  final double end;
  final String category;

  /// Los mismos colores que usa SponsorBlock.
  Color get color => switch (category) {
    'sponsor' => const Color(0xFF00D400),
    'selfpromo' => const Color(0xFFFFFF00),
    'interaction' => const Color(0xFFCC00FF),
    'intro' => const Color(0xFF00FFFF),
    'outro' => const Color(0xFF0202ED),
    'preview' => const Color(0xFF008FD6),
    'music_offtopic' => const Color(0xFFFF9900),
    'filler' => const Color(0xFF7300FF),
    _ => Colors.white70,
  };
}

/// SponsorBlock (sponsor.ajay.app, gratis y sin cuenta): marca en la barra
/// del video las partes que no son la canción (intros, patrocinios, partes
/// sin música). Solo se manda el id del video.
class GhostSponsorBlock {
  GhostSponsorBlock._();

  static final Map<String, List<GhostSponsorSegment>> _cache = {};

  static Future<List<GhostSponsorSegment>> segmentsFor(String videoId) async {
    final cached = _cache[videoId];
    if (cached != null) return cached;
    const categories =
        '["sponsor","selfpromo","interaction","intro","outro","preview","music_offtopic","filler"]';
    final uri = Uri.https('sponsor.ajay.app', '/api/skipSegments', {
      'videoID': videoId,
      'categories': categories,
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    var result = const <GhostSponsorSegment>[];
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final body = await res.transform(utf8.decoder).join();
        final data = jsonDecode(body);
        if (data is List) {
          result = [
            for (final item in data)
              if (item is Map &&
                  item['segment'] is List &&
                  (item['segment'] as List).length == 2)
                GhostSponsorSegment(
                  ((item['segment'] as List)[0] as num).toDouble(),
                  ((item['segment'] as List)[1] as num).toDouble(),
                  '${item['category'] ?? ''}',
                ),
          ];
        }
      } else {
        await res.drain<void>();
      }
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
    _cache[videoId] = result;
    if (_cache.length > 60) _cache.remove(_cache.keys.first);
    return result;
  }
}

/// true mientras se ve el video en horizontal (pantalla completa).
final ValueNotifier<bool> ghostLandscapeOpen = ValueNotifier<bool>(false);

/// Abre el video en horizontal, a pantalla completa.
Future<void> openGhostLandscapeVideo(BuildContext context, Uri url) async {
  ghostLandscapeOpen.value = true;
  final mobile = Platform.isAndroid || Platform.isIOS;
  if (mobile) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }
  if (!context.mounted) {
    ghostLandscapeOpen.value = false;
    return;
  }
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) => _LandscapeVideoPage(url: url),
    ),
  );
  ghostLandscapeOpen.value = false;
  if (mobile) {
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
}

class _LandscapeVideoPage extends ConsumerWidget {
  const _LandscapeVideoPage({required this.url});

  final Uri url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(playerControllerProvider).value;
    final controller = ref.read(playerControllerProvider.notifier);
    final playing = snapshot?.status.name == 'playing';
    return Scaffold(
      backgroundColor: Colors.black,
      body: GhostYoutubeVideoFrame(
        url: url,
        playing: playing,
        position: snapshot?.position ?? Duration.zero,
        duration: snapshot?.duration ?? Duration.zero,
        onToggle: controller.togglePlayPause,
        onSeek: controller.seek,
        fullscreen: true,
        onFullscreen: () => Navigator.of(context).pop(),
      ),
    );
  }
}
