// GhostMusic en la tele (Android TV) y en el carro (Android Auto).
// - Detecta si la app corre en una tele.
// - Botones del control remoto: ⏯ ⏭ ⏮ ⏩ ⏪ funcionan en toda la app y el
//   botón Menú/Info abre el Modo TV.
// - Modo TV: pantalla grande para manejar todo con las flechas y OK.
// - Página "Auto y TV" en Ajustes con cómo usarlo.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';

class GhostTv {
  GhostTv._();

  static const _net = MethodChannel('ghost_music/net');

  /// Navegador de la app, para abrir el Modo TV desde el control remoto.
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  /// true cuando la app corre en una tele con Android TV / Google TV.
  static final ValueNotifier<bool> isTv = ValueNotifier<bool>(false);
  static bool _checked = false;

  static Future<void> detect() async {
    if (_checked) return;
    _checked = true;
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      isTv.value = await _net.invokeMethod<bool>('isTv') ?? false;
    } catch (_) {
      isTv.value = false;
    }
  }

  static bool _tvOpen = false;

  static Future<void> openTvMode(BuildContext context) async {
    if (_tvOpen) return;
    _tvOpen = true;
    try {
      await Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          pageBuilder: (_, __, ___) => const GhostTvPlayerPage(),
          transitionsBuilder: (_, animation, __, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );
    } finally {
      _tvOpen = false;
    }
  }
}

/// Envuelve la app: escucha los botones multimedia del control remoto.
class GhostTvRemote extends ConsumerStatefulWidget {
  const GhostTvRemote({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<GhostTvRemote> createState() => _GhostTvRemoteState();
}

class _GhostTvRemoteState extends ConsumerState<GhostTvRemote> {
  @override
  void initState() {
    super.initState();
    unawaited(GhostTv.detect());
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!GhostTv.isTv.value) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final player = ref.read(playerControllerProvider.notifier);
    final snap = ref.read(playerControllerProvider).value;
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      unawaited(player.togglePlayPause());
    } else if (key == LogicalKeyboardKey.mediaPlay) {
      unawaited(player.resume());
    } else if (key == LogicalKeyboardKey.mediaPause) {
      unawaited(player.pause());
    } else if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(player.playNext());
    } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(player.playPrevious());
    } else if (key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaRewind) {
      if (snap == null) return KeyEventResult.ignored;
      final step = key == LogicalKeyboardKey.mediaFastForward ? 10 : -10;
      var target = snap.position + Duration(seconds: step);
      if (target < Duration.zero) target = Duration.zero;
      final total = snap.duration;
      if (total != null && target > total) target = total;
      unawaited(player.seek(target));
    } else if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info ||
        key == LogicalKeyboardKey.guide) {
      final navContext = GhostTv.navigatorKey.currentContext;
      if (navContext == null) return KeyEventResult.ignored;
      unawaited(GhostTv.openTvMode(navContext));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: widget.child,
    );
  }
}

/// Pantalla grande para la tele: todo se maneja con flechas y OK.
class GhostTvPlayerPage extends ConsumerStatefulWidget {
  const GhostTvPlayerPage({super.key});

  @override
  ConsumerState<GhostTvPlayerPage> createState() => _GhostTvPlayerPageState();
}

