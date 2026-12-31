// Íconos para elegir (iPhone): el fantasmita, el gatito y la calaverita.
// Los dibujos de aquí son solo la vista previa; los de verdad van dentro de
// la app (carpeta _ios/extra) y los cambia GhostAppIcon.swift.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ghost_profile.dart' show ghostDefaultIconAsset;

const MethodChannel _channel = MethodChannel('ghost_music/app_icon');

bool get ghostAppIconSupported => !kIsWeb && Platform.isIOS;

enum _Pet { ghost, cat, skull }

class _IconChoice {
  const _IconChoice(this.id, this.label, this.pet, this.top, this.bottom);

  final String id;
  final String label;
  final _Pet pet;
  final Color top;
  final Color bottom;
}

const List<_IconChoice> _choices = [
  _IconChoice('IconoFantasmaMorado', 'Morado', _Pet.ghost, Color(0xFFA78BFA), Color(0xFF5B35C9)),
  _IconChoice('IconoFantasmaNoche', 'Noche', _Pet.ghost, Color(0xFF3B3555), Color(0xFF0F0D18)),
  _IconChoice('IconoFantasmaRosado', 'Rosado', _Pet.ghost, Color(0xFFFFC4DE), Color(0xFFEE6FA8)),
  _IconChoice('IconoGatitoRosado', 'Rosado', _Pet.cat, Color(0xFFFFD9E9), Color(0xFFF28BB9)),
  _IconChoice('IconoGatitoMenta', 'Menta', _Pet.cat, Color(0xFFC9F8DC), Color(0xFF58C68A)),
  _IconChoice('IconoGatitoSol', 'Sol', _Pet.cat, Color(0xFFFFEAA6), Color(0xFFF7A93B)),
  _IconChoice('IconoCalaveraRoja', 'Roja', _Pet.skull, Color(0xFFFF7F7F), Color(0xFFB01E33)),
  _IconChoice('IconoCalaveraNoche', 'Noche', _Pet.skull, Color(0xFF3B3555), Color(0xFF0F0D18)),
  _IconChoice('IconoCalaveraAzul', 'Azul', _Pet.skull, Color(0xFF8FC4FF), Color(0xFF2F6BD0)),
];

Future<void> showGhostAppIcons(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _GhostAppIconSheet(),
    );

class _GhostAppIconSheet extends StatefulWidget {
  const _GhostAppIconSheet();

  @override
  State<_GhostAppIconSheet> createState() => _GhostAppIconSheetState();
}

