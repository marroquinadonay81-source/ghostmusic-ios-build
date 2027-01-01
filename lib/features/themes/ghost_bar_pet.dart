// El personaje que baila en la barra del reproductor (fantasmita, gatito o
// calaverita), las barritas que lo siguen y el cambio de disco del Vinilo.
// Cada reproductor guarda el suyo. Constelación no lleva.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/performance/performance_guard.dart';
import '../music/presentation/providers/music_providers.dart';

enum GhostBarPet {
  none('Ninguno'),
  ghost('Fantasmita'),
  cat('Gatito'),
  skull('Calaverita'),
  spike('Spike');

  const GhostBarPet(this.label);

  final String label;

  /// Los que se pueden elegir en cada reproductor. En el Vinilo van los que
  /// saben cambiar el disco (fantasmita, gatito y Spike).
  static List<GhostBarPet> choicesFor(PlayerStyle style) => switch (style) {
    PlayerStyle.aether => const [],
    PlayerStyle.classicVinyl => const [none, ghost, cat, spike],
    _ => values,
  };
}

/// Qué personaje lleva cada reproductor.
final ghostBarPetsProvider =
    NotifierProvider<GhostBarPetsNotifier, Map<PlayerStyle, GhostBarPet>>(
      GhostBarPetsNotifier.new,
    );

class GhostBarPetsNotifier extends Notifier<Map<PlayerStyle, GhostBarPet>> {
  static const _key = 'ghost_bar_pets_v1';

  @override
  Map<PlayerStyle, GhostBarPet> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final saved = jsonDecode(raw) as Map<String, dynamic>;
      final loaded = <PlayerStyle, GhostBarPet>{
        for (final style in PlayerStyle.values)
          for (final pet in GhostBarPet.choicesFor(style))
            if (saved[style.code] == pet.name) style: pet,
      };
      // Lo que se haya tocado mientras cargaba manda.
      state = {...loaded, ...state};
      if (state.values.contains(GhostBarPet.spike)) {
        GhostPetArt.ensureLoaded();
      }
    } on Object catch (error) {
      debugPrint('Personaje de la barra: $error');
    }
  }

  Future<void> choose(PlayerStyle style, GhostBarPet pet) async {
    if (pet == GhostBarPet.spike) GhostPetArt.ensureLoaded();
    state = {...state, style: pet};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          for (final entry in state.entries) entry.key.code: entry.value.name,
        }),
      );
    } on Object catch (error) {
      debugPrint('Personaje de la barra: $error');
    }
  }
}

/// Lo que crece la barra (mitad arriba, mitad abajo) para que quepa el
/// personaje, que va dentro de la línea.
const ghostBarPetRoom = 14.0;

/// El personaje del reproductor que está puesto ahorita.
final ghostCurrentBarPetProvider = Provider<GhostBarPet>((ref) {
  final style = ref.watch(
    settingsControllerProvider.select(
      (settings) => settings.value?.playerStyle ?? defaultPlayerStyle,
    ),
  );
  return ref.watch(
    ghostBarPetsProvider.select((pets) => pets[style] ?? GhostBarPet.none),
  );
});

/// Le cuenta a las barras de adentro qué personaje les toca.
class GhostBarPetScope extends InheritedWidget {
  const GhostBarPetScope({required this.pet, required super.child, super.key});

  final GhostBarPet pet;

  static GhostBarPet of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GhostBarPetScope>()?.pet ??
      GhostBarPet.none;

  /// Lo mismo, para cuando tocan un botón.
  static GhostBarPet peek(BuildContext context) =>
      context.getInheritedWidgetOfExactType<GhostBarPetScope>()?.pet ??
      GhostBarPet.none;

  @override
  bool updateShouldNotify(GhostBarPetScope oldWidget) => oldWidget.pet != pet;
}

// ---------------------------------------------------------------- Sonido

/// Las frecuencias de la canción que suena, diez veces por segundo. En iPhone
/// se miden del archivo; mientras no estén (o en los demás), son inventadas.
class GhostBarSound {
  GhostBarSound._();

  static final GhostBarSound instance = GhostBarSound._();

  static const bands = 16;
  static const framesPerSecond = 10;
  static const _channel = MethodChannel('ghost_music/home_widget');

  String _track = '';
  Uint8List? _levels;
  Timer? _timer;

  /// Pide las de esta canción. [path] da el archivo si ya está en el teléfono.
  void prepare(String track, Future<String?> Function() path) {
    if (track == _track) return;
    _track = track;
    _levels = null;
    _timer?.cancel();
    if (track.isEmpty || kIsWeb || !Platform.isIOS) return;
    // Un momento para no competir con el arranque de la canción.
    _timer = Timer(
      const Duration(milliseconds: 1200),
      () => unawaited(_measure(track, path, 0)),
    );
  }

  Future<void> _measure(
    String track,
    Future<String?> Function() path,
    int attempt,
  ) async {
    Uint8List? levels;
    try {
      final file = await path();
      if (track != _track) return;
      if (file != null) {
        levels = await _channel.invokeMethod<Uint8List>('levels', {
          'path': file,
        });
      }
    } on Object catch (error) {
      debugPrint('Barritas del reproductor: $error');
    }
    if (track != _track) return;
    if (levels != null && levels.length >= bands) {
      _levels = levels;
    } else if (attempt < 12) {
      // Suena por internet: se espera a que termine de guardarse.
      _timer = Timer(
        const Duration(seconds: 10),
        () => unawaited(_measure(track, path, attempt + 1)),
      );
    }
  }

  /// Llena [out] con un valor de 0 a 1 por banda.
  void read(double seconds, List<double> out) {
    final levels = _levels;
    if (levels != null) {
      final at = math.max(0.0, seconds) * framesPerSecond;
      final frame = at.floor();
      if ((frame + 2) * bands <= levels.length) {
        final mix = at - frame;
        for (var i = 0; i < bands; i++) {
          final a = levels[frame * bands + i];
          final b = levels[(frame + 1) * bands + i];
          out[i] = (a + (b - a) * mix) / 255;
        }
        return;
      }
    }
    // Un pulso parejo, distinto en cada canción.
    final seed = _track.hashCode & 0xFFFF;
    final tempo = 1.6 + (seed % 9) * 0.08;
    final beat = seconds * tempo;
    final pulse = math.exp(-(beat - beat.floor()) * 3.2);
    for (var i = 0; i < bands; i++) {
      final low = 1 - i / bands;
      final wobble =
          0.5 + 0.5 * math.sin(seconds * (2.1 + i * 0.37) + seed + i * 1.7);
      out[i] = (0.12 + pulse * (0.3 + 0.5 * low) + wobble * 0.3)
          .clamp(0.0, 1.0)
          .toDouble();
    }
  }
}

// ---------------------------------------------------------------- Dibujos

/// Dibuja los personajes. Cada cuadro se graba una sola vez.
abstract final class GhostPetArt {
  static const cells = 18;
  static const _ghost = <String, int>{
    'k': 0xFF231C30, 'd': 0xFF3A2E56, 'p': 0xFF8374BE, 'w': 0xFFFFFFFF, //
    's': 0xFFCECBE6, 'r': 0xFFF0A3B7, 'n': 0xFFB9A4FF,
  };
  static const _cat = <String, int>{
    'k': 0xFF17131F, 'b': 0xFF4A4263, 'h': 0xFF6B6189, 'y': 0xFFF7DC7E, //
    'r': 0xFFF0A3B7, 'd': 0xFF6A4FC0, 'p': 0xFFA78BFA, 'n': 0xFFB9A4FF,
  };
  static const _skull = <String, int>{
    'k': 0xFF231C30, 'd': 0xFF9E2238, 'p': 0xFFFF6B7A, 'w': 0xFFF7F2E6, //
    's': 0xFFD5CBB6, 'g': 0xFFFF4D6D, 'r': 0xFFB3263A, 'n': 0xFFFF6B7A,
  };

