part of 'ghost_themes.dart';

// Tema "Fantasma": atmósfera espectral oscura con niebla verde-agua,
// telarañas en las esquinas y orillas de cada portada, fantasmas translúcidos,
// murciélagos y calabazas brillantes. Nunca altera las carátulas originales.

final List<_PhantomMote> _phantomMotes = List<_PhantomMote>.generate(44, (i) {
  final r = math.Random(i * 6133 + 1313);
  return _PhantomMote(
    x: r.nextDouble(),
    y: r.nextDouble(),
    radius: 0.9 + r.nextDouble() * 2.0,
    speed: 6.0 + r.nextDouble() * 14.0,
    phase: r.nextDouble() * math.pi * 2,
    drift: 6.0 + r.nextDouble() * 14.0,
  );
});

class _PhantomMote {
  const _PhantomMote({
    required this.x,
    required this.y,
    required this.radius,
    required this.speed,
    required this.phase,
    required this.drift,
  });

  final double x;
  final double y;
  final double radius;
  final double speed;
  final double phase;
  final double drift;
}

void paintPhantomBackdrop(Canvas canvas, Size size) {
  final rect = Offset.zero & size;

  // Fondo nocturno espectral verde-pizarra muy oscuro.
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        const [
          Color(0xFF0A1416),
          Color(0xFF102023),
          Color(0xFF0B1618),
          Color(0xFF060C0E),
        ],
        const [0.0, 0.36, 0.72, 1.0],
      ),
  );

  // Resplandor lunar / espectral suave arriba.
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.radial(
        Offset(size.width * 0.52, size.height * 0.14),
        size.longestSide * 0.68,
        const [
          Color(0x288CFFDA),
          Color(0x12398E7E),
          Color(0x00000000),
        ],
        const [0.0, 0.45, 1.0],
      ),
  );

  // Niebla baja y envolvente en el tercio inferior.
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.radial(
        Offset(size.width * 0.5, size.height * 0.94),
        size.width * 0.95,
        const [
          Color(0x2A7CEBD0),
          Color(0x142A5E5B),
          Color(0x00000000),
        ],
        const [0.0, 0.52, 1.0],
      ),
  );

  // Bruma lateral tenue para dar profundidad sin molestar la lectura.
  canvas.drawOval(
    Rect.fromCenter(
      center: Offset(size.width * 0.14, size.height * 0.48),
      width: size.width * 0.72,
      height: size.height * 0.32,
    ),
    Paint()
      ..color = const Color(0x0D9FFFD9)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 42),
  );
  canvas.drawOval(
    Rect.fromCenter(
      center: Offset(size.width * 0.88, size.height * 0.62),
      width: size.width * 0.66,
      height: size.height * 0.28,
    ),
    Paint()
      ..color = const Color(0x0B7CEBD0)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 38),
  );

  // Telarañas fijas de fondo en las esquinas superiores.
  final cornerSpan = (size.shortestSide * 0.26).clamp(72.0, 150.0);
  _drawCornerCobweb(
    canvas,
    anchor: Offset.zero,
    radius: cornerSpan,
    startAngle: 0.0,
    endAngle: math.pi / 2,
    spokes: 7,
    rings: 5,
    color: const Color(0x36D7FFF1),
    strokeWidth: 0.95,
  );
  _drawCornerCobweb(
    canvas,
    anchor: Offset(size.width, 0),
    radius: cornerSpan * 1.08,
    startAngle: math.pi / 2,
    endAngle: math.pi,
    spokes: 7,
    rings: 5,
    color: const Color(0x3AD7FFF1),
    strokeWidth: 0.95,
  );
}

void paintPhantomMotion(Canvas canvas, Size size, double t) {
  // Esporas / luces espectrales flotando suavemente sobre el fondo ilustrado.
  final motePaint = Paint();
  for (var i = 0; i < _phantomMotes.length; i += 1) {
    final m = _phantomMotes[i];
    final rawY = (m.y * size.height - t * m.speed) % size.height;
    final y = rawY < 0 ? rawY + size.height : rawY;
    final x = m.x * size.width + math.sin(t * 0.7 + m.phase) * m.drift;
    final twinkle = 0.45 + 0.55 * math.sin(t * 1.4 + m.phase);
    final alpha = (0.08 + (i % 5) * 0.025) * twinkle;
    motePaint.color = const Color(0xFF9FFFD9).withValues(alpha: alpha);
    canvas.drawCircle(Offset(x, y), m.radius, motePaint);
  }
}