class _GhostAppIconSheetState extends State<_GhostAppIconSheet> {
  /// Vacío es el ícono original.
  String? _current;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final name = await _channel.invokeMethod<String>('current');
      if (mounted) setState(() => _current = name ?? '');
    } on Object catch (error) {
      debugPrint('GhostAppIcon: $error');
    }
  }

  Future<void> _choose(String id) async {
    if (_busy || id == _current) return;
    _busy = true;
    unawaited(HapticFeedback.selectionClick());
    var done = false;
    try {
      done = await _channel.invokeMethod<bool>('set', id) ?? false;
    } on Object catch (error) {
      debugPrint('GhostAppIcon: $error');
    }
    _busy = false;
    if (!mounted) return;
    if (done) {
      setState(() => _current = id);
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('No se pudo cambiar el ícono')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Ícono de la app',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            'Así se va a ver GhostMusic en tu pantalla de inicio',
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 18),
          _row('El de siempre', [
            _tile(
              id: '',
              label: 'Original',
              child: Image.asset(ghostDefaultIconAsset, fit: BoxFit.cover),
            ),
          ]),
          for (final (title, pet) in const [
            ('Fantasmita', _Pet.ghost),
            ('Gatito', _Pet.cat),
            ('Calaverita', _Pet.skull),
          ])
            _row(title, [
              for (final choice in _choices)
                if (choice.pet == pet)
                  _tile(
                    id: choice.id,
                    label: choice.label,
                    child: CustomPaint(painter: _IconPainter(choice)),
                  ),
            ]),
        ],
      ),
    );
  }

  Widget _row(String title, List<Widget> tiles) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 18, runSpacing: 12, children: tiles),
      ],
    ),
  );

  Widget _tile({
    required String id,
    required String label,
    required Widget child,
  }) {
    final selected = id == _current;
    final accent = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: () => unawaited(_choose(id)),
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(23),
                border: Border.all(
                  color: selected ? accent : Colors.transparent,
                  width: 3,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(17),
                child: SizedBox.square(dimension: 76, child: child),
              ),
            ),
            const SizedBox(height: 4),
            ExcludeSemantics(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.choice);

  final _IconChoice choice;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [choice.top, choice.bottom],
        ).createShader(Offset.zero & size),
    );
    final (rows, colors) = switch (choice.pet) {
      _Pet.ghost => (_ghostRows, _ghostColors),
      _Pet.cat => (_catRows, _catColors),
      _Pet.skull => (_skullRows, _skullColors),
    };
    // Igual que en el ícono de verdad: cuadros de 42 en un dibujo de 1024.
    final cell = size.width * 42 / 1024;
    final left = (size.width - 18 * cell) / 2;
    final top = (size.height - 20 * cell) / 2;
    final paint = Paint()..isAntiAlias = false;
    void dot(int x, int y, Color color, [double grow = 0]) {
      paint.color = color;
      canvas.drawRect(
        Rect.fromLTWH(
          left + x * cell - grow,
          top + y * cell - grow,
          cell + 0.3 + grow * 2,
          cell + 0.3 + grow * 2,
        ),
        paint,
      );
    }

    final dark = choice.top.computeLuminance() < 0.1;
    final shadow = dark
        ? const Color(0xFF3A3454)
        : Color.lerp(choice.bottom, Colors.black, 0.28)!;
    for (var row = 0; row < 3; row++) {
      for (var x = 3 + row; x < 14 - row; x += 2) {
        dot(x, 18 + row, shadow);
      }
    }
    // En el fondo oscuro lleva un filo claro para que se note.
    for (final outline in [if (dark) true, false]) {
      for (var y = 0; y < rows.length; y++) {
        for (var x = 0; x < rows[y].length; x++) {
          final color = colors[rows[y][x]];
          if (color == null) continue;
          if (outline) {
            dot(x, y, const Color(0xFF8B7EBE), cell * 0.2);
          } else {
            dot(x, y, color);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.choice != choice;
}

const _ghostRows = [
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

const _ghostColors = {
  'k': Color(0xFF231C30),
  'd': Color(0xFF3A2E56),
  'p': Color(0xFF8374BE),
  'w': Color(0xFFFFFFFF),
  's': Color(0xFFCECBE6),
  'r': Color(0xFFF0A3B7),
};

const _catRows = [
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

const _catColors = {
  'k': Color(0xFF17131F),
  'b': Color(0xFF3F3854),
  'h': Color(0xFF5D5478),
  'y': Color(0xFFF7DC7E),
  'r': Color(0xFFF0A3B7),
  'd': Color(0xFF6A4FC0),
  'p': Color(0xFFA78BFA),
};

const _skullRows = [
  '....ddddddddd.....',
  '..ddpppppppppdd...',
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
  '....kwwwwwwwk.....',
  '...kkkkkkkkkkk....',
  '..kwwkwwwwwkwwk...',
  '..kwkwkkkkkwkwk...',
  '...k.kkkkkkk.k....',
];

const _skullColors = {
  'k': Color(0xFF231C30),
  'd': Color(0xFF9E2238),
  'p': Color(0xFFFF6B7A),
  'w': Color(0xFFF7F2E6),
  's': Color(0xFFD5CBB6),
  'g': Color(0xFFFF4D6D),
  'r': Color(0xFFB3263A),
  'n': Color(0xFFE23B4E),
};
