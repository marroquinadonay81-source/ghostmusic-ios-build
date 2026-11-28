part of 'ghost_themes.dart';

// ---------------------------------------------------------------------------
// Tema Metálica: acero cepillado, hierro oxidado, remaches, cadenas y fuego.
// Las texturas son imágenes; se cargan una sola vez y se reutilizan.
// ---------------------------------------------------------------------------

class GhostImages {
  GhostImages._();

  /// Cambia cuando terminan de cargar las texturas (los pintores se repintan).
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static ui.Image? rust;
  static ui.Image? steel;
  static ui.Image? chain;
  static ui.Image? fire;

  static bool _started = false;

  static void ensure() {
    if (_started) return;
    _started = true;
    _load();
  }

  static Future<void> _load() async {
    rust = await _image('metal_rust.jpg');
    revision.value += 1;
    steel = await _image('metal_steel.jpg');
    chain = await _image('metal_chain.png');
    revision.value += 1;
    fire = await _image('fire_sheet.png');
    revision.value += 1;
  }

  static Future<ui.Image?> _image(String name) async {
    try {
      final data = await rootBundle.load('assets/themes/$name');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      return frame.image;
    } on Object {
      return null;
    }
  }
}

Float64List _textureMatrix(double scale, [double dx = 0, double dy = 0]) =>
    Float64List.fromList(<double>[
      scale, 0, 0, 0, //
      0, scale, 0, 0, //
      0, 0, 1, 0, //
      dx, dy, 0, 1, //
    ]);

Paint _texturePaint(
  ui.Image? image,
  Color fallback, {
  double scale = 1,
  double dx = 0,
  double dy = 0,
  double opacity = 1,
}) {
  final paint = Paint();
  if (image == null) {
    paint.color = fallback.withValues(alpha: fallback.a * opacity);
  } else {
    paint
      ..shader = ImageShader(
        image,
        TileMode.repeated,
        TileMode.repeated,
        _textureMatrix(scale, dx, dy),
        filterQuality: FilterQuality.low,
      )
      ..color = Color.fromRGBO(255, 255, 255, opacity);
  }
  return paint;
}

/// Pared de placas de hierro oxidado con remaches (fondo de toda la app).
void paintMetalWall(Canvas canvas, Size size, {bool chains = false}) {
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    _texturePaint(GhostImages.rust, const Color(0xFF1B1715), scale: 1.5),
  );

  const plateWidth = 470.0;
  const plateHeight = 300.0;
  final seamDark = Paint()
    ..color = const Color(0xE6080605)
    ..strokeWidth = 3;
  final seamLight = Paint()
    ..color = const Color(0x24FFFFFF)
    ..strokeWidth = 1;
  final shade = Paint();
  var row = 0;
  for (var y = 0.0; y < size.height; y += plateHeight, row += 1) {
    final shift = row.isOdd ? plateWidth / 2 : 0.0;
    var column = 0;
    for (var x = -shift; x < size.width; x += plateWidth, column += 1) {
      final plate = Rect.fromLTWH(x, y, plateWidth, plateHeight);
      // Cada placa con un tono un poco distinto.
      shade.color = Colors.black.withValues(
        alpha: ((row * 3 + column * 5) % 4) * 0.055,
      );
      canvas.drawRect(plate, shade);
      canvas.drawLine(plate.topLeft, plate.bottomLeft, seamDark);
      canvas.drawLine(
        plate.topLeft + const Offset(2.5, 0),
        plate.bottomLeft + const Offset(2.5, 0),
        seamLight,
      );
      for (var ry = y + 26; ry < y + plateHeight - 10; ry += 62) {
        paintRivet(canvas, Offset(x + 15, ry), 4.2);
        paintRivet(canvas, Offset(x + plateWidth - 15, ry), 4.2);
      }
    }
    canvas.drawLine(Offset(0, y), Offset(size.width, y), seamDark);
    canvas.drawLine(Offset(0, y + 2.5), Offset(size.width, y + 2.5), seamLight);
    for (var rx = 40.0 - shift / 3; rx < size.width; rx += 78) {
      paintRivet(canvas, Offset(rx, y + 15), 4.2);
    }
  }

  if (chains) {
    // Cadenas cruzadas detrás de la carátula del reproductor.
    final left = math.min(260.0, size.width * 0.2);
    final center = Offset(left + (size.width - left) * 0.36, size.height * 0.42);
    for (final start in [
      Offset(left + 10, -12),
      Offset(size.width * 0.80, -12),
      Offset(left - 10, size.height * 0.42),
    ]) {
      final delta = center - start;
      paintMetalChain(
        canvas,
        start,
        math.atan2(delta.dy, delta.dx),
        delta.distance * (start.dy < 0 ? 1.0 : 2.2),
        width: 40,
      );
    }
  }

  // Bordes más oscuros para dar profundidad.
  canvas.drawRect(
    rect,
    Paint()
      ..shader = RadialGradient(
        radius: 0.95,
        colors: const [Color(0x00000000), Color(0x8C000000)],
        stops: const [0.55, 1],
      ).createShader(rect),
  );
}