  static final Map<List<String>, ui.Picture> _cache = Map.identity();

  /// Notifica cuando las imágenes de Spike terminan de cargar.
  static final ValueNotifier<int> ready = ValueNotifier<int>(0);
  static ui.Image? _spikeSit;
  static final List<ui.Image?> _spikeDance = List<ui.Image?>.filled(6, null);
  static bool _spikeLoading = false;
  static bool _spikeLoaded = false;
  static const List<int> _spikeSwayFrames = <int>[0, 1, 3, 4];

  /// Carga los sprites de Spike una sola vez desde `assets/pets/`.
  static void ensureLoaded() {
    if (_spikeLoaded || _spikeLoading) return;
    _spikeLoading = true;
    unawaited(_loadSpike());
  }

  static Future<void> _loadSpike() async {
    try {
      final sit = await _decodeAsset('assets/pets/spike_sit.png');
      final frames = <ui.Image?>[];
      for (var i = 0; i < 6; i++) {
        frames.add(await _decodeAsset('assets/pets/spike_dance_$i.png'));
      }
      _spikeSit = sit;
      for (var i = 0; i < 6; i++) {
        _spikeDance[i] = frames[i];
      }
      _spikeLoaded = true;
      ready.value++;
    } on Object catch (error) {
      debugPrint('Spike sprites: $error');
      _spikeLoading = false;
    }
  }

  static Future<ui.Image> _decodeAsset(String path) async {
    final data = await rootBundle.load(path);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  /// Dibuja a Spike usando sus sprites pixel-art de 6 poses de baile.
  static void _paintSpike(
    Canvas canvas, {
    required Offset foot,
    required double size,
    required GhostPetMood mood,
    required bool flip,
    required int? frame,
    required double tilt,
  }) {
    ensureLoaded();
    final ui.Image? image = switch (mood) {
      GhostPetMood.still => _spikeSit,
      GhostPetMood.sway =>
        _spikeDance[frame != null
                ? _spikeSwayFrames[frame.abs() % _spikeSwayFrames.length]
                : (flip ? 3 : 0)] ??
            _spikeSit,
      GhostPetMood.dance =>
        _spikeDance[frame != null ? frame.abs() % 6 : (flip ? 5 : 2)] ??
            _spikeSit,
    };
    if (image == null) return;
    final drawSize = size * 1.12;
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final dst = Rect.fromLTWH(-drawSize / 2, -drawSize, drawSize, drawSize);
    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false;
    canvas
      ..save()
      ..translate(foot.dx, foot.dy)
      ..rotate(tilt)
      ..drawImageRect(image, src, dst, paint)
      ..restore();
  }

  /// Cuadro según lo que hace. [flip] alterna entre los dos de cada paso.
  static List<String> _rows(GhostBarPet pet, GhostPetMood mood, bool flip) =>
      switch ((pet, mood)) {
        (GhostBarPet.cat, GhostPetMood.still) => _Rows.catAsleep,
        (GhostBarPet.cat, GhostPetMood.sway) =>
          flip ? _Rows.catWag : _Rows.cat,
        (GhostBarPet.cat, GhostPetMood.dance) =>
          flip ? _Rows.catHappyWag : _Rows.catHappy,
        (GhostBarPet.skull, GhostPetMood.still) => _Rows.skullAsleep,
        (GhostBarPet.skull, GhostPetMood.sway) =>
          flip ? _Rows.skullRight : _Rows.skullLeft,
        (GhostBarPet.skull, GhostPetMood.dance) =>
          flip ? _Rows.skullSing : _Rows.skullDance,
        (_, GhostPetMood.dance) => flip ? _Rows.ghostSing : _Rows.ghostDance,
        _ => _Rows.ghost,
      };

  static ui.Picture _picture(GhostBarPet pet, List<String> rows) =>
      _cache.putIfAbsent(rows, () {
        final colors = switch (pet) {
          GhostBarPet.cat => _cat,
          GhostBarPet.skull => _skull,
          _ => _ghost,
        };
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final paint = Paint()..isAntiAlias = false;
        // Primero un filito claro, para que no se pierda en fondos oscuros.
        for (final edge in const [true, false]) {
          for (var y = 0; y < rows.length; y++) {
            final row = rows[y];
            var x = 0;
            while (x < row.length) {
              final key = row[x];
              var end = x + 1;
              while (end < row.length && row[end] == key) {
                end++;
              }
              final color = colors[key];
              if (color != null) {
                final cell = Rect.fromLTRB(
                  x.toDouble(),
                  y.toDouble(),
                  end.toDouble(),
                  y + 1.0,
                );
                paint.color = edge ? const Color(0xFFE9E4F7) : Color(color);
                canvas.drawRect(edge ? cell.inflate(0.45) : cell, paint);
              }
              x = end;
            }
          }
        }
        return recorder.endRecording();
      });

  /// [foot] es el punto donde pisa, al centro.
  static void paint(
    Canvas canvas,
    GhostBarPet pet, {
    required Offset foot,
    required double size,
    GhostPetMood mood = GhostPetMood.sway,
    bool flip = false,
    int? frame,
    double tilt = 0,
  }) {
    if (pet == GhostBarPet.none) return;
    if (pet == GhostBarPet.spike) {
      _paintSpike(
        canvas,
        foot: foot,
        size: size,
        mood: mood,
        flip: flip,
        frame: frame,
        tilt: tilt,
      );
      return;
    }
    final scale = size / cells;
    canvas
      ..save()
      ..translate(foot.dx, foot.dy)
      ..rotate(tilt)
      ..scale(scale)
      ..translate(-cells / 2, -cells.toDouble())
      ..drawPicture(_picture(pet, _rows(pet, mood, flip)))
      ..restore();
  }
}

enum GhostPetMood { still, sway, dance }

/// El personaje quieto, para los botones de Ajustes.
class GhostPetIcon extends StatelessWidget {
  const GhostPetIcon({required this.pet, this.size = 24, super.key});

  final GhostBarPet pet;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (pet == GhostBarPet.spike) GhostPetArt.ensureLoaded();
    return CustomPaint(size: Size.square(size), painter: _PetIconPainter(pet));
  }
}

class _PetIconPainter extends CustomPainter {
  _PetIconPainter(this.pet) : super(repaint: GhostPetArt.ready);

  final GhostBarPet pet;

  @override
  void paint(Canvas canvas, Size size) => GhostPetArt.paint(
    canvas,
    pet,
    foot: Offset(size.width / 2, size.height),
    size: size.height,
    mood: pet == GhostBarPet.spike ? GhostPetMood.still : GhostPetMood.sway,
  );

  @override
  bool shouldRepaint(covariant _PetIconPainter oldDelegate) =>
      oldDelegate.pet != pet;
}

// ---------------------------------------------------------------- Escuchando

/// La mascota en "¿Qué está sonando?": baila con lo que oye el micrófono. Sin
/// mascota escogida sale el fantasmita.
class GhostListeningPet extends ConsumerStatefulWidget {
  const GhostListeningPet({
    required this.level,
    required this.listening,
    this.size = 126,
    super.key,
  });

  /// Qué tan fuerte suena alrededor, de 0 a 1.
  final ValueListenable<double> level;
  final bool listening;
  final double size;

  @override
  ConsumerState<GhostListeningPet> createState() => _GhostListeningPetState();
}

