import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';
import 'ghost_bar_pet.dart';

/// Galería en Ajustes con una vista previa animada de cada estilo de
/// reproductor. Tocar una tarjeta lo activa.
class GhostPlayerStyleGallery extends ConsumerStatefulWidget {
  const GhostPlayerStyleGallery({super.key});

  @override
  ConsumerState<GhostPlayerStyleGallery> createState() =>
      _GhostPlayerStyleGalleryState();
}

class _StyleInfo {
  const _StyleInfo(this.style, this.name, this.description);
  final PlayerStyle style;
  final String name;
  final String description;
}

const _styles = <_StyleInfo>[
  _StyleInfo(PlayerStyle.ghostMusic, 'GhostMusic', 'Portada grande y fondo difuminado'),
  _StyleInfo(PlayerStyle.appleMusic, 'liquid-music', 'Vidrio con el color de la portada'),
  _StyleInfo(PlayerStyle.classicVinyl, 'Vinilo', 'Disco con la portada completa que cambia al pasar de canción'),
  _StyleInfo(PlayerStyle.prisma, 'Ghost', 'Vidrio esmerilado; la portada sube y aparece la letra'),
  _StyleInfo(PlayerStyle.lienzo, 'Ghost 2', 'Portada o video de borde a borde y letra karaoke'),
  _StyleInfo(PlayerStyle.aether, 'Constelación', 'Negro elegante, dial de reloj y letras de estrellas'),
  _StyleInfo(PlayerStyle.nube, 'Nube', 'Portada redonda con anillo de onda y letra que crece al cantarse'),
];

