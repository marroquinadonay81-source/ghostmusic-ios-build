// Reproductor Nube (rediseño cinematográfico): la portada flota en cristal
// líquido con aura reactiva a los bajos sobre un cielo vivo que pasa del alba
// a la hora dorada, crepúsculo y noche con aurora y luna creciente real.
// Dibujo propio de GhostMusic.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/performance/performance_guard.dart';
import '../../services/player/player_service.dart';
import '../music/presentation/providers/artwork_progress_color_provider.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_bar_pet.dart';

/// Espacio alrededor de la portada para que respiren el aura y el arco celestial.
const ghostNubeInset = 0.088;

/// Estado animado compartido del reproductor Nube.
class GhostNubeMotion extends ChangeNotifier {
  double time = 0;

  /// Progreso de la canción, de 0 a 1.
  double progress = 0;

  /// Energía de los bajos, de 0 a 1.
  double bass = 0;

  /// Color dominante de la portada para armonizar el cielo y el aura.
  Color tint = const Color(0xFF5D7CF2);

  void tell() => notifyListeners();
}

/// Controlador invisible que anima [motion] al ritmo de la reproducción.
class GhostNubeDriver extends ConsumerStatefulWidget {
  const GhostNubeDriver({
    required this.motion,
    required this.playing,
    required this.artwork,
    super.key,
  });

  final GhostNubeMotion motion;
  final bool playing;
  final String? artwork;

  @override
  ConsumerState<GhostNubeDriver> createState() => _GhostNubeDriverState();
}

class _GhostNubeDriverState extends ConsumerState<GhostNubeDriver>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _clock = Stopwatch()..start();
  final _levels = List<double>.filled(GhostBarSound.bands, 0);
  Duration _last = Duration.zero;
  int _anchorMs = 0;
  int _durationMs = 0;
  bool _calm = false;
  Color? _tint;

  int get _nowMs =>
      _anchorMs + (widget.playing ? _clock.elapsedMilliseconds : 0);

  /// Sin duración (por ejemplo radio en vivo) se mantiene en noche estrellada.
  double get _target => _durationMs <= 0
      ? 0.9
      : (_nowMs / _durationMs).clamp(0.0, 1.0).toDouble();

  @override
  void initState() {
    super.initState();
    final snap = ref.read(playerControllerProvider).value;
    _anchorMs = snap?.position.inMilliseconds ?? 0;
    _durationMs = snap?.duration?.inMilliseconds ?? 0;
    widget.motion.progress = _target;
    _listenTo(snap);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _calm = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _wake();
  }

  @override
  void didUpdateWidget(covariant GhostNubeDriver oldWidget) {
    super.didUpdateWidget(oldWidget);
    _wake();
  }

  void _listenTo(PlayerSnapshot? snap) {
    GhostBarSound.instance.prepare(
      snap?.trackId ?? snap?.title ?? '',
      ref.read(playerControllerProvider.notifier).ghostCurrentFilePath,
    );
  }

  void _wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    unawaited(_ticker.start());
  }

  void _tick(Duration elapsed) {
    final gap = PerformanceGuard.lite.value ? 56 : 28;
    if (elapsed != Duration.zero && (elapsed - _last).inMilliseconds < gap) {
      return;
    }
    final dt = math.min(0.1, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    final motion = widget.motion;
    final dancing = widget.playing && !_calm;

    var hit = 0.0;
    if (dancing) {
      motion.time += dt;
      GhostBarSound.instance.read(_nowMs / 1000, _levels);
      hit = ((_levels[0] + _levels[1] + _levels[2] + _levels[3]) / 4)
          .clamp(0.0, 1.0)
          .toDouble();
    }
    // Ataque ágil y caída suave para sensación orgánica.
    motion.bass = hit > motion.bass
        ? motion.bass + (hit - motion.bass) * math.min(1.0, dt * 16)
        : math.max(0.0, motion.bass - dt * 2.1);

    // Transición suave del cielo al cambiar o adelantar canción.
    final target = _target;
    final gapLeft = target - motion.progress;
    motion.progress = _calm || gapLeft.abs() < 0.0015
        ? target
        : motion.progress + gapLeft * math.min(1.0, dt * 4.5);

    final tint = _tint;
    if (tint != null && tint != motion.tint) {
      final next = Color.lerp(motion.tint, tint, math.min(1.0, dt * 3.2))!;
      motion.tint = _calm || _near(next, tint) ? tint : next;
    }
    motion.tell();

    final settled =
        motion.bass <= 0.004 &&
        motion.progress == target &&
        (tint == null || motion.tint == tint);
    if (!dancing && settled) {
      motion.bass = 0;
      _ticker.stop();
    }
  }

  static bool _near(Color a, Color b) =>
      (a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs() < 0.01;

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tint = ref.watch(artworkProgressColorProvider(widget.artwork)).value;
    if (tint != null && tint != _tint) {
      _tint = tint;
      _wake();
    }
    ref.listen(
      playerControllerProvider.select(
        (p) => (
          p.value?.position ?? Duration.zero,
          p.value?.duration,
          p.value?.trackId ?? p.value?.title ?? '',
        ),
      ),
      (before, next) {
        _anchorMs = next.$1.inMilliseconds;
        _durationMs = next.$2?.inMilliseconds ?? 0;
        _clock
          ..reset()
          ..start();
        if (before?.$3 != next.$3) {
          _listenTo(ref.read(playerControllerProvider).value);
        }
        _wake();
      },
    );
    return const SizedBox.shrink();
  }
}

