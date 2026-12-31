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
  skull('Calaverita');

  const GhostBarPet(this.label);

  final String label;

  /// Los que se pueden elegir en cada reproductor. En el Vinilo solo van los
  /// que saben cambiar el disco.
  static List<GhostBarPet> choicesFor(PlayerStyle style) => switch (style) {
    PlayerStyle.aether => const [],
    PlayerStyle.classicVinyl => const [none, ghost, cat],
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
    } on Object catch (error) {
      debugPrint('Personaje de la barra: $error');
    }
  }

  Future<void> choose(PlayerStyle style, GhostBarPet pet) async {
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

/// Lo que baja la barra para que el personaje quepa encima.
const ghostBarPetRoom = 20.0;

/// Le cuenta a las barras de adentro qué personaje les toca.
class GhostBarPetScope extends InheritedWidget {
  const GhostBarPetScope({required this.pet, required super.child, super.key});

  final GhostBarPet pet;

  static GhostBarPet of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GhostBarPetScope>()?.pet ??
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
    double tilt = 0,
  }) {
    if (pet == GhostBarPet.none) return;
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
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _PetIconPainter(pet));
}

class _PetIconPainter extends CustomPainter {
  const _PetIconPainter(this.pet);

  final GhostBarPet pet;

  @override
  void paint(Canvas canvas, Size size) => GhostPetArt.paint(
    canvas,
    pet,
    foot: Offset(size.width / 2, size.height),
    size: size.height,
  );

  @override
  bool shouldRepaint(covariant _PetIconPainter oldDelegate) =>
      oldDelegate.pet != pet;
}

// ---------------------------------------------------------------- En la barra

/// Va encima de la barra, del mismo tamaño que ella: pinta hacia arriba al
/// personaje parado donde va la canción y, detrás, las barritas.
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
    this.inset = 0,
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

  /// Lo que la barra deja libre a cada lado.
  final double inset;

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
            inset: widget.inset,
            away: stage?.away,
            onFoot: stage == null
                ? null
                : (foot) => stage.reportBar(context, foot, widget.size),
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
        _sinceStep = 0;
      } else if (_sinceStep > 0.7) {
        _sinceStep = 0;
        _side = -_side;
        flip = !flip;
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
    required this.inset,
    required this.away,
    required this.onFoot,
  }) : super(repaint: Listenable.merge([dance, away]));

  final GhostBarPet pet;
  final _PetDance dance;
  final double trackHeight;
  final Color color;
  final double size;
  final double inset;
  final ValueListenable<bool>? away;
  final ValueChanged<Offset>? onFoot;

  @override
  void paint(Canvas canvas, Size box) {
    final ground = (box.height - trackHeight) / 2;
    final width = box.width - inset * 2;
    if (width <= size) return;
    final here = inset + width * dance.shown.clamp(0.0, 1.0);
    final foot = Offset(
      here.clamp(size * 0.42, box.width - size * 0.42).toDouble(),
      ground + 1,
    );

    // Barritas en cuadritos sobre lo que ya sonó, hasta los pies de él.
    const cell = 3.0;
    const step = 5.0;
    final most = size * 0.62;
    final paint = Paint()..isAntiAlias = false;
    final bands = dance.levels.length;
    var column = 0;
    for (var x = foot.dx - size * 0.36 - step; x >= inset + 2; x -= step) {
      // De los graves a los agudos y de regreso, alejándose de él.
      final turn = column % (bands * 2 - 2);
      final band = turn < bands ? turn : bands * 2 - 2 - turn;
      final blocks = (dance.levels[band] * most / (cell + 1)).round();
      for (var i = 0; i < blocks; i++) {
        paint.color = i == blocks - 1
            ? Colors.white.withValues(alpha: 0.92)
            : color.withValues(alpha: 0.72);
        canvas.drawRect(
          Rect.fromLTWH(x, ground - 1 - (i + 1) * (cell + 1), cell, cell),
          paint,
        );
      }
      column++;
    }

    onFoot?.call(foot);
    if (away?.value ?? false) return;
    GhostPetArt.paint(
      canvas,
      pet,
      foot: foot.translate(0, -dance.hop * size * 0.16),
      size: size,
      mood: dance.mood,
      flip: dance.flip,
      tilt: dance.tilt,
    );
  }

  @override
  bool shouldRepaint(covariant _BarPetPainter oldDelegate) => true;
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
