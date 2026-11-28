part of 'ghost_themes.dart';

// ===========================================================================
// Temas "Pixel Ghost" (videojuego retro 8 bits) y "Ghost-Ball" (anime de
// poder). Todo está dibujado a mano con código: no usa imágenes de nadie.
// ===========================================================================

// ---------------------------------------------------------------------------
// PIXEL GHOST
// ---------------------------------------------------------------------------

const _pxSkyTop = Color(0xFF4FA8F0);
const _pxSkyMid = Color(0xFF8ED1FF);
const _pxSkyLow = Color(0xFFD4F1FF);
const _pxMountain = Color(0xFF7E9FD6);
const _pxMountainDark = Color(0xFF6283C2);
const _pxHill = Color(0xFF3FB25A);
const _pxHillDark = Color(0xFF2B8A45);
const _pxHillLight = Color(0xFF69D27A);
const _pxGrass = Color(0xFF5BD14B);
const _pxGrassDark = Color(0xFF2E8B2E);
const _pxDirt = Color(0xFFC8743A);
const _pxDirtDark = Color(0xFF7A3E1A);
const _pxBrick = Color(0xFFC0582A);
const _pxBrickLight = Color(0xFFE88A52);
const _pxInk = Color(0xFF1B1B1B);
const _pxGold = Color(0xFFFFC928);
const _pxGoldDark = Color(0xFFB8860B);
const _pxGoldLight = Color(0xFFFFF1A6);

/// Tamaño del "pixel" según la pantalla (siempre entero para que se vea nítido).
double _pixelUnit(Size size) =>
    (size.shortestSide / 110).clamp(4.0, 9.0).floorToDouble();

void paintPixelWorld(Canvas canvas, Size size) {
  final p = _pixelUnit(size);
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [_pxSkyTop, _pxSkyMid, _pxSkyLow],
        stops: [0, 0.55, 1],
      ).createShader(rect),
  );
  // Franja de "dither" cerca del horizonte (cuadritos claros).
  final dither = Paint()..color = Colors.white.withValues(alpha: 0.18);
  final ditherTop = size.height * 0.42;
  for (var y = ditherTop; y < size.height * 0.62; y += p * 2) {
    final row = ((y - ditherTop) / (p * 2)).round();
    for (var x = (row.isEven ? 0.0 : p); x < size.width; x += p * 4) {
      canvas.drawRect(Rect.fromLTWH(x, y, p, p), dither);
    }
  }

  final groundTop = (size.height - p * 9).floorToDouble();
  // Montañas del fondo (dos capas).
  _pixelRidge(
    canvas,
    size,
    p,
    baseY: groundTop - p * 4,
    amplitude: size.height * 0.30,
    frequency: 1.1,
    phase: 0.6,
    color: _pxMountainDark,
    shade: const Color(0xFF4F6DAE),
    snow: true,
  );
  _pixelRidge(
    canvas,
    size,
    p,
    baseY: groundTop - p * 2,
    amplitude: size.height * 0.22,
    frequency: 1.7,
    phase: 2.2,
    color: _pxMountain,
    shade: _pxMountainDark,
    snow: true,
  );
  // Colinas verdes.
  final hillTops = _pixelRidge(
    canvas,
    size,
    p,
    baseY: groundTop,
    amplitude: size.height * 0.12,
    frequency: 2.6,
    phase: 4.1,
    color: _pxHill,
    shade: _pxHillDark,
    highlight: _pxHillLight,
    dots: true,
  );
  // Árboles y arbustos sobre las colinas.
  final random = math.Random(21);
  final columns = hillTops.length;
  for (var i = 0; i < columns; i += 1) {
    if (random.nextDouble() > 0.075) continue;
    final x = i * p;
    final top = hillTops[i];
    if (random.nextBool()) {
      _pixelTree(canvas, Offset(x, top), p, tall: random.nextBool());
    } else {
      _pixelBush(canvas, Offset(x, top), p);
    }
  }
  // Arbustos al ras del piso.
  for (var x = p * 6; x < size.width; x += p * (26 + random.nextInt(30))) {
    _pixelBush(canvas, Offset(x, groundTop), p);
  }
  // Piso: pasto y tierra con ladrillos.
  canvas.drawRect(
    Rect.fromLTRB(0, groundTop, size.width, groundTop + p * 2),
    Paint()..color = _pxGrass,
  );
  final grassDark = Paint()..color = _pxGrassDark;
  for (var x = 0.0; x < size.width; x += p * 2) {
    if (((x / p).round() % 6) < 2) {
      canvas.drawRect(Rect.fromLTWH(x, groundTop - p, p, p), Paint()..color = _pxGrass);
    }
    canvas.drawRect(Rect.fromLTWH(x, groundTop + p * 2, p * 2, p), grassDark);
  }
  final dirtRect = Rect.fromLTRB(0, groundTop + p * 3, size.width, size.height);
  canvas.drawRect(dirtRect, Paint()..color = _pxDirt);
  final mortar = Paint()..color = _pxDirtDark;
  var row = 0;
  for (var y = dirtRect.top; y < size.height; y += p * 2) {
    canvas.drawRect(Rect.fromLTWH(0, y, size.width, p * 0.5), mortar);
    final offset = row.isEven ? 0.0 : p * 2;
    for (var x = offset; x < size.width; x += p * 4) {
      canvas.drawRect(Rect.fromLTWH(x, y, p * 0.5, p * 2), mortar);
    }
    row += 1;
  }
}

