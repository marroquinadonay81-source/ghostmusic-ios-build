part of 'ghost_themes.dart';

// Tema "Girasoles": campo de girasoles al atardecer con mariposas que vuelan,
// pétalos que caen y flores que se mecen. Dibujado a mano (original).

const _sfYellow = Color(0xFFFFC21A);
const _sfGold = Color(0xFFF59E0B);
const _sfBrown = Color(0xFF5B3413);
const _sfSeed = Color(0xFF3B2210);
const _sfLeaf = Color(0xFF4E9F3D);
const _sfLeafDark = Color(0xFF2F6B2A);

/// Fondo fijo: cielo cálido, sol, colinas y la línea del campo.
void paintSunflowerSky(Canvas canvas, Size size) {
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF8FD3FF),
          Color(0xFFCDEBFF),
          Color(0xFFFFE7B0),
          Color(0xFFFFD27A),
        ],
        stops: [0, 0.42, 0.72, 1],
      ).createShader(rect),
  );
  // Sol suave
  final sun = Offset(size.width * 0.82, size.height * 0.18);
  canvas.drawCircle(
    sun,
    size.shortestSide * 0.32,
    Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFFFF3C4).withValues(alpha: 0.9),
          const Color(0xFFFFE08A).withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: sun, radius: size.shortestSide * 0.32)),
  );
  canvas.drawCircle(sun, size.shortestSide * 0.07, Paint()..color = const Color(0xFFFFF6D6));
  // Colinas
  for (var i = 0; i < 3; i++) {
    final base = size.height * (0.66 + i * 0.07);
    final path = Path()..moveTo(0, size.height);
    for (double x = 0; x <= size.width; x += 12) {
      path.lineTo(
        x,
        base + math.sin(x / size.width * math.pi * (1.4 + i) + i * 1.3) * (22 - i * 4),
      );
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Color.lerp(
          const Color(0xFF9BD27A),
          const Color(0xFF3F8E3A),
          i / 2,
        )!,
    );
  }
  // Girasoles lejanos (puntitos amarillos en el campo)
  final random = math.Random(11);
  for (var i = 0; i < 120; i++) {
    final x = random.nextDouble() * size.width;
    final y = size.height * (0.74 + random.nextDouble() * 0.24);
    final r = 2.0 + (y / size.height - 0.74) * 22;
    canvas.drawCircle(Offset(x, y), r, Paint()..color = _sfYellow);
    canvas.drawCircle(Offset(x, y), r * 0.4, Paint()..color = _sfBrown);
  }
}

/// Dibuja un girasol completo (cabeza con pétalos y semillas).
void _sunflowerHead(Canvas canvas, Offset c, double r, double spin) {
  final petal = Paint()..color = _sfYellow;
  final petalDark = Paint()..color = _sfGold;
  for (var layer = 0; layer < 2; layer++) {
    final count = 16;
    for (var i = 0; i < count; i++) {
      final a = spin + (i + layer * 0.5) / count * math.pi * 2;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(a);
      final rr = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(r * (layer == 0 ? 0.95 : 0.8), 0),
          width: r * 0.9,
          height: r * 0.32,
        ),
        Radius.circular(r * 0.16),
      );
      canvas.drawRRect(rr, layer == 0 ? petalDark : petal);
      canvas.restore();
    }
  }
  canvas.drawCircle(c, r * 0.56, Paint()..color = _sfBrown);
  final seed = Paint()..color = _sfSeed;
  for (var i = 0; i < 40; i++) {
    final a = i * 2.39996;
    final d = math.sqrt(i / 40) * r * 0.48;
    canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * d, r * 0.045, seed);
  }
}

void _butterfly(Canvas canvas, Offset c, double size, double flap, Color color) {
  final wing = Paint()..color = color;
  final dark = Paint()..color = Color.lerp(color, Colors.black, 0.45)!;
  final open = 0.35 + 0.65 * flap.abs();
  for (final side in [-1.0, 1.0]) {
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(side * open, 1);
    final upper = Path()
      ..moveTo(0, 0)
      ..cubicTo(size * 0.2, -size * 0.9, size * 1.1, -size * 0.8, size * 0.9, -size * 0.1)
      ..close();
    final lower = Path()
      ..moveTo(0, 0)
      ..cubicTo(size * 0.7, size * 0.1, size * 0.8, size * 0.8, size * 0.2, size * 0.6)
      ..close();
    canvas.drawPath(upper, wing);
    canvas.drawPath(lower, wing);
    canvas.drawCircle(Offset(size * 0.55, -size * 0.45), size * 0.12, dark);
    canvas.restore();
  }
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: size * 0.14, height: size * 0.9),
      Radius.circular(size * 0.07),
    ),
    Paint()..color = const Color(0xFF2A1A10),
  );
}

const _butterflyColors = [
  Color(0xFFFF8A3D),
  Color(0xFF6EC6FF),
  Color(0xFFFF6FAE),
  Color(0xFFB98CFF),
  Color(0xFFFFE066),
];