class _GhostPlayerStyleGalleryState
    extends ConsumerState<GhostPlayerStyleGallery>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<double> _time = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      _time.value = elapsed.inMicroseconds / 1e6;
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.playerStyle ?? defaultPlayerStyle,
      ),
    );
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
          child: Row(
            children: [
              Container(width: 3, height: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                'Estilo del reproductor',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            'Los dibujitos de abajo son para que alguien baile en la barra de '
            'ese reproductor.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth > 900
                ? 6
                : constraints.maxWidth > 560
                ? 3
                : 2;
            const gap = 12.0;
            final width =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final info in _styles)
                  SizedBox(
                    width: width,
                    child: _StyleCard(
                      info: info,
                      selected: current == info.style,
                      time: _time,
                      primary: scheme.primary,
                      secondary: scheme.tertiary,
                      onTap: () => ref
                          .read(settingsControllerProvider.notifier)
                          .setPlayerStyle(info.style),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({
    required this.info,
    required this.selected,
    required this.time,
    required this.primary,
    required this.secondary,
    required this.onTap,
  });

  final _StyleInfo info;
  final bool selected;
  final ValueNotifier<double> time;
  final Color primary;
  final Color secondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 2.5 : 1,
          ),
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.3),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 0.62,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _PreviewPainter(
                          style: info.style,
                          time: time,
                          primary: primary,
                          secondary: secondary,
                        ),
                      ),
                    ),
                    if (selected)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: CircleAvatar(
                          radius: 11,
                          backgroundColor: scheme.primary,
                          child: Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              info.name,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            Text(
              info.description,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(
                fontSize: 11,
                color: scheme.onSurface.withValues(alpha: 0.65),
              ),
            ),
            GhostBarPetPicker(style: info.style),
          ],
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter({
    required this.style,
    required this.time,
    required this.primary,
    required this.secondary,
  }) : super(repaint: time);

  final PlayerStyle style;
  final ValueNotifier<double> time;
  final Color primary;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final w = size.width;
    final h = size.height;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF0B0B12),
    );
    final art = Rect.fromCenter(
      center: Offset(w / 2, h * 0.36),
      width: w * 0.66,
      height: w * 0.66,
    );
    switch (style) {
      case PlayerStyle.ghostMusic:
        canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [primary.withValues(alpha: 0.55), const Color(0xFF0B0B12)],
            ).createShader(Offset.zero & size),
        );
        _artwork(canvas, art, primary, secondary, t);
      case PlayerStyle.appleMusic:
        canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..shader = RadialGradient(
              center: Alignment(0.6 * math.sin(t * 0.4), -0.4),
              radius: 1.2,
              colors: [secondary.withValues(alpha: 0.6), const Color(0xFF14141C)],
            ).createShader(Offset.zero & size),
        );
        _artwork(canvas, art.inflate(4), primary, secondary, t);
        final glass = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.06, h * 0.64, w * 0.88, h * 0.3),
          const Radius.circular(12),
        );
        canvas.drawRRect(
          glass,
          Paint()..color = Colors.white.withValues(alpha: 0.12),
        );
      case PlayerStyle.classicVinyl:
        final c = Offset(w / 2, h * 0.36);
        final r = w * 0.38;
        final angle = t * 1.6;
        canvas.save();
        canvas.translate(c.dx, c.dy);
        canvas.rotate(angle);
        canvas.drawCircle(
          Offset.zero,
          r,
          Paint()
            ..shader = SweepGradient(
              colors: [primary, secondary, primary],
            ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
        );
        for (var i = 1; i < 9; i++) {
          canvas.drawCircle(
            Offset.zero,
            r * (0.2 + i * 0.09),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.6
              ..color = Colors.black.withValues(alpha: 0.28),
          );
        }
        canvas.restore();
        canvas.drawCircle(c, r * 0.06, Paint()..color = const Color(0xFF0B0B12));
        canvas.drawLine(
          Offset(w * 0.86, h * 0.08),
          Offset(w * 0.66, h * 0.3),
          Paint()
            ..color = Colors.white60
            ..strokeWidth = 2,
        );
      case PlayerStyle.prisma:
        canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                primary.withValues(alpha: 0.7),
                secondary.withValues(alpha: 0.45),
                const Color(0xFF0B0B12),
              ],
            ).createShader(Offset.zero & size),
        );
        // La portada sube y se achica para dejar ver la letra (en bucle).
        final phase = (math.sin(t * 0.9) + 1) / 2;
        final big = art;
        final small = Rect.fromLTWH(w * 0.08, h * 0.06, w * 0.2, w * 0.2);
        final cur = Rect.lerp(big, small, phase)!;
        _artwork(canvas, cur, primary, secondary, t);
        for (var i = 0; i < 4; i++) {
          final y = h * (0.3 + i * 0.075);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(w * 0.1, y, w * (i == 1 ? 0.72 : 0.56), 5),
              const Radius.circular(3),
            ),
            Paint()
              ..color = Colors.white.withValues(
                alpha: (i == 1 ? 0.95 : 0.35) * phase,
              ),
          );
        }
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.05, h * 0.66, w * 0.9, h * 0.3),
            const Radius.circular(14),
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.10),
        );
      case PlayerStyle.lienzo:
        final top = Rect.fromLTWH(0, 0, w, h * 0.62);
        canvas.drawRect(
          top,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment(math.sin(t * 0.5), -1),
              end: Alignment.bottomRight,
              colors: [primary, secondary],
            ).createShader(top),
        );
        canvas.drawRect(
          top,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Color(0xFF0B0B12)],
              stops: [0.55, 1],
            ).createShader(top),
        );
        final fill = (t * 0.35) % 1.0;
        final lineRect = Rect.fromLTWH(w * 0.1, h * 0.5, w * 0.7, 6);
        canvas.drawRRect(
          RRect.fromRectAndRadius(lineRect, const Radius.circular(3)),
          Paint()..color = Colors.white24,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(lineRect.left, lineRect.top, lineRect.width * fill, 6),
            const Radius.circular(3),
          ),
          Paint()..color = Colors.white,
        );
      case PlayerStyle.aether:
        _aetherPreview(canvas, size, art, t);
        return;
      case PlayerStyle.nube:
        _nubePreview(canvas, size, art, primary, secondary, t);
    }
    _controls(canvas, size, t);
  }

  /// Nube: fondo difuminado, portada redonda y anillo de onda que avanza.
  void _nubePreview(
    Canvas canvas,
    Size size,
    Rect art,
    Color primary,
    Color secondary,
    double t,
  ) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.35),
          radius: 1.1,
          colors: [
            primary.withValues(alpha: 0.65),
            secondary.withValues(alpha: 0.35),
            const Color(0xFF0B0B12),
          ],
        ).createShader(Offset.zero & size),
    );
    final center = art.center;
    final radius = art.width / 2;
    final inner = Rect.fromCircle(center: center, radius: radius * 0.8);
    canvas.save();
    canvas.clipPath(Path()..addOval(inner));
    _artwork(canvas, inner, primary, secondary, t);
    canvas.restore();
    Path wave(double sweep) {
      final path = Path();
      const n = 90;
      final count = math.max(2, (n * sweep).ceil());
      for (var i = 0; i <= count; i += 1) {
        final a = -math.pi / 2 + 2 * math.pi * sweep * i / count;
        final wob = (0.55 * math.sin(3 * a + t * 1.6) +
                0.3 * math.sin(5 * a - t * 2.2)) /
            0.85;
        final r = radius * 0.93 + radius * 0.035 * wob;
        final p = center + Offset(math.cos(a), math.sin(a)) * r;
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      return path;
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(wave(1), stroke..color = Colors.white24);
    canvas.drawPath(
      wave(((t * 0.12) % 1.0).clamp(0.02, 1.0).toDouble()),
      stroke..color = Colors.white,
    );
  }

  void _aetherPreview(Canvas canvas, Size size, Rect art, double t) {
    final w = size.width;
    final h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    // Portada en semitono.
    final cells = 14;
    final step = art.width / cells;
    final dot = Paint()..color = Colors.white;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(art, const Radius.circular(8)));
    for (var y = 0; y < cells; y += 1) {
      for (var x = 0; x < cells; x += 1) {
        final dx = (x - cells / 2) / cells;
        final dy = (y - cells / 2) / cells;
        final l = (0.5 + 0.5 * math.sin(t * 1.2 + dx * 6 + dy * 4)) *
            (1 - (dx * dx + dy * dy) * 1.6);
        final r = math.sqrt(l.clamp(0.0, 1.0)) * step * 0.6;
        if (r > 0.3) {
          canvas.drawCircle(
            Offset(art.left + (x + 0.5) * step, art.top + (y + 0.5) * step),
            r,
            dot,
          );
        }
      }
    }
    canvas.restore();
    final line = Paint()..color = Colors.white.withValues(alpha: 0.9);
    canvas.drawRect(Rect.fromCenter(center: Offset(w / 2, h * 0.73), width: w * 0.42, height: 3), line);
    canvas.drawRect(
      Rect.fromCenter(center: Offset(w / 2, h * 0.78), width: w * 0.26, height: 2),
      Paint()..color = Colors.white38,
    );
    // Dial.
    final pivot = Offset(w / 2, h * 0.99);
    final r = w * 0.3;
    final progress = (t * 0.08) % 1.0;
    for (var i = 0; i <= 24; i += 1) {
      final a = math.pi * (1 - i / 24);
      final d = Offset(math.cos(a), -math.sin(a));
      canvas.drawLine(
        pivot + d * (r - (i % 4 == 0 ? 7 : 3)),
        pivot + d * r,
        Paint()
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: i / 24 <= progress ? 0.9 : 0.3),
      );
    }
    final a = math.pi * (1 - progress);
    final d = Offset(math.cos(a), -math.sin(a));
    canvas.drawLine(
      pivot + d * r * 0.7,
      pivot + d * (r + 4),
      Paint()
        ..strokeWidth = 1.5
        ..color = const Color(0xFFFF3B30),
    );
  }

  void _artwork(
    Canvas canvas,
    Rect rect,
    Color primary,
    Color secondary,
    double t, {
    bool round = false,
  }) {
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [primary, secondary],
      ).createShader(rect);
    final shadow = Paint()
      ..color = Colors.black54
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    if (round) {
      final scale = 1 + 0.03 * math.sin(t * 4);
      final r = rect.width / 2 * scale;
      canvas.drawCircle(rect.center, r, shadow);
      canvas.drawCircle(rect.center, r, paint);
    } else {
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(8));
      canvas.drawRRect(rr.shift(const Offset(0, 4)), shadow);
      canvas.drawRRect(rr, paint);
    }
    final note = TextPainter(
      text: const TextSpan(
        text: '♪',
        style: TextStyle(color: Colors.white70, fontSize: 22),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    note.paint(canvas, rect.center - Offset(note.width / 2, note.height / 2));
  }

  void _controls(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    final text = Paint()..color = Colors.white.withValues(alpha: 0.85);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.12, h * 0.7, w * 0.5, 5),
        const Radius.circular(3),
      ),
      text,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.12, h * 0.745, w * 0.32, 4),
        const Radius.circular(2),
      ),
      Paint()..color = Colors.white38,
    );
    final progress = (t * 0.08) % 1.0;
    final barY = h * 0.8;
    canvas.drawLine(
      Offset(w * 0.12, barY),
      Offset(w * 0.88, barY),
      Paint()
        ..color = Colors.white24
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      Offset(w * 0.12, barY),
      Offset(w * (0.12 + 0.76 * progress), barY),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2,
    );
    final cy = h * 0.89;
    canvas.drawCircle(Offset(w / 2, cy), w * 0.07, Paint()..color = Colors.white);
    for (final dx in [-0.25, 0.25]) {
      canvas.drawCircle(
        Offset(w * (0.5 + dx), cy),
        w * 0.035,
        Paint()..color = Colors.white70,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PreviewPainter old) =>
      old.style != style || old.primary != primary || old.secondary != secondary;
}

