import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ghost_audio_lab.dart';
import 'ghost_ios_audio.dart';
import 'ghost_mini_window.dart';
import 'ghost_video_choice.dart';
import 'ghost_offline.dart' show GhostProxy;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:video_player/video_player.dart';

import '../../services/player/player_service.dart' show PlayerSnapshot;
import '../../services/spotify_canvas/clip_debug_log.dart';
import '../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../services/spotify_canvas/youtube_clip_canvas.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/providers/spotify_canvas_provider.dart';
import '../radio/ghost_live.dart' show ghostIsDirectAudio;
import '../themes/ghost_themes.dart' show ghostCanvasShowing;
import 'ghost_sound.dart';
import 'ghost_video_audio.dart';

/// PC: está abierto el mini reproductor flotante. Los videos de la ventana
/// grande se apagan para que no haya dos a la vez.
final ValueNotifier<bool> ghostMiniWindowOpen = ValueNotifier<bool>(false);

/// El último salto que pidió el usuario en la barra del video. Mientras el
/// salto se completa, la canción o el video pueden avisar por un momento que
/// van en otro segundo (o en el inicio); manda lo que pidió el usuario.
class _UserSeek {
  _UserSeek(this.target, this.song);

  /// Segundo de la canción que se pidió.
  final Duration target;
  final String? song;
  final DateTime at = DateTime.now();

  static _UserSeek? last;

  Duration get age => DateTime.now().difference(at);

  /// ¿[position] es un segundo razonable después de este salto? Puede ir
  /// atrasado (todavía carga), pero no lejos de lo que se pidió.
  bool reached(Duration position, Duration target, double rate) =>
      position >= target - const Duration(seconds: 3) &&
      position <= target + age * rate + const Duration(seconds: 3);
}

/// Cómo se reproduce el video musical.
enum GhostClipMode {
  /// Canvas: repite un pedazo de ~10 s, sin sonido.
  canvas,

  /// Video: el video completo siguiendo a la canción.
  video,
}

