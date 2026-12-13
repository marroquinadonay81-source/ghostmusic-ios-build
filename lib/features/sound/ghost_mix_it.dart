// Mix It de GhostMusic: editor de mezclas por canción para el Modo DJ.
//
// Para cada canción podés marcar:
// - Salida: en qué segundo empieza la mezcla hacia la siguiente (aunque la
//   canción no haya terminado; al acabar el cambio la canción se corta).
// - Entrada: desde qué segundo arranca cuando entra mezclada (salta intros).
// - Largo y estilo del cambio solo para esa canción.
// Funciona en iPhone, Android y PC (va por la rampa del crossfade).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../music/domain/entities/lyrics_lookup.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_offline.dart' show ghostFindLyricsWithOffline;
import 'ghost_audio_lab.dart';
import 'ghost_beat_match.dart';
import 'ghost_dj.dart';
import 'ghost_sound.dart' show GhostAudioFx;

class GhostMixPoint {
  const GhostMixPoint({
    this.mixIn,
    this.mixOut,
    this.length,
    this.style,
    this.duration = 0,
  });

  /// Segundo desde el que arranca cuando entra mezclada.
  final double? mixIn;

  /// Segundo en el que empieza la mezcla hacia la siguiente.
  final double? mixOut;

  /// Largo del cambio en segundos (null = automático).
  final double? length;

  /// Estilo del cambio (null = el del Modo DJ).
  final String? style;

  /// Duración de la canción (para reconocerla cuando entra).
  final double duration;

  bool get isEmpty => mixIn == null && mixOut == null && length == null && style == null;

  GhostMixPoint copyWith({
    Object? mixIn = _keep,
    Object? mixOut = _keep,
    Object? length = _keep,
    Object? style = _keep,
    double? duration,
  }) => GhostMixPoint(
    mixIn: identical(mixIn, _keep) ? this.mixIn : mixIn as double?,
    mixOut: identical(mixOut, _keep) ? this.mixOut : mixOut as double?,
    length: identical(length, _keep) ? this.length : length as double?,
    style: identical(style, _keep) ? this.style : style as String?,
    duration: duration ?? this.duration,
  );

  Map<String, Object?> toJson() => {
    if (mixIn != null) 'i': mixIn,
    if (mixOut != null) 'o': mixOut,
    if (length != null) 'l': length,
    if (style != null) 's': style,
    'd': duration,
  };

  static GhostMixPoint fromJson(Map<String, dynamic> j) => GhostMixPoint(
    mixIn: (j['i'] as num?)?.toDouble(),
    mixOut: (j['o'] as num?)?.toDouble(),
    length: (j['l'] as num?)?.toDouble(),
    style: j['s'] as String?,
    duration: (j['d'] as num?)?.toDouble() ?? 0,
  );
}

const Object _keep = Object();

class GhostMixIt extends ChangeNotifier {
  GhostMixIt._();

  static final GhostMixIt instance = GhostMixIt._();
  static const _prefsKey = 'ghost_mix_it_v1';

  final Map<String, GhostMixPoint> _points = {};
  bool _loaded = false;
  String? _currentId;
  String? _currentAlias;
  String? currentTitle;
  String? currentArtist;
  double currentDuration = 0;

  GhostMixPoint? get current {
    final byId = _currentId == null ? null : _points[_currentId];
    if (byId != null) return byId;
    return _currentAlias == null ? null : _points[_currentAlias];
  }

  bool get hasCurrent => _currentId != null || _currentAlias != null;

  int get savedCount => _points.keys.where((k) => !k.startsWith('t:')).length;