void paintPhantomOrnaments(
  Canvas canvas,
  Size size,
  double t, {
  required bool roomy,
}) {
  // Los fondos ilustrados del tema Fantasma ya incluyen las telarañas,
  // arañas, fantasmas, murciélagos y calabazas.
}

void paintPhantomMascotFrame(Canvas canvas, Offset center, double t) {
  final pulse = (math.sin(t * 1.8) + 1) / 2;
  canvas.drawCircle(
    center,
    46,
    Paint()
      ..color = const Color(0xFF8CFFDA).withValues(alpha: 0.14 + 0.10 * pulse)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
  );
  canvas.drawCircle(
    center,
    42,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0xFF9FFFD9).withValues(alpha: 0.62 + 0.24 * pulse),
  );
  canvas.drawCircle(
    center,
    47 + pulse * 2.5,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0xFF8CFFDA).withValues(alpha: 0.24),
  );
}

/// Marco de telarañas y aura espectral para la carátula del reproductor.
/// Mantiene el centro de la portada 100% limpio y sin modificar la imagen.
void paintPhantomArtworkFrame(Canvas canvas, Rect rect, double border) {
  final radius = (rect.shortestSide * 0.065).clamp(12.0, 22.0);
  final rrect = RRect.fromRectAndRadius(rect.deflate(0.8), Radius.circular(radius));

  // Aura espectral verde-agua muy suave rodeando el borde exterior.
  canvas.drawRRect(
    rrect.inflate(2.0),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..color = const Color(0x388CFFDA)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
  );

  // Recortamos las telarañas al borde redondeado de la portada para que
  // abracen las esquinas y orillas de forma natural.
  canvas.save();
  canvas.clipRRect(rrect);

  // Niebla finísima solo en el borde inferior de la portada.
  canvas.drawRect(
    Rect.fromLTWH(rect.left, rect.bottom - rect.height * 0.14, rect.width, rect.height * 0.14),
    Paint()
      ..shader = ui.Gradient.linear(
        Offset(0, rect.bottom),
        Offset(0, rect.bottom - rect.height * 0.14),
        const [Color(0x368CFFDA), Color(0x008CFFDA)],
      ),
  );

  final webSize = (rect.shortestSide * 0.30).clamp(44.0, 96.0);

  // Esquina superior izquierda
  _drawCornerCobweb(
    canvas,
    anchor: rect.topLeft,
    radius: webSize * 0.88,
    startAngle: 0.0,
    endAngle: math.pi / 2,
    spokes: 6,
    rings: 4,
    color: const Color(0x8CE3FFF6),
    strokeWidth: 1.05,
  );

  // Esquina superior derecha
  _drawCornerCobweb(
    canvas,
    anchor: rect.topRight,
    radius: webSize * 0.95,
    startAngle: math.pi / 2,
    endAngle: math.pi,
    spokes: 7,
    rings: 4,
    color: const Color(0x99E3FFF6),
    strokeWidth: 1.05,
  );

  // Esquina inferior izquierda (un poco más protagónica, con arañita en el hilo)
  _drawCornerCobweb(
    canvas,
    anchor: rect.bottomLeft,
    radius: webSize * 1.08,
    startAngle: -math.pi / 2,
    endAngle: 0.0,
    spokes: 7,
    rings: 5,
    color: const Color(0xA6E8FFF8),
    strokeWidth: 1.15,
  );

  // Esquina inferior derecha
  _drawCornerCobweb(
    canvas,
    anchor: rect.bottomRight,
    radius: webSize * 0.92,
    startAngle: math.pi,
    endAngle: math.pi * 1.5,
    spokes: 6,
    rings: 4,
    color: const Color(0x94E3FFF6),
    strokeWidth: 1.05,
  );

  // Hilo fino de seda recorriendo las orillas para unir las esquinas.
  final edgeWebPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.85
    ..color = const Color(0x55D7FFF1);
  final topSag = Path()
    ..moveTo(rect.left + webSize * 0.55, rect.top + 1)
    ..quadraticBezierTo(
      rect.center.dx,
      rect.top + 10,
      rect.right - webSize * 0.60,
      rect.top + 1,
    );
  canvas.drawPath(topSag, edgeWebPaint);

  // Arañita pequeña colgando cerca de la esquina superior izquierda.
  _drawHangingSpider(
    canvas,
    anchor: Offset(rect.left + webSize * 0.42, rect.top + 2),
    length: (rect.shortestSide * 0.11).clamp(16.0, 28.0),
    radius: 2.8,
    alpha: 0.78,
  );

  canvas.restore();

  // Borde fino espectral para rematar la portada.
  canvas.drawRRect(
    rrect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..color = const Color(0x889FFFD9),
  );
}