class _GhostTvPlayerPageState extends ConsumerState<GhostTvPlayerPage> {
  Timer? _clock;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  ImageProvider? _image(String? source) {
    final value = source?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return NetworkImage(value);
    }
    if (kIsWeb) return null;
    final file = File(value.startsWith('file://') ? Uri.parse(value).toFilePath() : value);
    return file.existsSync() ? FileImage(file) : null;
  }

  String _time(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(playerControllerProvider).value;
    final player = ref.read(playerControllerProvider.notifier);
    final accent = Theme.of(context).colorScheme.primary;
    final art = _image(snap?.thumbnailUrl);
    final playing = snap?.status == PlayerStatus.playing ||
        snap?.status == PlayerStatus.loading;
    final position = snap?.position ?? Duration.zero;
    final total = snap?.duration ?? Duration.zero;
    final progress = total.inMilliseconds <= 0
        ? 0.0
        : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final hasTrack = (snap?.title ?? '').isNotEmpty;
    final repeat = snap?.repeatMode ?? PlaybackRepeatMode.off;

    return Scaffold(
      backgroundColor: const Color(0xFF07070D),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (art != null)
            Opacity(
              opacity: 0.28,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
                child: Image(image: art, fit: BoxFit.cover),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Colors.black.withValues(alpha: 0.35),
                  Colors.black.withValues(alpha: 0.75),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(56, 32, 56, 32),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(Icons.tv_rounded, color: accent, size: 28),
                      const SizedBox(width: 10),
                      const Text(
                        'GhostMusic · Modo TV',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        AspectRatio(
                          aspectRatio: 1,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 24),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(28),
                              color: Colors.white10,
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.35),
                                  blurRadius: 60,
                                ),
                              ],
                              image: art == null
                                  ? null
                                  : DecorationImage(image: art, fit: BoxFit.cover),
                            ),
                            child: art == null
                                ? const Icon(
                                    Icons.music_note_rounded,
                                    color: Colors.white38,
                                    size: 120,
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(width: 56),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                hasTrack ? snap!.title! : 'Nada sonando',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 46,
                                  fontWeight: FontWeight.w900,
                                  height: 1.1,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                hasTrack
                                    ? (snap!.artist ?? '')
                                    : 'Elegí algo en "Explorar" y volvé aquí',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.7),
                                  fontSize: 26,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 32),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 8,
                                  color: accent,
                                  backgroundColor: Colors.white12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Text(
                                    _time(position),
                                    style: const TextStyle(color: Colors.white60, fontSize: 18),
                                  ),
                                  const Spacer(),
                                  Text(
                                    _time(total),
                                    style: const TextStyle(color: Colors.white60, fontSize: 18),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 32),
                              FocusTraversalGroup(
                                child: Wrap(
                                  spacing: 22,
                                  runSpacing: 18,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    _TvButton(
                                      icon: Icons.shuffle_rounded,
                                      label: 'Aleatorio',
                                      active: snap?.shuffleEnabled ?? false,
                                      onPressed: player.toggleShuffle,
                                    ),
                                    _TvButton(
                                      icon: Icons.skip_previous_rounded,
                                      label: 'Anterior',
                                      onPressed: () => unawaited(player.playPrevious()),
                                    ),
                                    _TvButton(
                                      icon: playing
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      label: playing ? 'Pausa' : 'Play',
                                      big: true,
                                      autofocus: true,
                                      onPressed: () => unawaited(player.togglePlayPause()),
                                    ),
                                    _TvButton(
                                      icon: Icons.skip_next_rounded,
                                      label: 'Siguiente',
                                      onPressed: () => unawaited(player.playNext()),
                                    ),
                                    _TvButton(
                                      icon: repeat == PlaybackRepeatMode.one
                                          ? Icons.repeat_one_rounded
                                          : Icons.repeat_rounded,
                                      label: 'Repetir',
                                      active: repeat != PlaybackRepeatMode.off,
                                      onPressed: player.cycleRepeatMode,
                                    ),
                                    _TvButton(
                                      icon: Icons.library_music_rounded,
                                      label: 'Explorar',
                                      onPressed: () => Navigator.of(context).maybePop(),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),
                              Text(
                                'Flechas para moverte · OK para elegir · ⏩ ⏪ adelantan 10 s',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.45),
                                  fontSize: 16,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Botón grande que se ilumina y crece cuando el control lo enfoca.
class _TvButton extends StatefulWidget {
  const _TvButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.big = false,
    this.autofocus = false,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool big;
  final bool autofocus;
  final bool active;

  @override
  State<_TvButton> createState() => _TvButtonState();
}

class _TvButtonState extends State<_TvButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final size = widget.big ? 96.0 : 72.0;
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onFocusChange: (value) => setState(() => _focused = value),
      mouseCursor: SystemMouseCursors.click,
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPressed();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: _focused ? 1.14 : 1,
              duration: const Duration(milliseconds: 160),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _focused
                      ? accent
                      : widget.big
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.10),
                  border: Border.all(
                    color: widget.active ? accent : Colors.transparent,
                    width: 3,
                  ),
                  boxShadow: _focused
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.6),
                            blurRadius: 30,
                          ),
                        ]
                      : null,
                ),
                child: Icon(
                  widget.icon,
                  size: widget.big ? 54 : 36,
                  color: _focused
                      ? Colors.black
                      : widget.big
                      ? Colors.black
                      : widget.active
                      ? accent
                      : Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 10),
            AnimatedOpacity(
              opacity: _focused ? 1 : 0.55,
              duration: const Duration(milliseconds: 160),
              child: Text(
                widget.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ajustes → Auto y TV.
Future<void> openGhostAutoTv(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const _GhostAutoTvPage()),
  );
}

