// ¿Qué está sonando? Escucha lo que suena alrededor y dice qué canción es
// (iPhone, con ShazamKit). La parte de iOS está en GhostShazam.swift.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/widgets/source_image.dart';
import 'ghost_android_auto.dart';
import 'ghost_tv.dart';

const MethodChannel _shazam = MethodChannel('ghost_music/shazam');
const Color _purple = Color(0xFF8B5CF6);

bool get ghostIdentifySupported => !kIsWeb && Platform.isIOS;

bool _open = false;

/// Si la pantalla ya está abierta, un pedido nuevo vuelve a escuchar.
final ValueNotifier<int> _listenAgain = ValueNotifier<int>(0);

/// Abre la pantalla y empieza a escuchar. Si algo tuyo estaba sonando, lo
/// pausa y al cerrar sigue donde iba.
Future<void> openGhostIdentify() async {
  if (!ghostIdentifySupported) return;
  if (_open) {
    _listenAgain.value++;
    return;
  }
  _open = true;
  try {
    // Desde el Centro de Control la app puede venir apenas abriendo.
    var context = GhostTv.navigatorKey.currentContext;
    for (var i = 0; i < 50 && context == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      context = GhostTv.navigatorKey.currentContext;
    }
    final navigator = GhostTv.navigatorKey.currentState;
    if (context == null || !context.mounted || navigator == null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    PlayerStatus? status() =>
        container.read(playerControllerProvider).value?.status;
    final wasPlaying = status() == PlayerStatus.playing;
    if (wasPlaying) {
      await container.read(playerControllerProvider.notifier).pause();
    }
    final played = await navigator.push<bool>(
      PageRouteBuilder<bool>(
        fullscreenDialog: true,
        transitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => const _GhostIdentifyPage(),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    );
    if (wasPlaying && played != true && status() != PlayerStatus.playing) {
      await container.read(playerControllerProvider.notifier).togglePlayPause();
    }
  } on Object catch (error) {
    debugPrint('GhostIdentify: $error');
  } finally {
    _open = false;
  }
}

/// La entrada que va en Buscar.
class GhostIdentifyButton extends StatelessWidget {
  const GhostIdentifyButton({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: _purple.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => unawaited(openGhostIdentify()),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              const Icon(Icons.graphic_eq_rounded, size: 22, color: _purple),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '¿Qué está sonando?',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurface.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Found {
  const _Found({
    required this.title,
    required this.artist,
    required this.artwork,
    required this.at,
  });

  static _Found? from(Object? raw) {
    if (raw is! Map) return null;
    final title = '${raw['title'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    return _Found(
      title: title,
      artist: '${raw['artist'] ?? ''}'.trim(),
      artwork: '${raw['artwork'] ?? ''}'.trim(),
      at: DateTime.tryParse('${raw['at'] ?? ''}') ?? DateTime.now(),
    );
  }

  final String title;
  final String artist;
  final String artwork;
  final DateTime at;

  String get query => artist.isEmpty ? title : '$title $artist';

  bool same(_Found other) =>
      title.toLowerCase() == other.title.toLowerCase() &&
      artist.toLowerCase() == other.artist.toLowerCase();

  Map<String, String> toJson() => {
    'title': title,
    'artist': artist,
    'artwork': artwork,
    'at': at.toIso8601String(),
  };

  /// "hoy", "ayer" o la fecha.
  String get when {
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(at.year, at.month, at.day)).inDays;
    if (days <= 0) return 'hoy';
    if (days == 1) return 'ayer';
    return '${at.day}/${at.month}/${at.year}';
  }
}

class _GhostIdentifyPage extends StatefulWidget {
  const _GhostIdentifyPage();

  @override
  State<_GhostIdentifyPage> createState() => _GhostIdentifyPageState();
}

class _GhostIdentifyPageState extends State<_GhostIdentifyPage>
    with SingleTickerProviderStateMixin {
  static const _historyKey = 'ghost_identify_history_v1';
  static const _historyLimit = 200;

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  final ValueNotifier<double> _level = ValueNotifier<double>(0);
  List<_Found> _history = const [];
  _Found? _found;
  String _status = 'listening';
  bool _liked = false;
  bool _starting = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _shazam.setMethodCallHandler((call) async {
      final value = call.arguments;
      if (call.method == 'level' && value is num) {
        // Sube rápido y baja con calma.
        final next = value.toDouble();
        _level.value = next > _level.value
            ? next
            : _level.value * 0.8 + next * 0.2;
      }
      return null;
    });
    _listenAgain.addListener(_listen);
    unawaited(_loadHistory());
    unawaited(_listen());
  }

  @override
  void dispose() {
    _request++;
    _listenAgain.removeListener(_listen);
    _shazam.setMethodCallHandler(null);
    unawaited(_stop());
    _pulse.dispose();
    _level.dispose();
    super.dispose();
  }

  Future<void> _stop() async {
    try {
      await _shazam.invokeMethod<void>('stop');
    } on Object catch (error) {
      debugPrint('GhostIdentify: $error');
    }
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(_historyKey) ?? '[]');
      if (raw is! List || !mounted) return;
      final saved = raw.map(_Found.from).nonNulls.toList();
      setState(() {
        // Por si encontró una antes de terminar de leer la lista.
        final fresh = _history.where((a) => !saved.any(a.same));
        _history = [...fresh, ...saved];
      });
    } on Object catch (error) {
      debugPrint('GhostIdentify historial: $error');
    }
  }

  Future<void> _saveHistory(List<_Found> next) async {
    setState(() => _history = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_historyKey, jsonEncode(next));
    } on Object catch (error) {
      debugPrint('GhostIdentify historial: $error');
    }
  }

  Future<void> _listen() async {
    final request = ++_request;
    setState(() {
      _status = 'listening';
      _found = null;
      _liked = false;
    });
    _pulse.repeat();
    Map<String, Object?>? answer;
    try {
      answer = await _shazam.invokeMapMethod<String, Object?>('listen');
    } on Object catch (error) {
      debugPrint('GhostIdentify: $error');
    }
    // Se cerró la pantalla o ya va otro intento.
    if (!mounted || request != _request) return;
    _pulse.stop();
    _level.value = 0;
    final found = _Found.from(answer);
    if (found != null) {
      unawaited(HapticFeedback.mediumImpact());
      setState(() {
        _status = 'found';
        _found = found;
      });
      await _saveHistory([
        found,
        ..._history.where((item) => !item.same(found)),
      ].take(_historyLimit).toList());
      return;
    }
    setState(() => _status = '${answer?['status'] ?? 'error'}');
  }

  Future<void> _play(_Found song) async {
    if (_starting) return;
    // Lo que tarde en encontrarla ya no detiene la pantalla.
    _request++;
    setState(() => _starting = true);
    await _stop();
    unawaited(GhostAuto.playVoice('q:${song.query}', song.query));
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _like(_Found song) async {
    if (_liked) return;
    setState(() => _liked = true);
    unawaited(HapticFeedback.selectionClick());
    await GhostAuto.likeVoice('q:${song.query}', song.query, like: true);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Theme(
      data: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: _purple,
        useMaterial3: true,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF120D1D),
        body: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 500),
              child: _Backdrop(
                key: ValueKey(found?.artwork),
                artwork: found?.artwork ?? '',
              ),
            ),
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      tooltip: 'Cerrar',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        0,
                        20,
                        24 + MediaQuery.paddingOf(context).bottom,
                      ),
                      children: [
                        if (found != null)
                          _foundCard(found)
                        else
                          _listeningCard(),
                        if (_history.isNotEmpty) ..._historyList(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  (String, String) get _message => switch (_status) {
    'listening' => ('Escuchando…', 'Acercá el teléfono a la música'),
    'none' => (
      'No la encontré',
      'Probá más cerca de la bocina o en otra parte de la canción',
    ),
    'denied' => (
      'Necesito el micrófono',
      'Dame permiso en Ajustes para poder escuchar la canción',
    ),
    'offline' => ('Algo falló', 'Revisá tu internet y probá otra vez'),
    'service' => (
      'Falta activar Shazam',
      'Hay que prender ShazamKit para GhostMusic en la cuenta de Apple',
    ),
    _ => ('No se pudo escuchar', 'Probá otra vez'),
  };

  Widget _listeningCard() {
    final listening = _status == 'listening';
    final (title, subtitle) = _message;
    return Column(
      children: [
        const SizedBox(height: 12),
        GestureDetector(
          onTap: listening ? null : () => unawaited(_listen()),
          child: SizedBox(
            height: 270,
            child: CustomPaint(
              painter: _PulsePainter(
                pulse: _pulse,
                level: _level,
                active: listening,
              ),
              child: const Center(
                child: SizedBox(
                  width: 126,
                  height: 126,
                  child: CustomPaint(painter: _PixelGhostPainter()),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, color: Colors.white70),
        ),
        const SizedBox(height: 18),
        if (_status == 'denied')
          FilledButton(
            onPressed: () => unawaited(
              _shazam.invokeMethod<void>('openSettings'),
            ),
            child: const Text('Abrir Ajustes'),
          )
        else if (!listening)
          FilledButton.icon(
            onPressed: () => unawaited(_listen()),
            icon: const Icon(Icons.graphic_eq_rounded),
            label: const Text('Escuchar otra vez'),
          ),
        const SizedBox(height: 28),
      ],
    );
  }

  Widget _foundCard(_Found song) {
    return Column(
      children: [
        const SizedBox(height: 8),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.8, end: 1),
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutBack,
          builder: (_, value, child) =>
              Transform.scale(scale: value, child: child),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: _Cover(song: song, radius: 18),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          song.title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          song.artist,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 17, color: Colors.white70),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 26,
                    vertical: 14,
                  ),
                ),
                onPressed: _starting ? null : () => unawaited(_play(song)),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text(
                  'Ponerla',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 12),
            IconButton.filledTonal(
              tooltip: 'Guardar en Favoritos',
              iconSize: 26,
              onPressed: () => unawaited(_like(song)),
              icon: Icon(
                _liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: _liked ? Colors.pinkAccent : Colors.white,
              ),
            ),
            const SizedBox(width: 4),
            IconButton.filledTonal(
              tooltip: 'Escuchar otra',
              iconSize: 26,
              onPressed: () => unawaited(_listen()),
              icon: const Icon(Icons.graphic_eq_rounded, color: Colors.white),
            ),
          ],
        ),
        const SizedBox(height: 30),
      ],
    );
  }

  List<Widget> _historyList() => [
    Row(
      children: [
        const Expanded(
          child: Text(
            'Las que encontraste',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
        ),
        TextButton(
          onPressed: () => unawaited(_saveHistory(const [])),
          child: const Text('Borrar'),
        ),
      ],
    ),
    for (final song in _history)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: SizedBox.square(
          dimension: 48,
          child: _Cover(song: song, radius: 8),
        ),
        title: Text(
          song.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          song.artist.isEmpty ? song.when : '${song.artist} · ${song.when}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.play_arrow_rounded),
        onTap: () => unawaited(_play(song)),
      ),
  ];
}