/// Dibuja una cordillera escalonada y devuelve la altura de cada columna.
List<double> _pixelRidge(
  Canvas canvas,
  Size size,
  double p, {
  required double baseY,
  required double amplitude,
  required double frequency,
  required double phase,
  required Color color,
  required Color shade,
  Color? highlight,
  bool snow = false,
  bool dots = false,
}) {
  final columns = (size.width / p).ceil() + 1;
  final tops = List<double>.filled(columns, baseY);
  final fill = Paint()..color = color;
  final dark = Paint()..color = shade;
  final light = highlight == null ? null : (Paint()..color = highlight);
  final white = Paint()..color = const Color(0xFFF4FAFF);
  final random = math.Random(phase.round() * 7 + 3);
  for (var i = 0; i < columns; i += 1) {
    final u = i / columns;
    final wave =
        0.55 * math.sin(u * math.pi * 2 * frequency + phase) +
        0.30 * math.sin(u * math.pi * 2 * frequency * 2.3 + phase * 1.7) +
        0.15 * math.sin(u * math.pi * 2 * frequency * 5.1 + phase * 0.3);
    final height = amplitude * (0.5 + 0.5 * wave).clamp(0.05, 1.0);
    final top = ((baseY - height) / p).floorToDouble() * p;
    tops[i] = top;
    final x = i * p;
    canvas.drawRect(Rect.fromLTRB(x, top, x + p, baseY), fill);
    // Lado en sombra (cuando la cordillera baja hacia la derecha).
    if (i > 0 && tops[i - 1] < top) {
      canvas.drawRect(Rect.fromLTRB(x - p, tops[i - 1], x, baseY), dark);
    }
    if (light != null) {
      canvas.drawRect(Rect.fromLTWH(x, top, p, p), light);
    }
    if (snow && height > amplitude * 0.78) {
      canvas.drawRect(Rect.fromLTWH(x, top, p, p * 2), white);
    }
    if (dots && random.nextDouble() < 0.18) {
      final dy = top + p * (2 + random.nextInt(4));
      if (dy < baseY - p) canvas.drawRect(Rect.fromLTWH(x, dy, p, p), dark);
    }
  }
  return tops;
}

void _pixelTree(Canvas canvas, Offset base, double p, {bool tall = false}) {
  final trunk = Paint()..color = const Color(0xFF7A4A24);
  final leaf = Paint()..color = const Color(0xFF1F8F3A);
  final leafLight = Paint()..color = const Color(0xFF4FC85E);
  final ink = Paint()..color = const Color(0xFF14532D);
  final trunkHeight = tall ? 4 : 3;
  canvas.drawRect(
    Rect.fromLTWH(base.dx - p, base.dy - p * trunkHeight, p * 2, p * trunkHeight),
    trunk,
  );
  final rows = tall ? const [3, 5, 7, 7, 5, 5, 3, 1] : const [3, 5, 7, 7, 5, 3];
  var y = base.dy - p * trunkHeight;
  for (final width in rows) {
    y -= p;
    final left = base.dx - width * p / 2;
    canvas.drawRect(Rect.fromLTWH(left - p * 0.5, y, (width + 1) * p, p), ink);
    canvas.drawRect(Rect.fromLTWH(left, y, width * p, p), leaf);
    canvas.drawRect(Rect.fromLTWH(left + p, y, p, p), leafLight);
  }
}

void _pixelBush(Canvas canvas, Offset base, double p) {
  final ink = Paint()..color = const Color(0xFF14532D);
  final leaf = Paint()..color = const Color(0xFF2FAE48);
  final light = Paint()..color = const Color(0xFF7BE07F);
  const rows = [3, 7, 9];
  var y = base.dy;
  for (final width in rows.reversed) {
    y -= p;
    final left = base.dx - width * p / 2;
    canvas.drawRect(Rect.fromLTWH(left - p * 0.5, y - p * 0.5, (width + 1) * p, p * 1.5), ink);
    canvas.drawRect(Rect.fromLTWH(left, y, width * p, p), leaf);
  }
  canvas.drawRect(Rect.fromLTWH(base.dx - p * 2, base.dy - p * 2, p, p), light);
  canvas.drawRect(Rect.fromLTWH(base.dx + p, base.dy - p * 3, p, p), light);
}

const _pixelCloudShape = [
  '   ####     ',
  '  ######  # ',
  ' ######### #',
  '############',
  ' ########## ',
];

void _pixelCloud(Canvas canvas, Offset origin, double p) {
  final white = Paint()..color = Colors.white;
  final shade = Paint()..color = const Color(0xFFBFE3FA);
  final ink = Paint()..color = const Color(0x33204A80);
  for (var r = 0; r < _pixelCloudShape.length; r += 1) {
    final line = _pixelCloudShape[r];
    for (var c = 0; c < line.length; c += 1) {
      if (line[c] != '#') continue;
      final cell = Rect.fromLTWH(origin.dx + c * p, origin.dy + r * p, p, p);
      canvas.drawRect(cell.shift(Offset(0, p * 0.6)), ink);
      canvas.drawRect(cell, r == _pixelCloudShape.length - 1 ? shade : white);
    }
  }
}

void _pixelCoin(Canvas canvas, Offset center, double p, double spin) {
  final width = math.max(p * 1.6, p * 4 * spin.abs());
  final rect = Rect.fromCenter(center: center, width: width, height: p * 6);
  canvas.drawRect(rect.inflate(p * 0.5), Paint()..color = _pxInk);
  canvas.drawRect(rect, Paint()..color = _pxGold);
  if (width > p * 2) {
    canvas.drawRect(
      Rect.fromLTWH(rect.left + p * 0.6, rect.top + p, p * 0.8, p * 4),
      Paint()..color = _pxGoldLight,
    );
    canvas.drawRect(
      Rect.fromLTWH(rect.right - p * 1.2, rect.top + p, p * 0.6, p * 4),
      Paint()..color = _pxGoldDark,
    );
  }
}

void _pixelSparkle(Canvas canvas, Offset center, double p, Color color) {
  final paint = Paint()..color = color;
  canvas.drawRect(Rect.fromCenter(center: center, width: p, height: p * 3), paint);
  canvas.drawRect(Rect.fromCenter(center: center, width: p * 3, height: p), paint);
}

