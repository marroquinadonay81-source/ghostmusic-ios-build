// Modo DJ de GhostMusic: transiciones entre canciones como las de un DJ.
//
// Se engancha a la rampa del crossfade (la misma en iPhone, Android y PC). En
// cada paso calcula cuánto bajo y cuántos agudos tiene que perder la canción
// que se va y la que entra, y cada plataforma lo aplica a su reproductor:
// - iPhone: en el motor de audio de cada canción (GhostLockArtworkPlugin).
// - Android: en el ecualizador de la sesión de cada reproductor.
// - PC: en el ecualizador de mpv de cada reproductor.
// La canción que entra se reconoce porque va en sus primeros segundos.
//
// Parte 2: escucha el ritmo de la canción que suena (BPM) para que el cambio
// dure 8 compases, y si la canción se apaga sola al final arranca la mezcla
// ahí mismo (iPhone y Android miden el ritmo y el volumen; la PC solo el
// volumen).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ghost_audio_lab.dart';
import 'ghost_beat_match.dart';
import 'ghost_mix_it.dart';
import 'ghost_sound.dart' show GhostAudioFx, GhostSoundSettings;

class GhostDjStyle {
  const GhostDjStyle(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;
}

const ghostDjStyles = <GhostDjStyle>[
  GhostDjStyle(
    'automix',
    'Automix',
    'Como Apple Music: la nueva entra sin su intro, se pasan el bajo a la '
        'mitad y la que se va se aleja con un barrido',
  ),
  GhostDjStyle(
    'bass',
    'Cambio de bajos',
    'Las dos suenan juntas y a la mitad se pasan el bajo, como en un club',
  ),
  GhostDjStyle(
    'sweep',
    'Barrido',
    'La que se va se queda sin bajos y se apaga; la nueva entra limpia',
  ),
  GhostDjStyle(
    'smooth',
    'Suave',
    'Fundido clásico, sin tocar el ecualizador',
  ),
];

/// Recortes (dB) de bajos y agudos para cada canción en un punto del cambio.
class GhostDjTrims {
  const GhostDjTrims({
    this.outLow = 0,
    this.outHigh = 0,
    this.inLow = 0,
    this.inHigh = 0,
  });

  static const none = GhostDjTrims();

  final double outLow;
  final double outHigh;
  final double inLow;
  final double inHigh;