/// Dibuja una cadena desde [start] en la dirección [angle] (radianes).
void paintMetalChain(
  Canvas canvas,
  Offset start,
  double angle,
  double length, {
  double width = 36,
}) {
  final image = GhostImages.chain;
  canvas.save();
  canvas.translate(start.dx, start.dy);
  canvas.rotate(angle - math.pi / 2);
  if (image == null) {
    canvas.drawLine(
      Offset.zero,
      Offset(0, length),
      Paint()
        ..color = const Color(0xFF4A382C)
        ..strokeWidth = width * 0.3,
    );
    canvas.restore();
    return;
  }
  final scale = width / image.width;
  final tileHeight = image.height * scale;
  final paint = Paint()..filterQuality = FilterQuality.medium;
  for (var y = 0.0; y < length; y += tileHeight) {
    final height = math.min(tileHeight, length - y);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), height / scale),
      Rect.fromLTWH(-width / 2, y, width, height),
      paint,
    );
  }
  canvas.restore();
}

/// Llamas animadas en la parte de abajo y chispas que suben.
void paintMetalFire(
  Canvas canvas,
  Size size,
  double t,
  List<_Particle> particles,
) {
  final flicker = 0.75 + 0.25 * math.sin(t * 5.3) * math.sin(t * 2.1);
  final glowRect = Rect.fromLTWH(
    0,
    size.height * 0.5,
    size.width,
    size.height * 0.5,
  );
  canvas.drawRect(
    glowRect,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          const Color(0xFFFF5A00).withValues(alpha: 0.30 * flicker),
          const Color(0x00FF5A00),
        ],
      ).createShader(glowRect),
  );

  final fire = GhostImages.fire;
  if (fire != null) {
    const columns = 6;
    const rows = 4;
    const frames = columns * rows;
    final frameWidth = fire.width / columns;
    final frameHeight = fire.height / rows;
    void layer(double height, double alpha, int frameOffset, double shift) {
      final frame = ((t * 14).floor() + frameOffset) % frames;
      final source = Rect.fromLTWH(
        (frame % columns) * frameWidth + 0.5,
        (frame ~/ columns) * frameHeight + 0.5,
        frameWidth - 1,
        frameHeight - 1,
      );
      final paint = Paint()
        ..filterQuality = FilterQuality.low
        ..color = Color.fromRGBO(255, 255, 255, alpha);
      for (var x = -shift; x < size.width; x += height) {
        canvas.drawImageRect(
          fire,
          source,
          Rect.fromLTWH(x, size.height - height, height + 0.5, height),
          paint,
        );
      }
    }

    final height = (size.height * 0.27).clamp(110.0, 280.0);
    layer(height * 1.3, 0.5, 12, height * 0.65);
    layer(height, 0.82, 0, 0);
  }

  // Chispas con estela.
  final core = Paint()..strokeCap = StrokeCap.round;
  final halo = Paint();
  for (final particle in particles) {
    final progress = (t * particle.speed * 0.2 + particle.phase) % 1.0;
    final drift = math.sin(t * particle.sway + particle.phase * 9);
    final x = particle.x * size.width + drift * 28;
    final y = size.height * (1.0 - progress * 0.95);
    final fade = (1 - progress).clamp(0.0, 1.0);
    final color = Color.lerp(
      const Color(0xFFFFE9A8),
      const Color(0xFFFF5A00),
      progress,
    )!;
    final position = Offset(x, y);
    halo.color = color.withValues(alpha: 0.20 * fade);
    canvas.drawCircle(position, 5 * particle.size, halo);
    core
      ..color = color.withValues(alpha: fade)
      ..strokeWidth = 1.8 * particle.size;
    canvas.drawLine(
      position,
      position + Offset(-drift * 3, 9 * particle.size),
      core,
    );
  }
}