void paintPixelMotion(Canvas canvas, Size size, double t, List<_Particle> particles) {
  final p = _pixelUnit(size);
  // Nubes que pasan despacio.
  for (var i = 0; i < 4; i += 1) {
    final speed = 6.0 + i * 3.5;
    final span = size.width + p * 30;
    final x = ((t * speed + i * size.width * 0.31) % span) - p * 14;
    final y = size.height * (0.06 + 0.09 * i);
    _pixelCloud(canvas, Offset(x.floorToDouble(), y.floorToDouble()), p * (i.isEven ? 1.0 : 0.8));
  }
  // Monedas girando y flotando.
  for (var i = 0; i < 6; i += 1) {
    final particle = particles[i + 10];
    final bob = math.sin(t * 2 + i) * p;
    final center = Offset(
      (particle.x * size.width / p).floorToDouble() * p,
      size.height * (0.22 + particle.y * 0.38) + bob,
    );
    _pixelCoin(canvas, center, p * 0.9, math.cos(t * 1.6 + particle.phase * 6));
  }
  // Destellos pixelados.
  for (var i = 0; i < 18; i += 1) {
    final particle = particles[i + 20];
    final twinkle = (math.sin(t * (1.5 + particle.speed) + i) + 1) / 2;
    if (twinkle < 0.55) continue;
    _pixelSparkle(
      canvas,
      Offset(particle.x * size.width, particle.y * size.height * 0.5),
      p * 0.7,
      Colors.white.withValues(alpha: (twinkle - 0.4) * 1.4),
    );
  }
}

void _pixelBlock(Canvas canvas, Rect rect, double p, {bool gold = false}) {
  canvas.drawRect(rect.inflate(p * 0.5), Paint()..color = _pxInk);
  canvas.drawRect(rect, Paint()..color = gold ? _pxGold : _pxBrick);
  canvas.drawRect(
    Rect.fromLTWH(rect.left, rect.top, rect.width, p * 0.6),
    Paint()..color = gold ? _pxGoldLight : _pxBrickLight,
  );
  final mortar = Paint()..color = gold ? _pxGoldDark : _pxDirtDark;
  if (!gold) {
    canvas.drawRect(Rect.fromLTWH(rect.left, rect.center.dy - p * 0.25, rect.width, p * 0.5), mortar);
    canvas.drawRect(Rect.fromLTWH(rect.center.dx - p * 0.25, rect.top, p * 0.5, rect.height / 2), mortar);
    canvas.drawRect(Rect.fromLTWH(rect.left + rect.width * 0.25, rect.center.dy, p * 0.5, rect.height / 2), mortar);
  } else {
    // Bloque dorado con una nota musical pixelada.
    final note = Paint()..color = _pxInk;
    final u = rect.width / 8;
    canvas.drawRect(Rect.fromLTWH(rect.left + u * 4, rect.top + u * 1.5, u, u * 4), note);
    canvas.drawRect(Rect.fromLTWH(rect.left + u * 4, rect.top + u * 1.5, u * 2, u), note);
    canvas.drawRect(Rect.fromLTWH(rect.left + u * 2.5, rect.top + u * 4.5, u * 2, u * 1.5), note);
  }
}

void paintPixelOrnaments(Canvas canvas, Size size, double t, {required bool roomy}) {
  final p = _pixelUnit(size);
  final block = p * 6;
  final bob = (math.sin(t * 1.6) * p).roundToDouble();
  final startX = size.width - block * (roomy ? 5.5 : 3.5);
  final y = (roomy ? 96.0 : 70.0) + bob;
  final count = roomy ? 4 : 2;
  for (var i = 0; i < count; i += 1) {
    _pixelBlock(
      canvas,
      Rect.fromLTWH(startX + i * block, y, block, block),
      p,
      gold: i == 1,
    );
  }
  // Moneda que salta encima del bloque dorado.
  final jump = (math.sin(t * 3).abs() * p * 6);
  _pixelCoin(
    canvas,
    Offset(startX + block * 1.5, y - p * 4 - jump),
    p * 0.8,
    math.cos(t * 4),
  );
}

void paintPixelMascotFrame(Canvas canvas, Offset center, double t) {
  const p = 4.0;
  // Marco octagonal escalonado.
  final ink = Paint()..color = _pxInk;
  final fill = Paint()..color = _pxGold;
  final light = Paint()..color = _pxGoldLight;
  for (final (radius, paint) in [(50.0, ink), (46.0, fill)]) {
    final step = radius * 0.42;
    final path = Path()
      ..moveTo(center.dx - step, center.dy - radius)
      ..lineTo(center.dx + step, center.dy - radius)
      ..lineTo(center.dx + radius, center.dy - step)
      ..lineTo(center.dx + radius, center.dy + step)
      ..lineTo(center.dx + step, center.dy + radius)
      ..lineTo(center.dx - step, center.dy + radius)
      ..lineTo(center.dx - radius, center.dy + step)
      ..lineTo(center.dx - radius, center.dy - step)
      ..close();
    canvas.drawPath(path, paint);
  }
  canvas.drawRect(Rect.fromLTWH(center.dx - 26, center.dy - 44, 24, p), light);
  for (var i = 0; i < 4; i += 1) {
    final angle = t * 1.2 + i * math.pi / 2;
    final twinkle = (math.sin(t * 4 + i) + 1) / 2;
    _pixelSparkle(
      canvas,
      center + Offset(math.cos(angle) * 60, math.sin(angle) * 60),
      p * (0.8 + twinkle * 0.5),
      Colors.white.withValues(alpha: 0.6 + twinkle * 0.4),
    );
  }
}

void paintPixelArtworkFrame(Canvas canvas, Rect rect, double border) {
  final p = (border / 3).clamp(3.0, 6.0).floorToDouble();
  final thickness = p * 4;
  final path = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(rect)
    ..addRect(rect.deflate(thickness));
  canvas.save();
  canvas.clipPath(path);
  canvas.drawRect(rect, Paint()..color = _pxBrick);
  final mortar = Paint()..color = _pxDirtDark;
  final light = Paint()..color = _pxBrickLight;
  var row = 0;
  for (var y = rect.top; y < rect.bottom; y += p * 2) {
    canvas.drawRect(Rect.fromLTWH(rect.left, y, rect.width, p * 0.5), mortar);
    canvas.drawRect(Rect.fromLTWH(rect.left, y + p * 0.5, rect.width, p * 0.4), light);
    final offset = row.isEven ? 0.0 : p * 2;
    for (var x = rect.left + offset; x < rect.right; x += p * 4) {
      canvas.drawRect(Rect.fromLTWH(x, y, p * 0.5, p * 2), mortar);
    }
    row += 1;
  }
  canvas.restore();
  final ink = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = p * 0.8
    ..color = _pxInk;
  canvas.drawRect(rect.deflate(p * 0.4), ink);
  canvas.drawRect(rect.deflate(thickness), ink);
  for (final corner in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
    final dx = corner.dx == rect.left ? thickness / 2 : -thickness / 2;
    final dy = corner.dy == rect.top ? thickness / 2 : -thickness / 2;
    _pixelCoin(canvas, corner + Offset(dx, dy), p * 0.75, 1);
  }
}