/// Marco sutil con telarañas en las esquinas para tarjetas y portada destacada de Inicio.
void paintPhantomCardFrame(Canvas canvas, Rect rect) {
  final radius = (rect.shortestSide * 0.08).clamp(10.0, 18.0);
  final rrect = RRect.fromRectAndRadius(rect.deflate(0.6), Radius.circular(radius));

  canvas.save();
  canvas.clipRRect(rrect);

  final webSize = (rect.shortestSide * 0.28).clamp(24.0, 56.0);
  _drawCornerCobweb(
    canvas,
    anchor: rect.topRight,
    radius: webSize,
    startAngle: math.pi / 2,
    endAngle: math.pi,
    spokes: 5,
    rings: 3,
    color: const Color(0x78D7FFF1),
    strokeWidth: 0.9,
  );
  _drawCornerCobweb(
    canvas,
    anchor: rect.bottomLeft,
    radius: webSize * 0.95,
    startAngle: -math.pi / 2,
    endAngle: 0.0,
    spokes: 5,
    rings: 3,
    color: const Color(0x70D7FFF1),
    strokeWidth: 0.9,
  );

  canvas.restore();

  canvas.drawRRect(
    rrect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..color = const Color(0x668CFFDA),
  );
}

/// Dibuja una telaraña orgánica anclada a una esquina con hilos radiales y
/// arcos colgantes (curvas de Bézier hacia el ancla).
void _drawCornerCobweb(
  Canvas canvas, {
  required Offset anchor,
  required double radius,
  required double startAngle,
  required double endAngle,
  required int spokes,
  required int rings,
  required Color color,
  required double strokeWidth,
}) {
  final spokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeCap = StrokeCap.round
    ..color = color;
  final ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth * 0.85
    ..strokeCap = StrokeCap.round
    ..color = color.withValues(alpha: (color.a * 0.82).clamp(0.0, 1.0));

  final angles = List<double>.generate(
    spokes,
    (i) => startAngle + (endAngle - startAngle) * (i / (spokes - 1)),
  );

  // Hilos radiales principales.
  for (var i = 0; i < angles.length; i += 1) {
    final a = angles[i];
    final lenFactor = i == 0 || i == angles.length - 1
        ? 1.0
        : (0.86 + 0.14 * math.sin(i * 1.3).abs());
    final end = anchor + Offset(math.cos(a), math.sin(a)) * (radius * lenFactor);
    canvas.drawLine(anchor, end, spokePaint);
  }

  // Anillos concéntricos con ligera curvatura colgante hacia el centro.
  for (var r = 1; r <= rings; r += 1) {
    final frac = (r / (rings + 0.35));
    final dist = radius * frac;
    final path = Path();
    for (var i = 0; i < angles.length - 1; i += 1) {
      final a1 = angles[i];
      final a2 = angles[i + 1];
      final p1 = anchor + Offset(math.cos(a1), math.sin(a1)) * dist;
      final p2 = anchor + Offset(math.cos(a2), math.sin(a2)) * dist;
      final midAngle = (a1 + a2) / 2;
      final sagDist = dist * 0.82;
      final ctrl = anchor + Offset(math.cos(midAngle), math.sin(midAngle)) * sagDist;
      if (i == 0) {
        path.moveTo(p1.dx, p1.dy);
      }
      path.quadraticBezierTo(ctrl.dx, ctrl.dy, p2.dx, p2.dy);
    }
    canvas.drawPath(path, ringPaint);
  }
}