/// Video musical de YouTube. En Windows usa mpv; en el celular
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
    this.onMappedToSong,
    super.key,
  });

  /// Avisa si el video trae partes sin música (intro, actuación) y por eso va
  /// en otro segundo que la canción.
  final ValueChanged<bool>? onMappedToSong;

  /// Modo Video: el sonido sale del propio video y no de la canción.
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

  // --- Sonido del video ---------------------------------------------------
  // Casi todos los videos de YouTube vienen solo con imagen: el sonido se
  // busca aparte (el del mismo video). En PC lo une mpv; en el celular va en
  // un segundo reproductor (_voice) y la imagen lo sigue. La canción solo se
  // calla cuando ese sonido ya está listo y en el segundo correcto; si no se
  // consigue, sigue sonando la canción y nadie se queda en silencio.
  ProviderContainer? _container;
  VideoPlayerController? _voice;
  bool _voiceReady = false;
  bool _claiming = false;
  bool _ticking = false;
  bool _endHandled = false;
  String? _openedSong;
  double _voiceRate = 1;
  int _alignTries = 0;
  Duration _alignLead = Duration.zero;
  DateTime _alignedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration? _ownedSongPos;
  DateTime _ownedSongAt = DateTime.now();

  bool get _videoSound =>
      widget.withSound &&
      widget.mode == GhostClipMode.video &&
      // En exclusivo o bit-perfect la canción tiene la tarjeta de sonido solo
      // para ella: el video no podría sonar.
      !(_useMpv &&
          (GhostSoundSettings.instance.exclusive ||
              GhostSoundSettings.instance.bitPerfect));

  bool get _owns => GhostVideoAudio.isOwner(this);

  // --- Partes del video que no son la canción ------------------------------
  // Muchos videos traen una intro o una parte actuada que la canción no
  // tiene (las marca SponsorBlock). Se saltan para que el video entre
  // cantando lo mismo que venía sonando.
  List<(int, int)> _gaps = const [];
  int _muteTicks = 0;

  /// Segundo del video que corresponde a un segundo de la canción.
  Duration _videoFor(Duration song) {
    final offset = _songOffsetMs();
    // Si la sincronizaste a mano, manda tu ajuste.
    if (offset != 0) return song + Duration(milliseconds: offset);
    var at = song.inMilliseconds;
    for (final (start, end) in _gaps) {
      if (at < start) break;
      at += end - start;
    }
    return Duration(milliseconds: at);
  }

  /// Segundo de la canción que corresponde a un segundo del video.
  Duration _songFor(Duration video) {
    final offset = _songOffsetMs();
    if (offset != 0) return video - Duration(milliseconds: offset);
    final at = video.inMilliseconds;
    var skipped = 0;
    for (final (start, end) in _gaps) {
      if (at <= start) break;
      skipped += (at < end ? at : end) - start;
    }
    return Duration(milliseconds: at - skipped);
  }

  Future<void> _loadGaps(int generation, Uri source) async {
    bool stale() => !mounted || generation != _generation;
    try {
      final id = YouTubeClipCanvasResolver.videoIdByUrl[source.toString()];
      if (id == null) return;
      final marks = await GhostSponsorBlock.segmentsFor(id)
          .timeout(const Duration(seconds: 4));
      if (stale() || marks.isEmpty) return;
      var video = Duration.zero;
      for (var i = 0; i < 20 && video <= Duration.zero; i++) {
        video = _mpv?.state.duration ?? _exo?.value.duration ?? Duration.zero;
        if (video > Duration.zero) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (stale()) return;
      }
      final song = _container
          ?.read(playerControllerProvider)
          .value
          ?.duration;
      if (video <= Duration.zero || song == null || song <= Duration.zero) {
        return;
      }
      final raw =
          [
            for (final mark in marks)
              if ((mark.category == 'music_offtopic' ||
                      mark.category == 'intro') &&
                  mark.end - mark.start >= 1.5)
                ((mark.start * 1000).round(), (mark.end * 1000).round()),
          ]..sort((a, b) => a.$1.compareTo(b.$1));
      final gaps = <(int, int)>[];
      for (final (start, end) in raw) {
        // Una intro "casi" al inicio cuenta desde el inicio.
        final from = start < 1000 ? 0 : start;
        if (gaps.isNotEmpty && from <= gaps.last.$2) {
          final last = gaps.removeLast();
          gaps.add((last.$1, end > last.$2 ? end : last.$2));
        } else {
          gaps.add((from, end));
        }
      }
      var total = 0;
      for (final (start, end) in gaps) {
        total += end - start;
      }
      // Solo si de verdad la canción no las trae: sin esas partes, el video
      // tiene que durar más parecido a la canción que con ellas.
      final before = (video.inMilliseconds - song.inMilliseconds).abs();
      final after = (video.inMilliseconds - total - song.inMilliseconds).abs();
      if (total == 0 || after + 1000 >= before) return;
      _gaps = gaps;
      _resetAlign();
      widget.onMappedToSong?.call(true);
      clipLog('Video: se saltan ${(total / 1000).round()} s sin música');
    } on Object catch (error) {
      clipLog('Video: sin marcas ($error)');
    }
  }

  String? _songKey() {
    try {
      final snap = _container?.read(playerControllerProvider).value;
      if (snap == null) return null;
      return '${snap.title}|${snap.artist}';
    } on Object {
      return null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  /// El video se pausa al salir de la app (o al minimizarla en PC). Abrir el
  /// Centro de Control o las notificaciones no es salir: ahí sigue igual, sin
  /// pasarle el sonido a la canción y de vuelta.
  bool _isActive(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  /// Este video tiene el volumen subido.
  bool _loud = false;

  /// Volumen de lo que suena del video.
  Future<void> _setSoundVolume(double volume) async {
    _loud = volume > 0;
    try {
      final mpv = _mpv;
      if (mpv != null) {
        await mpv.setVolume(volume * 100);
        return;
      }
      await (_voice ?? _exo)?.setVolume(volume);
    } on Object {
      // Se cerró el video.
    }
  }

  void _followVolume() {
    final volume = GhostVideoAudio.volume.value;
    if (_owns && volume != null) unawaited(_setSoundVolume(volume));
  }

  void _resetAlign() {
    _alignTries = 0;
    _alignLead = Duration(milliseconds: Platform.isIOS ? 350 : 150);
    _alignedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _ownedSongPos = null;
    _endHandled = false;
  }

  /// Busca el sonido del video (si el enlace no lo trae).
  Future<void> _prepareVoice(int generation, Uri source) async {
    bool stale() => !mounted || generation != _generation;
    try {
      // iPhone: el formato HLS ya trae imagen y sonido juntos.
      if (!_useMpv && source.toString().contains('.m3u8')) {
        _voiceReady = true;
        return;
      }
      final id = YouTubeClipCanvasResolver.videoIdByUrl[source.toString()];
      final container = _container;
      if (id == null || container == null) return;
      final audio = await container
          .read(youtubeClipCanvasResolverProvider)
          .resolveSongAudio(id, Duration.zero)
          .timeout(const Duration(seconds: 25));
      if (audio == null || stale()) return;
      if (_useMpv) {
        for (var i = 0; i < 100 && !_ready; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          if (stale()) return;
        }
        final mpv = _mpv;
        if (mpv == null || !_ready) return;
        await mpv.setVolume(0);
        await mpv.setAudioTrack(mk.AudioTrack.uri(audio.uri.toString()));
        // Se espera a que de verdad haya salida de sonido.
        final dynamic native = mpv.platform;
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          if (stale()) return;
          var output = '';
          try {
            output = '${await native.getProperty('current-ao')}'.trim();
          } on Object {
            // Todavía no abre.
          }
          if (output.isNotEmpty && output != 'null') {
            _voiceReady = true;
            clipLog('Video: sonido listo ($output)');
            return;
          }
        }
        clipLog('Video: sin salida de sonido, sigue la canción');
        return;
      }
      final voice = VideoPlayerController.networkUrl(
        audio.uri,
        httpHeaders: audio.headers,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: !Platform.isIOS),
      );
      try {
        await voice.initialize().timeout(const Duration(seconds: 20));
        await voice.setVolume(0);
      } on Object {
        unawaited(voice.dispose());
        rethrow;
      }
      if (stale()) {
        unawaited(voice.dispose());
        return;
      }
      _voice = voice;
      _voiceRate = 1;
      _voiceReady = true;
      clipLog('Video: sonido listo');
      await _syncPlayback();
    } on Object catch (error) {
      clipLog('Video: sin sonido propio ($error), sigue la canción');
    }
  }

  Future<Duration?> _freshPosition(VideoPlayerController? player) async {
    if (player == null || !player.value.isInitialized) return null;
    return await player.position ?? player.value.position;
  }

  /// Dónde va lo que se oye (o se va a oír) del video.
  Future<Duration?> _soundPosition() async {
    final mpv = _mpv;
    if (mpv != null) return mpv.state.position;
    return _freshPosition(_voice ?? _exo);
  }

  Future<void> _seekSound(Duration position) async {
    final target = position < Duration.zero ? Duration.zero : position;
    final voice = _voice;
    if (voice != null) {
      await voice.seekTo(target);
      await _syncPlayback();
    } else {
      await _seek(target);
    }
  }

  /// Pone el sonido del video en el segundo de la canción y, cuando calza,
  /// calla la canción y sube el video.
  Future<void> _alignAndTake(Duration target) async {
    if (_claiming || !_voiceReady) return;
    final container = _container;
    final position = await _soundPosition();
    if (container == null || position == null) return;
    final off = position - target;
    final close =
        off.abs() <= const Duration(milliseconds: 260) ||
        (_alignTries >= 4 && off.abs() <= const Duration(milliseconds: 1200));
    if (close) {
      _claiming = true;
      final generation = _generation;
      try {
        final mine = await GhostVideoAudio.claim(this, container);
        if (!mounted || generation != _generation) {
          if (mine) await GhostVideoAudio.release(this, container);
          return;
        }
        if (mine) {
          _ownedSongPos = null;
          _endHandled = false;
          _openedSong = _songKey();
          await _setSoundVolume(GhostVideoAudio.volume.value ?? 1);
        }
      } finally {
        _claiming = false;
      }
      return;
    }
    final now = DateTime.now();
    if (now.difference(_alignedAt) < const Duration(milliseconds: 1800)) return;
    // Cada salto tarda lo suyo según el internet: se aprende del anterior.
    if (_alignTries > 0) {
      var lead = _alignLead - off;
      if (lead < Duration.zero) lead = Duration.zero;
      if (lead > const Duration(seconds: 3)) lead = const Duration(seconds: 3);
      _alignLead = lead;
    }
    _alignTries++;
    _alignedAt = now;
    await _seekSound(target + _alignLead);
  }

  _UserSeek? _seekSeen;
  DateTime _seekTriedAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _seekTries = 0;

  /// El salto que pidió el usuario y que todavía no se confirma, o null.
  _UserSeek? get _pendingSeek {
    final seek = _UserSeek.last;
    if (seek == null) return null;
    if (seek.age > const Duration(seconds: 10) || seek.song != _songKey()) {
      _UserSeek.last = null;
      return null;
    }
    return seek;
  }

  /// Lleva la canción y el video al segundo que pidió el usuario y revisa que
  /// de verdad lleguen; si alguno se queda atrás o se va al inicio, lo vuelve
  /// a mandar. Devuelve true mientras el salto sigue pendiente.
  Future<bool> _finishUserSeek({required bool owning}) async {
    final seek = _pendingSeek;
    if (seek == null) return false;
    if (!identical(seek, _seekSeen)) {
      _seekSeen = seek;
      _seekTries = 0;
      _seekTriedAt = DateTime.now();
      _ownedSongPos = null;
      _endHandled = false;
      _lastVideoSeek = DateTime.fromMillisecondsSinceEpoch(0);
      if (owning) {
        await _seekSound(_videoFor(seek.target));
      } else {
        _resetAlign();
      }
      return true;
    }
    // Un momento para que carguen los dos.
    if (seek.age < const Duration(milliseconds: 900)) return true;
    final rate = _songRate;
    final song = _songPosition();
    final songOk =
        song != null && seek.reached(song, seek.target, rate);
    var videoOk = true;
    if (owning) {
      final sound = await _soundPosition();
      videoOk =
          sound != null &&
          seek.reached(sound, _videoFor(seek.target), rate);
    }
    // El usuario pudo mover la barra otra vez mientras se revisaba.
    if (!identical(seek, _UserSeek.last)) return true;
    if (songOk && videoOk) {
      _UserSeek.last = null;
      return false;
    }
    if (DateTime.now().difference(_seekTriedAt) >=
        const Duration(milliseconds: 2500)) {
      if (_seekTries >= 2) {
        clipLog('Video: el salto a ${seek.target} no se completó');
        _UserSeek.last = null;
        return false;
      }
      _seekTries++;
      _seekTriedAt = DateTime.now();
      clipLog(
        'Video: se repite el salto a ${seek.target} '
        '(canción $song, video ${videoOk ? 'bien' : 'atrás'})',
      );
      if (!songOk) {
        await _container
            ?.read(playerControllerProvider.notifier)
            .seek(seek.target)
            .timeout(const Duration(seconds: 3), onTimeout: () {});
      }
      if (!videoOk) await _seekSound(_videoFor(seek.target));
    }
    return true;
  }

  /// Mientras suena el video: solo se mueve si vos adelantás o regresás, y al
  /// terminar pasa a la siguiente.
  Future<void> _followWhileOwning() async {
    if (_muteTicks++ % 4 == 0) {
      final container = _container;
      if (container != null) {
        await GhostVideoAudio.keepMuted(this, container);
        if (!_owns) return;
      }
    }
    final song = _songPosition();
    final now = DateTime.now();
    final last = _ownedSongPos;
    if (song != null && last != null) {
      final expected = widget.isPlaying
          ? last + now.difference(_ownedSongAt) * _songRate
          : last;
      if ((song - expected).abs() > const Duration(milliseconds: 2500)) {
        _ownedSongPos = song;
        _ownedSongAt = now;
        _endHandled = false;
        await _seekSound(_videoFor(song));
        return;
      }
    }
    _ownedSongPos = song;
    _ownedSongAt = now;

    final mpv = _mpv;
    final sound = _voice ?? _exo;
    final duration = mpv != null ? mpv.state.duration : sound?.value.duration;
    final position = mpv != null ? mpv.state.position : sound?.value.position;
    if (!_endHandled &&
        widget.isPlaying &&
        duration != null &&
        position != null &&
        duration > const Duration(seconds: 5) &&
        position >= duration - const Duration(milliseconds: 350)) {
      _endHandled = true;
      final container = _container;
      if (container != null) {
        unawaited(
          container
              .read(playerControllerProvider.notifier)
              .playNext(automatic: true),
        );
      }
    }
  }

  /// Le devuelve el sonido a la canción, en el segundo donde iba el video.
  void _handBack() {
    final container = _container;
    if (container == null || !_owns) return;
    // Si ya cambió la canción, no se toca su posición.
    final same = _openedSong != null && _openedSong == _songKey();
    final at = _mpv?.state.position ?? (_voice ?? _exo)?.value.position;
    // Si justo se movió la barra, vale ese segundo y no el que el video
    // todavía no alcanza.
    final pending = same ? _pendingSeek : null;
    final target = pending != null
        ? pending.target
        : same && at != null
        ? _songFor(at)
        : null;
    unawaited(_setSoundVolume(0));
    unawaited(
      GhostVideoAudio.release(this, container, songPosition: target),
    );
    _resetAlign();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GhostVideoAudio.volume.addListener(_followVolume);
    _active = _isActive(WidgetsBinding.instance.lifecycleState);
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant GhostClipVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.mode != widget.mode) {
      unawaited(_open());
    } else if (oldWidget.isPlaying != widget.isPlaying) {
      unawaited(_syncPlayback());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = _isActive(state);
    // Fuera de la app el video se pausa y la canción sigue sola, en el mismo
    // segundo. Al volver, el video retoma el sonido.
    if (_active && !active) _handBack();
    _active = active;
    unawaited(_syncPlayback());
  }

  Duration? _songPosition() {
    try {
      return _container?.read(playerControllerProvider).value?.position;
    } on Object {
      return null;
    }
  }

  /// Ajuste de sincronía guardado para la canción que suena (ms).
  int _songOffsetMs() {
    try {
      final snap = _container?.read(playerControllerProvider).value;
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
    final voice = _voice;
    _mpv = null;
    _mpvVideo = null;
    _exo = null;
    _voice = null;
    _voiceReady = false;
    try {
      await voice?.dispose();
    } on Object {
      // nada
    }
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
    // Mientras carga el video nuevo suena la canción.
    _handBack();
    _resetAlign();
    _gaps = const [];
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
    var startAt = videoMode
        ? _videoFor(_songPosition() ?? Duration.zero)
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
      if (videoMode) {
        _syncTimer = Timer.periodic(
          const Duration(milliseconds: 500),
          (_) => unawaited(_tick()),
        );
        // Primero se sabe qué partes se saltan; si no, el video tomaría el
        // sonido en la intro y luego pegaría un brinco.
        unawaited(() async {
          await _loadGaps(generation, source);
          if (!mounted || generation != _generation) return;
          if (_videoSound) await _prepareVoice(generation, source);
        }());
      }
    } on Object catch (error) {
      clipLog('Video: ERROR al abrir $error');
      _setShowing(false);
    }
  }

  DateTime _lastVideoSeek = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _tick() async {
    if (_ticking || _seeking || !_ready) return;
    _ticking = true;
    try {
      final song = _songNow();
      if (song == null) return;
      final base = _songRate;
      final voice = _voice;
      if (voice != null && (base - _voiceRate).abs() >= 0.004) {
        _voiceRate = base;
        await voice.setPlaybackSpeed(base);
      }
      if (_owns) {
        if (await _finishUserSeek(owning: true)) {
          final container = _container;
          if (container != null) {
            await GhostVideoAudio.keepMuted(this, container);
          }
        } else {
          await _followWhileOwning();
        }
        if (!_owns) return;
        // El sonido manda. Si va en el mismo reproductor que la imagen no hay
        // nada que corregir; si va aparte, la imagen lo sigue.
        final sound = await _freshPosition(_voice);
        if (sound == null || !widget.isPlaying || !_active) {
          await _setVideoRate(base);
          return;
        }
        await _keepVideoAt(sound, base);
        return;
      }
      // Ya no tiene el sonido: que no se quede sonando junto con la canción.
      if (_loud) await _setSoundVolume(0);
      if (widget.mode == GhostClipMode.video) {
        await _finishUserSeek(owning: false);
      }
      if (!widget.isPlaying || !_active) {
        await _setVideoRate(base);
        return;
      }
      final pending = _pendingSeek;
      final target = _videoFor(
        pending != null && !pending.reached(song, pending.target, base)
            ? pending.target
            : song,
      );
      if (_videoSound && _voiceReady) {
        await _alignAndTake(target);
        // Con el sonido en el mismo reproductor, ya se movió todo junto.
        if (_voice == null) {
          await _setVideoRate(base);
          return;
        }
        if (_owns) return;
      }
      await _keepVideoAt(target, base);
    } on Object catch (error) {
      clipLog('Video: sincronía $error');
    } finally {
      _ticking = false;
    }
  }

  /// Mantiene la imagen en [target]. Desfases chicos se corrigen acelerando o
  /// frenando un poquito el video (sin saltos); solo si se va muy lejos se
  /// salta al punto correcto.
  Future<void> _keepVideoAt(Duration target, double base) async {
    final position = _exo != null ? await _freshPosition(_exo) : _position;
    if (position == null) return;
    final drift = (position - target).inMilliseconds; // + = video adelantado
    // En el iPhone cada salto por internet tarda; ahí se salta menos.
    final ios = Platform.isIOS;
    final seekLimit = ios ? 2500 : 1500;
    final cooldown = Duration(seconds: ios ? 10 : 3);
    if (drift.abs() > seekLimit) {
      if (DateTime.now().difference(_lastVideoSeek) < cooldown) return;
      _lastVideoSeek = DateTime.now();
      _seeking = true;
      try {
        await _seek(target + Duration(milliseconds: ios ? 350 : 120));
      } finally {
        _seeking = false;
      }
      await _setVideoRate(base);
      return;
    }
    if (drift.abs() > 90) {
      final nudge = (1 - drift / 4000).clamp(0.92, 1.08);
      await _setVideoRate(base * nudge);
    } else {
      await _setVideoRate(base);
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
      if (_videoSound) {
        // El video suena por la misma salida que elegiste para la música.
        await player.setVolume(0);
        await (native.setProperty(
              'audio-device',
              GhostSoundSettings.instance.outputDevice,
            )
            as Future<void>);
      } else {
        await (native.setProperty('ao', 'null') as Future<void>);
      }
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
    final voice = _voice;
    if (voice != null && voice.value.isInitialized) {
      if (shouldPlay && !voice.value.isPlaying) {
        await voice.play();
      } else if (!shouldPlay && voice.value.isPlaying) {
        await voice.pause();
      }
    }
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
    // Al salir del video, la canción sigue donde iba el video.
    _handBack();
    GhostVideoAudio.volume.removeListener(_followVolume);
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
        ValueListenableBuilder<bool>(
          valueListenable: ghostMiniWindowOpen,
          builder: (context, mini, _) => GhostClipVideo(
            key: ValueKey('bg-${url.removeFragment()}-${mode.name}'),
            url: url,
            isPlaying: isPlaying && !mini,
            mode: mode,
            reportVisibility: mode == GhostClipMode.canvas,
            zoomLandscape: true,
          ),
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
                  if (GhostMiniWindow.supported) ...[
                    _PillButton(
                      icon: Icons.picture_in_picture_alt_rounded,
                      label: 'Mini',
                      onTap: () => unawaited(GhostMiniWindow.open()),
                    ),
                    const SizedBox(width: 8),
                  ],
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
                      : ListenableBuilder(
                          listenable: Listenable.merge([
                            ghostLandscapeOpen,
                            ghostMiniWindowOpen,
                          ]),
                          // Mientras está abierta la vista horizontal (o el
                          // mini reproductor de PC), este video se apaga: dos
                          // videos HD a la vez trababan todo.
                          builder: (context, _) =>
                              ghostLandscapeOpen.value ||
                                  ghostMiniWindowOpen.value
                              ? const ColoredBox(color: Colors.black)
                              : GhostYoutubeVideoFrame(
                                  url: url,
                                  playing: playing,
                                  position: position,
                                  duration: duration,
                                  songKey: _videoSongKey(snapshot),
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
    this.waitingText = '',
    this.songKey,
    super.key,
  });

  /// Lo que se lee mientras no hay video.
  final String waitingText;

  /// Canción que suena ("título|artista").
  final String? songKey;

  /// null: todavía se busca el video (o la canción no tiene). Los controles
  /// siguen funcionando.
  final Uri? url;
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

  /// El video se está saltando esas partes: la barra va con los segundos de
  /// la canción, así que ahí las marcas no van.
  bool _mapped = false;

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
    if (oldWidget.songKey != widget.songKey) _settling = null;
  }

  /// Segundo al que se movió la barra, mientras el reproductor llega ahí.
  Duration? _settling;
  Timer? _settleTimer;

  bool get _settled {
    final to = _settling;
    if (to == null) return true;
    return (widget.position - to).abs() < const Duration(seconds: 3);
  }

  void _seekTo(Duration target) {
    _settling = target;
    _settleTimer?.cancel();
    _settleTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _settling = null);
    });
    _UserSeek.last = _UserSeek(target, widget.songKey);
    unawaited(widget.onSeek(target));
  }

  void _loadSegments() {
    final url = widget.url;
    if (url == null) {
      _segmentsFor = null;
      _segments = const [];
      _mapped = false;
      return;
    }
    final id = YouTubeClipCanvasResolver
        .videoIdByUrl[url.removeFragment().toString()];
    if (id == null || id == _segmentsFor) return;
    _segmentsFor = id;
    _segments = const [];
    _mapped = false;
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
    _settleTimer?.cancel();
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
    var target =
        (_settled ? widget.position : _settling!) + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (total > Duration.zero && target > total) target = total;
    _seekTo(target);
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
    // Al soltar la barra se queda donde la soltaste mientras carga, en vez de
    // brincar para atrás.
    final at = _settled ? widget.position : _settling!;
    final progress = _scrub ??
        (total <= 0 ? 0.0 : (at.inMilliseconds / total).clamp(0.0, 1.0));
    final url = widget.url;
    // En el celular el borde de abajo es del sistema (gesto de inicio): la
    // barra va un poco más arriba para que no te robe el dedo.
    final barBottom = !widget.fullscreen
        ? 0.0
        : Platform.isAndroid || Platform.isIOS
        ? 28.0
        : 12.0;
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
            if (url == null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 150),
                  child: Text(
                    widget.waitingText,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ),
              )
            else
            GhostClipVideo(
              key: ValueKey('yt-${url.removeFragment()}-${widget.fullscreen}'),
              url: url,
              isPlaying: widget.playing,
              mode: GhostClipMode.video,
              fit: BoxFit.contain,
              withSound: true,
              onMappedToSong: (mapped) {
                if (mounted) setState(() => _mapped = mapped);
              },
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
                      bottom: widget.fullscreen ? barBottom + 12 : 10,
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
              bottom: barBottom,
              height: widget.fullscreen ? 30 : 22,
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
                    _seekTo(Duration(milliseconds: (f * total).round()));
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
                  _seekTo(Duration(milliseconds: (f * total).round()));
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
                        segments: _mapped ? const [] : _segments,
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

/// Igual que la clave que usa el video para saber qué canción suena.
String? _videoSongKey(PlayerSnapshot? snapshot) =>
    snapshot == null ? null : '${snapshot.title}|${snapshot.artist}';

class _LandscapeVideoPage extends ConsumerStatefulWidget {
  const _LandscapeVideoPage({required this.url});

  /// Video de la canción que sonaba al abrir la pantalla completa.
  final Uri url;

  @override
  ConsumerState<_LandscapeVideoPage> createState() =>
      _LandscapeVideoPageState();
}

class _LandscapeVideoPageState extends ConsumerState<_LandscapeVideoPage> {
  String? _song;
  Uri? _url;

  @override
  void initState() {
    super.initState();
    _url = widget.url;
    _song = _videoSongKey(ref.read(playerControllerProvider).value);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(playerControllerProvider).value;
    final controller = ref.read(playerControllerProvider.notifier);
    final playing = snapshot?.status.name == 'playing';
    // Cambió la canción: se busca el video de la nueva sin salir de la
    // pantalla completa.
    final song = _videoSongKey(snapshot);
    if (song != null && song != _song) {
      _song = song;
      _url = null;
    }
    var waiting = '';
    if (_url == null && snapshot != null) {
      if (ghostIsDirectAudio(snapshot)) {
        waiting = 'Esto no tiene video';
      } else {
        final result = ref.watch(
          spotifyCanvasUrlProvider(
            SpotifyCanvasTrack(
              snapshot.title ?? '',
              snapshot.artist ?? '',
              snapshot.duration ?? Duration.zero,
            ),
          ),
        );
        final found = result.value;
        if (found != null && YouTubeClipCanvasResolver.isClip(found)) {
          // Se queda con este mientras dure la canción.
          _url = found;
        } else {
          final title = snapshot.title ?? '';
          waiting = result.isLoading
              ? '$title\nBuscando el video…'
              : '$title\nEsta canción no tiene video';
        }
      }
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: GhostYoutubeVideoFrame(
        url: _url,
        waitingText: waiting,
        songKey: song,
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