// ---------------------------------------------------------------------------
// GHOST-BALL
// ---------------------------------------------------------------------------

const _gbNavy = Color(0xFF0B1A3A);
const _gbPurple = Color(0xFF2A1F5C);
const _gbOrange = Color(0xFFFF8A00);
const _gbFlame = Color(0xFFFF5A1F);
const _gbGold = Color(0xFFFFD23F);
const _gbBolt = Color(0xFF7FD8FF);

void paintPowerSky(Canvas canvas, Size size) {
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [_gbNavy, _gbPurple, Color(0xFF8C2F2A), Color(0xFFE2702A)],
        stops: [0, 0.42, 0.78, 1],
      ).createShader(rect),
  );
  // Rayos de energía saliendo del centro (estilo anime).
  final focus = Offset(size.width * 0.62, size.height * 0.46);
  final rays = Paint()..color = const Color(0x0FFFD9A0);
  final reach = size.longestSide * 1.2;
  for (var i = 0; i < 36; i += 2) {
    final a1 = i * math.pi / 18;
    final a2 = a1 + math.pi / 36;
    canvas.drawPath(
      Path()
        ..moveTo(focus.dx, focus.dy)
        ..lineTo(focus.dx + math.cos(a1) * reach, focus.dy + math.sin(a1) * reach)
        ..lineTo(focus.dx + math.cos(a2) * reach, focus.dy + math.sin(a2) * reach)
        ..close(),
      rays,
    );
  }
  // Resplandor del atardecer.
  canvas.drawCircle(
    focus,
    size.longestSide * 0.5,
    Paint()
      ..shader = RadialGradient(
        colors: [
          _gbOrange.withValues(alpha: 0.30),
          _gbOrange.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: focus, radius: size.longestSide * 0.5)),
  );
  // Nubes dramáticas: cada banda es una sola figura con el borde de arriba
  // iluminado por el atardecer.
  final random = math.Random(5);
  for (var band = 0; band < 3; band += 1) {
    final y = size.height * (0.22 + band * 0.28);
    final cloud = Path();
    var x = -80.0;
    while (x < size.width + 80) {
      final r = 50.0 + random.nextDouble() * 70 + band * 14;
      cloud.addOval(
        Rect.fromCircle(center: Offset(x, y + random.nextDouble() * 34 - 17), radius: r),
      );
      x += r * (0.9 + random.nextDouble() * 0.5);
    }
    // Cuerpo hacia abajo para que no se vean "burbujas" sueltas.
    cloud.addRect(Rect.fromLTRB(-80, y, size.width + 80, y + 70 + band * 20));
    final body = Color.lerp(
      const Color(0xFF1C2246),
      const Color(0xFF4A2234),
      band / 2,
    )!.withValues(alpha: 0.55 + band * 0.12);
    canvas.drawPath(
      cloud,
      Paint()..color = _gbOrange.withValues(alpha: 0.18 + band * 0.10),
    );
    canvas.drawPath(cloud.shift(const Offset(0, 5)), Paint()..color = body);
  }
}

void _energyOrb(Canvas canvas, Offset center, double radius, double pulse) {
  canvas.drawCircle(
    center,
    radius * (1.7 + pulse * 0.3),
    Paint()
      ..shader = RadialGradient(
        colors: [_gbOrange.withValues(alpha: 0.35), _gbOrange.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius * 2)),
  );
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.35, -0.4),
        colors: const [Color(0xFFFFF0B0), _gbGold, _gbOrange, Color(0xFFC2410C)],
        stops: const [0, 0.25, 0.7, 1],
      ).createShader(Rect.fromCircle(center: center, radius: radius)),
  );
  // Remolino de energía dentro del orbe (diseño propio).
  final swirl = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = radius * 0.12
    ..strokeCap = StrokeCap.round
    ..color = Colors.white.withValues(alpha: 0.55);
  canvas.drawArc(
    Rect.fromCircle(center: center, radius: radius * 0.55),
    pulse * math.pi * 2,
    math.pi * 1.1,
    false,
    swirl,
  );
  canvas.drawCircle(
    center + Offset(-radius * 0.38, -radius * 0.42),
    radius * 0.18,
    Paint()..color = Colors.white.withValues(alpha: 0.85),
  );
}

void _bolt(Canvas canvas, Offset start, double length, int seed, double alpha) {
  final random = math.Random(seed);
  final path = Path()..moveTo(start.dx, start.dy);
  var point = start;
  const steps = 9;
  for (var i = 0; i < steps; i += 1) {
    point = point + Offset((random.nextDouble() - 0.5) * 60, length / steps);
    path.lineTo(point.dx, point.dy);
  }
  canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeJoin = StrokeJoin.round
      ..color = _gbBolt.withValues(alpha: 0.22 * alpha),
  );
  canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round
      ..color = Colors.white.withValues(alpha: 0.9 * alpha),
  );
}