  static String? _aliasFor(String? title, String? artist) {
    final t = (title ?? '').trim().toLowerCase();
    if (t.isEmpty) return null;
    return 't:$t|${(artist ?? '').trim().toLowerCase()}';
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((key, value) {
          if (value is Map<String, dynamic>) _points[key] = GhostMixPoint.fromJson(value);
        });
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode({for (final e in _points.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {}
  }

  void onTrack(PlayerSnapshot? snapshot) {
    if (snapshot == null) return;
    final id = snapshot.trackId ?? snapshot.sourceUrl;
    final alias = _aliasFor(snapshot.title, snapshot.artist);
    final duration = (snapshot.duration?.inMilliseconds ?? 0) / 1000;
    if (id == _currentId && alias == _currentAlias && (duration - currentDuration).abs() < 0.5) {
      return;
    }
    _currentId = id;
    _currentAlias = alias;
    GhostBeatMatch.instance.currentKey = GhostBeatMatch.keyFor(
      snapshot.title ?? '',
      snapshot.artist ?? '',
    );
    currentTitle = snapshot.title;
    currentArtist = snapshot.artist;
    currentDuration = duration;
    notifyListeners();
  }

  void update(GhostMixPoint Function(GhostMixPoint current) change) {
    if (!hasCurrent) return;
    final next = change(current ?? const GhostMixPoint()).copyWith(
      duration: currentDuration > 0 ? currentDuration : null,
    );
    for (final key in [_currentId, _currentAlias]) {
      if (key == null) continue;
      if (next.isEmpty) {
        _points.remove(key);
      } else {
        _points[key] = next;
      }
    }
    notifyListeners();
    unawaited(_save());
  }

  void clearCurrent() => update((_) => const GhostMixPoint());

  /// La canción que entra se reconoce por su duración (no se sabe su nombre
  /// hasta que termina el cambio).
  GhostMixPoint? byDuration(double seconds) {
    if (seconds <= 0) return null;
    for (final p in _points.values) {
      if (p.mixIn != null && (p.duration - seconds).abs() < 0.6) return p;
    }
    return null;
  }

  /// Puntos de la canción que suena si coinciden con [trackSeconds].
  GhostMixPoint? currentFor(double trackSeconds) {
    final p = current;
    if (p == null) return null;
    if (p.duration > 0 && trackSeconds > 0 && (p.duration - trackSeconds).abs() > 1.5) {
      return null;
    }
    return p;
  }

  /// Automix: segundo desde el que entra la siguiente canción (sin su
  /// intro). Se calcula con su letra: un poco antes de que empiece a cantar.
  double? automixEntry;
  String? _automixFor;

  /// Segundo en que empieza a cantar la que sigue (de su letra).
  double? automixFirstSung;

  /// Punto de entrada según lo que dura la mezcla: la que se va termina de
  /// apagarse justo antes de que empiece la voz de la nueva (como Apple
  /// Music: nunca se encima una voz con la otra).
  double? get _automixTarget {
    final sung = automixFirstSung;
    final ramp = GhostDjMode.rampSeconds;
    if (sung == null || ramp <= 0) return automixEntry;
    final fadeShare = Platform.isIOS ? 0.65 : 0.85;
    final entry = sung - ramp * fadeShare - 0.5;
    if (entry < 6 || entry > 50) return null;
    return entry;
  }

  /// Al empezar un cambio: lleva la canción que entra a su punto de entrada.
  /// Devuelve true si ya lo hizo (o no hay nada que hacer).
  Future<bool> seekIncoming() async {
    final auto = GhostDjMode.instance.automixActive ? _automixTarget : null;
    if (auto == null && _points.values.every((p) => p.mixIn == null)) {
      return true;
    }
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      for (final player in GhostAudioFx.instance.players) {
        final pos = player.state.position;
        if (!player.state.playing || pos > const Duration(seconds: 20)) continue;
        final p = byDuration(player.state.duration.inMilliseconds / 1000);
        final target = p?.mixIn ?? auto;
        if (target == null) continue;
        if (target > pos.inMilliseconds / 1000 + 0.5) {
          await player.seek(Duration(milliseconds: (target * 1000).round()));
        }
        return true;
      }
      return false;
    }
    for (final player in GhostAudioLab.instance.players) {
      final pos = player.position;
      final dur = player.duration;
      if (!player.playing || dur == null || pos > const Duration(seconds: 20)) continue;
      final p = byDuration(dur.inMilliseconds / 1000);
      final target = p?.mixIn ?? auto;
      if (target == null) continue;
      // El iPhone reconoce a la que entra por este punto (ver Modo DJ).
      GhostDjMode.instance.incomingStart = target;
      if (target > pos.inMilliseconds / 1000 + 0.5) {
        await player.seek(Duration(milliseconds: (target * 1000).round()));
      }
      return true;
    }
    return false;
  }
}

/// Mantiene Mix It al tanto de la canción que suena (se escucha en main).
final ghostMixItProvider = Provider<GhostMixIt>((ref) {
  final mix = GhostMixIt.instance;
  unawaited(mix.load());
  ref.listen<AsyncValue<PlayerSnapshot>>(
    playerControllerProvider,
    (previous, next) => scheduleMicrotask(() {
      mix.onTrack(next.value);
      if (previous?.value?.trackId != next.value?.trackId) {
        _noteNextForBeatMatch(ref);
      }
      _prepareAutomix(ref, mix, next.value);
    }),
    fireImmediately: true,
  );
  return mix;
});

/// Automix: cuando falta poco para que termine la canción, busca la letra
/// de la que sigue para saber dónde empieza a cantar y entrar ahí (sin la
/// intro), como el Automix de Apple Music.
/// Beat-matching: anota cuál es la canción que sigue (para saber su ritmo
/// guardado desde que empieza la mezcla).
void _noteNextForBeatMatch(Ref ref) {
  if (!GhostDjMode.instance.enabled || !GhostDjMode.instance.beatMatch) return;
  try {
    final queue = ref.read(playbackQueueProvider);
    final index = queue.currentIndex + 1;
    GhostBeatMatch.instance.nextKey =
        queue.currentIndex < 0 || index >= queue.entries.length
        ? null
        : GhostBeatMatch.keyFor(
            queue.entries[index].title,
            queue.entries[index].artist,
          );
  } catch (_) {}
}

void _prepareAutomix(Ref ref, GhostMixIt mix, PlayerSnapshot? snapshot) {
  if (!GhostDjMode.instance.automixActive || snapshot == null) return;
  final duration = snapshot.duration;
  if (duration == null || duration <= Duration.zero) return;
  if (duration - snapshot.position > const Duration(seconds: 75)) return;
  final queue = ref.read(playbackQueueProvider);
  final index = queue.currentIndex + 1;
  if (queue.currentIndex < 0 || index >= queue.entries.length) {
    mix.automixEntry = null;
    mix.automixFirstSung = null;
    mix._automixFor = null;
    return;
  }
  final next = queue.entries[index];
  final key = '${next.id}|${next.title}|${next.artist}';
  if (mix._automixFor == key) return;
  mix._automixFor = key;
  mix.automixEntry = null;
  mix.automixFirstSung = null;
  if (next.title.trim().isEmpty) return;
  final lookup = LyricsLookup(
    title: next.title.trim(),
    artist: next.artist.trim(),
    album: next.album?.trim(),
  );
  final service = ref.read(lyricsServiceProvider);
  unawaited(() async {
    try {
      final doc = await ghostFindLyricsWithOffline(
        lookup,
        () => service.findLyrics(lookup),
      ).timeout(const Duration(seconds: 25));
      if (mix._automixFor != key || doc == null || doc.instrumental) return;
      Duration? firstSung;
      for (final line in doc.lines) {
        if (line.text.trim().isEmpty) continue;
        firstSung = line.timestamp;
        break;
      }
      if (firstSung == null) return;
      mix.automixFirstSung = firstSung.inMilliseconds / 1000;
      // Entra unos segundos antes de la voz, para que el cambio termine
      // justo cuando empieza a cantar. Intros cortas no se saltan.
      final entry = firstSung.inMilliseconds / 1000 - 8;
      if (entry < 6 || entry > 50) return;
      mix.automixEntry = entry;
    } on Object {
      // Sin letra: la siguiente entra desde el inicio.
    }
  }());
}

// ---------------------------------------------------------------------------
// Editor
// ---------------------------------------------------------------------------

Future<void> openGhostMixIt(BuildContext context) {
  unawaited(GhostMixIt.instance.load());
  unawaited(GhostDjMode.instance.load());
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostMixItPage()),
  );
}