class _GhostListeningPetState extends ConsumerState<GhostListeningPet>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _steps = _ListeningDance();
  Duration _last = Duration.zero;
  bool _calm = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _calm = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _wake();
  }

  @override
  void didUpdateWidget(covariant GhostListeningPet oldWidget) {
    super.didUpdateWidget(oldWidget);
    _wake();
  }

  void _wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    unawaited(_ticker.start());
  }

  void _tick(Duration elapsed) {
    final dt = math.min(0.1, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    final moving = _steps.advance(
      dt,
      level: widget.level.value,
      dancing: widget.listening && !_calm,
      listening: widget.listening,
    );
    if (!moving) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _steps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chosen = ref.watch(ghostCurrentBarPetProvider);
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _ListeningPetPainter(
          pet: chosen == GhostBarPet.none ? GhostBarPet.ghost : chosen,
          steps: _steps,
        ),
      ),
    );
  }
}

class _ListeningDance extends ChangeNotifier {
  GhostPetMood mood = GhostPetMood.sway;
  bool flip = false;
  int step = 0;
  double hop = 0;
  double tilt = 0;

  double _floor = 0;
  double _since = 1;
  double _power = 0;
  double _side = 1;

  /// Devuelve false cuando ya se quedó quieto.
  bool advance(
    double dt, {
    required double level,
    required bool dancing,
    required bool listening,
  }) {
    _since += dt;
    if (dancing) {
      // Con cualquier ruido ya baila; en silencio solo se mece.
      final loud = level > (mood == GhostPetMood.dance ? 0.14 : 0.2);
      mood = loud ? GhostPetMood.dance : GhostPetMood.sway;
      final beat = level - _floor > 0.09 && _since > 0.26;
      if (beat || _since > (loud ? 0.44 : 0.8)) {
        _since = 0;
        _side = -_side;
        flip = !flip;
        step++;
        // Un golpe fuerte es un salto más alto.
        _power = beat
            ? (0.6 + level * 0.6).clamp(0.0, 1.0).toDouble()
            : loud
            ? 0.45
            : 0.12;
      }
      _floor += (level - _floor) * math.min(1.0, dt * 5);
    } else {
      mood = listening ? GhostPetMood.sway : GhostPetMood.still;
      _floor = 0;
    }
    final jump = (_since / 0.3).clamp(0.0, 1.0).toDouble();
    hop = math.sin(jump * math.pi) * _power;
    final lean = !dancing
        ? 0.0
        : _side * (mood == GhostPetMood.dance ? 0.15 : 0.06);
    tilt += (lean - tilt) * math.min(1.0, dt * 10);
    notifyListeners();
    return dancing || jump < 1 || tilt.abs() > 0.004;
  }
}

class _ListeningPetPainter extends CustomPainter {
  _ListeningPetPainter({required this.pet, required this.steps})
    : super(repaint: Listenable.merge([steps, GhostPetArt.ready]));

  final GhostBarPet pet;
  final _ListeningDance steps;

  @override
  void paint(Canvas canvas, Size size) => GhostPetArt.paint(
    canvas,
    pet,
    foot: Offset(size.width / 2, size.height * (1 - 0.17 * steps.hop)),
    size: size.height,
    mood: steps.mood,
    flip: steps.flip,
    frame: steps.step,
    tilt: steps.tilt,
  );

  @override
  bool shouldRepaint(covariant _ListeningPetPainter oldDelegate) =>
      oldDelegate.pet != pet || oldDelegate.steps != steps;
}

// ---------------------------------------------------------------- En la barra

/// Va encima de la barra, del mismo tamaño que ella. Lo que ya sonó son las
/// barritas, que suben y bajan; el personaje va dentro de la línea, donde va la
/// canción.
class GhostBarPetOverlay extends ConsumerStatefulWidget {
  const GhostBarPetOverlay({
    required this.pet,
    required this.progress,
    required this.position,
    required this.playing,
    required this.track,
    required this.trackHeight,
    required this.color,
    this.size = 34,
    this.restColor,
    super.key,
  });

  final GhostBarPet pet;
  final double progress;
  final Duration position;
  final bool playing;
  final String track;
  final double trackHeight;
  final Color color;
  final double size;

  /// Color de lo que falta por sonar, si no hay una barra debajo que lo pinte.
  final Color? restColor;

  @override
  ConsumerState<GhostBarPetOverlay> createState() => _GhostBarPetOverlayState();
}

class _GhostBarPetOverlayState extends ConsumerState<GhostBarPetOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _dance = _PetDance();
  Duration _last = Duration.zero;
  GhostVinylStageState? _stage;

  @override
  void initState() {
    super.initState();
    _dance.shown = widget.progress;
    _syncTrack();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stage = GhostVinylStage.maybeOf(context);
    _dance.calm = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _wake();
  }

  @override
  void didUpdateWidget(covariant GhostBarPetOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.track != oldWidget.track) _syncTrack();
    if (widget.position != oldWidget.position ||
        widget.playing != oldWidget.playing) {
      _dance.seconds = widget.position.inMilliseconds / 1000;
    }
    _wake();
  }

  void _syncTrack() {
    _dance.seconds = widget.position.inMilliseconds / 1000;
    GhostBarSound.instance.prepare(
      widget.track,
      ref.read(playerControllerProvider.notifier).ghostCurrentFilePath,
    );
  }

  /// Quieto no gasta nada: solo late mientras hay algo que mover.
  void _wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    unawaited(_ticker.start());
  }

  void _tick(Duration elapsed) {
    final gap = PerformanceGuard.lite.value ? 48 : 30;
    if (elapsed != Duration.zero && (elapsed - _last).inMilliseconds < gap) {
      return;
    }
    final dt = math.min(0.1, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    final moving = _dance.advance(
      dt,
      target: widget.progress,
      playing: widget.playing,
    );
    if (!moving) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _dance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _BarPetPainter(
            pet: widget.pet,
            dance: _dance,
            trackHeight: widget.trackHeight,
            color: widget.color,
            size: widget.size,
            restColor: widget.restColor,
            away: stage?.away,
            onFoot: (foot) {
              stage?.reportBar(context, foot, widget.size);
              _PetSpot.report(context, stage, foot, widget.size);
            },
          ),
        ),
      ),
    );
  }
}

/// Lo que se está moviendo: niveles, saltitos y por dónde va.
class _PetDance extends ChangeNotifier {
  final levels = List<double>.filled(GhostBarSound.bands, 0);
  final _heard = List<double>.filled(GhostBarSound.bands, 0);

  double shown = 0;
  double seconds = 0;
  bool calm = false;

  GhostPetMood mood = GhostPetMood.still;
  bool flip = false;
  int step = 0;
  double hop = 0;
  double tilt = 0;

  double _energy = 0;
  double _bassFloor = 0;
  double _sinceHop = 1;
  double _sinceStep = 0;
  double _side = 1;

  /// Devuelve false cuando ya no queda nada por mover.
  bool advance(double dt, {required double target, required bool playing}) {
    final glide = calm ? 1.0 : math.min(1.0, dt * 12);
    shown += (target - shown) * glide;
    if ((target - shown).abs() < 0.0004) shown = target;

    final dancing = playing && !calm;
    if (dancing) {
      seconds += dt;
      GhostBarSound.instance.read(seconds, _heard);
    }
    var top = 0.0;
    var sum = 0.0;
    for (var i = 0; i < levels.length; i++) {
      final heard = dancing ? _heard[i] : 0.0;
      // Suben de una vez y bajan con calma.
      levels[i] = math.max(heard, levels[i] - dt * 2.4);
      top = math.max(top, levels[i]);
      sum += heard;
    }

    _sinceHop += dt;
    _sinceStep += dt;
    if (dancing) {
      _energy += (sum / levels.length - _energy) * math.min(1.0, dt * 2.5);
      final bass = (_heard[0] + _heard[1] + _heard[2] + _heard[3]) / 4;
      // Un golpe de bajo es un salto.
      if (bass - _bassFloor > 0.16 && _sinceHop > 0.3) {
        _sinceHop = 0;
        _side = -_side;
        flip = !flip;
        step++;
        _sinceStep = 0;
      } else if (_sinceStep > 0.55) {
        _sinceStep = 0;
        _side = -_side;
        flip = !flip;
        step++;
      }
      _bassFloor += (bass - _bassFloor) * math.min(1.0, dt * 6);
      mood = _energy > (mood == GhostPetMood.dance ? 0.4 : 0.47)
          ? GhostPetMood.dance
          : GhostPetMood.sway;
    } else {
      mood = GhostPetMood.still;
      _energy = 0;
      _bassFloor = 0;
    }
    final jump = (_sinceHop / 0.28).clamp(0.0, 1.0);
    hop = math.sin(jump * math.pi) * (mood == GhostPetMood.dance ? 1 : 0.5);
    final lean = !dancing
        ? 0.0
        : _side * (mood == GhostPetMood.dance ? 0.13 : 0.06);
    tilt += (lean - tilt) * math.min(1.0, dt * 11);
    notifyListeners();
    return dancing || top > 0.01 || shown != target || tilt.abs() > 0.004;
  }
}

