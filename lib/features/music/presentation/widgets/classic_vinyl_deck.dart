import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/animation/frame_rate_ticker_provider.dart';

import '../../../themes/ghost_bar_pet.dart';
import '../../../themes/ghost_themes.dart' show ghostCanvasShowing;
import 'source_image.dart';
import 'spotify_canvas_video.dart';

/// A responsive turntable surface used by the Classic Vinyl player style.
///
/// The record animation is paint-only and follows playback. It freezes at its
/// current angle while paused and becomes fully static when animations are
/// disabled, reduced motion is requested, the app is backgrounded, or its
/// [TickerMode] is disabled.
class ClassicVinylDeck extends StatefulWidget {
  const ClassicVinylDeck({
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.identity,
    required this.isPlaying,
    required this.animationEnabled,
    this.canvasUrl,
    this.videoStartOffset = Duration.zero,
    this.videoDurationHint = Duration.zero,
    required this.progress,
    this.trackTransitionsEnabled = true,
    this.expanded = false,
    this.portraitLayout = false,
    this.pet = GhostBarPet.none,
    super.key,
  });

  static const rotationDuration = Duration(milliseconds: 5400);

  final String? artworkSource;
  final String? artworkFallbackSource;
  final String identity;
  final bool isPlaying;
  final bool animationEnabled;
  final Uri? canvasUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final double progress;
  final bool trackTransitionsEnabled;
  final bool expanded;
  final bool portraitLayout;

  /// Quien cambia el disco. Sin nadie, el disco se cambia solo.
  final GhostBarPet pet;

  @override
  State<ClassicVinylDeck> createState() => _ClassicVinylDeckState();
}

