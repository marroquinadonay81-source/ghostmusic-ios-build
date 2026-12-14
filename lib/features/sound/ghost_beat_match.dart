// Beat-matching del Modo DJ (iPhone y Android).
//
// Mientras dos canciones se mezclan:
// 1. Ritmo: la canción que se va cambia un poquito su velocidad (sin cambiar
//    el tono) hasta quedar al mismo BPM que la que entra. La que entra suena
//    siempre a su velocidad normal, así que al terminar la mezcla no hay que
//    corregir nada.
// 2. Golpes: con el ritmo igualado, se mide dónde cae el último golpe de cada
//    una. Si no coinciden, la que se va se frena o se apura un momento hasta
//    que los golpes caen juntos.
//
// El BPM de cada canción se guarda en el teléfono: la próxima vez que una
// canción entre en una mezcla ya se sabe su ritmo desde el primer segundo.
// Si la canción nunca sonó, se mide en los primeros segundos de la mezcla.
// En PC no se puede medir el ritmo, así que ahí no se usa.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/just_audio_player_service.dart';

class GhostBeatMatch {
  GhostBeatMatch._();

  static final GhostBeatMatch instance = GhostBeatMatch._();

  static const _memoryKey = 'ghost_dj_bpm_v1';
  static const _maxMemory = 3000;

  /// Diferencia máxima de ritmo que se iguala (8 %). Más que eso se oiría
  /// raro: ahí se mezcla normal.
  static const _maxStretch = 0.08;

  /// Cuánto se frena o apura la que se va para juntar los golpes (5 %).
  static const _nudge = 0.05;

  final Map<String, double> _memory = <String, double>{};
  bool _memoryLoaded = false;
  Timer? _saveTimer;

  /// Canción que suena y la que sigue (título|artista en minúsculas).
  String? currentKey;
  String? nextKey;

  // ----- Estado de la mezcla que está sonando -----
  bool _active = false;
  double? _inBpm;
  final List<double> _inVotes = <double>[];
  DateTime? _inBeat;
  DateTime? _outBeat;
  double _appliedFactor = 1;
  double? _ratio;
  /// Último cambio de velocidad mandado al reproductor.
  DateTime? _lastApplyAt;
  DateTime? _tempoReachedAt;
  int _nudges = 0;
  DateTime? _nudgeUntil;
  double _nudgeDelta = 0;

  /// La nueva ya pasó a ser la principal (a media mezcla): se deja el ritmo
  /// como quedó y ya no se mide nada (los reproductores cambiaron de papel).
  bool _frozen = false;

  void freeze() {
    if (!_active) return;
    _frozen = true;
    _nudgeUntil = null;
    // Sin el empujón: solo el ritmo igualado.
    final ratio = _ratio;
    if (ratio != null) _apply(ratio, force: true);
  }

  static String keyFor(String title, String artist) =>
      '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';