class _BarPetPainter extends CustomPainter {
  _BarPetPainter({
    required this.pet,
    required this.dance,
    required this.trackHeight,
    required this.color,
    required this.size,
    required this.restColor,
    required this.away,
    required this.onFoot,
  }) : super(
         repaint: Listenable.merge([
           dance,
           away,
           _PetSpot.away,
           GhostPetArt.ready,
         ]),
       );

  final GhostBarPet pet;
  final _PetDance dance;
  final double trackHeight;
  final Color color;
  final double size;
  final Color? restColor;
  final ValueListenable<bool>? away;
  final ValueChanged<Offset> onFoot;

  @override
  void paint(Canvas canvas, Size box) {
    if (box.width <= size) return;
    final middle = box.height / 2;
    final here = box.width * dance.shown.clamp(0.0, 1.0);
    // Los pies van debajo de la línea: el personaje queda en medio de ella.
    final foot = Offset(
      here.clamp(size * 0.42, box.width - size * 0.42).toDouble(),
      middle + size / 2,
    );

    final rest = restColor;
    if (rest != null) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          foot.dx,
          middle - trackHeight / 2,
          box.width,
          middle + trackHeight / 2,
          Radius.circular(trackHeight / 2),
        ),
        Paint()..color = rest,
      );
    }

    // Lo que ya sonó: cada columna crece para arriba y para abajo. En silencio
    // o en pausa quedan parejitas, y son la línea.
    final cell = trackHeight <= 4 ? 2.0 : 3.0;
    final step = cell + 1;
    final most = size * 0.56;
    final paint = Paint()..isAntiAlias = false;
    final body = color.withValues(alpha: color.a * 0.82);
    final tip = Color.lerp(color, Colors.white, 0.6)!;
    final bands = dance.levels.length;
    var column = 0;
    for (
      var x = foot.dx - size * 0.3 - cell;
      x >= 0;
      x -= cell + 2
    ) {
      // De los graves a los agudos y de regreso, alejándose de él.
      final turn = column % (bands * 2 - 2);
      final band = turn < bands ? turn : bands * 2 - 2 - turn;
      final blocks = math.max(1, (dance.levels[band] * most / step).round());
      for (var i = 0; i < blocks; i++) {
        paint.color = i > 0 && i == blocks - 1 ? tip : body;
        final away = 0.5 + i * step;
        canvas
          ..drawRect(
            Rect.fromLTWH(x, middle - away - cell, cell, cell),
            paint,
          )
          ..drawRect(Rect.fromLTWH(x, middle + away, cell, cell), paint);
      }
      column++;
    }

    onFoot(foot);
    if (_PetSpot.away.value || (away?.value ?? false)) return;
    GhostPetArt.paint(
      canvas,
      pet,
      foot: foot.translate(0, -dance.hop * size * 0.16),
      size: size,
      mood: dance.mood,
      flip: dance.flip,
      frame: dance.step,
      tilt: dance.tilt,
    );
  }

  @override
  bool shouldRepaint(covariant _BarPetPainter oldDelegate) => true;
}

// ---------------------------------------------------------------- El corazón

/// Dónde está parado ahorita el personaje de la barra, para que pueda salir
/// de ahí y regresar.
abstract final class _PetSpot {
  /// true mientras anda en el corazón: en la barra no se dibuja.
  static final away = ValueNotifier<bool>(false);

  static BuildContext? _bar;
  static GhostVinylStageState? _stage;
  static Offset _foot = Offset.zero;
  static double size = 34;

  static void report(
    BuildContext bar,
    GhostVinylStageState? stage,
    Offset foot,
    double petSize,
  ) {
    _bar = bar;
    _stage = stage;
    _foot = foot;
    size = petSize;
  }

  /// Anda cambiando el disco: no puede estar en dos partes.
  static bool get busy {
    final stage = _stage;
    return stage != null && stage.mounted && stage.away.value;
  }

  static Offset? footIn(RenderBox box) {
    final bar = _bar;
    if (bar == null || !bar.mounted || !box.attached) return null;
    final from = bar.findRenderObject();
    if (from is! RenderBox || !from.attached || !from.hasSize) return null;
    return box.globalToLocal(from.localToGlobal(_foot));
  }
}

/// Al dar me gusta, el personaje sale de la barra, toca el corazón y brotan
/// corazoncitos. Al quitarlo, lo estira hasta que se rompe por la mitad.
abstract final class GhostHeartShow {
  static OverlayEntry? _entry;

  static void _clear() {
    final entry = _entry;
    _entry = null;
    if (entry == null) return;
    if (entry.mounted) entry.remove();
    _PetSpot.away.value = false;
  }

  /// [button] es el corazón que tocaron. [onGrab] avisa que lo agarró (para
  /// esconder el de verdad) y [onTouch] que ya cambió.
  static void play(
    BuildContext button, {
    required GhostBarPet pet,
    required bool liked,
    required VoidCallback onGrab,
    required VoidCallback onTouch,
  }) {
    _clear();
    final overlay = Overlay.maybeOf(button);
    final area = overlay?.context.findRenderObject();
    final heart = button.findRenderObject();
    if ((MediaQuery.maybeDisableAnimationsOf(button) ?? false) ||
        overlay == null ||
        area is! RenderBox ||
        heart is! RenderBox ||
        !area.attached ||
        !heart.attached ||
        !heart.hasSize) {
      onTouch();
      return;
    }
    final who = _PetSpot.busy ? GhostBarPet.none : pet;
    final center = area.globalToLocal(
      heart.localToGlobal(heart.size.center(Offset.zero)),
    );
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _HeartShow(
        pet: who,
        liked: liked,
        center: center,
        area: area,
        onGrab: onGrab,
        onTouch: onTouch,
        onEnd: () {
          if (_entry == entry) _clear();
        },
      ),
    );
    _entry = entry;
    if (who != GhostBarPet.none) _PetSpot.away.value = true;
    overlay.insert(entry);
  }
}

class _HeartShow extends StatefulWidget {
  const _HeartShow({
    required this.pet,
    required this.liked,
    required this.center,
    required this.area,
    required this.onGrab,
    required this.onTouch,
    required this.onEnd,
  });

  final GhostBarPet pet;
  final bool liked;
  final Offset center;
  final RenderBox area;
  final VoidCallback onGrab;
  final VoidCallback onTouch;
  final VoidCallback onEnd;

  @override
  State<_HeartShow> createState() => _HeartShowState();
}

