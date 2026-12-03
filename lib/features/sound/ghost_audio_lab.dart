// Audio Lab de GhostMusic (Android).
//
// Reemplaza al ecualizador anterior del celular. Se engancha a la sesión de
// audio de cada reproductor (también al segundo reproductor del crossfade) y
// aplica: ecualizador de 10 bandas reales con preamp, normalizador de volumen,
// bajos, sonido 3D, volumen extra, velocidad y tono.
//
// La parte nativa está en third_party/ghost_audio_lab.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart' show AudioPlayer;
import 'package:shared_preferences/shared_preferences.dart';

import 'ghost_sound.dart'
    show ghostEqPresets, ghostEqBands, GhostEqPreset, GhostSoundSettings;

/// Escenarios: combinaciones listas de ecualizador + efectos.
class GhostStagePreset {
  const GhostStagePreset(
    this.id,
    this.label,
    this.description, {
    required this.gains,
    this.bass = 0,
    this.spatial = 0,
    this.loudnessDb = 0,
  });

  final String id;
  final String label;
  final String description;
  final List<double> gains;
  final double bass;
  final double spatial;
  final double loudnessDb;
}

const ghostStagePresets = <GhostStagePreset>[
  GhostStagePreset('studio', 'Estudio', 'Neutro y limpio, como en la mezcla',
      gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  GhostStagePreset('concert', 'Concierto', 'Más amplio, con aire y graves de escenario',
      gains: [3, 2, 1, 0, -1, 0, 1, 2, 3, 3], spatial: 0.65, bass: 0.25),
  GhostStagePreset('club', 'Club', 'Bajo que se siente en el pecho',
      gains: [6, 5, 3, 1, -1, -1, 0, 1, 2, 2], bass: 0.6, loudnessDb: 2),
  GhostStagePreset('car', 'Carro', 'Compensa el ruido del camino',
      gains: [4, 3, 2, 0, 0, 1, 2, 3, 3, 2], bass: 0.3, loudnessDb: 3),
  GhostStagePreset('podcast', 'Voces', 'Las voces adelante, claras',
      gains: [-3, -2, -1, 1, 3, 4, 4, 2, 0, -1]),
  GhostStagePreset('night', 'Noche', 'Suave para escuchar bajito',
      gains: [-1, 0, 1, 1, 1, 1, 0, -1, -2, -3], loudnessDb: 1),
];

class GhostAudioLab extends ChangeNotifier {
  GhostAudioLab._();

  static final GhostAudioLab instance = GhostAudioLab._();

  static const _channel = MethodChannel('ghost_music/audio_lab');
  static const _key = 'ghost_audio_lab_v1';

  /// En todos lados: Android con su motor completo; iPhone y PC con el
  /// ecualizador de GhostMusic (10 bandas, bajos, volumen extra).
  static bool get available => !kIsWeb;

  /// Motor completo (normalizar, velocidad y tono): solo Android.
  static bool get fullEngine => !kIsWeb && Platform.isAndroid;

  /// Sonido 3D: Android y iPhone.
  static bool get supportsSpatial =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static const _iosChannel = MethodChannel('ghost_music/lock_artwork');

  bool enabled = true;
  bool eqEnabled = false;
  String eqPreset = 'flat';
  List<double> eqGains = List<double>.filled(10, 0);
  double preamp = 0;
  bool normalize = false;
  double bass = 0;
  double spatial = 0;
  double loudnessDb = 0;
  String? stage;
  double speed = 1.0;
  double pitch = 1.0;

  /// Información del teléfono (10 bandas reales o ecualizador del sistema).
  bool tenBands = true;

  final Map<AudioPlayer, StreamSubscription<int?>> _players = {};
  final Map<AudioPlayer, int> _sessions = {};
  bool _loaded = false;
  Timer? _pushDebounce;

  bool get effectsActive =>
      enabled &&
      (eqEnabled ||
          normalize ||
          bass > 0.01 ||
          spatial > 0.01 ||
          loudnessDb > 0.05 ||
          speed != 1.0 ||
          pitch != 1.0);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final d = jsonDecode(raw) as Map<String, dynamic>;
        enabled = d['enabled'] as bool? ?? true;
        eqEnabled = d['eqEnabled'] == true;
        eqPreset = d['eqPreset'] as String? ?? 'flat';
        final g = (d['eqGains'] as List?)?.map((v) => (v as num).toDouble()).toList();
        if (g != null && g.length == 10) eqGains = g;
        preamp = (d['preamp'] as num?)?.toDouble() ?? 0;
        normalize = d['normalize'] == true;
        bass = (d['bass'] as num?)?.toDouble() ?? 0;
        spatial = (d['spatial'] as num?)?.toDouble() ?? 0;
        loudnessDb = (d['loudnessDb'] as num?)?.toDouble() ?? 0;
        stage = d['stage'] as String?;
        speed = ((d['speed'] as num?)?.toDouble() ?? 1).clamp(0.5, 2.0).toDouble();
        pitch = ((d['pitch'] as num?)?.toDouble() ?? 1).clamp(0.5, 2.0).toDouble();
      }
    } catch (_) {}
    if (fullEngine) {
      try {
        final info = await _channel.invokeMapMethod<String, Object?>('info');
        tenBands = info?['tenBands'] as bool? ?? true;
      } catch (_) {}
    }
    notifyListeners();
    _push();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'enabled': enabled,
          'eqEnabled': eqEnabled,
          'eqPreset': eqPreset,
          'eqGains': eqGains,
          'preamp': preamp,
          'normalize': normalize,
          'bass': bass,
          'spatial': spatial,
          'loudnessDb': loudnessDb,
          'stage': stage,
          'speed': speed,
          'pitch': pitch,
        }),
      );
    } catch (_) {}
  }

  /// Lo llama el servicio del reproductor por cada AudioPlayer que crea.
  void trackPlayer(AudioPlayer player) {
    if (!fullEngine) {
      // iPhone: el ecualizador va por el reproductor nativo, no por sesión.
      unawaited(load());
      return;
    }
    if (_players.containsKey(player)) return;
    unawaited(load());
    _players[player] = player.androidAudioSessionIdStream.listen((session) {
      final previous = _sessions[player];
      if (previous == session) return;
      if (previous != null) {
        unawaited(_invoke('detach', {'session': previous}));
      }
      if (session == null || session <= 0) {
        _sessions.remove(player);
        return;
      }
      _sessions[player] = session;
      unawaited(_attach(session));
      _applyRate(player);
    });
  }

  void untrackPlayer(AudioPlayer player) {
    unawaited(_players.remove(player)?.cancel());
    final session = _sessions.remove(player);
    if (session != null) unawaited(_invoke('detach', {'session': session}));
  }

  Future<void> _attach(int session) async {
    await _invoke('setParams', _params());
    await _invoke('attach', {'session': session});
  }

  Future<Object?> _invoke(String method, [Object? args]) async {
    if (!fullEngine) return null;
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } catch (error) {
      debugPrint('GhostAudioLab $method: $error');
      return null;
    }
  }

  Map<String, Object?> _params() => {
    'enabled': enabled,
    'eqEnabled': eqEnabled,
    'eqGains': eqGains,
    'preamp': preamp,
    'normalize': normalize,
    'bass': bass,
    'spatial': spatial,
    'loudnessDb': loudnessDb,
  };

  void _applyRate(AudioPlayer player) {
    final s = enabled ? speed : 1.0;
    final p = enabled ? pitch : 1.0;
    try {
      if ((player.speed - s).abs() > 0.001) {
        unawaited(player.setSpeed(s).catchError((Object _) {}));
      }
      if ((player.pitch - p).abs() > 0.001) {
        unawaited(player.setPitch(p).catchError((Object _) {}));
      }
    } catch (_) {}
  }

  /// Envía los ajustes al motor (agrupados para no saturar al mover sliders).
  void _push() {
    _pushDebounce?.cancel();
    _pushDebounce = Timer(const Duration(milliseconds: 60), () {
      if (!fullEngine) {
        _pushLite();
        return;
      }
      unawaited(_invoke('setParams', _params()));
      for (final player in _players.keys) {
        _applyRate(player);
      }
    });
  }

  void _changed({bool clearStage = true}) {
    if (clearStage) stage = null;
    notifyListeners();
    _push();
    unawaited(_save());
  }

  void setEnabled(bool value) {
    enabled = value;
    _changed(clearStage: false);
  }

  void setEqEnabled(bool value) {
    eqEnabled = value;
    _changed(clearStage: false);
  }

  void setBand(int index, double gain) {
    eqGains = List<double>.of(eqGains)..[index] = gain.clamp(-12.0, 12.0).toDouble();
    eqPreset = 'custom';
    eqEnabled = true;
    _changed();
  }

  void applyEqPreset(GhostEqPreset preset) {
    eqGains = List<double>.of(preset.gains);
    eqPreset = preset.id;
    eqEnabled = true;
    _changed();
  }

  void setPreamp(double value) {
    preamp = value.clamp(-12.0, 6.0).toDouble();
    _changed(clearStage: false);
  }

  void setNormalize(bool value) {
    normalize = value;
    _changed(clearStage: false);
  }

  void setBass(double value) {
    bass = value.clamp(0.0, 1.0).toDouble();
    _changed();
  }

  void setSpatial(double value) {
    spatial = value.clamp(0.0, 1.0).toDouble();
    _changed();
  }

  void setLoudness(double value) {
    loudnessDb = value.clamp(0.0, 10.0).toDouble();
    _changed();
  }

  void setSpeed(double value) {
    speed = value.clamp(0.5, 2.0).toDouble();
    _changed(clearStage: false);
  }

  void setPitch(double value) {
    pitch = value.clamp(0.5, 2.0).toDouble();
    _changed(clearStage: false);
  }

  void applyStage(GhostStagePreset preset) {
    eqGains = List<double>.of(preset.gains);
    eqPreset = 'custom';
    eqEnabled = true;
    bass = preset.bass;
    spatial = preset.spatial;
    loudnessDb = preset.loudnessDb;
    stage = preset.id;
    enabled = true;
    notifyListeners();
    _push();
    unawaited(_save());
  }

  void resetAll() {
    eqEnabled = false;
    eqPreset = 'flat';
    eqGains = List<double>.filled(10, 0);
    preamp = 0;
    normalize = false;
    bass = 0;
    spatial = 0;
    loudnessDb = 0;
    stage = null;
    speed = 1;
    pitch = 1;
    notifyListeners();
    _push();
    unawaited(_save());
  }

  String get eqPresetLabel {
    if (eqPreset == 'custom') return 'Personalizado';
    for (final p in ghostEqPresets) {
      if (p.id == eqPreset) return p.label;
    }
    return 'Plano';
  }

  static List<int> get bands => ghostEqBands;

  // Bajos: estante que sube 32-250 Hz (al 100% = +8 dB en lo más grave).
  static const _bassCurve = <double>[8, 7, 5, 2.5, 0.5, 0, 0, 0, 0, 0];
  // Volumen extra: "loudness", un poco más en graves y agudos.
  static const _loudCurve = <double>[0.4, 0.3, 0.15, 0, 0, 0, 0, 0.1, 0.25, 0.35];

  /// Ganancias de las 10 bandas para iPhone y PC (ecualizador + bajos +
  /// volumen extra juntos).
  List<double> get liteGains {
    final gains = List<double>.filled(10, 0);
    if (!enabled) return gains;
    for (var i = 0; i < 10; i++) {
      var g = 0.0;
      if (eqEnabled && i < eqGains.length) g += eqGains[i];
      g += bass * _bassCurve[i];
      g += loudnessDb * _loudCurve[i];
      gains[i] = g.clamp(-12.0, 12.0).toDouble();
    }
    return gains;
  }

  /// Volumen general en dB (preamp + volumen extra).
  double get litePreamp => enabled ? preamp + loudnessDb * 0.6 : 0;

  void _pushLite() {
    if (kIsWeb) return;
    final gains = liteGains;
    final pre = litePreamp;
    if (Platform.isIOS) {
      unawaited(
        _iosChannel
            .invokeMethod<void>('setEq', {
              'enabled': enabled,
              'gains': gains,
              'preamp': pre,
              'spatial': enabled ? spatial : 0.0,
            })
            .catchError((Object _) {}),
      );
      return;
    }
    // PC / Linux / Mac: lo aplica mpv.
    GhostSoundSettings.instance.setLabOverride(gains, pre);
  }
}