/// La portada flotando suavemente con aura cromática y marco de cristal líquido.
class GhostNubeFloat extends StatelessWidget {
  const GhostNubeFloat({
    required this.motion,
    required this.puff,
    required this.child,
    super.key,
  });

  final GhostNubeMotion motion;

  /// 1 = portada flotante completa; 0 = transición compacta hacia la letra.
  final double puff;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: motion,
    builder: (context, child) {
      final bob = math.sin(motion.time * 0.85) * 4.5 * puff;
      final pulse = 1.0 + motion.bass * 0.02 * puff;
      return Transform.translate(
        offset: Offset(0, bob),
        child: Transform.scale(scale: pulse, child: child),
      );
    },
    child: CustomPaint(
      painter: _NubeRimPainter(motion, puff),
      child: child,
    ),
  );
}

class _NubeRimPainter extends CustomPainter {
  _NubeRimPainter(this.motion, this.puff) : super(repaint: motion);

  final GhostNubeMotion motion;
  final double puff;

  @override
  void paint(Canvas canvas, Size size) => GhostNubeArt.rim(
    canvas,
    Offset.zero & size,
    progress: motion.progress,
    bass: motion.bass,
    tint: motion.tint,
    puff: puff,
  );

  @override
  bool shouldRepaint(covariant _NubeRimPainter old) =>
      old.puff != puff || old.motion != motion;
}

/// Recorta la portada como un squircle limpio y elegante (sin cortar esquinas
/// importantes de la carátula).
class GhostNubeClipper extends CustomClipper<Path> {
  const GhostNubeClipper({required this.puff, required this.radius});

  final double puff;
  final double radius;

  @override
  Path getClip(Size size) =>
      GhostNubeArt.shape(Offset.zero & size, puff: puff, radius: radius);

  @override
  bool shouldReclip(covariant GhostNubeClipper old) =>
      old.puff != puff || old.radius != radius;
}

/// El cielo atmosférico detrás de todo.
class GhostNubeSky extends StatelessWidget {
  const GhostNubeSky({
    required this.motion,
    required this.art,
    required this.sky,
    required this.orbit,
    required this.veil,
    super.key,
  });

  final GhostNubeMotion motion;
  final Rect art;
  final bool sky;
  final double orbit;
  final double veil;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.infinite, painter: _NubeSkyPainter(this)),
  );
}

class _NubeSkyPainter extends CustomPainter {
  _NubeSkyPainter(this.view) : super(repaint: view.motion);

  final GhostNubeSky view;

  @override
  void paint(Canvas canvas, Size size) {
    final m = view.motion;
    if (view.sky) {
      GhostNubeArt.sky(
        canvas,
        size,
        progress: m.progress,
        time: m.time,
        tint: m.tint,
        bass: m.bass,
      );
      if (view.veil > 0) {
        final night = GhostNubeArt.shade(m.progress, m.tint);
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = night.withValues(alpha: 0.62 * view.veil),
        );
      }
    }
    if (view.orbit > 0.01) {
      GhostNubeArt.orbit(canvas, view.art, m.progress, view.orbit);
    }
  }

  @override
  bool shouldRepaint(covariant _NubeSkyPainter old) =>
      old.view.art != view.art ||
      old.view.sky != view.sky ||
      old.view.orbit != view.orbit ||
      old.view.veil != view.veil ||
      old.view.motion != view.motion;
}