void _drawHangingSpider(
  Canvas canvas, {
  required Offset anchor,
  required double length,
  required double radius,
  required double alpha,
}) {
  final bodyCenter = Offset(anchor.dx, anchor.dy + length);
  final threadPaint = Paint()
    ..color = const Color(0xFFD7FFF1).withValues(alpha: alpha * 0.65)
    ..strokeWidth = 0.75;
  canvas.drawLine(anchor, bodyCenter - Offset(0, radius), threadPaint);

  final spiderColor = const Color(0xFF0E1B1D).withValues(alpha: alpha);
  final rimColor = const Color(0xFF9FFFD9).withValues(alpha: alpha * 0.75);
  final bodyPaint = Paint()..color = spiderColor;
  final legPaint = Paint()
    ..color = rimColor
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.85
    ..strokeCap = StrokeCap.round;

  // 4 patas por lado
  for (final side in const [-1.0, 1.0]) {
    for (var i = 0; i < 4; i += 1) {
      final dy = (i - 1.5) * radius * 0.52;
      final knee = bodyCenter + Offset(side * radius * 1.55, dy - radius * 0.45);
      final foot = bodyCenter + Offset(side * radius * 2.25, dy + radius * 0.55);
      final leg = Path()
        ..moveTo(bodyCenter.dx + side * radius * 0.4, bodyCenter.dy + dy * 0.4)
        ..lineTo(knee.dx, knee.dy)
        ..lineTo(foot.dx, foot.dy);
      canvas.drawPath(leg, legPaint);
    }
  }

  // Abdomen y cabeza con leve contorno espectral
  canvas.drawCircle(bodyCenter, radius, bodyPaint);
  canvas.drawCircle(bodyCenter + Offset(0, radius * 1.05), radius * 0.65, bodyPaint);
  canvas.drawCircle(
    bodyCenter,
    radius,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = rimColor,
  );
}