class _HeartShowState extends State<_HeartShow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _time = AnimationController(
    vsync: this,
    duration: widget.liked ? _HeartTimes.like : _HeartTimes.unlike,
  );
  bool _grabbed = false;
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    _time
      ..addListener(_step)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onEnd();
      });
    unawaited(_time.forward());
  }

  void _step() {
    final t = _time.value;
    if (!widget.liked && !_grabbed && t >= _HeartTimes.grab) {
      _grabbed = true;
      widget.onGrab();
    }
    final touch = widget.liked ? _HeartTimes.tap : _HeartTimes.snap;
    if (!_touched && t >= touch) {
      _touched = true;
      unawaited(
        widget.liked
            ? HapticFeedback.mediumImpact()
            : HapticFeedback.heavyImpact(),
      );
      widget.onTouch();
    }
  }

  @override
  void dispose() {
    _time.dispose();
    // Si se cortó a medias, el corazón de verdad no se queda escondido.
    if (!_touched) scheduleMicrotask(widget.onTouch);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _HeartPainter(
            time: _time,
            pet: widget.pet,
            liked: widget.liked,
            center: widget.center,
            area: widget.area,
          ),
        ),
      ),
    ),
  );
}

abstract final class _HeartTimes {
  static const like = Duration(milliseconds: 2200);
  static const unlike = Duration(milliseconds: 2600);

  /// Dar me gusta: el toque.
  static const tap = 0.36;

  /// Quitarlo: lo agarra, y se rompe.
  static const grab = 0.24;
  static const snap = 0.56;

  /// Regresa a la barra.
  static const back = 0.78;
}

/// El corazoncito en cuadritos, entero o partido en zigzag.
abstract final class _PixelHeart {
  static const _rows = <String>[
    '.rr...rr.',
    'rhhr.rrrr',
    'rhrrrrrrr',
    'rrrrrrrrr',
    '.rrrrrrd.',
    '..rrrrd..',
    '...rrd...',
    '....d....',
  ];

  /// Por dónde se parte cada fila.
  static const _split = <int>[4, 5, 4, 5, 4, 5, 4, 5];
  static const width = 9;
  static const height = 8;

  /// [half]: null entero, -1 la mitad izquierda, 1 la derecha. [crack] de 0 a
  /// 1 es cuánto lleva rajado.
  static void paint(
    Canvas canvas,
    Offset center,
    double cell, {
    int? half,
    double stretch = 1,
    double alpha = 1,
    double turn = 0,
    double crack = 0,
  }) {
    if (alpha <= 0) return;
    final paint = Paint()..isAntiAlias = false;
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..rotate(turn)
      ..scale(cell * stretch, cell)
      ..translate(-width / 2, -height / 2);
    for (var y = 0; y < height; y++) {
      final row = _rows[y];
      for (var x = 0; x < width; x++) {
        final key = row[x];
        if (key == '.') continue;
        final left = x < _split[y];
        if (half != null && left != (half < 0)) continue;
        final cracked = crack > 0 && y < crack * height && x == _split[y];
        paint.color = Color(
          cracked
              ? 0xFF5E1024
              : switch (key) {
                  'h' => 0xFFFFC2CC,
                  'd' => 0xFFC22B4A,
                  _ => 0xFFFF4D6D,
                },
        ).withValues(alpha: alpha);
        // Un pelito más grande, para que no se vean rayas entre cuadritos.
        canvas.drawRect(
          Rect.fromLTWH(x.toDouble(), y.toDouble(), 1.04, 1.04),
          paint,
        );
      }
    }
    canvas.restore();
  }
}

class _HeartPainter extends CustomPainter {
  _HeartPainter({
    required this.time,
    required this.pet,
    required this.liked,
    required this.center,
    required this.area,
  }) : super(repaint: time);

  final Animation<double> time;
  final GhostBarPet pet;
  final bool liked;
  final Offset center;
  final RenderBox area;

  static const _cell = 3.3;
  static const _big = 42.0;

  static double _part(double t, double from, double to) =>
      ((t - from) / (to - from)).clamp(0.0, 1.0).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    // El personaje siempre queda del lado con más espacio.
    final side = center.dx > size.width / 2 ? -1.0 : 1.0;
    if (liked) {
      _like(canvas, t, side);
    } else {
      _unlike(canvas, t, side);
    }
  }

  void _like(Canvas canvas, double t, double side) {
    final age = (t - _HeartTimes.tap) * _HeartTimes.like.inMilliseconds / 1000;
    if (age > 0) {
      // Chispitas en cuadro alrededor del toque.
      final ring = (age / 0.4).clamp(0.0, 1.0).toDouble();
      if (ring < 1) {
        final paint = Paint()
          ..isAntiAlias = false
          ..color = const Color(0xFFFFC2CC).withValues(alpha: 1 - ring);
        for (var i = 0; i < 8; i++) {
          final spot =
              center +
              Offset.fromDirection(i * math.pi / 4, 14 + 20 * ring);
          canvas.drawRect(
            Rect.fromCenter(center: spot, width: 4, height: 4),
            paint,
          );
        }
      }
      // El corazón da un brinco.
      final pop = (age / 0.5).clamp(0.0, 1.0).toDouble();
      if (pop < 1) {
        _PixelHeart.paint(
          canvas,
          center,
          _cell * (1 + 0.55 * math.sin(pop * math.pi)),
          alpha: pop < 0.7 ? 1 : (1 - pop) / 0.3,
        );
      }
      for (var i = 0; i < 14; i++) {
        final delay = (i % 4) * 0.09;
        final own = age - delay;
        if (own <= 0) continue;
        final life = own / (0.95 + (i % 3) * 0.14);
        if (life >= 1) continue;
        final spread = ((i * 0.618 + 0.3) % 1) * 2 - 1;
        final rise = 95.0 + (i * 53) % 85;
        _PixelHeart.paint(
          canvas,
          center +
              Offset(
                spread * 98 * own + math.sin(own * 7 + i) * 5,
                -rise * own + 45 * own * own,
              ),
          1.1 + (i * 17 % 10) * 0.13,
          turn: math.sin(own * 5 + i) * 0.25,
          alpha: life < 0.6 ? 1 : (1 - life) / 0.4,
        );
      }
    }
    if (pet == GhostBarPet.none) return;

    final stand = center + Offset(side * (17 + _big * 0.34), _big * 0.5);
    // Toma impulso, y toca.
    final wind = _part(t, 0.27, 0.33);
    final hit = _part(t, 0.33, _HeartTimes.tap);
    final rest = _part(t, _HeartTimes.tap, 0.44);
    final push = (wind * 5 - hit * 10 + rest * 5) * side;
    final lean = (wind * 0.16 - hit * 0.42 + rest * 0.26) * side;
    // Y se queda brincando de contento.
    final glad = t > 0.44 && t < _HeartTimes.back
        ? math.sin(_part(t, 0.44, _HeartTimes.back) * math.pi * 3).abs() * 7
        : 0.0;
    _pet(canvas, t, stand + Offset(push, -glad), lean, 0.26);
  }

  void _unlike(Canvas canvas, double t, double side) {
    final pull = Curves.easeInQuad.transform(
      _part(t, 0.30, _HeartTimes.snap),
    );
    const reach = _PixelHeart.width * _cell;
    final shake = pull > 0 && t < _HeartTimes.snap
        ? math.sin(t * 260) * 1.6 * pull
        : 0.0;
    if (t >= _HeartTimes.grab && t < _HeartTimes.snap) {
      // Se estira hacia él; la otra orilla se queda en su lugar.
      final stretch = 1 + 0.8 * pull;
      _PixelHeart.paint(
        canvas,
        center + Offset(side * reach * 0.4 * pull, shake),
        _cell,
        stretch: stretch,
        crack: _part(pull, 0.25, 1),
      );
    }
    final age =
        (t - _HeartTimes.snap) * _HeartTimes.unlike.inMilliseconds / 1000;
    if (age > 0) {
      final fade = (age / 0.85).clamp(0.0, 1.0).toDouble();
      for (final half in const [-1, 1]) {
        _PixelHeart.paint(
          canvas,
          center +
              Offset(
                half * (6 + 58 * age) + side * reach * 0.3,
                -46 * age + 210 * age * age,
              ),
          _cell,
          half: half,
          turn: half * age * 1.7,
          alpha: fade < 0.6 ? 1 : (1 - fade) / 0.4,
        );
      }
      for (var i = 0; i < 9; i++) {
        final own = age - (i % 3) * 0.05;
        if (own <= 0) continue;
        final life = own / (0.85 + (i % 3) * 0.12);
        if (life >= 1) continue;
        final spread = ((i * 0.618 + 0.3) % 1) * 2 - 1;
        final up = 60.0 + (i * 47) % 70;
        final at =
            center + Offset(spread * 125 * own, -up * own + 190 * own * own);
        final cell = 1.3 + (i * 13 % 10) * 0.1;
        final alpha = life < 0.6 ? 1.0 : (1 - life) / 0.4;
        // Cada uno partido por la mitad.
        for (final half in const [-1, 1]) {
          _PixelHeart.paint(
            canvas,
            at + Offset(half * cell * (0.7 + life), 0),
            cell,
            half: half,
            turn: half * (0.16 + 0.3 * life),
            alpha: alpha,
          );
        }
      }
    }
    if (pet == GhostBarPet.none) return;

    final fall = Curves.easeOut.transform(
      _part(t, _HeartTimes.snap, _HeartTimes.snap + 0.08),
    );
    final stand =
        center +
        Offset(
          side * (reach * 0.5 + reach * 0.8 * pull + _big * 0.24 + 9 * fall),
          _big * 0.5,
        );
    final up = _part(t, _HeartTimes.snap + 0.08, _HeartTimes.back);
    final lean = side * (0.3 * pull + 0.2 * fall - 0.5 * up);
    _pet(canvas, t, stand + Offset(shake, 0), lean, _HeartTimes.grab - 0.02);
  }

  /// Sale de la barra, hace lo suyo en [stand] y regresa.
  void _pet(
    Canvas canvas,
    double t,
    Offset stand,
    double lean,
    double arrive,
  ) {
    final home = _PetSpot.footIn(area);
    final small = _PetSpot.size;
    var foot = stand;
    var size = _big;
    var tilt = lean;
    final go = _part(t, 0, arrive);
    final back = _part(t, _HeartTimes.back, 1);
    // 0 en la barra, 1 en el corazón.
    final near = go < 1
        ? Curves.easeInOut.transform(go)
        : 1 - Curves.easeInOut.transform(back);
    if (near < 1) {
      if (home == null) {
        // La barra no se ve: aparece y desaparece ahí mismo.
        size = _big * near;
      } else {
        final arc = math.sin(near * math.pi);
        foot = Offset.lerp(home, stand, near)! - Offset(0, arc * 34);
        size = small + (_big - small) * near;
        tilt = lean + arc * 0.2 * (stand.dx > home.dx ? 1 : -1);
      }
    }
    if (size < 1) return;
    GhostPetArt.paint(
      canvas,
      pet,
      foot: foot,
      size: size,
      mood: GhostPetMood.dance,
      flip: (t * 14).floor().isOdd,
      frame: (t * 12).floor(),
      tilt: tilt,
    );
  }

  @override
  bool shouldRepaint(covariant _HeartPainter oldDelegate) =>
      oldDelegate.time != time;
}