class _ClassicVinylDeckState extends State<ClassicVinylDeck>
    with WidgetsBindingObserver {
  final _rotationVsync = FrameRateTickerProvider();
  late final AnimationController _rotationController;
  late final AnimationController _tonearmController;

  /// Cambio de disco: el brazo se levanta, el disco viejo sube y se va, el
  /// nuevo baja al plato y el brazo regresa.
  late final AnimationController _swapController;
  late final Animation<double> _armLift;
  _OutgoingRecord? _outgoing;
  static const _plainSwap = Duration(milliseconds: 1500);
  GhostVinylStageState? _stage;
  bool _petSwap = false;
  Rect _recordRect = Rect.zero;
  bool _reducedMotion = false;
  bool _tickerEnabled = true;
  bool _appIsActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    _appIsActive =
        lifecycleState == null || lifecycleState == AppLifecycleState.resumed;
    _rotationController = AnimationController(
      vsync: _rotationVsync,
      duration: ClassicVinylDeck.rotationDuration,
      debugLabel: 'classic-vinyl-record-rotation',
    );
    _tonearmController = AnimationController(
      vsync: _rotationVsync,
      value: _normalizedProgress(widget.progress),
      debugLabel: 'classic-vinyl-tonearm-progress',
    );
    _swapController = AnimationController(
      vsync: _rotationVsync,
      duration: _plainSwap,
      debugLabel: 'classic-vinyl-record-swap',
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          if (_petSwap) _stage?.finish();
          setState(() {
            _outgoing = null;
            _petSwap = false;
          });
        }
      });
    _armLift = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 16,
      ),
      TweenSequenceItem(tween: ConstantTween(1.0), weight: 64),
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 20,
      ),
    ]).animate(_swapController);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stage = GhostVinylStage.maybeOf(context);
    _reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _rotationVsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
    _rotationVsync.enabled = _tickerEnabled && _appIsActive;
    _synchronizeRotation();
    _synchronizeTonearm();
  }

  @override
  void didUpdateWidget(covariant ClassicVinylDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    final trackChanged = oldWidget.identity != widget.identity;
    if (trackChanged &&
        widget.trackTransitionsEnabled &&
        _canAnimate &&
        oldWidget.identity.isNotEmpty) {
      _outgoing = _OutgoingRecord(
        artworkSource: oldWidget.artworkSource,
        artworkFallbackSource: oldWidget.artworkFallbackSource,
        identity: oldWidget.identity,
        turns: _rotationController.value,
      );
      // Con personaje, él sale de la barra y hace el cambio. Si no se ve el
      // disco (hay un video encima), se cambia solo.
      final hadPet = _petSwap;
      _petSwap =
          widget.pet != GhostBarPet.none &&
          !ghostCanvasShowing.value &&
          !_recordRect.isEmpty &&
          (_stage?.begin(
                pet: widget.pet,
                time: _swapController,
                deck: context,
                record: () => _recordRect,
              ) ??
              false);
      if (hadPet && !_petSwap) _stage?.finish();
      _swapController
        ..duration = _petSwap ? GhostVinylSwap.duration : _plainSwap
        ..forward(from: 0);
    }
    _synchronizeRotation(restart: trackChanged);
    _synchronizeTonearm(trackChanged: trackChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appIsActive = state == AppLifecycleState.resumed;
    _rotationVsync.enabled = _tickerEnabled && _appIsActive;
    _synchronizeRotation();
    _synchronizeTonearm();
  }

  static double _normalizedProgress(double progress) {
    if (!progress.isFinite) {
      return 0;
    }
    return progress.clamp(0.0, 1.0).toDouble();
  }

  bool get _canAnimate =>
      widget.animationEnabled &&
      !_reducedMotion &&
      _tickerEnabled &&
      _appIsActive;

  void _synchronizeRotation({bool restart = false}) {
    if (!_canAnimate) {
      _rotationController.stop();
      if (_rotationController.value != 0) {
        _rotationController.value = 0;
      }
      return;
    }
    if (restart) {
      _rotationController
        ..stop()
        ..value = 0;
    }
    if (!widget.isPlaying) {
      _rotationController.stop();
      return;
    }
    if (!_rotationController.isAnimating) {
      _rotationController.repeat();
    }
  }

  void _synchronizeTonearm({bool trackChanged = false}) {
    final target = _normalizedProgress(widget.progress);
    final distance = (target - _tonearmController.value).abs();
    if (trackChanged || !_canAnimate) {
      _tonearmController
        ..stop()
        ..value = target;
      return;
    }
    // Player position events may arrive several times per second. Ignoring
    // sub-pixel changes prevents restarting the interpolation continuously,
    // while a seek still glides the physical arm to its new groove.
    if (distance < 0.0004) {
      return;
    }
    _tonearmController.animateTo(
      target,
      duration: distance > 0.018
          ? const Duration(milliseconds: 560)
          : const Duration(milliseconds: 820),
      curve: distance > 0.018 ? Curves.easeOutCubic : Curves.linear,
    );
  }

  @override
  void dispose() {
    if (_petSwap) _stage?.finish();
    WidgetsBinding.instance.removeObserver(this);
    _rotationController.dispose();
    _swapController.dispose();
    _rotationVsync.dispose();
    _tonearmController.dispose();
    super.dispose();
  }

  /// Disco completo: la carátula cubre todo el vinilo y encima van los
  /// surcos, el brillo y el agujero del centro.
  Widget _recordDisc({
    required String? source,
    required String? fallbackSource,
    required String identity,
    required double diameter,
    required bool dark,
    required ColorScheme colors,
    Uri? canvasUrl,
  }) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          colors: [colors.primaryContainer, const Color(0xFF0B0C0E)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: diameter * 0.16,
          color: colors.onPrimaryContainer.withValues(alpha: 0.7),
        ),
      ),
    );
    return SizedBox.square(
      dimension: diameter,
      child: ClipOval(
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF080A0B)),
            SourceImage(
              key: ValueKey('vinyl-art-$identity'),
              source: source,
              fallbackSource: fallbackSource,
              fit: BoxFit.cover,
              cacheWidth: 900,
              fallback: fallback,
            ),
            if (canvasUrl != null)
              SpotifyCanvasVideo(
                key: ValueKey('vinyl-canvas-$identity'),
                url: canvasUrl,
                isPlaying: widget.isPlaying,
                identity: identity,
                startOffset: widget.videoStartOffset,
                durationHint: widget.videoDurationHint,
              ),
            CustomPaint(
              painter: _VinylGrooveOverlayPainter(
                highlightColor: colors.onSurface,
                accent: colors.primary,
              ),
            ),
            Center(
              child: Container(
                width: diameter * 0.075,
                height: diameter * 0.075,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0B0C0E).withValues(alpha: 0.82),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                    width: 1,
                  ),
                ),
                alignment: Alignment.center,
                child: Container(
                  width: diameter * 0.024,
                  height: diameter * 0.024,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dark ? const Color(0xFFE8E8E8) : const Color(0xFF2A2A2A),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _withShadow(Widget child, double extent, bool dark, double lift) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: (dark ? 0.42 : 0.25) + 0.18 * lift),
            blurRadius: extent * (0.055 + 0.06 * lift),
            spreadRadius: extent * 0.007,
            offset: Offset(0, extent * (0.026 + 0.05 * lift)),
          ),
        ],
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final geometry = _VinylDeckGeometry.fromSize(
          constraints.biggest,
          expanded: widget.expanded,
          portraitLayout: widget.portraitLayout,
        );
        final extent = geometry.extent;
        final recordExtent = geometry.recordDiameter;
        _recordRect = geometry.recordRect;

        final current = RotationTransition(
          key: const ValueKey('classic-vinyl-record-rotation'),
          turns: _rotationController,
          child: _recordDisc(
            source: widget.artworkSource,
            fallbackSource: widget.artworkFallbackSource,
            identity: widget.identity,
            diameter: recordExtent,
            dark: dark,
            colors: colors,
            canvasUrl: widget.canvasUrl,
          ),
        );
        final outgoing = _outgoing;
        final outgoingDisc = outgoing == null
            ? null
            : Transform.rotate(
                angle: outgoing.turns * 2 * math.pi,
                child: _recordDisc(
                  source: outgoing.artworkSource,
                  fallbackSource: outgoing.artworkFallbackSource,
                  identity: outgoing.identity,
                  diameter: recordExtent,
                  dark: dark,
                  colors: colors,
                ),
              );

        final recordLayer = AnimatedBuilder(
          animation: _swapController,
          child: current,
          builder: (context, child) {
            final t = _swapController.value;
            final swapping = outgoing != null && _swapController.isAnimating;
            if (!swapping) {
              return _withShadow(child!, extent, dark, 0);
            }
            if (_petSwap) {
              // Los discos van con los mismos tiempos que el personaje.
              Widget held(Widget disc, Offset at, double lifted) =>
                  Transform.translate(
                    offset: at * recordExtent,
                    child: Transform.scale(
                      scale: 1 + 0.05 * lifted,
                      child: _withShadow(disc, extent, dark, lifted),
                    ),
                  );
              return Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (GhostVinylSwap.leave(t) < 1)
                    held(
                      outgoingDisc!,
                      GhostVinylSwap.oldDisc(t),
                      GhostVinylSwap.up(t),
                    )
                  else if (GhostVinylSwap.bring(t) > 0)
                    held(
                      child!,
                      GhostVinylSwap.newDisc(t),
                      (1 - GhostVinylSwap.drop(t)).clamp(0.0, 1.0).toDouble(),
                    ),
                ],
              );
            }
            // Disco viejo: se levanta (0.12-0.32) y sale hacia la izquierda.
            final up = Curves.easeOutCubic.transform(((t - 0.12) / 0.20).clamp(0.0, 1.0));
            final away = Curves.easeInCubic.transform(((t - 0.30) / 0.26).clamp(0.0, 1.0));
            // Disco nuevo: entra desde la derecha ya levantado (0.46-0.74) y
            // baja al plato (0.74-0.86).
            final arrive = Curves.easeOutCubic.transform(((t - 0.46) / 0.28).clamp(0.0, 1.0));
            final drop = Curves.easeOutBack.transform(((t - 0.74) / 0.12).clamp(0.0, 1.0));
            final children = <Widget>[];
            if (away < 1) {
              children.add(
                Opacity(
                  opacity: (1 - away * 0.9).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(
                      -recordExtent * 1.25 * away,
                      -recordExtent * 0.05 * up + recordExtent * 0.12 * away,
                    ),
                    child: Transform.scale(
                      scale: 1 + 0.07 * up,
                      child: _withShadow(outgoingDisc!, extent, dark, up),
                    ),
                  ),
                ),
              );
            }
            if (t >= 0.46) {
              final lifted = 1 - drop;
              children.add(
                Opacity(
                  opacity: (arrive * 1.6).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(
                      recordExtent * 1.2 * (1 - arrive),
                      -recordExtent * 0.05 * lifted,
                    ),
                    child: Transform.scale(
                      scale: 1 + 0.07 * lifted,
                      child: _withShadow(child!, extent, dark, lifted),
                    ),
                  ),
                ),
              );
            }
            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: children,
            );
          },
        );

        return RepaintBoundary(
          key: const ValueKey('classic-vinyl-deck'),
          child: SizedBox.expand(
            key: const ValueKey('classic-vinyl-deck-surface'),
            child: Stack(
              key: const ValueKey('classic-vinyl-deck-stack'),
              clipBehavior: Clip.none,
              children: [
                Positioned.fromRect(
                  rect: geometry.recordRect,
                  child: RepaintBoundary(
                    key: const ValueKey('classic-vinyl-record-layer'),
                    child: recordLayer,
                  ),
                ),
                Positioned.fill(
                  child: RepaintBoundary(
                    key: const ValueKey('classic-vinyl-tonearm-layer'),
                    child: IgnorePointer(
                      child: CustomPaint(
                        key: const ValueKey('classic-vinyl-tonearm'),
                        painter: ClassicVinylTonearmPainter(
                          progress: _tonearmController,
                          lift: _armLift,
                          expanded: widget.expanded,
                          portraitLayout: widget.portraitLayout,
                          dark: dark,
                          accent: colors.primary,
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

class _OutgoingRecord {
  const _OutgoingRecord({
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.identity,
    required this.turns,
  });

  final String? artworkSource;
  final String? artworkFallbackSource;
  final String identity;
  final double turns;
}

/// Surcos y brillo encima de la carátula para que se vea como vinilo
/// impreso (picture disc).
class _VinylGrooveOverlayPainter extends CustomPainter {
  const _VinylGrooveOverlayPainter({
    required this.highlightColor,
    required this.accent,
  });

  final Color highlightColor;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    // Viñeta suave hacia el borde para dar volumen.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.transparent,
            Colors.transparent,
            Colors.black.withValues(alpha: 0.38),
          ],
          stops: const [0, 0.72, 1],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    final groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, radius * 0.0035)
      ..color = Colors.black.withValues(alpha: 0.22);
    for (var index = 0; index < 30; index += 1) {
      final fraction = 0.2 + index * 0.0265;
      canvas.drawCircle(center, radius * fraction, groovePaint);
    }
    final bandPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, radius * 0.007)
      ..color = Colors.black.withValues(alpha: 0.30);
    for (final fraction in const [0.36, 0.59, 0.80]) {
      canvas.drawCircle(center, radius * fraction, bandPaint);
    }
    final sheen = Paint()
      ..shader = SweepGradient(
        colors: [
          Colors.transparent,
          Colors.white.withValues(alpha: 0.16),
          Colors.transparent,
          Colors.white.withValues(alpha: 0.08),
          Colors.transparent,
        ],
        stops: const [0, 0.14, 0.30, 0.62, 1],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, sheen);
    canvas.drawCircle(
      center,
      radius * 0.993,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, radius * 0.016)
        ..color = const Color(0xFF0B0D0E).withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylGrooveOverlayPainter oldDelegate) =>
      oldDelegate.highlightColor != highlightColor ||
      oldDelegate.accent != accent;
}

class _VinylDeckGeometry {
  const _VinylDeckGeometry({
    required this.extent,
    required this.recordRect,
    required this.pivot,
    required this.pivotRadius,
    required this.armLength,
  });

  factory _VinylDeckGeometry.fromSize(
    Size size, {
    required bool expanded,
    bool portraitLayout = false,
  }) {
    final extent = math.min(size.width, size.height);
    final portrait = portraitLayout || size.height > size.width * 1.08;
    final compactPortrait = portrait && extent < 400;
    // Expanded artwork must remain visibly larger even when the portrait
    // deck is width-constrained on compact phones such as the S22 Ultra.
    // Keep the extra diameter inside the existing overflow-safe stack so the
    // record can breathe upward without changing the controls' layout slot.
    // Portrait expanded players get a little more scale while compact phones
    // deliberately use a smaller record so the controls can breathe below it.
    final recordDiameter =
        extent *
        (expanded ? (compactPortrait ? 1.34 : (portrait ? 1.28 : 1.16)) : 0.98);
    final recordCenter = Offset(
      extent * (expanded ? 0.385 : 0.415),
      extent * (expanded ? (portrait ? 0.54 : 0.50) : 0.535),
    );
    return _VinylDeckGeometry(
      extent: extent,
      recordRect: Rect.fromCircle(
        center: recordCenter,
        radius: recordDiameter / 2,
      ),
      pivot: Offset(extent * 0.845, extent * 0.18),
      pivotRadius: extent * 0.091,
      armLength: extent * (expanded ? 0.69 : 0.655),
    );
  }

  final double extent;
  final Rect recordRect;
  final Offset pivot;
  final double pivotRadius;
  final double armLength;

  double get recordDiameter => recordRect.width;
}

/// Paints the tonearm at the interpolated playback [progress].
///
/// The public type and progress animation make the rendered position
/// observable in widget tests without exposing the deck's state object.
class ClassicVinylTonearmPainter extends CustomPainter {
  ClassicVinylTonearmPainter({
    required this.progress,
    Animation<double>? lift,
    required this.expanded,
    this.portraitLayout = false,
    required this.dark,
    required this.accent,
  }) : lift = lift ?? const AlwaysStoppedAnimation<double>(0),
       super(repaint: Listenable.merge([progress, lift]));

  final Animation<double> progress;

  /// 0 = aguja sobre el disco, 1 = brazo levantado y fuera del plato.
  final Animation<double> lift;
  final bool expanded;
  final bool portraitLayout;
  final bool dark;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final geometry = _VinylDeckGeometry.fromSize(
      size,
      expanded: expanded,
      portraitLayout: portraitLayout,
    );
    final shortest = geometry.extent;
    final pivot = geometry.pivot;
    final pivotRadius = geometry.pivotRadius;
    final armLength = geometry.armLength;
    final rodWidth = (shortest * 0.022).clamp(5.5, 10.0).toDouble();
    final startAngle = -0.035;
    final endAngle = -0.18;
    final playAngle =
        startAngle + ((endAngle - startAngle) * progress.value.clamp(0.0, 1.0));
    // Al cambiar de disco el brazo gira hacia afuera (a su descanso).
    const restAngle = 0.42;
    final armAngle = playAngle + (restAngle - playAngle) * lift.value;

    canvas.save();
    canvas.translate(pivot.dx, pivot.dy);
    canvas.rotate(armAngle);

    final tubeStart = -pivotRadius * 0.30;
    final headshellLength = shortest * 0.105;
    final tubeEnd = -armLength + headshellLength * 0.72;
    final tubePath = Path()
      ..moveTo(tubeStart, 0)
      ..cubicTo(
        -armLength * 0.30,
        -rodWidth * 0.12,
        -armLength * 0.68,
        rodWidth * 0.10,
        tubeEnd,
        0,
      );
    canvas.drawPath(
      tubePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = rodWidth + shortest * 0.013
        ..color = Colors.black.withValues(alpha: 0.28)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          math.max(2.0, shortest * 0.012),
        ),
    );
    canvas.drawPath(
      tubePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = rodWidth + shortest * 0.005
        ..color = const Color(0xFF646A6E),
    );
    canvas.drawPath(
      tubePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = rodWidth
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFFF8F9F9), Color(0xFFC8CCCF), Color(0xFF858B8F)]
              : const [Color(0xFFFFFFFF), Color(0xFFD6D9DB), Color(0xFF969C9F)],
          stops: const [0, 0.42, 1],
        ).createShader(Rect.fromLTRB(-armLength, -rodWidth, 0, rodWidth)),
    );
    canvas.drawPath(
      tubePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(0.7, rodWidth * 0.13)
        ..color = Colors.white.withValues(alpha: dark ? 0.70 : 0.86),
    );

    final counterweightStemEnd = pivotRadius * 1.22;
    canvas.drawLine(
      Offset(pivotRadius * 0.28, 0),
      Offset(counterweightStemEnd, 0),
      Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = rodWidth * 0.55
        ..color = const Color(0xFF83898D),
    );
    final counterweightRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(counterweightStemEnd, 0),
        width: shortest * 0.075,
        height: shortest * 0.058,
      ),
      Radius.circular(shortest * 0.018),
    );
    canvas.drawRRect(
      counterweightRect.shift(Offset(0, shortest * 0.008)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.22)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          math.max(1.5, shortest * 0.008),
        ),
    );
    canvas.drawRRect(
      counterweightRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFFB8BDC0), Color(0xFF676D71)]
              : const [Color(0xFFD9DCDE), Color(0xFF858B8E)],
        ).createShader(counterweightRect.outerRect),
    );
    canvas.drawLine(
      Offset(counterweightStemEnd, -shortest * 0.024),
      Offset(counterweightStemEnd, shortest * 0.024),
      Paint()
        ..strokeWidth = math.max(0.7, shortest * 0.003)
        ..color = Colors.black.withValues(alpha: 0.28),
    );

    final headshellTip = -armLength;
    final headshellBack = tubeEnd + shortest * 0.008;
    final headshellHalfHeight = shortest * 0.026;
    final headshellPath = Path()
      ..moveTo(headshellBack, -headshellHalfHeight * 0.72)
      ..lineTo(headshellTip + shortest * 0.010, -headshellHalfHeight)
      ..lineTo(headshellTip - shortest * 0.008, headshellHalfHeight * 0.56)
      ..lineTo(headshellBack, headshellHalfHeight)
      ..close();
    canvas.drawPath(
      headshellPath.shift(Offset(0, shortest * 0.008)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.24)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          math.max(1.2, shortest * 0.006),
        ),
    );
    canvas.drawPath(
      headshellPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF4B5155), Color(0xFF202427)]
              : const [Color(0xFF62686C), Color(0xFF292D30)],
        ).createShader(headshellPath.getBounds()),
    );
    canvas.drawCircle(
      Offset(headshellBack - shortest * 0.025, 0),
      shortest * 0.009,
      Paint()..color = accent.withValues(alpha: 0.90),
    );
    canvas.drawCircle(
      Offset(headshellTip + shortest * 0.032, 0),
      shortest * 0.006,
      Paint()..color = const Color(0xFFC8CCCF),
    );

    final cantileverStart = Offset(
      headshellTip + shortest * 0.014,
      headshellHalfHeight * 0.44,
    );
    final stylusTip = Offset(
      headshellTip - shortest * 0.006,
      headshellHalfHeight * 1.36,
    );
    canvas.drawLine(
      cantileverStart,
      stylusTip,
      Paint()
        ..strokeWidth = math.max(0.8, shortest * 0.0035)
        ..strokeCap = StrokeCap.round
        ..color = dark ? const Color(0xFFD9DCDE) : const Color(0xFF61676B),
    );
    canvas.drawCircle(
      stylusTip,
      math.max(1.2, shortest * 0.005),
      Paint()..color = const Color(0xFF151719),
    );
    canvas.restore();

    canvas.drawCircle(
      pivot.translate(2, 4),
      pivotRadius,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.18)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          math.max(3.0, shortest * 0.020),
        ),
    );
    canvas.drawCircle(
      pivot,
      pivotRadius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.34, -0.42),
          radius: 0.92,
          colors: dark
              ? const [Color(0xFFF0F1F2), Color(0xFFB2B7BA), Color(0xFF73797D)]
              : const [Color(0xFFFFFFFF), Color(0xFFD8DBDD), Color(0xFF9BA0A3)],
          stops: const [0, 0.62, 1],
        ).createShader(Rect.fromCircle(center: pivot, radius: pivotRadius)),
    );
    canvas.drawCircle(
      pivot,
      pivotRadius * 0.76,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, shortest * 0.006)
        ..color = Colors.black.withValues(alpha: 0.28),
    );
    canvas.drawCircle(
      pivot,
      pivotRadius * 0.49,
      Paint()
        ..shader =
            RadialGradient(
              center: const Alignment(-0.32, -0.38),
              colors: dark
                  ? const [Color(0xFFAEB3B6), Color(0xFF646A6E)]
                  : const [Color(0xFFD0D3D5), Color(0xFF8B9093)],
            ).createShader(
              Rect.fromCircle(center: pivot, radius: pivotRadius * 0.49),
            ),
    );
    canvas.drawCircle(
      pivot,
      pivotRadius * 0.49,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, shortest * 0.003)
        ..color = Colors.black.withValues(alpha: 0.36),
    );

    final screwPaint = Paint()..color = const Color(0xFF4D5357);
    for (final angle in const [-math.pi / 2, math.pi / 6, math.pi * 5 / 6]) {
      canvas.drawCircle(
        pivot + Offset.fromDirection(angle, pivotRadius * 0.68),
        math.max(1.2, shortest * 0.006),
        screwPaint,
      );
    }
    canvas.drawCircle(
      pivot.translate(-pivotRadius * 0.12, -pivotRadius * 0.14),
      pivotRadius * 0.12,
      Paint()..color = Colors.white.withValues(alpha: 0.20),
    );
  }

  @override
  bool shouldRepaint(covariant ClassicVinylTonearmPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.lift != lift ||
      oldDelegate.expanded != expanded ||
      oldDelegate.portraitLayout != portraitLayout ||
      oldDelegate.dark != dark ||
      oldDelegate.accent != accent;
}