// --------------------------------------------- Cambiar de reproductor ----

/// Se abre al mantener presionado el reproductor: deslizás entre los
/// reproductores de la app (con su vista previa animada) y tocás el que
/// querés ver.
Future<void> openGhostPlayerSwitcher(BuildContext context) {
  unawaited(HapticFeedback.mediumImpact());
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (_) => const _GhostPlayerSwitcherSheet(),
  );
}

class _GhostPlayerSwitcherSheet extends ConsumerStatefulWidget {
  const _GhostPlayerSwitcherSheet();

  @override
  ConsumerState<_GhostPlayerSwitcherSheet> createState() =>
      _GhostPlayerSwitcherSheetState();
}

class _GhostPlayerSwitcherSheetState
    extends ConsumerState<_GhostPlayerSwitcherSheet>
    with SingleTickerProviderStateMixin {
  static const _cardWidth = 138.0;
  static const _gap = 12.0;

  late final Ticker _ticker;
  final ValueNotifier<double> _time = ValueNotifier<double>(0);
  late final ScrollController _scroll;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      _time.value = elapsed.inMicroseconds / 1e6;
    })..start();
    final current =
        ref.read(settingsControllerProvider).value?.playerStyle ??
        defaultPlayerStyle;
    final index = math.max(0, _styles.indexWhere((s) => s.style == current));
    _scroll = ScrollController(
      initialScrollOffset: math.max(0, index * (_cardWidth + _gap) - 60),
    );
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _pick(PlayerStyle style) async {
    if (_closing) return;
    _closing = true;
    unawaited(HapticFeedback.selectionClick());
    await ref.read(settingsControllerProvider.notifier).setPlayerStyle(style);
    await Future<void>.delayed(const Duration(milliseconds: 260));
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.playerStyle ?? defaultPlayerStyle,
      ),
    );
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        padding: const EdgeInsets.fromLTRB(0, 10, 0, 16),
        decoration: BoxDecoration(
          color: const Color(0xF0121218),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Elegí tu reproductor',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Mantené presionado el reproductor cuando querás cambiarlo',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: _cardWidth / 0.62 + 64,
              child: ListView.separated(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                itemCount: _styles.length,
                separatorBuilder: (_, _) => const SizedBox(width: _gap),
                itemBuilder: (context, index) {
                  final info = _styles[index];
                  return TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: Duration(milliseconds: 380 + index * 70),
                    curve: const Cubic(0.2, 0, 0, 1),
                    builder: (context, t, child) => Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: Offset(0, (1 - t) * 36),
                        child: child,
                      ),
                    ),
                    child: SizedBox(
                      width: _cardWidth,
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: scheme.copyWith(
                            surface: const Color(0xFF121218),
                            onSurface: Colors.white,
                            outlineVariant: Colors.white24,
                            surfaceContainerHighest: const Color(0xFF26262E),
                          ),
                        ),
                        child: _StyleCard(
                          info: info,
                          selected: current == info.style,
                          time: _time,
                          primary: scheme.primary,
                          secondary: scheme.tertiary,
                          onTap: () => unawaited(_pick(info.style)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