// ---------------------------------------------------------------- Vinilo

/// Los tiempos del cambio de disco. El tocadiscos mueve los discos y el
/// personaje con los mismos números: por eso parece que él los carga.
abstract final class GhostVinylSwap {
  static const duration = Duration(milliseconds: 4200);

  static double _part(double t, double from, double to) =>
      ((t - from) / (to - from)).clamp(0.0, 1.0).toDouble();

  /// Salta de la barra al disco.
  static double go(double t) => _part(t, 0, 0.16);

  /// Levanta el disco viejo.
  static double up(double t) =>
      Curves.easeOutCubic.transform(_part(t, 0.16, 0.24));

  /// Se lo lleva por la izquierda.
  static double leave(double t) =>
      Curves.easeInCubic.transform(_part(t, 0.24, 0.42));

  /// Vuelve cargando el nuevo.
  static double bring(double t) =>
      Curves.easeOutCubic.transform(_part(t, 0.48, 0.70));

  /// Lo baja al plato.
  static double drop(double t) =>
      Curves.easeOutBack.transform(_part(t, 0.70, 0.78));

  /// Regresa a la barra.
  static double back(double t) => _part(t, 0.79, 0.97);

  /// Dónde va cada disco, medido en diámetros.
  static Offset oldDisc(double t) => Offset(-1.3 * leave(t), -0.05 * up(t));
  static Offset newDisc(double t) =>
      Offset(-1.3 * (1 - bring(t)), -0.05 * (1 - drop(t)));
}

/// Envuelve al reproductor de Vinilo para que el personaje pueda salir de la
/// barra y pasar por encima de todo.
class GhostVinylStage extends StatefulWidget {
  const GhostVinylStage({required this.child, super.key});

  final Widget child;

  static GhostVinylStageState? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_VinylStageScope>()?.stage;

  @override
  State<GhostVinylStage> createState() => GhostVinylStageState();
}

class GhostVinylStageState extends State<GhostVinylStage> {
  /// true mientras anda cambiando el disco: en la barra no se dibuja.
  final away = ValueNotifier<bool>(false);
  final _act = ValueNotifier<_VinylAct?>(null);
  final _canvasKey = GlobalKey();

  BuildContext? _bar;
  Offset _barFoot = Offset.zero;
  double _barSize = 34;
  Offset? _barHere;

  void reportBar(BuildContext bar, Offset foot, double size) {
    _bar = bar;
    _barFoot = foot;
    _barSize = size;
    // Al pasar de canción la barra se puede ir un momento mientras carga.
    _barHere = _here(bar, foot) ?? _barHere;
  }