/// Astro celestial (sol radiante / luna creciente), bruma sedosa y motas de luz.
class GhostNubeFront extends StatelessWidget {
  const GhostNubeFront({
    required this.motion,
    required this.art,
    required this.ground,
    super.key,
  });

  final GhostNubeMotion motion;
  final Rect art;
  final bool ground;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.infinite, painter: _NubeFrontPainter(this)),
  );
}

class _NubeFrontPainter extends CustomPainter {
  _NubeFrontPainter(this.view) : super(repaint: view.motion);

  final GhostNubeFront view;

  @override
  void paint(Canvas canvas, Size size) {
    final m = view.motion;
    GhostNubeArt.sun(
      canvas,
      view.art,
      progress: m.progress,
      time: m.time,
      bass: m.bass,
    );
    GhostNubeArt.bank(
      canvas,
      size,
      view.art,
      progress: m.progress,
      time: m.time,
      bass: m.bass,
      tint: m.tint,
    );
    if (view.ground) {
      GhostNubeArt.ground(canvas, size, view.art, m.progress, m.tint);
    }
  }

  @override
  bool shouldRepaint(covariant _NubeFrontPainter old) =>
      old.view.art != view.art ||
      old.view.ground != view.ground ||
      old.view.motion != view.motion;
}

/// Renderizado del reproductor Nube (compartido con la galería de Ajustes).
abstract final class GhostNubeArt {
  // Alba lavanda-rosa -> Mañana zafiro -> Hora dorada -> Crepúsculo magenta -> Noche aurora.
  static const _hours = <(double, Color, Color, Color)>[
    (0.00, Color(0xFF1F163D), Color(0xFF6B3E7A), Color(0xFFF09D82)),
    (0.22, Color(0xFF102A5C), Color(0xFF2866B0), Color(0xFF72B5E8)),
    (0.48, Color(0xFF182452), Color(0xFF3E5EB5), Color(0xFF83B8E8)),
    (0.68, Color(0xFF2D164E), Color(0xFFA0326E), Color(0xFFFF8F5C)),
    (0.84, Color(0xFF06091B), Color(0xFF141D4A), Color(0xFF332D72)),
    (1.00, Color(0xFF06091B), Color(0xFF141D4A), Color(0xFF332D72)),
  ];

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  static double _ease(double from, double to, double x) {
    final t = ((x - from) / (to - from)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Armoniza el color dominante de la portada para evitar cielos lodosos.
  static Color _harmonize(Color tint, double targetLightness) {
    final hsl = HSLColor.fromColor(tint);
    return hsl
        .withSaturation(hsl.saturation.clamp(0.42, 0.85))
        .withLightness(targetLightness.clamp(0.18, 0.68))
        .toColor();
  }

  static (Color, Color, Color) colors(double progress, Color tint) {
    final p = progress.clamp(0.0, 1.0);
    var i = 0;
    while (i < _hours.length - 2 && p > _hours[i + 1].$1) {
      i++;
    }
    final a = _hours[i];
    final b = _hours[i + 1];
    final t = ((p - a.$1) / (b.$1 - a.$1)).clamp(0.0, 1.0);
    final richTop = _harmonize(tint, 0.24);
    final richMid = _harmonize(tint, 0.42);
    final richBot = _harmonize(tint, 0.56);
    return (
      _mix(_mix(a.$2, b.$2, t), richTop, 0.34),
      _mix(_mix(a.$3, b.$3, t), richMid, 0.42),
      _mix(_mix(a.$4, b.$4, t), richBot, 0.3),
    );
  }

  /// Color oscuro profundo para controles y tipografía.
  static Color shade(double progress, Color tint) =>
      _mix(colors(progress, tint).$1, const Color(0xFF04050C), 0.78);

  static double _night(double p) =>
      math.max(_ease(0.64, 0.82, p), 1 - _ease(0, 0.14, p));

  static double _sunset(double p) =>
      _ease(0.50, 0.68, p) * (1 - _ease(0.74, 0.88, p));

  /// Squircle premium de bordes continuos suaves: deja la portada íntegra y protagonista.
  static Path shape(Rect rect, {required double puff, double radius = 0}) {
    final targetRadius = math.min(rect.width, rect.height) * 0.18;
    final r = radius + (targetRadius - radius) * puff.clamp(0.0, 1.0);
    return Path()..addRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(r)),
    );
  }