void paintPowerEnergy(Canvas canvas, Size size, double t, List<_Particle> particles) {
  // Aura que late abajo.
  final pulse = 0.5 + 0.5 * math.sin(t * 2.2);
  final glow = Rect.fromLTWH(0, size.height * 0.6, size.width, size.height * 0.4);
  canvas.drawRect(
    glow,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          _gbOrange.withValues(alpha: 0.10 + 0.10 * pulse),
          _gbOrange.withValues(alpha: 0),
        ],
      ).createShader(glow),
  );
  // Relámpagos cada pocos segundos.
  const period = 2.8;
  final cycle = (t / period).floor();
  final phase = t / period - cycle;
  if (phase < 0.12) {
    final alpha = 1 - phase / 0.12;
    final random = math.Random(cycle);
    _bolt(
      canvas,
      Offset(size.width * (0.1 + random.nextDouble() * 0.8), 0),
      size.height * (0.35 + random.nextDouble() * 0.3),
      cycle,
      alpha,
    );
  }
  // Chispas que suben.
  final spark = Paint();
  for (var i = 0; i < 36; i += 1) {
    final particle = particles[i];
    final progress = (t * particle.speed * 0.08 + particle.phase) % 1.0;
    final x = particle.x * size.width + math.sin(t * particle.sway + i) * 20;
    final y = size.height * (1.04 - progress * 1.1);
    final fade = math.sin(progress * math.pi).clamp(0.0, 1.0);
    spark.color = (i % 4 == 0 ? _gbBolt : _gbGold).withValues(alpha: 0.75 * fade);
    canvas.drawRect(
      Rect.fromCenter(center: Offset(x, y), width: 2, height: 6 + particle.size * 6),
      spark,
    );
  }
  // Orbes de energía flotando.
  for (var i = 0; i < 4; i += 1) {
    final particle = particles[50 + i];
    final bob = math.sin(t * 1.3 + i * 1.7) * 10;
    _energyOrb(
      canvas,
      Offset(
        size.width * (0.12 + particle.x * 0.8),
        size.height * (0.18 + particle.y * 0.6) + bob,
      ),
      10 + particle.size * 8,
      (t * 0.4 + particle.phase) % 1.0,
    );
  }
}

void paintPowerOrnaments(Canvas canvas, Size size, double t, {required bool roomy}) {
  final corner = Offset(size.width - (roomy ? 70 : 46), roomy ? 74 : 54);
  final flicker = (math.sin(t * 9) + 1) / 2;
  final random = math.Random((t * 6).floor());
  final arc = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6
    ..color = _gbBolt.withValues(alpha: 0.4 + flicker * 0.5);
  for (var i = 0; i < 3; i += 1) {
    final angle = random.nextDouble() * math.pi * 2;
    final path = Path()..moveTo(corner.dx, corner.dy);
    var point = corner;
    for (var s = 0; s < 4; s += 1) {
      point = point +
          Offset(math.cos(angle) * 12 + (random.nextDouble() - 0.5) * 10,
              math.sin(angle) * 12 + (random.nextDouble() - 0.5) * 10);
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, arc);
  }
  _energyOrb(
    canvas,
    corner + Offset(0, math.sin(t * 1.5) * 5),
    roomy ? 22 : 16,
    (t * 0.5) % 1.0,
  );
}

void paintPowerMascotFrame(Canvas canvas, Offset center, double t) {
  // Aura de fuego alrededor del ícono.
  const spikes = 16;
  final path = Path();
  for (var i = 0; i <= spikes * 2; i += 1) {
    final angle = i * math.pi / spikes - math.pi / 2;
    final flame = i.isEven
        ? 58 + 8 * math.sin(t * 8 + i * 1.7) + (angle.abs() < 1 ? 6 : 0)
        : 44.0;
    final point = center + Offset(math.cos(angle) * flame, math.sin(angle) * flame);
    if (i == 0) {
      path.moveTo(point.dx, point.dy);
    } else {
      path.lineTo(point.dx, point.dy);
    }
  }
  path.close();
  canvas.drawPath(
    path,
    Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFFFFF4C2), _gbGold, _gbOrange, Color(0x00FF5A1F)],
        stops: [0.55, 0.7, 0.85, 1],
      ).createShader(Rect.fromCircle(center: center, radius: 66)),
  );
  canvas.drawCircle(center, 40, Paint()..color = _gbNavy);
  canvas.drawCircle(
    center,
    40,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = _gbGold,
  );
}

void paintPowerArtworkFrame(Canvas canvas, Rect rect, double border) {
  canvas.drawRect(
    rect.inflate(border * 0.4),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = border * 1.8
      ..color = _gbOrange.withValues(alpha: 0.22),
  );
  final path = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(rect)
    ..addRect(rect.deflate(border));
  canvas.drawPath(
    path,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_gbGold, _gbOrange, _gbFlame, _gbGold],
      ).createShader(rect),
  );
  canvas.drawRect(
    rect.deflate(border),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFF5A1A00),
  );
  // Dos Esferas del Dragón auténticas en esquinas opuestas del marco.
  final orbR = (border * 1.65).clamp(11.0, 22.0);
  _drawDragonBall(
    canvas,
    rect.topLeft + Offset(orbR * 0.55, orbR * 0.55),
    radius: orbR * 0.88,
    stars: 1,
  );
  _drawDragonBall(
    canvas,
    rect.bottomRight - Offset(orbR * 0.55, orbR * 0.55),
    radius: orbR,
    stars: 4,
  );
}

// ---------------------------------------------------------------------------
// Barras de progreso y perillas.
// ---------------------------------------------------------------------------

/// Barra de ladrillos (Pixel Ghost).
class PixelBrickTrackShape extends RoundedRectSliderTrackShape {
  const PixelBrickTrackShape();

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
    final h = rect.height;
    canvas.drawRect(rect.inflate(2), Paint()..color = _pxInk);
    final end = thumbCenter.dx.clamp(rect.left, rect.right);
    final brick = Paint();
    final mortar = Paint()..color = _pxDirtDark;
    for (var x = rect.left; x < rect.right; x += h * 2) {
      final cell = Rect.fromLTWH(x, rect.top, math.min(h * 2, rect.right - x), h);
      brick.color = x < end ? _pxGold : _pxBrick;
      canvas.drawRect(cell, brick);
      canvas.drawRect(Rect.fromLTWH(x, rect.top, 1.5, h), mortar);
    }
  }
}

/// Moneda como perilla (Pixel Ghost).
class PixelCoinThumbShape extends SliderComponentShape {
  const PixelCoinThumbShape();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(18, 26);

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
    _pixelCoin(context.canvas, center, 3.5, 1);
  }
}

/// Rayo de energía (Ghost-Ball).
class EnergyBeamTrackShape extends RoundedRectSliderTrackShape {
  const EnergyBeamTrackShape();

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
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.inflate(2), radius),
      Paint()..color = const Color(0xCC081226),
    );
    final end = thumbCenter.dx.clamp(rect.left, rect.right);
    if (end <= rect.left + 1) return;
    final active = Rect.fromLTRB(rect.left, rect.top, end, rect.bottom);
    canvas.drawRRect(
      RRect.fromRectAndRadius(active.inflate(5), radius),
      Paint()..color = _gbOrange.withValues(alpha: 0.28),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(active, radius),
      Paint()
        ..shader = const LinearGradient(
          colors: [_gbFlame, _gbOrange, _gbGold, Color(0xFFFFF4C2)],
          stops: [0, 0.4, 0.85, 1],
        ).createShader(active),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(active.left, active.top + active.height * 0.3, active.right, active.bottom - active.height * 0.45),
        radius,
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.55),
    );
  }
}