/// Marco pesado de hierro con pernos para la carátula del reproductor.
void paintMetalFrame(Canvas canvas, Rect rect, double border) {
  final outer = rect.inflate(border * 0.55);
  final inner = rect.deflate(border * 0.45);
  final path = Path()
    ..fillType = PathFillType.evenOdd
    ..addRRect(RRect.fromRectAndRadius(outer, const Radius.circular(5)))
    ..addRect(inner);
  // Sombra del marco sobre la pared.
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      outer.shift(const Offset(0, 6)).inflate(2),
      const Radius.circular(6),
    ),
    Paint()
      ..color = const Color(0x66000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
  );
  canvas.drawPath(
    path,
    _texturePaint(GhostImages.rust, const Color(0xFF3A302A), scale: 0.8, dx: 37),
  );
  canvas.drawPath(
    path,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0x40FFFFFF), Color(0x00000000), Color(0x59000000)],
      ).createShader(outer),
  );
  final edge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = const Color(0xFF0A0706);
  canvas.drawRRect(RRect.fromRectAndRadius(outer, const Radius.circular(5)), edge);
  canvas.drawRect(inner, edge..strokeWidth = 3);
  canvas.drawRect(
    inner.inflate(3),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x33FFFFFF),
  );
  final bolt = (border * 0.2).clamp(3.0, 9.0);
  final middle = (outer.width - inner.width) / 4;
  final ring = outer.deflate(middle);
  for (final point in [
    ring.topLeft,
    ring.topCenter,
    ring.topRight,
    ring.centerRight,
    ring.bottomRight,
    ring.bottomCenter,
    ring.bottomLeft,
    ring.centerLeft,
  ]) {
    paintRivet(canvas, point, bolt);
  }
}

/// Placa de hierro (o de acero cepillado) con bisel y remaches.
class MetalPlatePainter extends CustomPainter {
  MetalPlatePainter({
    this.radius = 8,
    this.hot = 0,
    this.opacity = 1,
    this.rivets = true,
    this.steel = false,
    this.dark = 0.30,
  }) : super(repaint: GhostImages.revision);

  final double radius;

  /// 0 = placa fría, 1 = con resplandor de fuego (seleccionada).
  final double hot;
  final double opacity;
  final bool rivets;
  final bool steel;
  final double dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.01 || size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.drawRRect(
      rrect,
      _texturePaint(
        steel ? GhostImages.steel : GhostImages.rust,
        steel ? const Color(0xFF9A9B9E) : const Color(0xFF2A2522),
        scale: steel ? 0.8 : 0.9,
        dx: size.width * 0.37,
        dy: size.height * 0.61,
        opacity: opacity,
      ),
    );
    if (!steel && dark > 0) {
      canvas.drawRRect(
        rrect,
        Paint()..color = Colors.black.withValues(alpha: dark * opacity),
      );
    }
    if (steel) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.28 * opacity),
              Colors.transparent,
              Colors.black.withValues(alpha: 0.22 * opacity),
            ],
          ).createShader(rect),
      );
    }
    if (hot > 0) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              const Color(0xFFFF5A00).withValues(alpha: 0.62 * hot * opacity),
              const Color(0xFFFF8A2A).withValues(alpha: 0.10 * hot * opacity),
            ],
          ).createShader(rect),
      );
    }
    canvas.drawRRect(
      rrect.deflate(0.75),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFF0B0908).withValues(alpha: 0.92 * opacity),
    );
    canvas.drawRRect(
      rrect.deflate(2.2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: (steel ? 0.6 : 0.30) * opacity),
            Colors.black.withValues(alpha: 0.55 * opacity),
          ],
        ).createShader(rect),
    );
    if (hot > 0) {
      canvas.drawRRect(
        rrect.deflate(1.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = const Color(0xFFFF8A2A).withValues(
            alpha: 0.75 * hot * opacity,
          ),
      );
    }
    if (rivets && opacity > 0.5 && size.width >= 60 && size.height >= 34) {
      const inset = 9.0;
      for (final point in [
        Offset(inset, inset),
        Offset(size.width - inset, inset),
        Offset(inset, size.height - inset),
        Offset(size.width - inset, size.height - inset),
      ]) {
        paintRivet(canvas, point, 2.6);
      }
    }
  }

  @override
  bool shouldRepaint(covariant MetalPlatePainter oldDelegate) =>
      oldDelegate.hot != hot ||
      oldDelegate.opacity != opacity ||
      oldDelegate.radius != radius ||
      oldDelegate.steel != steel ||
      oldDelegate.dark != dark ||
      oldDelegate.rivets != rivets;
}