  bool get isNone =>
      outLow.abs() < 0.05 &&
      outHigh.abs() < 0.05 &&
      inLow.abs() < 0.05 &&
      inHigh.abs() < 0.05;
}

double _smooth(double x) {
  final t = x.clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Curvas de cada estilo (también las usa el dibujito de la pantalla).
GhostDjTrims ghostDjTrimsFor(String style, double progress) {
  final p = progress.clamp(0.0, 1.0);
  switch (style) {
    case 'automix':
      // La que entra llega sin bajos y con poco brillo; a la mitad se pasan
      // el bajo (como en un club) y la que se va pierde los agudos al final.
      // El cambio de bajos va junto con el cruce de volumen (a un tercio
      // de la mezcla) y es más largo: antes era a la mitad, cuando la nueva
      // ya sonaba fuerte, y al volverle el bajo se oía un salto de volumen.
      final swap = _smooth((p - 0.18) / 0.27);
      return GhostDjTrims(
        outLow: -15 * swap,
        outHigh: -10 * _smooth((p - 0.3) / 0.35),
        inLow: -12 * (1 - swap),
        inHigh: -5 * (1 - _smooth(p / 0.35)),
      );
    case 'bass':
      final k = _smooth((p - 0.22) / 0.2);
      return GhostDjTrims(outLow: -14 * k, inLow: -12 * (1 - k));
    case 'sweep':
      return GhostDjTrims(
        outLow: -14 * _smooth(p / 0.85),
        outHigh: -9 * _smooth((p - 0.2) / 0.8),
        inLow: -14 * (1 - _smooth((p - 0.15) / 0.85)),
        inHigh: -6 * (1 - _smooth(p / 0.7)),
      );
    default:
      return GhostDjTrims.none;
  }
}

class GhostDjMode extends ChangeNotifier {
  GhostDjMode._();

  static final GhostDjMode instance = GhostDjMode._();

  static const _key = 'ghost_dj_v1';
  static const _iosChannel = MethodChannel('ghost_music/lock_artwork');

  bool enabled = false;
  String style = 'automix';

  /// Automix activo (salta intros y mezcla largo).
  bool get automixActive => enabled && style == 'automix';

  /// Progreso de la mezcla que suena (0–1), o null si no se está mezclando.
  /// Lo usan los reproductores para mostrar "Mezclando".
  static final ValueNotifier<double?> mixing = ValueNotifier<double?>(null);

  /// Largo (segundos) de la mezcla que está sonando.
  static double rampSeconds = 0;
  Timer? _mixingClear;

  /// "Mezclando" se queda unos segundos después del cambio, como en Apple
  /// Music (la canción nueva entra mientras todavía dice Mezclando).
  static const _mixingTail = Duration(seconds: 4);

  void _endMixingSoon() {
    _mixingClear?.cancel();
    if (mixing.value == null) return;
    mixing.value = 1;
    _mixingClear = Timer(_mixingTail, () => mixing.value = null);
  }

  void _markMixing(double value) {
    _mixingClear?.cancel();
    if (value >= 1) {
      _endMixingSoon();
      return;
    }
    final current = mixing.value;
    if (current == null || (value - current).abs() >= 0.01) {
      mixing.value = value;
    }
    // Si la rampa se corta (pausa, salto), se quita sola.
    _mixingClear = Timer(const Duration(milliseconds: 1500), () {
      mixing.value = null;
    });
  }

  /// El cambio dura 8 compases del ritmo de la canción.
  bool smartLength = true;

  /// Si la canción se apaga sola al final, mezclar desde ahí.
  bool outroStart = true;

  /// Beat-matching: igualar el ritmo y juntar los golpes al mezclar.
  bool beatMatch = true;

  /// Ritmo de la canción que suena (null = todavía no se sabe).
  double? bpm;
  double bpmConfidence = 0;

  /// La canción ya entró a su final (se está apagando).
  bool outroDetected = false;

  /// BPM: en PC no se puede medir.
  static bool get canDetectTempo => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  bool get analysisWanted =>
      enabled && (smartLength || outroStart || beatMatch);

  double _lastPosition = 0;
  double _trackDuration = 0;
  DateTime _lastAdjustAt = DateTime.fromMillisecondsSinceEpoch(0);
  double? _lowSince;
  final List<double> _bpmVotes = [];
  Timer? _pcTimer;
  double _pcShort = 0;
  double _pcSum = 0;
  int _pcCount = 0;

  /// Progreso del cambio que está sonando (null = no hay cambio).
  double? progress;

  bool _loaded = false;
  Timer? _endTimer;

  /// Estilo de este cambio (el de Mix It de la canción que se va, si tiene).
  String? _rampStyle;
  bool _incomingSought = false;

  /// Segundo donde entra la canción nueva en esta mezcla (0 = desde el
  /// inicio). El iPhone lo usa para saber cuál es la que entra.
  double incomingStart = 0;

  /// Largo del cambio pedido por Mix It (se aplica al empezar en la Salida).
  Duration? _cueLength;

  /// La Salida solo cuenta si la canción pasó por ella sonando (así marcar
  /// "Aquí" no arranca la mezcla de golpe).
  double? _cueArmedAt;
  bool _sentActive = false;

  GhostDjStyle get currentStyle =>
      ghostDjStyles.firstWhere((s) => s.id == style, orElse: () => ghostDjStyles.first);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final d = jsonDecode(raw) as Map<String, dynamic>;
        enabled = d['enabled'] == true;
        final s = d['style'] as String?;
        if (ghostDjStyles.any((x) => x.id == s)) style = s!;
        smartLength = d['smartLength'] as bool? ?? true;
        outroStart = d['outroStart'] as bool? ?? true;
        beatMatch = d['beatMatch'] as bool? ?? true;
      }
    } catch (_) {}
    unawaited(GhostBeatMatch.instance.load());
    notifyListeners();
    _syncAnalysis();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'enabled': enabled,
          'style': style,
          'smartLength': smartLength,
          'outroStart': outroStart,
          'beatMatch': beatMatch,
        }),
      );
    } catch (_) {}
  }

  void setEnabled(bool value) {
    enabled = value;
    if (!value) onRampEnd();
    notifyListeners();
    unawaited(_save());
    _syncAnalysis();
  }

  void setSmartLength(bool value) {
    smartLength = value;
    notifyListeners();
    unawaited(_save());
    _syncAnalysis();
  }

  void setBeatMatch(bool value) {
    beatMatch = value;
    if (!value) GhostBeatMatch.instance.end();
    notifyListeners();
    unawaited(_save());
    _syncAnalysis();
  }

  void setOutroStart(bool value) {
    outroStart = value;
    notifyListeners();
    unawaited(_save());
    _syncAnalysis();
  }

  bool _analysisSent = false;

  /// Prende o apaga la medición del ritmo/volumen en cada plataforma.
  void _syncAnalysis() {
    if (kIsWeb) return;
    final want = analysisWanted;
    if (want == _analysisSent) return;
    _analysisSent = want;
    if (!want) {
      bpm = null;
      outroDetected = false;
    }
    if (Platform.isIOS) {
      unawaited(
        _iosChannel
            .invokeMethod<void>('setDjAnalyze', {'enabled': want})
            .catchError((Object _) {}),
      );
    } else if (Platform.isAndroid) {
      GhostAudioLab.instance.setAnalysis(want);
    } else {
      // PC: mide el volumen con un filtro de mpv y lo lee seguido.
      GhostSoundSettings.instance.setDjMeter(want);
      _pcTimer?.cancel();
      _pcTimer = want
          ? Timer.periodic(const Duration(milliseconds: 300), (_) => unawaited(_pollPc()))
          : null;
    }
  }

  Future<void> _pollPc() async {
    final level = await GhostAudioFx.instance.readDjLevel();
    if (level == null) return;
    _pcShort += (level.rms - _pcShort) * 0.2;
    if (level.rms > 0.002) {
      _pcSum += level.rms;
      _pcCount++;
    }
    final avg = _pcCount > 0 ? _pcSum / _pcCount : 0;
    if (avg <= 0) return;
    _checkOutro(_pcShort / avg, level.position);
  }

  /// Reporte del ritmo y volumen (iPhone/Android). [time] es la posición de
  /// la canción medida; si no es la que suena (es la que entra), se ignora.
  void onTempo({
    required double bpm,
    required double confidence,
    required double loud,
    required double time,
    double? beatAgo,
  }) {
    if (!enabled) return;
    final fresh = DateTime.now().difference(_lastAdjustAt) < const Duration(seconds: 2);
    if (fresh) {
      if ((time - _lastPosition).abs() > 4) {
        // No es la que suena: es la que entra en la mezcla.
        if (progress != null && beatMatch) {
          GhostBeatMatch.instance.onIncomingTempo(
            bpm: bpm,
            confidence: confidence,
            beatAgo: beatAgo,
          );
        }
        return;
      }
      if (progress != null) {
        // Durante la mezcla la que se va cambia de velocidad: su BPM medido
        // ya no es el real. Solo sirve para saber dónde caen sus golpes.
        if (beatMatch) GhostBeatMatch.instance.onOutgoingBeat(beatAgo);
        _checkOutro(loud, time);
        return;
      }
    } else {
      // Sin noticias del crossfade: solo cuenta la canción que ya pasó sus
      // primeros segundos (la que entra va en el inicio).
      if (time < 20) return;
      if (time < _lastPosition - 5) _resetTrack();
      _lastPosition = time;
    }
    if (confidence > 0.12 && bpm >= 60 && bpm <= 200) {
      _bpmVotes.add(bpm);
      if (_bpmVotes.length > 7) _bpmVotes.removeAt(0);
      final sorted = List<double>.of(_bpmVotes)..sort();
      final median = sorted[sorted.length ~/ 2];
      final changed = this.bpm == null || (this.bpm! - median).abs() > 0.5;
      this.bpm = median;
      bpmConfidence = confidence;
      if (_bpmVotes.length >= 3) GhostBeatMatch.instance.rememberCurrent(median);
      if (changed) notifyListeners();
    }
    _checkOutro(loud, time);
  }

  void _checkOutro(double ratio, double time) {
    if (!outroStart || _trackDuration <= 0) return;
    final remaining = _trackDuration - time;
    if (remaining > 35 || remaining < 3) {
      _lowSince = null;
      return;
    }
    if (ratio < 0.4) {
      _lowSince ??= time;
      if (!outroDetected && time - _lowSince! >= 1.5) {
        outroDetected = true;
        notifyListeners();
      }
    } else if (ratio > 0.55) {
      _lowSince = null;
    }
  }

  void _resetTrack() {
    bpm = null;
    bpmConfidence = 0;
    outroDetected = false;
    _lowSince = null;
    _cueArmedAt = null;
    _bpmVotes.clear();
    _pcShort = 0;
    _pcSum = 0;
    _pcCount = 0;
    notifyListeners();
  }

  /// La usa el crossfade en cada paso: cuánto debe durar el cambio.
  Duration adjustCrossfadeDuration(
    Duration configured,
    Duration? trackDuration,
    Duration position,
  ) {
    final pos = position.inMilliseconds / 1000;
    final dur = (trackDuration?.inMilliseconds ?? 0) / 1000;
    if ((dur - _trackDuration).abs() > 0.5 || pos < _lastPosition - 5) {
      _trackDuration = dur;
      _lastPosition = pos;
      if (enabled) _resetTrack();
    }
    _lastPosition = pos;
    _lastAdjustAt = DateTime.now();
    _cueLength = null;
    if (!enabled || trackDuration == null || dur <= 0) return configured;
    var length = configured;
    final point = GhostMixIt.instance.currentFor(dur);
    final cueLength = point?.length;
    final cueOut = point?.mixOut;
    if (cueOut != null && pos < cueOut - 1) _cueArmedAt = cueOut;
    if (cueOut != null && _cueArmedAt == cueOut) {
      // Mix It: la mezcla empieza en la Salida marcada (aunque falte mucho).
      final out = cueOut.clamp(1.0, math.max(1.0, dur - 1));
      final untilEnd = Duration(milliseconds: ((dur - out) * 1000).round());
      final bars = smartLength && bpm != null ? 8 * 4 * 60 / bpm! : configured.inMilliseconds / 1000;
      _cueLength = Duration(milliseconds: ((cueLength ?? bars.clamp(4.0, 20.0)) * 1000).round());
      return untilEnd;
    }
    if (cueLength != null) {
      return Duration(milliseconds: (cueLength * 1000).round());
    }
    final tempo = bpm;
    final automix = style == 'automix';
    if (smartLength && tempo != null) {
      // Automix mezcla más largo: 12 compases (8 en los otros estilos).
      final bars = (automix ? 12 : 8) * 4 * 60 / tempo;
      length = Duration(milliseconds: (bars.clamp(6.0, 20.0) * 1000).round());
    }
    if (automix && length < const Duration(seconds: 10)) {
      length = const Duration(seconds: 10);
    }
    if (outroStart && outroDetected) {
      final remaining = trackDuration - position;
      if (remaining > length) {
        length = remaining > const Duration(seconds: 24)
            ? const Duration(seconds: 24)
            : remaining;
      }
    }
    return length;
  }

  void setStyle(String id) {
    style = id;
    notifyListeners();
    unawaited(_save());
  }

  /// Lo llama la rampa del crossfade en cada paso.
  void onRamp(double value) {
    _markMixing(value);
    if (!enabled || kIsWeb) return;
    if (progress == null) {
      // Empieza un cambio: estilo de la canción que se va y la que entra a
      // su punto de Entrada.
      final point = GhostMixIt.instance.current;
      _rampStyle = point?.style ?? style;
      _incomingSought = false;
      incomingStart = 0;
      if (beatMatch) GhostBeatMatch.instance.start();
    }
    if (beatMatch) GhostBeatMatch.instance.tick(value, bpm);
    if (!_incomingSought && value < 0.3) {
      _incomingSought = true;
      unawaited(
        GhostMixIt.instance.seekIncoming().then((done) {
          if (!done && (progress ?? 1) < 0.25) _incomingSought = false;
        }),
      );
    }
    progress = value;
    _endTimer?.cancel();
    // Si la rampa se corta sin avisar, se limpia sola.
    _endTimer = Timer(const Duration(milliseconds: 1500), onRampEnd);
    final trims = ghostDjTrimsFor(_rampStyle ?? style, value);
    if (trims.isNone && !_sentActive) return;
    _send(true, trims);
    if (value >= 1) onRampEnd();
  }

  /// Largo real de la rampa: con Salida de Mix It, el largo pedido.
  Duration capRampLength(Duration ramp) {
    final cue = _cueLength;
    if (cue == null || ramp <= cue) return ramp;
    return cue;
  }

  /// La rampa terminó o se canceló: todo vuelve a la normalidad.
  void onRampEnd() {
    GhostBeatMatch.instance.end();
    _endMixingSoon();
    _endTimer?.cancel();
    _endTimer = null;
    if (progress == null && !_sentActive) return;
    progress = null;
    _rampStyle = null;
    _send(false, GhostDjTrims.none);
  }

  void _send(bool active, GhostDjTrims t) {
    _sentActive = active;
    if (kIsWeb) return;
    if (Platform.isIOS) {
      unawaited(
        _iosChannel
            .invokeMethod<void>('setDjMix', {
              'active': active,
              'outLow': t.outLow,
              'outHigh': t.outHigh,
              'inLow': t.inLow,
              'inHigh': t.inHigh,
              'inStart': active ? incomingStart : 0,
            })
            .catchError((Object _) {}),
      );
    } else if (Platform.isAndroid) {
      GhostAudioLab.instance.setDeckTrims(active, t);
    } else {
      unawaited(GhostAudioFx.instance.setDeckTrims(active, t));
    }
  }
}
