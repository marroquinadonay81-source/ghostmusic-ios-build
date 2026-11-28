import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_ios_audio.dart';
import 'ghost_sound.dart' show GhostSoundSettings, GhostAudioFx;

/// "Saltar silencios" en iPhone. El reproductor de Apple no lo trae, así que
/// en las canciones descargadas se analiza el archivo una vez (en nativo) y
/// se salta el silencio del principio y del final.
class GhostSilenceSkipper extends ConsumerStatefulWidget {
  const GhostSilenceSkipper({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<GhostSilenceSkipper> createState() => _GhostSilenceSkipperState();
}

class _Bounds {
  const _Bounds(this.start, this.end, this.duration, this.gaps);
  final Duration start;
  final Duration end;
  final Duration duration;
  final List<(Duration, Duration)> gaps;
}

class _GhostSilenceSkipperState extends ConsumerState<GhostSilenceSkipper> {
  static const _channel = MethodChannel('ghost_music/lock_artwork');
  final Map<String, _Bounds?> _cache = {};
  String? _trackId;
  _Bounds? _bounds;
  bool _startDone = false;
  bool _endDone = false;
  final Set<int> _gapsDone = {};
  int _generation = 0;
  Timer? _retry;

  bool get _active => !kIsWeb && Platform.isIOS;

  // Vigilante (iPhone): si la app dice "sonando" pero el segundo no avanza,
  // el audio se quedó mudo (pasaba a media canción al cargar un video). Se
  // le da pausa y play para que vuelva a sonar.
  Timer? _watchdog;
  String? _wdTrackId;
  Duration? _wdPosition;
  DateTime _wdSince = DateTime.now();
  DateTime _wdLastKick = DateTime.fromMillisecondsSinceEpoch(0);

  // Canciones cuyo audio trae minutos de silencio al final (dura 3 min pero
  // el archivo dice 7): al pasar la duración real se salta a la siguiente.
  Timer? _tailGuard;
  String? _tailSkippedFor;

  @override
  void initState() {
    super.initState();
    if (_active) {
      _watchdog = Timer.periodic(const Duration(seconds: 2), (_) => _checkStall());
    }
    _tailGuard = Timer.periodic(const Duration(seconds: 1), (_) => _checkTail());
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    _tailGuard?.cancel();
    _retry?.cancel();
    super.dispose();
  }

  void _checkTail() {
    if (!mounted) return;
    final snapshot = ref.read(playerControllerProvider).asData?.value;
    if (snapshot == null || snapshot.status != PlayerStatus.playing) return;
    final key = '${snapshot.trackId}|${snapshot.queueEntryId}';
    if (_tailSkippedFor == key) return;
    final controller = ref.read(playerControllerProvider.notifier);
    final real = controller.ghostCatalogDuration;
    final file = snapshot.duration;
    if (real == null || file == null) return;
    if (real < const Duration(seconds: 30)) return;
    // Solo cuando el archivo es claramente más largo que la canción.
    if (file - real < const Duration(seconds: 25)) return;
    if (snapshot.position < real + const Duration(seconds: 2)) return;
    _tailSkippedFor = key;
    debugPrint(
      '[GhostTail] "${snapshot.title}" dura ${real.inSeconds}s pero el audio '
      '${file.inSeconds}s; se salta el silencio del final',
    );
    unawaited(controller.playNext(automatic: true));
  }

  void _checkStall() {
    if (!mounted) return;
    final snapshot = ref.read(playerControllerProvider).asData?.value;
    if (snapshot == null || snapshot.status != PlayerStatus.playing) {
      _wdPosition = null;
      return;
    }
    final now = DateTime.now();
    final position = snapshot.position;
    final trackKey = '${snapshot.trackId}|${snapshot.queueEntryId}';
    if (trackKey != _wdTrackId) {
      _wdTrackId = trackKey;
      _wdPosition = position;
      _wdSince = now;
      return;
    }
    final last = _wdPosition;
    if (last == null ||
        (position - last).inMilliseconds.abs() > 250) {
      _wdPosition = position;
      _wdSince = now;
      return;
    }
    final duration = snapshot.duration;
    // Cerca del final (y durante el crossfade) el segundo de la canción que
    // sale deja de avanzar a propósito: ahí no se toca nada. Antes esto
    // pausaba el crossfade y reiniciaba la siguiente canción.
    final settings = ref.read(settingsControllerProvider).asData?.value;
    final crossfadeWindow = (settings?.crossfadeEnabled ?? false)
        ? settings!.crossfadeDuration
        : Duration.zero;
    if (duration != null &&
        duration > Duration.zero &&
        position >= duration - crossfadeWindow - const Duration(seconds: 12)) {
      return;
    }
    if (now.difference(_wdSince) < const Duration(seconds: 10)) return;
    if (now.difference(_wdLastKick) < const Duration(seconds: 25)) return;
    _wdLastKick = now;
    _wdSince = now;
    debugPrint('[GhostWatchdog] audio trabado en ${position.inSeconds}s; reanudando');
    final controller = ref.read(playerControllerProvider.notifier);
    unawaited(() async {
      try {
        await GhostIosAudio.ensureMusicSession();
        await controller.pause();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await controller.resume();
      } catch (error) {
        debugPrint('[GhostWatchdog] $error');
      }
    }());
  }

  static bool get _desktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  @override
  Widget build(BuildContext context) {
    if (_desktop) {
      // PC: mpv quita los silencios con un filtro de audio (sirve también
      // para música en streaming).
      final enabled = ref.watch(
        settingsControllerProvider.select(
          (s) => s.asData?.value.skipSilenceEnabled ?? false,
        ),
      );
      final sound = GhostSoundSettings.instance;
      if (sound.skipSilence != enabled) {
        sound.skipSilence = enabled;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => GhostAudioFx.instance.applyAll(),
        );
      }
    }
    if (_active) {
      ref.listen<AsyncValue<PlayerSnapshot>>(playerControllerProvider, (previous, next) {
        final snapshot = next.asData?.value;
        if (snapshot != null) _onSnapshot(snapshot);
      });
    }
    return widget.child;
  }

  bool get _enabled =>
      ref.read(settingsControllerProvider).asData?.value.skipSilenceEnabled ?? false;

  void _onSnapshot(PlayerSnapshot snapshot) {
    final id = snapshot.trackId;
    if (id != _trackId) {
      _trackId = id;
      _bounds = null;
      _startDone = false;
      _endDone = false;
      _gapsDone.clear();
      _retry?.cancel();
      final generation = ++_generation;
      // Siempre se analiza (aunque "Saltar silencios" esté apagado): los
      // minutos de silencio dentro de la canción se quitan igual.
      if (id != null && id.isNotEmpty) {
        unawaited(_loadBounds(generation, attempt: 0));
      }
      return;
    }
    if (snapshot.status != PlayerStatus.playing) return;
    final bounds = _bounds;
    if (bounds == null) return;
    final controller = ref.read(playerControllerProvider.notifier);
    final position = snapshot.position;
    final settings = ref.read(settingsControllerProvider).asData?.value;
    final crossfade = settings?.crossfadeEnabled ?? false;

    // Huecos largos de silencio (15 s o más): siempre.
    for (var i = 0; i < bounds.gaps.length; i++) {
      if (_gapsDone.contains(i)) continue;
      final (gapStart, gapEnd) = bounds.gaps[i];
      if (position < gapStart + const Duration(milliseconds: 600) ||
          position >= gapEnd - const Duration(seconds: 2)) {
        continue;
      }
      _gapsDone.add(i);
      final tail = gapEnd >= bounds.duration - const Duration(milliseconds: 1500);
      debugPrint(
        '[GhostSilence] "${snapshot.title}": silencio de '
        '${(gapEnd - gapStart).inSeconds}s en ${gapStart.inSeconds}s; '
        '${tail ? 'se pasa a la siguiente' : 'se salta'}',
      );
      if (!tail) {
        unawaited(controller.seek(gapEnd - const Duration(milliseconds: 300)));
      } else if (crossfade) {
        // Con crossfade se lleva la canción justo antes de su final para que
        // la siguiente entre mezclada como siempre (sin reiniciarse).
        final target = bounds.duration -
            settings!.crossfadeDuration -
            const Duration(milliseconds: 400);
        if (target > position) unawaited(controller.seek(target));
      } else {
        _endDone = true;
        unawaited(controller.playNext(automatic: true));
      }
      return;
    }

    if (!_enabled) return;
    if (!_startDone) {
      _startDone = true;
      if (bounds.start > const Duration(milliseconds: 450) &&
          position < bounds.start - const Duration(milliseconds: 250)) {
        unawaited(controller.seek(bounds.start));
        return;
      }
    }
    final duration = snapshot.duration;
    // Con crossfade activo la siguiente ya entra mezclada: saltar al final
    // aquí la reiniciaba desde cero.
    if (!_endDone &&
        !crossfade &&
        duration != null &&
        duration - bounds.end > const Duration(milliseconds: 1500) &&
        position >= bounds.end) {
      _endDone = true;
      unawaited(controller.playNext(automatic: true));
    }
  }

  Future<void> _loadBounds(int generation, {required int attempt}) async {
    try {
      final controller = ref.read(playerControllerProvider.notifier);
      final path = await controller.ghostCurrentFilePath();
      if (generation != _generation || !mounted) return;
      if (path == null || !File(path).existsSync()) {
        // Se está escuchando por internet y aún no hay archivo en caché:
        // se vuelve a intentar cuando termine de guardarse.
        if (attempt < 12) {
          _retry = Timer(
            const Duration(seconds: 15),
            () => unawaited(_loadBounds(generation, attempt: attempt + 1)),
          );
        }
        return;
      }
      if (!_cache.containsKey(path)) {
        final result = await _channel.invokeMapMethod<String, Object?>(
          'silenceBounds',
          {'path': path},
        );
        final start = (result?['startMs'] as num?)?.toInt();
        final end = (result?['endMs'] as num?)?.toInt();
        final total = (result?['durationMs'] as num?)?.toInt();
        final gaps = <(Duration, Duration)>[];
        final rawGaps = result?['gaps'];
        if (rawGaps is List) {
          for (final gap in rawGaps) {
            if (gap is List && gap.length == 2) {
              final a = (gap[0] as num?)?.toInt();
              final b = (gap[1] as num?)?.toInt();
              if (a != null && b != null && b > a) {
                gaps.add((Duration(milliseconds: a), Duration(milliseconds: b)));
              }
            }
          }
        }
        _cache[path] = start == null || end == null || end <= start
            ? null
            : _Bounds(
                Duration(milliseconds: start),
                Duration(milliseconds: end),
                Duration(milliseconds: total ?? end),
                gaps,
              );
        if (_cache.length > 200) _cache.remove(_cache.keys.first);
        if (gaps.isNotEmpty) {
          debugPrint('[GhostSilence] ${gaps.length} hueco(s) de silencio en $path');
        }
      }
      if (generation != _generation) return;
      _bounds = _cache[path];
    } on Object catch (error) {
      debugPrint('[GhostSilence] $error');
    }
  }
}