String _fmt(double s) {
  final total = s.isFinite ? s.round().clamp(0, 359999) : 0;
  return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
}

class GhostMixItPage extends ConsumerStatefulWidget {
  const GhostMixItPage({super.key});

  @override
  ConsumerState<GhostMixItPage> createState() => _GhostMixItPageState();
}

class _GhostMixItPageState extends ConsumerState<GhostMixItPage> {
  int? _dragging; // 0 = entrada, 1 = salida
  double? _dragValue;

  void _seek(double seconds) {
    HapticFeedback.selectionClick();
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .seek(Duration(milliseconds: (math.max(0, seconds) * 1000).round())),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mix = GhostMixIt.instance;
    final dj = GhostDjMode.instance;
    final snapshot = ref.watch(playerControllerProvider).value;
    final position = (snapshot?.position.inMilliseconds ?? 0) / 1000;
    final duration = (snapshot?.duration?.inMilliseconds ?? 0) / 1000;
    final settings = ref.watch(settingsControllerProvider).value;
    final crossfadeOn = settings?.crossfadeEnabled ?? false;
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF08080D),
      body: ListenableBuilder(
        listenable: Listenable.merge([mix, dj]),
        builder: (context, _) {
          final point = mix.current ?? const GhostMixPoint();
          final mixIn = _dragging == 0 ? _dragValue : point.mixIn;
          final mixOut = _dragging == 1 ? _dragValue : point.mixOut;
          return ListView(
            padding: EdgeInsets.fromLTRB(18, padding.top + 8, 18, padding.bottom + 28),
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 30),
                  ),
                  const Spacer(),
                  if (!point.isEmpty)
                    TextButton.icon(
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        mix.clearCurrent();
                      },
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text('Borrar'),
                    ),
                ],
              ),
              ShaderMask(
                shaderCallback: (r) => const LinearGradient(
                  colors: [Color(0xFFFC466B), Color(0xFF3F5EFB)],
                ).createShader(r),
                child: const Text(
                  'Mix It',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 38,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                mix.currentTitle == null
                    ? 'Poné una canción para editar su mezcla'
                    : '${mix.currentTitle}${(mix.currentArtist ?? '').isEmpty ? '' : ' · ${mix.currentArtist}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 14),
              ),
              const SizedBox(height: 16),
              if (!dj.enabled || !crossfadeOn)
                _Banner(
                  text: 'Mix It funciona con el Modo DJ prendido.',
                  action: 'Prender',
                  onTap: () {
                    dj.setEnabled(true);
                    final controller = ref.read(settingsControllerProvider.notifier);
                    if (!crossfadeOn) {
                      unawaited(controller.setCrossfadeEnabled(true));
                      unawaited(controller.setCrossfadeDuration(const Duration(seconds: 8)));
                    }
                  },
                ),
              _Timeline(
                duration: duration,
                position: position,
                mixIn: mixIn,
                mixOut: mixOut,
                length: point.length ?? 10,
                onTap: duration > 0 ? (s) => _seek(s) : null,
                onDragStart: (which, value) => setState(() {
                  _dragging = which;
                  _dragValue = value;
                }),
                onDragUpdate: (value) => setState(() => _dragValue = value),
                onDragEnd: () {
                  final which = _dragging;
                  final value = _dragValue;
                  setState(() {
                    _dragging = null;
                    _dragValue = null;
                  });
                  if (which == null || value == null) return;
                  HapticFeedback.selectionClick();
                  mix.update((p) => which == 0 ? p.copyWith(mixIn: value) : p.copyWith(mixOut: value));
                },
              ),
              const SizedBox(height: 6),
              Text(
                'Arrastrá las banderitas o tocá la barra para escuchar ese punto.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11.5),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _PointCard(
                      color: const Color(0xFF38EF7D),
                      icon: Icons.login_rounded,
                      title: 'Entrada',
                      value: mixIn,
                      hint: 'Desde aquí arranca cuando entra mezclada',
                      onSetHere: duration > 0
                          ? () => mix.update((p) => p.copyWith(mixIn: position))
                          : null,
                      onListen: mixIn == null ? null : () => _seek(mixIn),
                      onClear: mixIn == null ? null : () => mix.update((p) => p.copyWith(mixIn: null)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _PointCard(
                      color: const Color(0xFFFC466B),
                      icon: Icons.logout_rounded,
                      title: 'Salida',
                      value: mixOut,
                      hint: 'Aquí empieza a entrar la siguiente',
                      onSetHere: duration > 0
                          ? () => mix.update((p) => p.copyWith(mixOut: position))
                          : null,
                      onListen: mixOut == null ? null : () => _seek(mixOut - 3),
                      onClear: mixOut == null ? null : () => mix.update((p) => p.copyWith(mixOut: null)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const _Label('LARGO DEL CAMBIO'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (label, value) in const [
                    ('Auto', null),
                    ('4 s', 4.0),
                    ('6 s', 6.0),
                    ('8 s', 8.0),
                    ('12 s', 12.0),
                    ('16 s', 16.0),
                    ('20 s', 20.0),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: point.length == value,
                      onSelected: (_) => mix.update((p) => p.copyWith(length: value)),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              const _Label('ESTILO PARA ESTA CANCIÓN'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: Text('Como el Modo DJ (${dj.currentStyle.label})'),
                    selected: point.style == null,
                    onSelected: (_) => mix.update((p) => p.copyWith(style: null)),
                  ),
                  for (final s in ghostDjStyles)
                    ChoiceChip(
                      label: Text(s.label),
                      selected: point.style == s.id,
                      onSelected: (_) => mix.update((p) => p.copyWith(style: s.id)),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: Colors.white.withValues(alpha: 0.04),
                ),
                child: Text(
                  '• La Salida manda aunque falte mucho para el final: al terminar el '
                  'cambio, la canción se corta.\n'
                  '• La Entrada se usa cuando esta canción entra mezclada después de '
                  'otra (no cuando la ponés vos).\n'
                  '• Mezclas guardadas: ${mix.savedCount}',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.5),
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.2,
      ),
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.action, required this.onTap});

  final String text;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: const Color(0xFFFC466B).withValues(alpha: 0.14),
      ),
      child: Row(
        children: [
          const Icon(Icons.album_rounded, color: Color(0xFFFC466B)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
          TextButton(onPressed: onTap, child: Text(action)),
        ],
      ),
    );
  }
}