  RenderBox? get _box {
    final box = _canvasKey.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// Un punto de otra parte de la pantalla, en medidas de este escenario.
  Offset? _here(BuildContext? from, Offset point) {
    final mine = _box;
    if (mine == null || from == null || !from.mounted) return null;
    final box = from.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return mine.globalToLocal(box.localToGlobal(point));
  }

  /// Empieza el cambio. Si ya andaba en otro, sigue desde donde está.
  bool begin({
    required GhostBarPet pet,
    required Animation<double> time,
    required BuildContext deck,
    required Rect Function() record,
  }) {
    final from = _act.value?.lastFoot ?? _here(_bar, _barFoot) ?? _barHere;
    if (from == null) return false;
    final act = _VinylAct(
      pet: pet,
      time: time,
      deck: deck,
      record: record,
      from: from,
    );
    // Esto llega mientras se arma la pantalla: se avisa apenas termine.
    scheduleMicrotask(() {
      if (!mounted) return;
      _act.value = act;
      away.value = true;
    });
    return true;
  }

  void finish() => scheduleMicrotask(() {
    if (!mounted) return;
    _act.value = null;
    away.value = false;
  });

  @override
  void dispose() {
    _act.dispose();
    away.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _VinylStageScope(
      stage: this,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRect(
                child: RepaintBoundary(
                  child: ValueListenableBuilder<_VinylAct?>(
                    valueListenable: _act,
                    builder: (context, act, _) => CustomPaint(
                      key: _canvasKey,
                      size: Size.infinite,
                      painter: act == null ? null : _VinylActPainter(this, act),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VinylStageScope extends InheritedWidget {
  const _VinylStageScope({required this.stage, required super.child});

  final GhostVinylStageState stage;

  @override
  bool updateShouldNotify(_VinylStageScope oldWidget) =>
      oldWidget.stage != stage;
}

class _VinylAct {
  _VinylAct({
    required this.pet,
    required this.time,
    required this.deck,
    required this.record,
    required this.from,
  });

  final GhostBarPet pet;
  final Animation<double> time;
  final BuildContext deck;
  final Rect Function() record;
  final Offset from;
  Offset? lastFoot;
}

class _VinylActPainter extends CustomPainter {
  _VinylActPainter(this.stage, this.act) : super(repaint: act.time);

  final GhostVinylStageState stage;
  final _VinylAct act;

  @override
  void paint(Canvas canvas, Size size) {
    final t = act.time.value;
    final record = act.record();
    final center = stage._here(act.deck, record.center);
    if (center == null) return;
    final side = record.width;
    final big = (side * 0.2).clamp(46.0, 84.0).toDouble();
    final small = stage._barSize;
    // Va debajo del disco, un poquito a la derecha, y lo sostiene.
    Offset under(Offset disc) =>
        center + Offset(side * (disc.dx + 0.16), side * (0.5 + disc.dy) + 16);

    final go = GhostVinylSwap.go(t);
    final back = GhostVinylSwap.back(t);
    final step = (t * GhostVinylSwap.duration.inMilliseconds / 170).floor();
    final Offset foot;
    var scale = big;
    var tilt = 0.0;
    if (go < 1) {
      final p = Curves.easeInOut.transform(go);
      foot =
          Offset.lerp(act.from, under(Offset.zero), p)! -
          Offset(0, math.sin(p * math.pi) * big * 0.7);
      scale = small + (big - small) * p;
      tilt = 0.18 * math.sin(p * math.pi);
    } else if (back > 0) {
      final p = Curves.easeInOut.transform(back);
      final home =
          stage._here(stage._bar, stage._barFoot) ??
          stage._barHere ??
          under(Offset.zero);
      foot =
          Offset.lerp(under(Offset.zero), home, p)! -
          Offset(0, math.sin(p * math.pi) * big * 0.7);
      scale = big + (small - big) * p;
      tilt = -0.18 * math.sin(p * math.pi);
    } else {
      final leaving = t < 0.45;
      final disc = leaving
          ? GhostVinylSwap.oldDisc(t)
          : GhostVinylSwap.newDisc(t);
      final walking = (t > 0.24 && t < 0.42) || (t > 0.48 && t < 0.70);
      foot =
          under(disc) -
          Offset(0, walking ? (step.isOdd ? big * 0.08 : 0) : 0);
      tilt = walking ? (step.isOdd ? 0.09 : -0.09) : 0;
    }
    act.lastFoot = foot;
    GhostPetArt.paint(
      canvas,
      act.pet,
      foot: foot,
      size: scale,
      mood: GhostPetMood.dance,
      flip: step.isOdd,
      frame: step,
      tilt: tilt,
    );
  }

  @override
  bool shouldRepaint(covariant _VinylActPainter oldDelegate) =>
      oldDelegate.act != act;
}

// ---------------------------------------------------------------- Ajustes

/// Los botoncitos debajo de cada reproductor.
class GhostBarPetPicker extends ConsumerWidget {
  const GhostBarPetPicker({required this.style, super.key});

  final PlayerStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choices = GhostBarPet.choicesFor(style);
    if (choices.isEmpty) return const SizedBox.shrink();
    final current = ref.watch(
      ghostBarPetsProvider.select((pets) => pets[style] ?? GhostBarPet.none),
    );
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final pet in choices)
              Semantics(
                button: true,
                selected: pet == current,
                label: pet.label,
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    unawaited(
                      ref
                          .read(ghostBarPetsProvider.notifier)
                          .choose(style, pet),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 3,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        color: pet == current
                            ? scheme.primary.withValues(alpha: 0.24)
                            : scheme.onSurface.withValues(alpha: 0.06),
                        border: Border.all(
                          width: 2,
                          color: pet == current
                              ? scheme.primary
                              : Colors.transparent,
                        ),
                      ),
                      child: pet == GhostBarPet.none
                          ? Icon(
                              Icons.block_rounded,
                              size: 18,
                              color: scheme.onSurface.withValues(alpha: 0.6),
                            )
                          : GhostPetIcon(pet: pet, size: 25),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Dibujos cuadrito por cuadrito: los mismos de los widgets del iPhone.
abstract final class _Rows {
  static const ghost = <String>[
    '.....ddddddd......',
    '...ddppppppddd....',
    '..ddkkkkkkkkkdd...',
    '..dkwwwwwwwwwkd...',
    '.dkwwwwwwwwwwskd..',
    'ddkwwwwwwwwwwskdd.',
    'dpkwwwkwwwwkwskdd.',
    'dpkwwkkwwwkkwskdd.',
    'ddkwwkkwwwkkwskdd.',
    '.dkwrrwkwkwrrskd..',
    '..kwwwwwkwwwwsk...',
    '.kwwkwwwwwwwkwsk..',
    '.kwwkwwwwwwwkssk..',
    '..kkwwwwwwwwwkkkk.',
    '...kwwwwwwwwwssswk',
    '...kwwwwwwwwwwssk.',
    '....kwwwswwwsskk..',
    '.....kkkkkkkkk....',
  ];
  static const ghostDance = <String>[
    '.....ddddddd...nnn',
    '...ddppppppddd.n.n',
    '..ddkkkkkkkkkddn.n',
    '..dkwwwwwwwwwkd...',
    '.dkwwwwwwwwwwskd..',
    'ddkwwwwwwwwwwskdd.',
    'dpkwwwkwwwwkwskdd.',
    'dpkwwkkwwwkkwskdd.',
    'kdkwwkkwwwkkwskdd.',
    'kwkwrrwkkkwrrskd..',
    'kwwwwwwkrkwwwsk...',
    '.kwwwwwwkwwwkwsk..',
    '..kwwwwwwwwwkssk..',
    '..kkwwwwwwwwwkkkk.',
    '...kwwwwwwwwwssswk',
    '...kwwwwwwwwwwssk.',
    '....kwwwswwwsskk..',
    '.....kkkkkkkkk....',
  ];
  static const ghostSing = <String>[
    'nnn..ddddddd......',
    'n.nddppppppddd....',
    'n.ddkkkkkkkkkdd...',
    '..dkwwwwwwwwwkd...',
    '.dkwwwwwwwwwwskd..',
    'ddkwwwwwwwwwwskdd.',
    'dpkwwwkwwwwkwskdd.',
    'dpkwwkkwwwkkwskdd.',
    'ddkwwkkwwwkkwskdd.',
    '.dkwrrwkkkwrrskd..',
    '..kwwwwkrkwwwsk...',
    '.kwwkwwwkwwwkwsk..',
    '.kwwkwwwwwwwkssk..',
    '..kkwwwwwwwwwkkkk.',
    '...kwwwwwwwwwssswk',
    '...kwwwwwwwwwwssk.',
    '....kwwwswwwsskk..',
    '.....kkkkkkkkk....',
  ];
  static const cat = <String>[
    '..kk........kk....',
    '.kbbk......kbbk...',
    '.kbrbkddddkbrbk...',
    '.kbrbdppppdbrbk...',
    '.kbbbbbbbbbbbbk...',
    'kbbbhbbbbbbhbbbk..',
    'dbbbbbbbbbbbbbbd..',
    'pbbyykbbbbkyybbp..',
    'pbbyykbbbbkyybbp..',
    'dbbbbbbrrbbbbbbd..',
    '.kbbbbkbbkbbbbk...',
    '..kkbbbbbbbbkk.kk.',
    '...kbbbbbbbbk.kbbk',
    '..kbbbbhhbbbbk.kbk',
    '..kbbbhhhhbbbk.kbk',
    '..kbbbhhhhbbbkkbbk',
    '..kbbkbbbbkbbbbbk.',
    '...kkkkkkkkkkkkk..',
  ];
  static const catWag = <String>[
    '..kk........kk....',
    '.kbbk......kbbk...',
    '.kbrbkddddkbrbk...',
    '.kbrbdppppdbrbk...',
    '.kbbbbbbbbbbbbk...',
    'kbbbhbbbbbbhbbbk..',
    'dbbbbbbbbbbbbbbd..',
    'pbbyykbbbbkyybbp..',
    'pbbyykbbbbkyybbp..',
    'dbbbbbbrrbbbbbbd..',
    '.kbbbbkbbkbbbbk...',
    '..kkbbbbbbbbkk....',
    '...kbbbbbbbbk.kkk.',
    '..kbbbbhhbbbbkbbbk',
    '..kbbbhhhhbbbkkkbk',
    '..kbbbhhhhbbbkkbbk',
    '..kbbkbbbbkbbbbbk.',
    '...kkkkkkkkkkkkk..',
  ];
  static const catHappy = <String>[
    '..kk........kk.nnn',
    '.kbbk......kbbkn.n',
    '.kbrbkddddkbrbkn.n',
    '.kbrbdppppdbrbk...',
    '.kbbbbbbbbbbbbk...',
    'kbbbhbbbbbbhbbbk..',
    'dbbbbbbbbbbbbbbd..',
    'pbbkbbbbbbbbkbbp..',
    'pbkbkbbbbbbkbkbp..',
    'dbbbbbbrrbbbbbbd..',
    '.kbbbbkbbkbbbbk...',
    '..kkbbbbbbbbkk.kk.',
    '...kbbbbbbbbk.kbbk',
    '..kbbbbhhbbbbk.kbk',
    '..kbbbhhhhbbbk.kbk',
    '..kbbbhhhhbbbkkbbk',
    '..kbbkbbbbkbbbbbk.',
    '...kkkkkkkkkkkkk..',
  ];
  static const catHappyWag = <String>[
    '..kk........kk....',
    '.kbbk......kbbk...',
    '.kbrbkddddkbrbk...',
    '.kbrbdppppdbrbk...',
    '.kbbbbbbbbbbbbk...',
    'kbbbhbbbbbbhbbbk..',
    'dbbbbbbbbbbbbbbd..',
    'pbbkbbbbbbbbkbbp..',
    'pbkbkbbbbbbkbkbp..',
    'dbbbbbbrrbbbbbbd..',
    '.kbbbbkbbkbbbbk...',
    '..kkbbbbbbbbkk....',
    '...kbbbbbbbbk.kkk.',
    '..kbbbbhhbbbbkbbbk',
    '..kbbbhhhhbbbkkkbk',
    '..kbbbhhhhbbbkkbbk',
    '..kbbkbbbbkbbbbbk.',
    '...kkkkkkkkkkkkk..',
  ];
  static const catAsleep = <String>[
    '..kk........kk....',
    '.kbbk......kbbk...',
    '.kbrbkddddkbrbk...',
    '.kbrbdppppdbrbk...',
    '.kbbbbbbbbbbbbk...',
    'kbbbhbbbbbbhbbbk..',
    'dbbbbbbbbbbbbbbd..',
    'pbbbbbbbbbbbbbbp..',
    'pbbkkkbbbbkkkbbp..',
    'dbbbbbbrrbbbbbbd..',
    '.kbbbbkbbkbbbbk...',
    '..kkbbbbbbbbkk.kk.',
    '...kbbbbbbbbk.kbbk',
    '..kbbbbhhbbbbk.kbk',
    '..kbbbhhhhbbbk.kbk',
    '..kbbbhhhhbbbkkbbk',
    '..kbbkbbbbkbbbbbk.',
    '...kkkkkkkkkkkkk..',
  ];
  static const skullLeft = <String>[
    '....ddddddddd.....',
    '..ddpppppppppdd...',
    '.ddkkkkkkkkkkkdd..',
    '.dkwwwwwwwwwwwkd..',
    '.kwwwwwwwwwwwwsk..',
    'dkwwwwwwwwwwwwskd.',
    'pkwkkkkwwwkkkkskp.',
    'pkwkgkkwwwkgkkskp.',
    'pkwkgkkwkwkgkkskp.',
    'dkwkkkkwkwkkkkskd.',
    '.kwwwwwwwwwwwssk..',
    '..kkkwwwwwwwkkk...',
    '....kwkwkwkwk.....',
    '....kwwwwwwwk.....',
    '...kkkkkkkkkkk....',
    '..kwwkwwwwwkwwk...',
    '..kwkwkkkkkwkwk...',
    '...k.kkkkkkk.k....',
  ];
  static const skullRight = <String>[
    '....ddddddddd.....',
    '..ddpppppppppdd...',
    '.ddkkkkkkkkkkkdd..',
    '.dkwwwwwwwwwwwkd..',
    '.kwwwwwwwwwwwwsk..',
    'dkwwwwwwwwwwwwskd.',
    'pkwkkkkwwwkkkkskp.',
    'pkwkkgkwwwkkgkskp.',
    'pkwkkgkwkwkkgkskp.',
    'dkwkkkkwkwkkkkskd.',
    '.kwwwwwwwwwwwssk..',
    '..kkkwwwwwwwkkk...',
    '....kwkwkwkwk.....',
    '....kwwwwwwwk.....',
    '...kkkkkkkkkkk....',
    '..kwwkwwwwwkwwk...',
    '..kwkwkkkkkwkwk...',
    '...k.kkkkkkk.k....',
  ];
  static const skullDance = <String>[
    '....ddddddddd..nnn',
    '..ddpppppppppddn.n',
    '.ddkkkkkkkkkkkddn.',
    '.dkwwwwwwwwwwwkd..',
    '.kwwwwwwwwwwwwsk..',
    'dkwwwwwwwwwwwwskd.',
    'pkwkkkkwwwkkkkskp.',
    'pkwkggkwwwkggkskp.',
    'pkwkggkwkwkggkskp.',
    'dkwkkkkwkwkkkkskd.',
    '.kwwwwwwwwwwwssk..',
    '..kkkwwwwwwwkkk...',
    '....kwkwkwkwk.....',
    '....kkrrrrrkk.....',
    '....kwkwkwkwk.....',
    '..kkkkkkkkkkkkk...',
    '..kwkwwwwwwwkwk...',
    '...kkkkkkkkkkk....',
  ];
  static const skullSing = <String>[
    'nn..ddddddddd.....',
    'n.ddpppppppppdd...',
    '.ddkkkkkkkkkkkdd..',
    '.dkwwwwwwwwwwwkd..',
    '.kwwwwwwwwwwwwsk..',
    'dkwwwwwwwwwwwwskd.',
    'pkwkkkkwwwkkkkskp.',
    'pkwkggkwwwkggkskp.',
    'pkwkggkwkwkggkskp.',
    'dkwkkkkwkwkkkkskd.',
    '.kwwwwwwwwwwwssk..',
    '..kkkwwwwwwwkkk...',
    '....kwkwkwkwk.....',
    '....kkrrrrrkk.....',
    '....kwkwkwkwk.....',
    '..kkkkkkkkkkkkk...',
    '..kwkwwwwwwwkwk...',
    '...kkkkkkkkkkk....',
  ];
  static const skullAsleep = <String>[
    '....ddddddddd.....',
    '..ddpppppppppdd...',
    '.ddkkkkkkkkkkkdd..',
    '.dkwwwwwwwwwwwkd..',
    '.kwwwwwwwwwwwwsk..',
    'dkwwwwwwwwwwwwskd.',
    'pkwwwwwwwwwwwwskp.',
    'pkwwwwwwwwwwwwskp.',
    'pkwkkkkwkwkkkkskp.',
    'dkwwwwwwkwwwwwskd.',
    '.kwwwwwwwwwwwssk..',
    '..kkkwwwwwwwkkk...',
    '....kwkwkwkwk.....',
    '....kwwwwwwwk.....',
    '...kkkkkkkkkkk....',
    '..kwwkwwwwwkwwk...',
    '..kwkwkkkkkwkwk...',
    '...k.kkkkkkk.k....',
  ];
}
