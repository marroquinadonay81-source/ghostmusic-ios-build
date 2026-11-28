part of 'ghost_themes.dart';

// Tema "Blanco y negro": negro puro, blanco y una tipografía con serifa.
// Minimalista a propósito: sin dibujos grandes, solo polvo de estrellas muy
// tenue, líneas finas y mucha luz sobre negro.

void paintNoirBackdrop(Canvas canvas, Size size) {
  final rect = Offset.zero & size;
  canvas.drawRect(rect, Paint()..color = Colors.black);
  // Un poco de luz arriba, como un foco sobre un escenario negro.
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.radial(
        Offset(size.width * 0.5, -size.height * 0.08),
        size.longestSide * 0.75,
        const [Color(0x16FFFFFF), Color(0x00000000)],
      ),
  );
  // Línea de horizonte finísima.
  canvas.drawLine(
    Offset(size.width * 0.12, size.height * 0.92),
    Offset(size.width * 0.88, size.height * 0.92),
    Paint()
      ..color = const Color(0x14FFFFFF)
      ..strokeWidth = 1,
  );
}

final List<Offset> _noirDust = List<Offset>.generate(64, (i) {
  final r = math.Random(i * 7919 + 2026);
  return Offset(r.nextDouble(), r.nextDouble());
});

void paintNoirMotion(Canvas canvas, Size size, double t) {
  final paint = Paint();
  for (var i = 0; i < _noirDust.length; i += 1) {
    final p = _noirDust[i];
    final twinkle = 0.55 + 0.45 * math.sin(t * 0.8 + i * 1.7);
    final y = (p.dy * size.height - t * (4 + (i % 5))) % size.height;
    final x = p.dx * size.width;
    final radius = 0.5 + (i % 4) * 0.35;
    paint.color = Colors.white.withValues(alpha: (0.05 + (i % 7) * 0.025) * twinkle);
    canvas.drawCircle(Offset(x, y < 0 ? y + size.height : y), radius, paint);
    // Algunas son "cruces de luz", como estrellas.
    if (i % 13 == 0) {
      final c = Offset(x, y < 0 ? y + size.height : y);
      final glow = Paint()
        ..color = Colors.white.withValues(alpha: 0.18 * twinkle)
        ..strokeWidth = 0.7;
      canvas.drawLine(c - const Offset(5, 0), c + const Offset(5, 0), glow);
      canvas.drawLine(c - const Offset(0, 5), c + const Offset(0, 5), glow);
    }
  }
}

void paintNoirMascotFrame(Canvas canvas, Offset center, double t) {
  final pulse = (math.sin(t * 1.6) + 1) / 2;
  canvas.drawCircle(
    center,
    42,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.55 + 0.25 * pulse),
  );
  canvas.drawCircle(
    center,
    47 + pulse * 2,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = Colors.white.withValues(alpha: 0.18),
  );
}

void paintNoirArtworkFrame(Canvas canvas, Rect rect, double border) {
  canvas.drawRect(
    rect.deflate(0.5),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x66FFFFFF),
  );
  // Esquinas finas tipo marco de galería.
  final corner = Paint()
    ..color = Colors.white
    ..strokeWidth = 1.4;
  const l = 14.0;
  for (final c in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
    final sx = c.dx == rect.left ? 1.0 : -1.0;
    final sy = c.dy == rect.top ? 1.0 : -1.0;
    final o = c + Offset(-sx * 3, -sy * 3);
    canvas.drawLine(o, o + Offset(sx * l, 0), corner);
    canvas.drawLine(o, o + Offset(0, sy * l), corner);
  }
}