/// Movimiento: mariposas, pétalos que caen y girasoles que se mecen.
void paintSunflowerMotion(Canvas canvas, Size size, double t, List<_Particle> particles) {
  // Girasoles grandes al frente que se mecen
  final stems = [0.025, 0.975];
  for (var i = 0; i < stems.length; i++) {
    final baseX = size.width * stems[i];
    final sway = math.sin(t * 0.9 + i * 1.3) * 10;
    final top = Offset(baseX + sway, size.height * 0.86);
    final stem = Paint()
      ..color = _sfLeafDark
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..moveTo(baseX, size.height + 10)
      ..quadraticBezierTo(baseX + sway * 0.3, size.height * 0.88, top.dx, top.dy);
    canvas.drawPath(path, stem);
    final leaf = Path()
      ..moveTo(baseX + sway * 0.2, size.height * 0.9)
      ..quadraticBezierTo(baseX + 40, size.height * 0.84, baseX + 52, size.height * 0.88)
      ..quadraticBezierTo(baseX + 30, size.height * 0.92, baseX + sway * 0.2, size.height * 0.9);
    canvas.drawPath(leaf, Paint()..color = _sfLeaf);
    _sunflowerHead(canvas, top, 22, math.sin(t * 0.4 + i) * 0.1);
  }
  // Pétalos que caen
  final random = math.Random(5);
  final petal = Paint()..color = _sfYellow.withValues(alpha: 0.85);
  for (var i = 0; i < 18; i++) {
    final speed = 14 + random.nextDouble() * 20;
    final x0 = random.nextDouble() * size.width;
    final y = (random.nextDouble() * size.height + t * speed) % (size.height + 20) - 10;
    final x = x0 + math.sin(t * 1.2 + i) * 24;
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(t * 1.5 + i);
    canvas.drawOval(const Rect.fromLTWH(-6, -2.5, 12, 5), petal);
    canvas.restore();
  }
  // Mariposas
  for (var i = 0; i < 5; i++) {
    final speed = 0.05 + i * 0.012;
    final px = ((t * speed + i * 0.23) % 1.2) - 0.1;
    final x = px * size.width;
    final y = size.height * (0.25 + 0.12 * i) +
        math.sin(t * (1.1 + i * 0.2) + i) * 40 +
        math.sin(t * 3 + i) * 8;
    final flap = math.sin(t * (9 + i));
    _butterfly(canvas, Offset(x, y), 12.0 + (i % 3) * 3, flap, _butterflyColors[i]);
  }
}

/// Adornos de la esquina: un girasol y una mariposa posada.
void paintSunflowerOrnaments(Canvas canvas, Size size, double t, {required bool roomy}) {
  final r = roomy ? 30.0 : 22.0;
  final c = Offset(size.width - r * 1.6, (roomy ? 92.0 : 68.0) + math.sin(t * 1.2) * 2);
  _sunflowerHead(canvas, c, r, t * 0.15);
  _butterfly(
    canvas,
    c + Offset(-r * 1.2, -r * 0.8),
    roomy ? 11 : 8,
    math.sin(t * 6) * 0.6,
    _butterflyColors[1],
  );
}

/// Marco del mascota/logo: anillo de pétalos que gira despacio.
void paintSunflowerMascotFrame(Canvas canvas, Offset center, double t) {
  final petal = Paint()..color = _sfYellow;
  final petalDark = Paint()..color = _sfGold;
  for (var i = 0; i < 20; i++) {
    final a = t * 0.3 + i / 20 * math.pi * 2;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(a);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: const Offset(52, 0), width: 22, height: 10),
        const Radius.circular(5),
      ),
      i.isEven ? petal : petalDark,
    );
    canvas.restore();
  }
  canvas.drawCircle(
    center,
    44,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = _sfBrown,
  );
  final fx = center + Offset(math.cos(t * 0.8) * 58, math.sin(t * 0.8) * 58);
  _butterfly(canvas, fx, 9, math.sin(t * 8), _butterflyColors[2]);
}

/// Marco de la portada: borde de pétalos alrededor.
void paintSunflowerArtworkFrame(Canvas canvas, Rect rect, double border) {
  final outer = RRect.fromRectAndRadius(rect.inflate(border * 0.3), Radius.circular(border * 1.4));
  canvas.drawRRect(
    outer,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = border * 0.7
      ..color = _sfGold,
  );
  final petal = Paint()..color = _sfYellow;
  final step = border * 3.2;
  void petalAt(Offset p, double angle) {
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(angle);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: border * 1.6, height: border * 0.7),
      petal,
    );
    canvas.restore();
  }

  for (double x = rect.left; x <= rect.right; x += step) {
    petalAt(Offset(x, rect.top - border * 0.3), 0.3);
    petalAt(Offset(x, rect.bottom + border * 0.3), -0.3);
  }
  for (double y = rect.top; y <= rect.bottom; y += step) {
    petalAt(Offset(rect.left - border * 0.3, y), math.pi / 2 + 0.3);
    petalAt(Offset(rect.right + border * 0.3, y), math.pi / 2 - 0.3);
  }
  for (final corner in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
    _sunflowerHead(canvas, corner, border * 1.3, 0);
  }
}