/// Pone una placa metálica detrás de [child] cuando el tema es Metálica.
class GhostPlate extends StatelessWidget {
  const GhostPlate({
    required this.child,
    this.hot = 0,
    this.radius = 8,
    this.rivets = true,
    this.steel = false,
    this.dark = 0.30,
    super.key,
  });

  final Widget child;
  final double hot;
  final double radius;
  final bool rivets;
  final bool steel;
  final double dark;

  @override
  Widget build(BuildContext context) {
    if (GhostVisualTheme.of(context) != GhostVisualTheme.metal) return child;
    return CustomPaint(
      painter: MetalPlatePainter(
        hot: hot,
        radius: radius,
        rivets: rivets,
        steel: steel,
        dark: dark,
      ),
      child: child,
    );
  }
}

/// Fondo opaco para barras y paneles cuando hay un tema activo (sin
/// desenfoques, que son lo que más pesa).
class GhostSurfaceFill extends StatelessWidget {
  const GhostSurfaceFill({this.radius = 0, this.dark = 0.42, super.key});

  final double radius;
  final double dark;

  @override
  Widget build(BuildContext context) {
    final theme = GhostVisualTheme.of(context);
    if (theme == GhostVisualTheme.metal) {
      return SizedBox.expand(
        child: CustomPaint(
          painter: MetalPlatePainter(radius: radius, dark: dark),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    if (theme == GhostVisualTheme.pixel) {
      // Panel tipo videojuego: crema con borde negro grueso.
      return SizedBox.expand(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xF2FFF8E7),
            borderRadius: BorderRadius.circular(math.min(radius, 6)),
            border: Border.all(color: const Color(0xFF1B1B1B), width: 3),
            boxShadow: const [
              BoxShadow(color: Color(0x55000000), offset: Offset(0, 4)),
            ],
          ),
        ),
      );
    }
    if (theme == GhostVisualTheme.ghostBall) {
      return SizedBox.expand(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xF2152A57), Color(0xF20B1A3A)],
            ),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: const Color(0xFFFF8A00), width: 2),
            boxShadow: const [
              BoxShadow(color: Color(0x40FF8A00), blurRadius: 14),
            ],
          ),
        ),
      );
    }
    return SizedBox.expand(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.28)),
        ),
      ),
    );
  }
}