/// Esfera del Dragón de 4 estrellas como perilla (Ghost-Ball).
class EnergyOrbThumbShape extends SliderComponentShape {
  const EnergyOrbThumbShape();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size.square(28);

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
    _drawDragonBall(context.canvas, center, radius: 11.5, stars: 4);
  }
}

/// true si el tema tiene barra de progreso propia.
bool ghostHasCustomSlider(BuildContext context) {
  final theme = GhostVisualTheme.of(context);
  return theme == GhostVisualTheme.metal ||
      theme == GhostVisualTheme.pixel ||
      theme == GhostVisualTheme.ghostBall;
}

/// Estilo de la barra de progreso según el tema.
SliderThemeData ghostSliderTheme(BuildContext context, double trackHeight) {
  final base = SliderTheme.of(context);
  return switch (GhostVisualTheme.of(context)) {
    GhostVisualTheme.pixel => base.copyWith(
      trackHeight: trackHeight,
      trackShape: const PixelBrickTrackShape(),
      thumbShape: const PixelCoinThumbShape(),
      overlayShape: SliderComponentShape.noOverlay,
    ),
    GhostVisualTheme.ghostBall => base.copyWith(
      trackHeight: trackHeight,
      trackShape: const EnergyBeamTrackShape(),
      thumbShape: const EnergyOrbThumbShape(),
      overlayShape: SliderComponentShape.noOverlay,
    ),
    _ => base.copyWith(
      trackHeight: trackHeight,
      trackShape: const MetalLavaTrackShape(),
      thumbShape: const MetalGearThumbShape(),
      overlayShape: SliderComponentShape.noOverlay,
    ),
  };
}

/// Letra con borde grueso (títulos de Pixel Ghost y Ghost-Ball).
TextStyle? arcadeTitleStyle(GhostVisualTheme theme, TextStyle? base) {
  final outline = theme == GhostVisualTheme.pixel
      ? const Color(0xFF1B1B1B)
      : const Color(0xFF5A1A00);
  const d = 2.0;
  return base?.copyWith(
    color: theme == GhostVisualTheme.pixel ? Colors.white : _gbGold,
    fontWeight: FontWeight.w900,
    shadows: [
      for (final o in const [
        Offset(-d, 0),
        Offset(d, 0),
        Offset(0, -d),
        Offset(0, d),
        Offset(-d, -d),
        Offset(d, -d),
        Offset(-d, d),
        Offset(d, d),
      ])
        Shadow(color: outline, offset: o),
      Shadow(
        color: theme == GhostVisualTheme.pixel
            ? const Color(0x66000000)
            : _gbOrange.withValues(alpha: 0.7),
        offset: const Offset(0, 4),
        blurRadius: theme == GhostVisualTheme.pixel ? 0 : 10,
      ),
    ],
  );
}

/// Botones con estilo del tema.
FilledButtonThemeData? arcadeFilledButtons(GhostVisualTheme theme, ThemeData base) {
  final style = base.filledButtonTheme.style ?? const ButtonStyle();
  switch (theme) {
    case GhostVisualTheme.pixel:
      return FilledButtonThemeData(
        style: style.copyWith(
          backgroundColor: const WidgetStatePropertyAll(Color(0xFFE53935)),
          foregroundColor: const WidgetStatePropertyAll(Colors.white),
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(4)),
              side: BorderSide(color: Color(0xFF1B1B1B), width: 2.5),
            ),
          ),
        ),
      );
    case GhostVisualTheme.ghostBall:
      return FilledButtonThemeData(
        style: style.copyWith(
          backgroundColor: const WidgetStatePropertyAll(_gbOrange),
          foregroundColor: const WidgetStatePropertyAll(Color(0xFF2A0E00)),
          shape: const WidgetStatePropertyAll(
            StadiumBorder(side: BorderSide(color: _gbGold, width: 2)),
          ),
        ),
      );
    default:
      return null;
  }
}

