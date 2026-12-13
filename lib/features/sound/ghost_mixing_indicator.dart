// "Mezclando": se ve en el reproductor mientras una canción se mezcla con la
// siguiente (Automix / Modo DJ / crossfade), como en Apple Music.
//  - GhostMixingLabel: el texto entre los tiempos de la barra.
//  - GhostMixingBadge: una pastilla con dos discos que se juntan y una
//    barrita del avance de la mezcla.
// Código propio de GhostMusic.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ghost_dj.dart';

/// Texto "Mezclando" que aparece y desaparece solo.
class GhostMixingLabel extends StatelessWidget {
  const GhostMixingLabel({this.style, this.idle, super.key});

  final TextStyle? style;

  /// Lo que se ve cuando no se está mezclando (la calidad de la canción).
  final Widget? idle;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double?>(
      valueListenable: GhostDjMode.mixing,
      builder: (context, progress, _) {
        final on = progress != null;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 320),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.35),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: on
              ? _Shimmer(
                  key: const ValueKey('ghost-mixing-on'),
                  child: Text(
                    'Mezclando',
                    maxLines: 1,
                    style: style,
                  ),
                )
              : KeyedSubtree(
                  key: const ValueKey('ghost-mixing-off'),
                  child: idle ?? const SizedBox.shrink(),
                ),
        );
      },
    );
  }
}

/// Brillo que recorre el texto mientras se mezcla.
class _Shimmer extends StatefulWidget {
  const _Shimmer({required this.child, super.key});

  final Widget child;

  @override
  State<_Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<_Shimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final x = _c.value * 3 - 1;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment(x - 1, 0),
            end: Alignment(x + 1, 0),
            colors: const [
              Color(0x00FFFFFF),
              Color(0xCCFFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: const [0.3, 0.5, 0.7],
          ).createShader(rect),
          child: child,
        );
      },
    );
  }
}

/// Pastilla "Mezclando" con dos discos que se acercan según avanza la
/// mezcla. Solo se ve durante la mezcla.
class GhostMixingBadge extends StatelessWidget {
  const GhostMixingBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double?>(
      valueListenable: GhostDjMode.mixing,
      builder: (context, progress, _) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 380),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: animation, child: child),
          ),
          child: progress == null
              ? const SizedBox.shrink(key: ValueKey('ghost-mix-badge-off'))
              : _MixingPill(
                  key: const ValueKey('ghost-mix-badge-on'),
                  progress: progress,
                ),
        );
      },
    );
  }
}

class _MixingPill extends StatefulWidget {
  const _MixingPill({required this.progress, super.key});

  final double progress;

  @override
  State<_MixingPill> createState() => _MixingPillState();
}

class _MixingPillState extends State<_MixingPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Colors.black.withValues(alpha: 0.32),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 5, 12, 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 34,
              height: 18,
              child: AnimatedBuilder(
                animation: _spin,
                builder: (context, _) => CustomPaint(
                  painter: _DecksPainter(
                    progress: widget.progress,
                    spin: _spin.value,
                    accent: accent,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Mezclando',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 3),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: SizedBox(
                    width: 62,
                    height: 3,
                    child: Stack(
                      children: [
                        Container(color: Colors.white.withValues(alpha: 0.2)),
                        FractionallySizedBox(
                          widthFactor: widget.progress.clamp(0.0, 1.0),
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  const Color(0xFFFC466B),
                                  accent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Dos discos: el que se va (rosa) y el que entra (color de la app). Se
/// acercan y se cruzan según avanza la mezcla.
class _DecksPainter extends CustomPainter {
  _DecksPainter({
    required this.progress,
    required this.spin,
    required this.accent,
  });

  final double progress;
  final double spin;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.height / 2 - 1;
    final p = progress.clamp(0.0, 1.0);
    final gap = (size.width - 2 * r - 2) * (1 - p) * 0.9;
    final mid = size.width / 2;
    final left = Offset(mid - gap / 2 - r * 0.2, size.height / 2);
    final right = Offset(mid + gap / 2 + r * 0.2, size.height / 2);
    _disc(canvas, left, r, const Color(0xFFFC466B), 1 - p * 0.6, spin);
    _disc(canvas, right, r, accent, 0.4 + p * 0.6, -spin);
  }

  void _disc(
    Canvas canvas,
    Offset c,
    double r,
    Color color,
    double alpha,
    double turn,
  ) {
    final fill = Paint()..color = color.withValues(alpha: 0.28 * alpha);
    final ring = Paint()
      ..color = color.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawCircle(c, r, fill);
    canvas.drawCircle(c, r, ring);
    canvas.drawCircle(c, r * 0.22, Paint()..color = color.withValues(alpha: alpha));
    final a = turn * math.pi * 2;
    canvas.drawLine(
      c + Offset(math.cos(a), math.sin(a)) * r * 0.4,
      c + Offset(math.cos(a), math.sin(a)) * r * 0.85,
      ring,
    );
  }

  @override
  bool shouldRepaint(covariant _DecksPainter old) =>
      old.progress != progress || old.spin != spin || old.accent != accent;
}

/// Brillo que recorre la barra de la canción mientras se mezcla (como Apple
/// Music: la barra se ilumina entera y un destello la cruza). Va encima de
/// la barra y no toca los toques.
class GhostMixingBarGlow extends StatefulWidget {
  const GhostMixingBarGlow({required this.trackHeight, this.color, super.key});

  final double trackHeight;
  final Color? color;

  @override
  State<GhostMixingBarGlow> createState() => _GhostMixingBarGlowState();
}

class _GhostMixingBarGlowState extends State<GhostMixingBarGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  );

  @override
  void initState() {
    super.initState();
    GhostDjMode.mixing.addListener(_sync);
    _sync();
  }

  void _sync() {
    final on = GhostDjMode.mixing.value != null;
    if (on && !_sweep.isAnimating) {
      _sweep.repeat();
    } else if (!on && _sweep.isAnimating) {
      _sweep.stop();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    GhostDjMode.mixing.removeListener(_sync);
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = GhostDjMode.mixing.value != null;
    final color = widget.color ?? Colors.white;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        child: Center(
          child: SizedBox(
            height: widget.trackHeight,
            width: double.infinity,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(widget.trackHeight),
              child: AnimatedBuilder(
                animation: _sweep,
                builder: (context, _) {
                  final t = _sweep.value;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      // Barra llena y suave, con un destello que la cruza.
                      gradient: LinearGradient(
                        begin: Alignment(-1 + 4 * t - 1.2, 0),
                        end: Alignment(-1 + 4 * t + 0.2, 0),
                        colors: [
                          color.withValues(alpha: 0.45),
                          color.withValues(alpha: 1),
                          color.withValues(alpha: 0.45),
                        ],
                        stops: const [0, 0.5, 1],
                        tileMode: TileMode.clamp,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