/// Panel lateral de acero cepillado.
class MetalSteelPanelPainter extends CustomPainter {
  MetalSteelPanelPainter() : super(repaint: GhostImages.revision);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      _texturePaint(GhostImages.steel, const Color(0xFF9FA0A3), scale: 1.1),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0x47FFFFFF),
            Color(0x00FFFFFF),
            Color(0x38000000),
            Color(0x12FFFFFF),
            Color(0x47000000),
          ],
          stops: [0, 0.3, 0.55, 0.75, 1],
        ).createShader(rect),
    );
    final seamDark = Paint()
      ..color = const Color(0xCC1A1A1C)
      ..strokeWidth = 2;
    final seamLight = Paint()
      ..color = const Color(0x99FFFFFF)
      ..strokeWidth = 1;
    for (final y in [92.0, size.height - 250]) {
      if (y <= 0 || y >= size.height) continue;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), seamDark);
      canvas.drawLine(Offset(0, y + 2), Offset(size.width, y + 2), seamLight);
      for (final dy in [-12.0, 14.0]) {
        paintRivet(canvas, Offset(12, y + dy), 3.6);
        paintRivet(canvas, Offset(size.width - 14, y + dy), 3.6);
      }
    }
    paintRivet(canvas, const Offset(12, 12), 3.6);
    paintRivet(canvas, Offset(size.width - 14, 12), 3.6);
    paintRivet(canvas, Offset(12, size.height - 12), 3.6);
    paintRivet(canvas, Offset(size.width - 14, size.height - 12), 3.6);
    // Canto derecho.
    canvas.drawRect(
      Rect.fromLTWH(size.width - 4, 0, 4, size.height),
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF5E5F62), Color(0xFF1B1B1D)],
        ).createShader(Rect.fromLTWH(size.width - 4, 0, 4, size.height)),
    );
  }

  @override
  bool shouldRepaint(covariant MetalSteelPanelPainter oldDelegate) => false;
}

/// Marco fino para las carátulas de las tarjetas.
class GhostCardFrame extends StatelessWidget {
  const GhostCardFrame({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = GhostVisualTheme.of(context);
    if (theme != GhostVisualTheme.metal &&
        theme != GhostVisualTheme.crimson &&
        theme != GhostVisualTheme.neon &&
        theme != GhostVisualTheme.pixel &&
        theme != GhostVisualTheme.ghostBall &&
        theme != GhostVisualTheme.phantom) {
      return child;
    }
    return CustomPaint(
      foregroundPainter: _CardFramePainter(theme),
      child: child,
    );
  }
}

class _CardFramePainter extends CustomPainter {
  _CardFramePainter(this.theme) : super(repaint: GhostImages.revision);

  final GhostVisualTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (theme == GhostVisualTheme.phantom) {
      paintPhantomCardFrame(canvas, rect);
      return;
    }
    if (theme == GhostVisualTheme.pixel) {
      canvas.drawRect(
        rect.deflate(1.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFF1B1B1B),
      );
      canvas.drawRect(
        rect.deflate(4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white.withValues(alpha: 0.7),
      );
      return;
    }
    if (theme == GhostVisualTheme.ghostBall) {
      final rrect = RRect.fromRectAndRadius(rect.deflate(1), const Radius.circular(10));
      canvas.drawRRect(
        rrect.inflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = const Color(0x55FF8A00),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFFFB238),
      );
      _drawDragonBall(
        canvas,
        Offset(size.width - 13, 13),
        radius: 9.5,
        stars: 4,
      );
      _drawDragonBall(
        canvas,
        Offset(12, size.height - 12),
        radius: 7.5,
        stars: 1,
      );
      return;
    }
    if (theme != GhostVisualTheme.metal) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(1), const Radius.circular(8)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = theme.primary.withValues(alpha: 0.6),
      );
      return;
    }
    const border = 7.0;
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)))
      ..addRRect(
        RRect.fromRectAndRadius(rect.deflate(border), const Radius.circular(3)),
      );
    canvas.drawPath(
      path,
      _texturePaint(
        GhostImages.rust,
        const Color(0xFF3A302A),
        scale: 0.7,
        dx: size.width * 0.3,
      ),
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x4DFFFFFF), Color(0x00000000), Color(0x66000000)],
        ).createShader(rect),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(border), const Radius.circular(3)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFF0A0706),
    );
    for (final point in [
      const Offset(border / 2, border / 2),
      Offset(size.width - border / 2, border / 2),
      Offset(border / 2, size.height - border / 2),
      Offset(size.width - border / 2, size.height - border / 2),
    ]) {
      paintRivet(canvas, point, 2.2);
    }
  }

  @override
  bool shouldRepaint(covariant _CardFramePainter oldDelegate) =>
      oldDelegate.theme != theme;
}