/// Dial de moneda amarilla progresiva para el reproductor "Constelación"
/// cuando el tema Pixel Ghost está activo: conforme avanza la aguja (0 -> 1),
/// se va formando una moneda dorada clásica dentro del semicírculo.
void paintPixelCoinDial(
  Canvas canvas,
  Offset pivot,
  double r,
  double shown, {
  required bool scrubbing,
}) {
  final clamped = shown.clamp(0.0, 1.0);
  final innerR = math.max(12.0, r - 18.0);
  final domeRect = Rect.fromCircle(center: pivot, radius: innerR);
  final domePath = Path()
    ..moveTo(pivot.dx - innerR, pivot.dy)
    ..arcTo(domeRect, math.pi, math.pi, false)
    ..close();

  // 1. Silueta base oscura de la moneda por completar.
  canvas.drawPath(
    domePath,
    Paint()
      ..shader = ui.Gradient.radial(
        pivot - Offset(0, innerR * 0.35),
        innerR * 1.12,
        const [Color(0x4D5E4306), Color(0x66261903), Color(0x800B0B0D)],
        const [0.0, 0.62, 1.0],
      ),
  );

  // Aro interior tenue de guía.
  canvas.drawArc(
    Rect.fromCircle(center: pivot, radius: innerR * 0.80),
    math.pi,
    math.pi,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = const Color(0x30FFD54F),
  );
  canvas.drawArc(
    domeRect,
    math.pi,
    math.pi,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x38FFD54F),
  );

  // 2. Cuña progresiva de moneda dorada que se completa con la aguja.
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

    // Cuerpo metálico dorado de la moneda.
    canvas.drawPath(
      domePath,
      Paint()
        ..shader = ui.Gradient.radial(
          pivot - Offset(innerR * 0.18, innerR * 0.52),
          innerR * 1.18,
          const [
            Color(0xF5FFF59D),
            Color(0xF0FFD54F),
            Color(0xE8F59E0B),
            Color(0xD9B45309),
          ],
          const [0.0, 0.38, 0.74, 1.0],
        ),
    );

    // Bisel interior de la moneda (anillo en relieve).
    canvas.drawArc(
      Rect.fromCircle(center: pivot, radius: innerR * 0.82),
      math.pi,
      math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..color = const Color(0x88A14B00),
    );
    canvas.drawArc(
      Rect.fromCircle(center: pivot, radius: innerR * 0.78),
      math.pi,
      math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = const Color(0xB8FFF9C4),
    );

    // Ranura vertical clásica de moneda Mario en la mitad superior.
    final slotRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(pivot.dx, pivot.dy - innerR * 0.52),
        width: innerR * 0.17,
        height: innerR * 0.42,
      ),
      Radius.circular(innerR * 0.05),
    );
    canvas.drawRRect(
      slotRect.shift(const Offset(1.8, 1.8)),
      Paint()..color = const Color(0x888C3B00),
    );
    canvas.drawRRect(
      slotRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(pivot.dx - innerR * 0.08, pivot.dy - innerR * 0.72),
          Offset(pivot.dx + innerR * 0.08, pivot.dy - innerR * 0.30),
          const [Color(0xFFFFFDE7), Color(0xFFFFD54F), Color(0xFFD97706)],
        ),
    );
    canvas.drawRRect(
      slotRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xAA78350F),
    );

    // Brillo diagonal especular de la moneda.
    final sheen = Path()
      ..moveTo(pivot.dx - innerR * 0.65, pivot.dy - innerR * 0.95)
      ..lineTo(pivot.dx - innerR * 0.35, pivot.dy - innerR * 0.95)
      ..lineTo(pivot.dx - innerR * 0.85, pivot.dy - innerR * 0.15)
      ..lineTo(pivot.dx - innerR * 1.05, pivot.dy - innerR * 0.15)
      ..close();
    canvas.drawPath(sheen, Paint()..color = const Color(0x38FFFFFF));

    // Destellos de estrella dorados.
    final sparkPaint = Paint()..color = const Color(0xE6FFFDE7);
    for (final s in [
      (Offset(pivot.dx - innerR * 0.38, pivot.dy - innerR * 0.62), 4.5),
      (Offset(pivot.dx + innerR * 0.36, pivot.dy - innerR * 0.56), 3.8),
    ]) {
      final c = s.$1;
      final d = s.$2;
      canvas.drawLine(c - Offset(d, 0), c + Offset(d, 0), sparkPaint..strokeWidth = 1.3);
      canvas.drawLine(c - Offset(0, d), c + Offset(0, d), sparkPaint..strokeWidth = 1.3);
    }

    // Sombra suave abajo para que la hora (2:53 / -0:05) siempre se lea nítida.
    canvas.drawRect(
      Rect.fromLTWH(
        pivot.dx - innerR,
        pivot.dy - innerR * 0.46,
        innerR * 2,
        innerR * 0.48,
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, pivot.dy - innerR * 0.46),
          Offset(0, pivot.dy),
          const [Color(0x001A1002), Color(0xC2140B02)],
        ),
    );

    canvas.restore();

    // Arco dorado luminoso siguiendo la aguja.
    canvas.drawArc(
      domeRect,
      math.pi,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x66FFD54F)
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
        ..color = const Color(0xF5FFF176),
    );
  }

  // 3. Marcas del reloj alrededor de la moneda.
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
        ? (isMajor ? const Color(0xFAFFF176) : const Color(0xB8FFD54F))
        : Colors.white.withValues(alpha: isMajor ? 0.36 : 0.18);
    canvas.drawLine(from, to, paint);
  }

  // 4. Aguja dorada brillante.
  final a = math.pi * (1 - clamped);
  final dir = Offset(math.cos(a), -math.sin(a));
  final foot = pivot + dir * (r * 0.72);
  final tip = pivot + dir * (r + 7);
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0x99FFD54F)
      ..strokeWidth = scrubbing ? 6.0 : 4.5
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0xFFFFF9C4)
      ..strokeWidth = scrubbing ? 2.5 : 1.9
      ..strokeCap = StrokeCap.round,
  );
  canvas.drawCircle(
    foot,
    4.6,
    Paint()
      ..color = const Color(0x99FFC107)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawCircle(foot, 2.8, Paint()..color = const Color(0xFFFFFFFF));
}

/// Dibuja una estrella roja de 5 puntas típica de las Esferas del Dragón.
void _drawDragonStar(Canvas canvas, Offset center, double radius, {Color color = const Color(0xFFD50000)}) {
  final path = Path();
  const points = 5;
  final innerR = radius * 0.44;
  for (var i = 0; i < points * 2; i += 1) {
    final angle = -math.pi / 2 + i * math.pi / points;
    final r = i.isEven ? radius : innerR;
    final p = center + Offset(math.cos(angle) * r, math.sin(angle) * r);
    if (i == 0) {
      path.moveTo(p.dx, p.dy);
    } else {
      path.lineTo(p.dx, p.dy);
    }
  }
  path.close();
  canvas.drawPath(
    path,
    Paint()
      ..color = const Color(0x557A0000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
  );
  canvas.drawPath(path, Paint()..color = color);
}

/// Dibuja una Esfera del Dragón cristalina (ámbar-naranja, brillo especular y
/// estrellas rojas de 5 puntas en su interior).
void _drawDragonBall(
  Canvas canvas,
  Offset center, {
  required double radius,
  required int stars,
}) {
  // Aura dorada exterior.
  canvas.drawCircle(
    center,
    radius * 1.48,
    Paint()
      ..shader = ui.Gradient.radial(
        center,
        radius * 1.48,
        const [Color(0x66FF9800), Color(0x00FF9800)],
      ),
  );

  // Cuerpo de cristal naranja-dorado.
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..shader = ui.Gradient.radial(
        center - Offset(radius * 0.28, radius * 0.30),
        radius * 1.28,
        const [
          Color(0xFFFFF59D),
          Color(0xFFFFCA28),
          Color(0xFFFF8F00),
          Color(0xFFE65100),
          Color(0xFFB72C00),
        ],
        const [0.0, 0.28, 0.62, 0.88, 1.0],
      ),
  );

  // Estrellas rojas distribuidas dentro de la esfera.
  final starR = radius * (stars <= 1 ? 0.36 : (stars <= 4 ? 0.22 : 0.17));
  final offsets = switch (stars) {
    1 => const [Offset(0, 0)],
    2 => [Offset(-radius * 0.28, -radius * 0.12), Offset(radius * 0.28, radius * 0.14)],
    3 => [
        Offset(0, -radius * 0.32),
        Offset(-radius * 0.30, radius * 0.22),
        Offset(radius * 0.30, radius * 0.22),
      ],
    4 => [
        Offset(-radius * 0.26, -radius * 0.26),
        Offset(radius * 0.28, -radius * 0.14),
        Offset(-radius * 0.22, radius * 0.26),
        Offset(radius * 0.24, radius * 0.30),
      ],
    _ => [
        Offset(0, 0),
        for (var i = 0; i < 6; i += 1)
          Offset(
            math.cos(-math.pi / 2 + i * math.pi / 3) * radius * 0.44,
            math.sin(-math.pi / 2 + i * math.pi / 3) * radius * 0.44,
          ),
      ],
  };
  for (final o in offsets) {
    _drawDragonStar(canvas, center + o, starR);
  }

  // Brillo cristalino superior izquierdo.
  canvas.drawOval(
    Rect.fromCenter(
      center: center - Offset(radius * 0.34, radius * 0.36),
      width: radius * 0.56,
      height: radius * 0.32,
    ),
    Paint()..color = const Color(0xCCFFFFFF),
  );

  // Borde sutil de cristal.
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0x99FFF59D),
  );
}