/// Dial de calabaza progresiva para el reproductor "Constelación" cuando el
/// tema Fantasma está activo: conforme avanza la aguja (0 -> 1), la calabaza
/// iluminada se va completando dentro del semicírculo.
void paintPhantomPumpkinDial(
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

  // 1. Silueta oscura base de la calabaza (lo que falta por completarse).
  canvas.drawPath(
    domePath,
    Paint()
      ..shader = ui.Gradient.radial(
        pivot - Offset(0, innerR * 0.35),
        innerR * 1.15,
        const [Color(0x523B1B0A), Color(0x66160B07), Color(0x80080D0E)],
        const [0.0, 0.62, 1.0],
      ),
  );

  // Surcos tenues de la calabaza sin llenar para que se intuya la forma.
  canvas.save();
  canvas.clipPath(domePath);
  final faintRibPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0
    ..color = const Color(0x24FF9E44);
  for (final k in const [-0.62, -0.32, 0.0, 0.32, 0.62]) {
    final rib = Path()
      ..moveTo(pivot.dx + innerR * k * 0.25, pivot.dy - innerR)
      ..quadraticBezierTo(
        pivot.dx + innerR * k * 1.08,
        pivot.dy - innerR * 0.45,
        pivot.dx + innerR * k * 0.85,
        pivot.dy + 4,
      );
    canvas.drawPath(rib, faintRibPaint);
  }
  canvas.restore();

  // Contorno tenue del arco interior.
  canvas.drawArc(
    domeRect,
    math.pi,
    math.pi,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x2E9FFFD9),
  );

  // 2. Cuña progresiva que se completa conforme camina la aguja (izquierda -> derecha).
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

    // Relleno cálido de calabaza iluminada por dentro.
    canvas.drawPath(
      domePath,
      Paint()
        ..shader = ui.Gradient.radial(
          pivot - Offset(0, innerR * 0.42),
          innerR * 1.15,
          const [
            Color(0xD9FFA630),
            Color(0xD6D95A10),
            Color(0xCC7A2606),
            Color(0xB83D1104),
          ],
          const [0.0, 0.48, 0.80, 1.0],
        ),
    );

    // Gajos / costillas de la calabaza encendidos.
    final litRibDark = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = const Color(0x664A1503);
    final litRibLight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = const Color(0x55FFD27D);
    for (final k in const [-0.62, -0.32, 0.0, 0.32, 0.62]) {
      final rib = Path()
        ..moveTo(pivot.dx + innerR * k * 0.22, pivot.dy - innerR)
        ..quadraticBezierTo(
          pivot.dx + innerR * k * 1.06,
          pivot.dy - innerR * 0.46,
          pivot.dx + innerR * k * 0.84,
          pivot.dy + 4,
        );
      canvas.drawPath(rib, litRibDark);
      canvas.drawPath(rib.shift(const Offset(1.2, 0)), litRibLight);
    }

    // Ojos triangulares y nariz luminosos (se van descubriendo al pasar la aguja,
    // ubicados en la mitad superior para no estorbar el reloj de abajo).
    final faceGlow = Paint()
      ..color = const Color(0xFFE8FF9E)
      ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 4.0);
    final eyeY = pivot.dy - innerR * 0.56;
    final eyeSpan = innerR * 0.20;
    final leftEye = Path()
      ..moveTo(pivot.dx - innerR * 0.46, eyeY + eyeSpan * 0.28)
      ..lineTo(pivot.dx - innerR * 0.25, eyeY - eyeSpan * 0.65)
      ..lineTo(pivot.dx - innerR * 0.16, eyeY + eyeSpan * 0.36)
      ..close();
    final rightEye = Path()
      ..moveTo(pivot.dx + innerR * 0.46, eyeY + eyeSpan * 0.28)
      ..lineTo(pivot.dx + innerR * 0.25, eyeY - eyeSpan * 0.65)
      ..lineTo(pivot.dx + innerR * 0.16, eyeY + eyeSpan * 0.36)
      ..close();
    final nose = Path()
      ..moveTo(pivot.dx, eyeY + eyeSpan * 0.22)
      ..lineTo(pivot.dx - innerR * 0.06, eyeY + eyeSpan * 0.72)
      ..lineTo(pivot.dx + innerR * 0.06, eyeY + eyeSpan * 0.72)
      ..close();
    canvas.drawPath(leftEye, faceGlow);
    canvas.drawPath(rightEye, faceGlow);
    canvas.drawPath(nose, faceGlow);

    // Sombra suave abajo para que el texto del tiempo (2:53) siempre sea muy legible.
    canvas.drawRect(
      Rect.fromLTWH(
        pivot.dx - innerR,
        pivot.dy - innerR * 0.48,
        innerR * 2,
        innerR * 0.50,
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, pivot.dy - innerR * 0.48),
          Offset(0, pivot.dy),
          const [Color(0x00081012), Color(0xB8081012)],
        ),
    );

    canvas.restore();

    // Borde espectral menta brillante siguiendo el progreso de la calabaza.
    canvas.drawArc(
      domeRect,
      math.pi,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x558CFFDA)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawArc(
      domeRect,
      math.pi,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xE6B5FFE4),
    );
  }

  // Tallo de la calabaza arriba (12 en punto): se ilumina al cruzar el 50%.
  final stemLit = clamped >= 0.5;
  final stemTop = Offset(pivot.dx, pivot.dy - innerR);
  final stem = Path()
    ..moveTo(stemTop.dx - 5.5, stemTop.dy + 2)
    ..quadraticBezierTo(stemTop.dx - 3, stemTop.dy - 10, stemTop.dx + 6, stemTop.dy - 12)
    ..quadraticBezierTo(stemTop.dx + 3, stemTop.dy - 3, stemTop.dx + 5.5, stemTop.dy + 2)
    ..close();
  canvas.drawPath(
    stem,
    Paint()
      ..color = stemLit ? const Color(0xFF6FA85B) : const Color(0x55364A33),
  );
  if (stemLit) {
    canvas.drawPath(
      stem,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xAA9FFFD9),
    );
  }

  // 3. Marcas del reloj alrededor del arco.
  const marks = 60;
  final minor = Paint()
    ..strokeWidth = 1.0
    ..strokeCap = StrokeCap.round;
  final major = Paint()
    ..strokeWidth = 1.45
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
        ? (isMajor
              ? const Color(0xF0C9FFEB)
              : const Color(0xA69FFFD9))
        : Colors.white.withValues(alpha: isMajor ? 0.34 : 0.16);
    canvas.drawLine(from, to, paint);
  }

  // 4. Aguja espectral con brillo de llama menta.
  final a = math.pi * (1 - clamped);
  final dir = Offset(math.cos(a), -math.sin(a));
  final foot = pivot + dir * (r * 0.72);
  final tip = pivot + dir * (r + 7);
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0x888CFFDA)
      ..strokeWidth = scrubbing ? 6.0 : 4.5
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawLine(
    foot,
    tip,
    Paint()
      ..color = const Color(0xFFE8FFF7)
      ..strokeWidth = scrubbing ? 2.5 : 1.9
      ..strokeCap = StrokeCap.round,
  );
  canvas.drawCircle(
    foot,
    4.6,
    Paint()
      ..color = const Color(0x888CFFDA)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
  );
  canvas.drawCircle(foot, 2.8, Paint()..color = const Color(0xFFFFFFFF));
}