/// Barra de progreso de lava dentro de un tubo de hierro.
class MetalLavaTrackShape extends RoundedRectSliderTrackShape {
  const MetalLavaTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final canvas = context.canvas;
    final radius = Radius.circular(rect.height);
    final tube = RRect.fromRectAndRadius(rect.inflate(3.5), radius);
    canvas.drawRRect(tube, Paint()..color = const Color(0xFF0C0908));
    canvas.drawRRect(
      tube,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF8A7767), Color(0xFF2C231D)],
        ).createShader(tube.outerRect),
    );
    final end = thumbCenter.dx.clamp(rect.left, rect.right);
    if (end > rect.left + 1) {
      final active = Rect.fromLTRB(rect.left, rect.top, end, rect.bottom);
      canvas.drawRRect(
        RRect.fromRectAndRadius(active.inflate(3), radius),
        Paint()
          ..color = const Color(0x55FF5A00)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(active, radius),
        Paint()
          ..shader = const LinearGradient(
            colors: [
              Color(0xFFC62800),
              Color(0xFFFF6A00),
              Color(0xFFFFB02E),
              Color(0xFFFF6A00),
              Color(0xFFFFC94D),
            ],
          ).createShader(rect),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            active.left + 2,
            active.top + active.height * 0.28,
            active.right - 2,
            active.bottom - active.height * 0.42,
          ),
          radius,
        ),
        Paint()..color = const Color(0x99FFE9A8),
      );
    }
  }
}

/// Perilla en forma de engrane.
class MetalGearThumbShape extends SliderComponentShape {
  const MetalGearThumbShape();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      const Size.square(28);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    const teeth = 10;
    final gear = Path();
    for (var i = 0; i < teeth * 2; i += 1) {
      final angle = i * math.pi / teeth + value * math.pi * 6;
      final radius = i.isEven ? 14.0 : 10.5;
      final point =
          center + Offset(math.cos(angle) * radius, math.sin(angle) * radius);
      if (i == 0) {
        gear.moveTo(point.dx, point.dy);
      } else {
        gear.lineTo(point.dx, point.dy);
      }
    }
    gear.close();
    canvas.drawPath(
      gear.shift(const Offset(0, 1.5)),
      Paint()..color = const Color(0x99000000),
    );
    canvas.drawPath(
      gear,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.4, -0.5),
          colors: [Color(0xFFD6CDC2), Color(0xFF6E6257), Color(0xFF3A302A)],
        ).createShader(Rect.fromCircle(center: center, radius: 14)),
    );
    canvas.drawPath(
      gear,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0xFF14100D),
    );
    canvas.drawCircle(center, 5.5, Paint()..color = const Color(0xFF14100D));
    canvas.drawCircle(
      center,
      4,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFFFFE08A), Color(0xFFFF6A00)],
        ).createShader(Rect.fromCircle(center: center, radius: 4)),
    );
  }
}

/// Título con letra gótica (si la computadora la tiene instalada).
TextStyle? ghostTitleStyle(BuildContext context, TextStyle? base) {
  final theme = GhostVisualTheme.of(context);
  if (theme == GhostVisualTheme.pixel || theme == GhostVisualTheme.ghostBall) {
    return arcadeTitleStyle(theme, base);
  }
  if (theme != GhostVisualTheme.metal) return base;
  return base?.copyWith(
    fontFamily: 'Old English Text MT',
    fontFamilyFallback: const ['Lora', 'Roboto'],
    fontWeight: FontWeight.w500,
    color: const Color(0xFFEFE8DE),
    letterSpacing: 0.5,
    shadows: const [
      Shadow(color: Color(0xE6000000), blurRadius: 6, offset: Offset(0, 2)),
      Shadow(color: Color(0x66FFFFFF), blurRadius: 0, offset: Offset(0, -0.6)),
    ],
  );
}

Color ghostButtonBackground(BuildContext context, Color fallback) =>
    GhostVisualTheme.of(context) == GhostVisualTheme.metal
    ? const Color(0xFF1F1B19)
    : fallback;

Color ghostButtonForeground(BuildContext context, Color fallback) =>
    GhostVisualTheme.of(context) == GhostVisualTheme.metal
    ? const Color(0xFFFF8A2A)
    : fallback;