/// Dial de Esfera del Dragón progresiva para el reproductor "Constelación"
/// cuando el tema Ghost-Ball está activo: conforme avanza la aguja (0 -> 1),
/// se va formando la Esfera de 4 estrellas dentro del semicírculo.
void paintGhostBallDragonDial(
  Canvas canvas,
  Offset pivot,
  double r,
  double shown, {
  required bool scrubbing,
}) {
  final clamped = shown.clamp(0.0, 1.0);
  final innerR = math.max(12.0, r - 18.0);
  final domeRect = Rect.fromCircle(center: pivot, radius: innerR);
  final domePath = Path()
    ..moveTo(pivot.dx - innerR, pivot.dy)
    ..arcTo(domeRect, math.pi, math.pi, false)
    ..close();

  // 1. Silueta oscura cristalina de la esfera esperando completarse.
  canvas.drawPath(
    domePath,
    Paint()
      ..shader = ui.Gradient.radial(
        pivot - Offset(0, innerR * 0.35),
        innerR * 1.15,
        const [Color(0x4D5E2600), Color(0x66240D02), Color(0x80090B12)],
        const [0.0, 0.62, 1.0],
      ),
  );
  canvas.drawArc(
    domeRect,
    math.pi,
    math.pi,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x38FFB74D),
  );

  // 2. Cuña progresiva de la Esfera del Dragón de 4 estrellas.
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

    // Cristal ámbar-naranja luminoso.
    canvas.drawPath(
      domePath,
      Paint()
        ..shader = ui.Gradient.radial(
          pivot - Offset(innerR * 0.22, innerR * 0.56),
          innerR * 1.18,
          const [
            Color(0xF5FFF59D),
            Color(0xF2FFB300),
            Color(0xEBFF6F00),
            Color(0xD9BF360C),
          ],
          const [0.0, 0.36, 0.74, 1.0],
        ),
    );

    // 4 estrellas rojas de 5 puntas ubicadas en la zona superior/media
    // para que aparezcan con la aguja y no estorben el reloj de abajo.
    final starR = innerR * 0.125;
    final stars = [
      Offset(pivot.dx - innerR * 0.42, pivot.dy - innerR * 0.48),
      Offset(pivot.dx - innerR * 0.14, pivot.dy - innerR * 0.72),
      Offset(pivot.dx + innerR * 0.16, pivot.dy - innerR * 0.68),
      Offset(pivot.dx + innerR * 0.42, pivot.dy - innerR * 0.46),
    ];
    for (final s in stars) {
      _drawDragonStar(canvas, s, starR, color: const Color(0xFFE50914));
    }

    // Reflejo cristalino superior.
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(pivot.dx - innerR * 0.36, pivot.dy - innerR * 0.74),
        width: innerR * 0.46,
        height: innerR * 0.20,
      ),
      Paint()..color = const Color(0x66FFFFFF),
    );

    // Sombra suave abajo para que la hora (2:53 / -0:05) se lea nítida.
    canvas.drawRect(
      Rect.fromLTWH(
        pivot.dx - innerR,
        pivot.dy - innerR * 0.46,
        innerR * 2,
        innerR * 0.48,
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, pivot.dy - innerR * 0.46),
          Offset(0, pivot.dy),
          const [Color(0x001A0900), Color(0xC4120702)],
        ),
    );

    canvas.restore();

    // Arco de energía dorada siguiendo la aguja.
    canvas.drawArc(
      domeRect,
      math.pi,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x66FF9800)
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
        ..color = const Color(0xFAFFE082),
    );
  }

  // 3. Marcas del reloj alrededor de la esfera.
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
        ? (isMajor ? const Color(0xFAFFE082) : const Color(0xB8FFA726))
        : Colors.white.withValues(alpha: isMajor ? 0.36 : 0.18);
    canvas.drawLine(from, to, paint);
  }

  // 4. Aguja de energía naranja-dorada.
  final a = math.pi * (1 - clamped);
  final dir = Offset(math.cos(a), -math.sin(a));
  final foot = pivot + dir * (r * 0.72);
  final tip = pivot + dir * (r + 7);
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0x99FF8F00)
      ..strokeWidth = scrubbing ? 6.0 : 4.5
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0xFFFFF8E1)
      ..strokeWidth = scrubbing ? 2.5 : 1.9
      ..strokeCap = StrokeCap.round,
  );
  canvas.drawCircle(
    foot,
    4.6,
    Paint()
      ..color = const Color(0x99FF6D00)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawCircle(foot, 2.8, Paint()..color = const Color(0xFFFFFFFF));
}