  // (x, y, radio, fase, esDestello)
  static final List<(double, double, double, double, bool)> _stars = () {
    final random = math.Random(42);
    return [
      for (var i = 0; i < 64; i++)
        (
          random.nextDouble(),
          random.nextDouble() * 0.62,
          0.65 + random.nextDouble() * 1.35,
          random.nextDouble() * math.pi * 2,
          i % 9 == 0,
        ),
    ];
  }();

  // Motas luminosas flotantes: (x, velocidad, fase, tamaño).
  static final List<(double, double, double, double)> _motes = () {
    final random = math.Random(77);
    return [
      for (var i = 0; i < 18; i++)
        (
          random.nextDouble(),
          0.018 + random.nextDouble() * 0.025,
          random.nextDouble() * math.pi * 2,
          1.4 + random.nextDouble() * 2.2,
        ),
    ];
  }();

  static void sky(
    Canvas canvas,
    Size size, {
    required double progress,
    required double time,
    required Color tint,
    double bass = 0,
  }) {
    final (top, middle, bottom) = colors(progress, tint);
    final all = Offset.zero & size;
    canvas.drawRect(
      all,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, middle, bottom, shade(progress, tint)],
          stops: const [0.0, 0.36, 0.68, 1.0],
        ).createShader(all),
    );

    // Orbes de luz atmosférica que respiran con la música.
    final orb1 = Offset(
      size.width * (0.22 + 0.08 * math.sin(time * 0.22)),
      size.height * (0.18 + 0.04 * math.cos(time * 0.19)),
    );
    final orb2 = Offset(
      size.width * (0.82 - 0.08 * math.cos(time * 0.17)),
      size.height * (0.34 + 0.05 * math.sin(time * 0.23)),
    );
    final orbColor1 = _mix(_harmonize(tint, 0.6), bottom, 0.45);
    final orbColor2 = _mix(
      const Color(0xFFFFA5C8),
      _harmonize(tint, 0.52),
      0.5,
    );
    _glowOrb(
      canvas,
      orb1,
      size.shortestSide * (0.72 + bass * 0.09),
      orbColor1.withValues(alpha: 0.34 + bass * 0.12),
    );
    _glowOrb(
      canvas,
      orb2,
      size.shortestSide * (0.64 + bass * 0.07),
      orbColor2.withValues(alpha: 0.24 + bass * 0.1),
    );

    // Aurora boreal sutil al atardecer y de noche.
    final night = _night(progress);
    final sunset = _sunset(progress);
    final auroraStrength = math.max(night * 0.85, sunset * 0.45);
    if (auroraStrength > 0.04) {
      _aurora(canvas, size, time, tint, auroraStrength, bass);
    }

    // Estrellas + destellos en cruz + estrella fugaz ocasional.
    if (night > 0.02) {
      final starPaint = Paint();
      for (final (x, y, r, phase, sparkle) in _stars) {
        final twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(time * 1.6 + phase));
        final alpha = night * twinkle * 0.92;
        final pos = Offset(x * size.width, y * size.height);
        canvas.drawCircle(
          pos,
          r,
          starPaint..color = Colors.white.withValues(alpha: alpha),
        );
        if (sparkle && twinkle > 0.72) {
          final flare = r * 3.8 * (twinkle - 0.4);
          final fp = Paint()
            ..color = Colors.white.withValues(alpha: alpha * 0.75)
            ..strokeWidth = 0.9
            ..strokeCap = StrokeCap.round;
          canvas
            ..drawLine(pos - Offset(flare, 0), pos + Offset(flare, 0), fp)
            ..drawLine(pos - Offset(0, flare), pos + Offset(0, flare), fp);
        }
      }
      // Estrella fugaz elegante.
      final period = 9.5;
      final phase = time % period;
      if (phase < 0.95 && time > 1.2) {
        final turn = (time / period).floor();
        final p = phase / 0.95;
        final from = Offset(
          size.width * (0.08 + 0.18 * (turn % 4)),
          size.height * (0.07 + 0.05 * (turn % 3)),
        );
        final delta = Offset(size.width * 0.42, size.height * 0.12);
        final head = from + delta * p;
        final tail = head - delta * 0.28;
        final alpha = night * math.sin(p * math.pi);
        canvas.drawLine(
          tail,
          head,
          Paint()
            ..strokeWidth = 1.8
            ..strokeCap = StrokeCap.round
            ..shader = LinearGradient(
              colors: [
                Colors.white.withValues(alpha: 0),
                const Color(0xFFE7EEFF).withValues(alpha: alpha * 0.95),
              ],
            ).createShader(Rect.fromPoints(tail, head)),
        );
        _glowOrb(
          canvas,
          head,
          7,
          Colors.white.withValues(alpha: alpha * 0.8),
        );
      }
    }

    // Velos de nubes altas difusas (sin bordes duros de círculos).
    final veilColor = _mix(Colors.white, bottom, 0.35);
    _softCloudBand(
      canvas,
      size,
      yCenter: size.height * 0.16,
      spread: size.height * 0.12,
      time: time * 0.015,
      color: veilColor.withValues(alpha: 0.10 + sunset * 0.08),
    );
    _softCloudBand(
      canvas,
      size,
      yCenter: size.height * 0.35,
      spread: size.height * 0.15,
      time: -time * 0.011 + 1.7,
      color: veilColor.withValues(alpha: 0.08 + sunset * 0.06),
    );

    // Motas de luz flotando hacia arriba (polvo de estrellas / luciérnagas).
    final moteBase = _mix(
      const Color(0xFFFFE6AE),
      const Color(0xFFD6E4FF),
      night,
    );
    final motePaint = Paint();
    for (final (x, speed, phase, r) in _motes) {
      final cycle = (time * speed + phase) % 1.0;
      final mx = (x + 0.04 * math.sin(time * 0.7 + phase * 3)) * size.width;
      final my = size.height * (0.76 - cycle * 0.72);
      final alpha = math.sin(cycle * math.pi) * (0.35 + bass * 0.35);
      if (alpha <= 0.02) continue;
      canvas.drawCircle(
        Offset(mx, my),
        r * (1 + bass * 0.3),
        motePaint..color = moteBase.withValues(alpha: alpha),
      );
    }
  }

  static void _glowOrb(Canvas canvas, Offset center, double radius, Color color) {
    if (radius <= 1) return;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
          stops: const [0.0, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  static void _aurora(
    Canvas canvas,
    Size size,
    double time,
    Color tint,
    double strength,
    double bass,
  ) {
    final c1 = _mix(const Color(0xFF42F5C5), _harmonize(tint, 0.62), 0.4);
    final c2 = _mix(const Color(0xFFB388FF), _harmonize(tint, 0.56), 0.35);
    for (var band = 0; band < 2; band++) {
      final path = Path();
      final baseY = size.height * (band == 0 ? 0.16 : 0.25);
      final amp = size.height * (0.04 + bass * 0.018);
      path.moveTo(-20, baseY);
      const steps = 16;
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = -20 + (size.width + 40) * t;
        final y =
            baseY +
            math.sin(t * math.pi * 2.2 + time * (0.45 + band * 0.15) + band * 2.1) *
                amp;
        path.lineTo(x, y);
      }
      final rect = Rect.fromLTWH(0, baseY - amp * 2.5, size.width, amp * 5);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = size.height * (0.075 + bass * 0.02)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 26)
          ..shader = LinearGradient(
            colors: [
              (band == 0 ? c1 : c2).withValues(alpha: 0),
              (band == 0 ? c1 : c2).withValues(alpha: 0.22 * strength),
              (band == 0 ? c2 : c1).withValues(alpha: 0.18 * strength),
              (band == 0 ? c2 : c1).withValues(alpha: 0),
            ],
            stops: const [0.0, 0.32, 0.68, 1.0],
          ).createShader(rect),
      );
    }
  }

  static void _softCloudBand(
    Canvas canvas,
    Size size, {
    required double yCenter,
    required double spread,
    required double time,
    required Color color,
  }) {
    for (var i = 0; i < 4; i++) {
      final frac = ((i * 0.31 + time) % 1.4) - 0.2;
      final cx = frac * size.width;
      final cy = yCenter + math.sin(i * 2.4 + time * 4) * spread * 0.32;
      final rx = size.width * (0.36 + (i % 2) * 0.14);
      final ry = spread * (0.65 + (i % 3) * 0.18);
      canvas
        ..save()
        ..translate(cx, cy)
        ..scale(1.0, ry / rx)
        ..translate(-cx, -cy)
        ..drawCircle(
          Offset(cx, cy),
          rx,
          Paint()
            ..shader = RadialGradient(
              colors: [color, color.withValues(alpha: 0)],
            ).createShader(
              Rect.fromCircle(center: Offset(cx, cy), radius: rx),
            ),
        )
        ..restore();
    }
  }

  static const _rise = math.pi - 0.34;
  static const _set = 2 * math.pi + 0.34;

  static double _orbitRadius(Rect art) => art.shortestSide * 0.505;

  /// Arco celestial fino y luminoso que indica el progreso de la canción.
  static void orbit(Canvas canvas, Rect art, double progress, double alpha) {
    final radius = _orbitRadius(art);
    final box = Rect.fromCircle(center: art.center, radius: radius);
    final p = progress.clamp(0.0, 1.0);
    final now = _rise + (_set - _rise) * p;
    final night = _night(p);

    // Pista de fondo continua, delicada y minimalista.
    canvas.drawArc(
      box,
      _rise,
      _set - _rise,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.2 * alpha),
    );

    if (p > 0.004) {
      final startColor = _mix(const Color(0xFFFFD884), const Color(0xFF9EB6FF), night);
      final endColor = _mix(const Color(0xFFFFF4D6), const Color(0xFFE7EEFF), night);
      // Resplandor difuso bajo el arco.
      canvas.drawArc(
        box,
        _rise,
        now - _rise,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7.0
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
          ..color = startColor.withValues(alpha: 0.38 * alpha),
      );
      // Trazo principal limpio con degradado.
      canvas.drawArc(
        box,
        _rise,
        now - _rise,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(
            colors: [
              startColor.withValues(alpha: 0.9 * alpha),
              endColor.withValues(alpha: 0.98 * alpha),
            ],
          ).createShader(box),
      );
    }
  }

  /// Aura cromática, sombra 3D profunda y doble borde de cristal líquido.
  static void rim(
    Canvas canvas,
    Rect cover, {
    required double progress,
    required double bass,
    required Color tint,
    required double puff,
  }) {
    if (puff < 0.02) return;
    final radius = cover.shortestSide / 2;
    final rrect = RRect.fromRectAndRadius(
      cover,
      Radius.circular(cover.shortestSide * 0.18),
    );
    final night = _night(progress);
    final auraColor = _mix(_harmonize(tint, 0.56), const Color(0xFFDDE7FF), night * 0.25);

    // Aura ambiental que respira con los bajos.
    final haloRadius = radius * (1.36 + bass * 0.16);
    _glowOrb(
      canvas,
      cover.center,
      haloRadius,
      auraColor.withValues(alpha: (0.42 + bass * 0.22) * puff),
    );

    // Sombra suave flotante.
    canvas.drawRRect(
      rrect.shift(Offset(0, 14 * puff)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.42 * puff)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 24),
    );

    // Borde exterior de cristal líquido con reflejo diagonal.
    final edge = cover.inflate(1.5);
    final edgeRect = RRect.fromRectAndRadius(
      edge,
      Radius.circular(cover.shortestSide * 0.18 + 1.5),
    );
    canvas.drawRRect(
      edgeRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 + bass * 0.6
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.78 * puff),
            auraColor.withValues(alpha: 0.28 * puff),
            Colors.white.withValues(alpha: 0.34 * puff),
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(edge),
    );
  }

  /// Sol radiante de día/atardecer o luna creciente nacarada de noche.
  static void sun(
    Canvas canvas,
    Rect art, {
    required double progress,
    required double time,
    required double bass,
  }) {
    final p = progress.clamp(0.0, 1.0);
    final angle = _rise + (_set - _rise) * p;
    final at = art.center + Offset(math.cos(angle), math.sin(angle)) * _orbitRadius(art);
    final moon = _ease(0.64, 0.78, p);
    final sunset = _sunset(p);
    final r = (art.shortestSide * 0.036).clamp(4.0, 14.0) * (1 + bass * 0.14);

    final glowColor = _mix(
      _mix(const Color(0xFFFFE082), const Color(0xFFFF8F5C), sunset),
      const Color(0xFFB8C8FF),
      moon,
    );

    // Corona atmosférica amplia.
    _glowOrb(canvas, at, r * (3.6 + bass * 0.7), glowColor.withValues(alpha: 0.52));
    _glowOrb(canvas, at, r * 1.9, Colors.white.withValues(alpha: 0.58));

    // Destello cinematográfico en cruz (minimalista, sin rayos clipart).
    if (moon < 0.95) {
      final flare = r * (2.6 + bass * 0.8) * (1 - moon * 0.6);
      final fp = Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: (0.75 + bass * 0.2) * (1 - moon));
      canvas
        ..drawLine(at - Offset(flare, 0), at + Offset(flare, 0), fp)
        ..drawLine(at - Offset(0, flare * 0.75), at + Offset(0, flare * 0.75), fp);
    }

    // Sol incandescente que se desvanece suavemente al llegar la noche.
    if (moon < 0.99) {
      final sunAlpha = 1.0 - moon;
      final core = _mix(const Color(0xFFFFF8E1), const Color(0xFFFFB27D), sunset);
      canvas.drawCircle(
        at,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: sunAlpha),
              core.withValues(alpha: sunAlpha),
              glowColor.withValues(alpha: 0.9 * sunAlpha),
            ],
            stops: const [0.0, 0.58, 1.0],
          ).createShader(Rect.fromCircle(center: at, radius: r)),
      );
    }
    // Luna creciente real en saveLayer que aparece suavemente al anochecer.
    if (moon > 0.01) {
      final bounds = Rect.fromCircle(center: at, radius: r * 1.3);
      canvas
        ..saveLayer(bounds, Paint())
        ..drawCircle(
          at,
          r * 1.05,
          Paint()..color = const Color(0xFFF3F6FF).withValues(alpha: moon),
        )
        ..drawCircle(
          at + Offset(r * 0.42, -r * 0.26),
          r * 0.86,
          Paint()..blendMode = BlendMode.clear,
        )
        ..restore();
      // Pequeña chispa junto a la luna.
      final spark = at + Offset(r * 0.78, -r * 0.62);
      final sr = r * 0.24 * (0.7 + 0.3 * math.sin(time * 2.8));
      canvas.drawCircle(spark, sr, Paint()..color = Colors.white.withValues(alpha: moon));
    }
  }

  /// Capas de bruma/nubes aterciopeladas (radial gradients suaves, cero círculos duros).
  static void bank(
    Canvas canvas,
    Size size,
    Rect art, {
    required double progress,
    required double time,
    required double bass,
    required Color tint,
  }) {
    final (_, middle, bottom) = colors(progress, tint);
    final night = _night(progress);
    final mistColor = _mix(
      _mix(Colors.white, bottom, 0.42),
      _mix(middle, const Color(0xFF9FB4F5), 0.35),
      night * 0.7,
    );
    final lift = bass * 8.0;
    final yBase = art.bottom + 8 - lift;
    final count = 5;
    for (var i = 0; i < count; i++) {
      final drift = math.sin(time * 0.28 + i * 1.7) * size.width * 0.06;
      final cx = size.width * (i / (count - 1)) + drift;
      final cy = yBase + (i.isEven ? 6 : -10) - math.cos(time * 0.4 + i) * 4;
      final r = art.shortestSide * (0.44 + (i % 2) * 0.14 + bass * 0.035);
      _glowOrb(
        canvas,
        Offset(cx, cy),
        r,
        mistColor.withValues(alpha: 0.20 + (i.isEven ? 0.08 : 0.0)),
      );
    }
  }

  /// Transición oscura aterciopelada debajo de la portada para lectura perfecta.
  static void ground(
    Canvas canvas,
    Size size,
    Rect art,
    double progress,
    Color tint,
  ) {
    final all = Offset.zero & size;
    final dark = shade(progress, tint);
    double at(double y) => (y / size.height).clamp(0.18, 0.98).toDouble();
    final start = at(art.bottom - 18);
    canvas.drawRect(
      all,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: 0.24),
            dark.withValues(alpha: 0.0),
            dark.withValues(alpha: 0.0),
            dark.withValues(alpha: 0.68),
            dark.withValues(alpha: 0.94),
          ],
          stops: [
            0.0,
            math.min(0.18, start),
            start,
            math.max(start + 0.04, at(art.bottom + 54)),
            1.0,
          ],
        ).createShader(all),
    );
  }
}