  Future<void> load() async {
    if (_memoryLoaded) return;
    _memoryLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_memoryKey);
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      data.forEach((key, value) {
        if (value is num && value > 0) _memory[key] = value.toDouble();
      });
    } catch (_) {}
  }

  /// BPM guardado de una canción (null = nunca se midió).
  double? bpmFor(String? key) => key == null ? null : _memory[key];

  void _remember(String? key, double bpm) {
    if (key == null || key.isEmpty || bpm < 60 || bpm > 200) return;
    final old = _memory[key];
    if (old != null && (old - bpm).abs() < 0.5) return;
    _memory.remove(key);
    _memory[key] = bpm;
    while (_memory.length > _maxMemory) {
      _memory.remove(_memory.keys.first);
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 5), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_memoryKey, jsonEncode(_memory));
      } catch (_) {}
    });
  }

  /// La canción que suena ya tiene su ritmo medido (fuera de una mezcla).
  void rememberCurrent(double bpm) => _remember(currentKey, bpm);

  DateTime _beatTime(double beatAgo, double speed) => DateTime.now().subtract(
    Duration(microseconds: (beatAgo / speed * 1e6).round()),
  );

  /// Reporte de la canción que se va, durante la mezcla.
  void onOutgoingBeat(double? beatAgo) {
    if (!_active || _frozen || beatAgo == null || beatAgo < 0) return;
    // Solo cuenta lo medido con el ritmo ya igualado y sin empujón.
    final reached = _tempoReachedAt;
    if (reached == null ||
        DateTime.now().difference(reached) < const Duration(milliseconds: 600)) {
      return;
    }
    if (_nudgeUntil != null) return;
    _outBeat = _beatTime(beatAgo, _appliedFactor);
  }

  /// Reporte de la canción que entra, durante la mezcla.
  void onIncomingTempo({
    required double bpm,
    required double confidence,
    double? beatAgo,
  }) {
    if (!_active || _frozen) return;
    if (confidence > 0.12 && bpm >= 60 && bpm <= 200) {
      _inVotes.add(bpm);
      if (_inVotes.length > 5) _inVotes.removeAt(0);
      if (_inVotes.length >= 2) {
        final sorted = List<double>.of(_inVotes)..sort();
        final measured = sorted[sorted.length ~/ 2];
        // Lo medido en vivo manda sobre lo guardado si difiere bastante.
        final saved = _inBpm;
        if (saved == null || (_relative(saved, measured) - 1).abs() > 0.03) {
          _inBpm = measured;
          _ratio = null;
        }
        _remember(nextKey, measured);
      }
    }
    if (beatAgo != null && beatAgo >= 0) {
      _inBeat = _beatTime(beatAgo, 1);
    }
  }

  /// [b] respecto de [a], probando mitad y doble del ritmo.
  static double _relative(double a, double b) {
    var best = b / a;
    for (final k in const [0.5, 2.0]) {
      final r = b * k / a;
      if ((r - 1).abs() < (best - 1).abs()) best = r;
    }
    return best;
  }

  /// Empieza una mezcla.
  void start() {
    _reset();
    _active = true;
    _inBpm = bpmFor(nextKey);
  }

  /// Un paso de la mezcla ([value] 0–1) con el BPM de la que se va.
  void tick(double value, double? outBpm) {
    if (_frozen) return;
    if (!_active) start();
    final inBpm = _inBpm;
    if (outBpm == null || inBpm == null || outBpm <= 0) return;
    var ratio = _ratio;
    if (ratio == null) {
      final r = _relative(outBpm, inBpm);
      if ((r - 1).abs() > _maxStretch) {
        // Ritmos muy distintos: mezcla normal.
        _apply(1);
        return;
      }
      ratio = _ratio = r;
      _tempoReachedAt = null;
      _outBeat = null;
    }
    if (value >= 0.92) return;
    // El ritmo se iguala de un solo paso. Antes subía poquito a poquito
    // (un cambio cada 40 ms) y en el iPhone cada cambio de velocidad frena
    // un instante el reproductor: la canción que se va se callaba como un
    // segundo y medio al empezar la mezcla.
    var factor = ratio;
    _tempoReachedAt ??= DateTime.now();

    final now = DateTime.now();
    final until = _nudgeUntil;
    if (until != null) {
      if (now.isBefore(until)) {
        factor *= 1 + _nudgeDelta;
      } else {
        _nudgeUntil = null;
        _outBeat = null; // hay que volver a medir después del empujón
      }
    } else {
      _maybeNudge(value, ratio * outBpm, inBpm);
    }
    _apply(factor);
  }

  void _maybeNudge(double value, double outTempo, double inTempo) {
    final inBeat = _inBeat;
    final outBeat = _outBeat;
    if (inBeat == null ||
        outBeat == null ||
        _tempoReachedAt == null ||
        _nudges >= 3 ||
        value > 0.75) {
      return;
    }
    // Rejilla más fina de las dos (por si una va a medio tiempo).
    final period = 60 / math.max(outTempo, inTempo);
    var diff = inBeat.difference(outBeat).inMicroseconds / 1e6;
    diff -= period * (diff / period).roundToDouble();
    if (diff.abs() < 0.025) return;
    // Golpe de la que entra después → la que se va se frena un momento.
    _nudgeDelta = diff > 0 ? -_nudge : _nudge;
    final seconds = (diff.abs() / _nudge).clamp(0.6, 6.0);
    _nudgeUntil = DateTime.now().add(
      Duration(milliseconds: (seconds * 1000).round()),
    );
    _nudges++;
    debugPrint(
      '[GhostBeatMatch] golpes separados ${(diff * 1000).round()} ms: '
      'empujón de ${seconds.toStringAsFixed(1)} s',
    );
  }

  void _apply(double factor, {bool force = false}) {
    if ((factor - _appliedFactor).abs() < 0.002) return;
    // Pocos cambios de velocidad: como mucho uno cada medio segundo.
    final now = DateTime.now();
    final last = _lastApplyAt;
    if (!force &&
        factor != 1 &&
        last != null &&
        now.difference(last) < const Duration(milliseconds: 500)) {
      return;
    }
    _lastApplyAt = now;
    _appliedFactor = factor;
    JustAudioPlayerService.applyDjOutgoingTempo(factor);
  }

  /// Terminó (o se cortó) la mezcla: todo a su velocidad normal.
  void end() {
    final wasActive = _active || _appliedFactor != 1;
    _reset();
    if (wasActive) JustAudioPlayerService.applyDjOutgoingTempo(1);
  }

  void _reset() {
    _active = false;
    _frozen = false;
    _inBpm = null;
    _inVotes.clear();
    _inBeat = null;
    _outBeat = null;
    _appliedFactor = 1;
    _ratio = null;
    _lastApplyAt = null;
    _tempoReachedAt = null;
    _nudges = 0;
    _nudgeUntil = null;
    _nudgeDelta = 0;
  }
}