class _GhostAutoTvPage extends StatelessWidget {
  const _GhostAutoTvPage();

  @override
  Widget build(BuildContext context) {
    final isAndroid = !kIsWeb && Platform.isAndroid;
    return Scaffold(
      appBar: AppBar(title: const Text('Auto y TV')),
      body: ValueListenableBuilder<bool>(
        valueListenable: GhostTv.isTv,
        builder: (context, isTv, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _Card(
              colors: const (Color(0xFF8E2DE2), Color(0xFF4A00E0)),
              icon: Icons.tv_rounded,
              title: 'Modo TV',
              lines: [
                if (isTv) '📺 Estás en una tele.',
                'Una pantalla grande para manejar la música desde el sillón: '
                    'portada grande, la hora y botones que se iluminan con el control.',
                if (isAndroid)
                  'En Android TV / Google TV: instalá el mismo APK en la tele y '
                      'GhostMusic aparece en el inicio con su banner.',
                'Control remoto: flechas para moverte, OK para elegir. '
                    '⏯ ⏭ ⏮ funcionan en toda la app, ⏩ ⏪ adelantan o atrasan '
                    '10 segundos y el botón Menú abre el Modo TV.',
              ],
              action: FilledButton.icon(
                autofocus: isTv,
                onPressed: () => unawaited(GhostTv.openTvMode(context)),
                icon: const Icon(Icons.open_in_full_rounded),
                label: const Text('Abrir Modo TV'),
              ),
            ),
            if (isAndroid) ...[
              const SizedBox(height: 14),
              const _Card(
                colors: (Color(0xFF00C9FF), Color(0xFF0072FF)),
                icon: Icons.directions_car_rounded,
                title: 'Android Auto',
                lines: [
                  'Conectá el teléfono al carro (cable o inalámbrico) y '
                      'GhostMusic aparece en Android Auto con: Seguir escuchando, '
                      'Favoritos, Tus playlists y Descargas.',
                  'En cada playlist tenés "Reproducir todo" y "Aleatorio".',
                  'Búsqueda por voz: "Ok Google, poné Bad Bunny en GhostMusic".',
                  'Si no aparece: como el APK no viene de la Play Store, abrí '
                      'Android Auto en el teléfono → Ajustes → tocá varias veces '
                      '"Versión" para activar el modo desarrollador → menú ⋮ → '
                      'Configuración de desarrollador → activá "Fuentes desconocidas". '
                      'Luego en "Personalizar launcher" activá GhostMusic.',
                  'Abrí GhostMusic en el teléfono una vez antes de usarlo en el carro.',
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.colors,
    required this.icon,
    required this.title,
    required this.lines,
    this.action,
  });

  final (Color, Color) colors;
  final IconData icon;
  final String title;
  final List<String> lines;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(colors: [colors.$1, colors.$2]),
                ),
                child: Icon(icon, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Text(
                title,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7, right: 10),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: colors.$1,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      line,
                      style: TextStyle(
                        color: scheme.onSurface.withValues(alpha: 0.85),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (action != null) ...[
            const SizedBox(height: 8),
            action!,
          ],
        ],
      ),
    );
  }
}