class _Cover extends StatelessWidget {
  const _Cover({required this.song, required this.radius});

  final _Found song;
  final double radius;

  @override
  Widget build(BuildContext context) {
    const fallback = ColoredBox(
      color: Color(0xFF3A2E56),
      child: Center(child: Icon(Icons.music_note_rounded, size: 28)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: AspectRatio(
        aspectRatio: 1,
        child: song.artwork.isEmpty
            ? fallback
            : SourceImage(source: song.artwork, fallback: fallback),
      ),
    );
  }
}

/// La portada borrosa detrás de todo.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.artwork, super.key});

  final String artwork;

  @override
  Widget build(BuildContext context) {
    const plain = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF3B2468), Color(0xFF120D1D)],
        ),
      ),
      child: SizedBox.expand(),
    );
    if (artwork.isEmpty) return plain;
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
            sigmaX: 50,
            sigmaY: 50,
            tileMode: TileMode.clamp,
          ),
          child: SourceImage(source: artwork, fallback: plain, cacheWidth: 200),
        ),
        const ColoredBox(color: Color(0x99000000)),
      ],
    );
  }
}

/// Aros que salen del fantasmita y crecen con el volumen.
class _PulsePainter extends CustomPainter {
  _PulsePainter({
    required this.pulse,
    required this.level,
    required this.active,
  }) : super(repaint: Listenable.merge([pulse, level]));