class _PointCard extends StatelessWidget {
  const _PointCard({
    required this.color,
    required this.icon,
    required this.title,
    required this.value,
    required this.hint,
    this.onSetHere,
    this.onListen,
    this.onClear,
  });

  final Color color;
  final IconData icon;
  final String title;
  final double? value;
  final String hint;
  final VoidCallback? onSetHere;
  final VoidCallback? onListen;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: value == null ? 0.15 : 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 6),
              Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              const Spacer(),
              if (onClear != null)
                GestureDetector(
                  onTap: onClear,
                  child: Icon(Icons.close_rounded, color: Colors.white.withValues(alpha: 0.5), size: 18),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value == null ? '—' : _fmt(value!),
            style: TextStyle(color: color, fontSize: 26, fontWeight: FontWeight.w900),
          ),
          Text(
            hint,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonal(
                  onPressed: onSetHere,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('Aquí', style: TextStyle(fontSize: 12.5)),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                onPressed: onListen,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.headphones_rounded, size: 18),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Barra de tiempo con la posición, la Entrada (verde) y la Salida (rosa).
class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.duration,
    required this.position,
    required this.mixIn,
    required this.mixOut,
    required this.length,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final double duration;
  final double position;
  final double? mixIn;
  final double? mixOut;
  final double length;
  final ValueChanged<double>? onTap;
  final void Function(int which, double value) onDragStart;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        double toSeconds(double dx) =>
            duration <= 0 ? 0 : (dx / width).clamp(0.0, 1.0) * duration;
        double toX(double s) => duration <= 0 ? 0 : (s / duration).clamp(0.0, 1.0) * width;
        int? nearest(double dx) {
          int? which;
          var best = 30.0;
          for (final (i, v) in [(0, mixIn), (1, mixOut)]) {
            if (v == null) continue;
            final d = (toX(v) - dx).abs();
            if (d < best) {
              best = d;
              which = i;
            }
          }
          return which;
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: onTap == null ? null : (d) => onTap!(toSeconds(d.localPosition.dx)),
          onHorizontalDragStart: duration <= 0
              ? null
              : (d) {
                  final which = nearest(d.localPosition.dx);
                  if (which != null) onDragStart(which, toSeconds(d.localPosition.dx));
                },
          onHorizontalDragUpdate: (d) => onDragUpdate(toSeconds(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => onDragEnd(),
          child: SizedBox(
            height: 128,
            width: double.infinity,
            child: CustomPaint(
              painter: _TimelinePainter(
                duration: duration,
                position: position,
                mixIn: mixIn,
                mixOut: mixOut,
                length: length,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.duration,
    required this.position,
    required this.mixIn,
    required this.mixOut,
    required this.length,
  });

  final double duration;
  final double position;
  final double? mixIn;
  final double? mixOut;
  final double length;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final top = 26.0;
    final bottom = size.height - 22;
    final rect = RRect.fromLTRBR(0, top, w, bottom, const Radius.circular(18));
    canvas.drawRRect(rect, Paint()..color = Colors.white.withValues(alpha: 0.05));
    if (duration <= 0) return;
    double x(double s) => (s / duration).clamp(0.0, 1.0) * w;
    canvas.save();
    canvas.clipRRect(rect);
    // Lo que ya sonó.
    canvas.drawRect(
      Rect.fromLTRB(0, top, x(position), bottom),
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xFF3F5EFB).withValues(alpha: 0.25),
            const Color(0xFFFC466B).withValues(alpha: 0.25),
          ],
        ).createShader(Rect.fromLTRB(0, top, w, bottom)),
    );
    // Intro que se salta.
    if (mixIn != null) {
      canvas.drawRect(
        Rect.fromLTRB(0, top, x(mixIn!), bottom),
        Paint()..color = Colors.black.withValues(alpha: 0.45),
      );
    }
    // Zona del cambio.
    if (mixOut != null) {
      final start = x(mixOut!);
      final end = x(math.min(duration, mixOut! + length));
      canvas.drawRect(
        Rect.fromLTRB(start, top, end, bottom),
        Paint()
          ..shader = LinearGradient(
            colors: [
              const Color(0xFFFC466B).withValues(alpha: 0.5),
              const Color(0xFF3FC5FB).withValues(alpha: 0.35),
            ],
          ).createShader(Rect.fromLTRB(start, top, end + 1, bottom)),
      );
      if (end < w) {
        canvas.drawRect(
          Rect.fromLTRB(end, top, w, bottom),
          Paint()..color = Colors.black.withValues(alpha: 0.45),
        );
      }
    }
    canvas.restore();
    // Marcas de minutos.
    final tick = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1;
    final step = duration > 600 ? 120 : (duration > 240 ? 60 : 30);
    for (var s = step.toDouble(); s < duration; s += step) {
      canvas.drawLine(Offset(x(s), bottom), Offset(x(s), bottom + 5), tick);
      _text(canvas, _fmt(s), Offset(x(s), bottom + 6), Colors.white38, 10);
    }
    // Posición actual.
    canvas.drawLine(
      Offset(x(position), top - 4),
      Offset(x(position), bottom + 4),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2,
    );
    void flag(double s, Color color, String label) {
      final fx = x(s);
      canvas.drawLine(
        Offset(fx, top),
        Offset(fx, bottom),
        Paint()
          ..color = color
          ..strokeWidth = 3,
      );
      final pill = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(fx, 12), width: 62, height: 22),
        const Radius.circular(11),
      );
      canvas.drawRRect(pill, Paint()..color = color);
      _text(canvas, label, Offset(fx, 5), Colors.black, 11, bold: true);
      canvas.drawCircle(Offset(fx, bottom), 6, Paint()..color = color);
    }

    if (mixIn != null) flag(mixIn!, const Color(0xFF38EF7D), _fmt(mixIn!));
    if (mixOut != null) flag(mixOut!, const Color(0xFFFC466B), _fmt(mixOut!));
  }

  void _text(Canvas canvas, String text, Offset center, Color color, double size, {bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy));
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.duration != duration ||
      old.position != position ||
      old.mixIn != mixIn ||
      old.mixOut != mixOut ||
      old.length != length;
}