  final Animation<double> pulse;
  final ValueListenable<double> level;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const inner = 88.0;
    if (active) {
      for (var i = 0; i < 3; i++) {
        final t = (pulse.value + i / 3) % 1;
        canvas.drawCircle(
          center,
          inner + t * (22 + 26 * level.value),
          Paint()..color = _purple.withValues(alpha: 0.32 * (1 - t)),
        );
      }
    }
    canvas.drawCircle(
      center,
      inner + (active ? 6 * level.value : 0),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFA78BFA), Color(0xFF6D3FE0)],
        ).createShader(Rect.fromCircle(center: center, radius: inner)),
    );
  }

  @override
  bool shouldRepaint(_PulsePainter old) => old.active != active;
}

/// El mismo fantasmita del widget, cuadrito por cuadrito.
class _PixelGhostPainter extends CustomPainter {
  const _PixelGhostPainter();

  static const _rows = [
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

  static const _colors = {
    'k': Color(0xFF231C30),
    'd': Color(0xFF3A2E56),
    'p': Color(0xFF8374BE),
    'w': Color(0xFFFFFFFF),
    's': Color(0xFFCECBE6),
    'r': Color(0xFFF0A3B7),
  };

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.shortestSide / _rows.length;
    final paint = Paint()..isAntiAlias = false;
    for (var y = 0; y < _rows.length; y++) {
      for (var x = 0; x < _rows[y].length; x++) {
        final color = _colors[_rows[y][x]];
        if (color == null) continue;
        paint.color = color;
        canvas.drawRect(
          Rect.fromLTWH(x * cell, y * cell, cell + 0.3, cell + 0.3),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PixelGhostPainter old) => false;
}
