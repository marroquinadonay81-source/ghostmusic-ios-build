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

import 'ghost_dj.dart';
import 'ghost_song_tuning.dart' show GhostSongTuning;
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

/// Salas para la reverberación (de la más chica a la más grande).
class GhostRoomPreset {
  const GhostRoomPreset(
    this.id,
    this.label,
    this.description, {
    required this.size,
    required this.damp,
    required this.predelayMs,
    required this.pcDelays,
    required this.pcDecays,
  });

  final String id;
  final String label;
  final String description;

  /// 0..1: qué tan grande suena el lugar (cola más larga).
  final double size;

  /// 0..1: cuánto se apagan los agudos del eco (paredes blandas).
  final double damp;
  final double predelayMs;

  /// PC (mpv): ecos que arman la sala.
  final List<int> pcDelays;
  final List<double> pcDecays;
}

const ghostRoomPresets = <GhostRoomPreset>[
  GhostRoomPreset('room', 'Cuarto', 'Íntimo, como tocando en tu cuarto',
      size: 0.35, damp: 0.6, predelayMs: 0,
      pcDelays: [23, 37, 53], pcDecays: [0.35, 0.25, 0.18]),
  GhostRoomPreset('studio', 'Estudio', 'Un toque de aire, limpio',
      size: 0.5, damp: 0.5, predelayMs: 5,
      pcDelays: [31, 47, 71, 97], pcDecays: [0.4, 0.3, 0.22, 0.15]),
  GhostRoomPreset('hall', 'Salón', 'Salón grande con eco suave',
      size: 0.72, damp: 0.4, predelayMs: 15,
      pcDelays: [60, 97, 131, 173], pcDecays: [0.5, 0.4, 0.32, 0.25]),
  GhostRoomPreset('church', 'Iglesia', 'Cola larga, voces que flotan',
      size: 0.9, damp: 0.25, predelayMs: 25,
      pcDelays: [90, 151, 227, 311, 397], pcDecays: [0.6, 0.5, 0.42, 0.35, 0.28]),
  GhostRoomPreset('arena', 'Estadio', 'Como en vivo en un estadio',
      size: 0.82, damp: 0.15, predelayMs: 60,
      pcDelays: [120, 210, 330, 460], pcDecays: [0.55, 0.45, 0.35, 0.25]),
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

  /// Audífonos elegidos en AutoEQ (null = sin AutoEQ).
  String? autoEqModel;

  /// Sala (reverb): null = apagada.
  String? room;
  double roomMix = 0.35;

  /// Sonido 8D: la música da vueltas alrededor de tu cabeza.
  bool orbit = false;

  /// Vueltas por segundo.
  double orbitSpeed = 0.15;

  /// Vibración al ritmo (celulares). No depende del interruptor del Audio Lab.
  bool hapticBeat = false;
  double hapticStrength = 0.7;
  double hapticSensitivity = 0.5;

  /// Vibración al ritmo disponible: iPhone y Android.
  static bool get supportsHaptics =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static const _beatChannel = MethodChannel('ghost_music/beat');

  /// Cada golpe detectado (0..1), para animar la pantalla.
  final ValueNotifier<double> beat = ValueNotifier<double>(0);
  int beatCount = 0;

  /// Información del teléfono (10 bandas reales o ecualizador del sistema).
  bool tenBands = true;

  final Map<AudioPlayer, StreamSubscription<int?>> _players = {};
  final Set<AudioPlayer> _allPlayers = {};

  /// Todos los reproductores (Mix It los usa para saltar la intro).
  Iterable<AudioPlayer> get players => _allPlayers;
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
          room != null ||
          orbit ||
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
        autoEqModel = d['autoEqModel'] as String?;
        room = d['room'] as String?;
        if (ghostRoomPresets.every((r) => r.id != room)) room = null;
        roomMix = ((d['roomMix'] as num?)?.toDouble() ?? 0.35).clamp(0.0, 1.0).toDouble();
        orbit = d['orbit'] == true;
        orbitSpeed = ((d['orbitSpeed'] as num?)?.toDouble() ?? 0.15).clamp(0.04, 0.6).toDouble();
        hapticBeat = d['hapticBeat'] == true;
        hapticStrength = ((d['hapticStrength'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 1.0).toDouble();
        hapticSensitivity =
            ((d['hapticSensitivity'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0).toDouble();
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
    _listenBeats();
    unawaited(GhostDjMode.instance.load());
    notifyListeners();
    _push();
    _pushHaptics();
  }

  void _listenBeats() {
    if (!supportsHaptics) return;
    Future<Object?> handler(MethodCall call) async {
      if (call.method == 'beat') {
        beatCount++;
        beat.value = (call.arguments as num?)?.toDouble() ?? 0.6;
      } else if (call.method == 'tempo') {
        final m = (call.arguments as Map?) ?? const {};
        double n(String k) => (m[k] as num?)?.toDouble() ?? 0;
        var time = n('time');
        final session = m['session'];
        if (session is int) {
          // Android: la posición la sabe el reproductor de esa sesión.
          final player = _sessions.entries
              .where((e) => e.value == session)
              .map((e) => e.key)
              .firstOrNull;
          if (player == null) return null;
          time = player.position.inMilliseconds / 1000;
        }
        GhostDjMode.instance.onTempo(
          bpm: n('bpm'),
          confidence: n('confidence'),
          loud: m.containsKey('loud') ? n('loud') : 1,
          time: time,
          beatAgo: m.containsKey('beatAgo') ? n('beatAgo') : null,
        );
      }
      return null;
    }

    if (Platform.isIOS) {
      _beatChannel.setMethodCallHandler(handler);
    } else {
      _channel.setMethodCallHandler(handler);
    }
  }

  Future<void> _pushHaptics() async {
    if (!supportsHaptics) return;
    final args = {
      'enabled': hapticBeat,
      'strength': hapticStrength,
      'sensitivity': hapticSensitivity,
    };
    try {
      if (Platform.isIOS) {
        await _iosChannel.invokeMethod<void>('setHaptics', args);
      } else {
        await _channel.invokeMethod<Object?>('setHaptics', args);
      }
    } catch (error) {
      debugPrint('GhostAudioLab haptics: $error');
    }
  }

  /// Modo DJ (Android): medir ritmo y volumen con el Visualizer.
  void setAnalysis(bool value) {
    if (!fullEngine) return;
    unawaited(_invoke('setAnalysis', {'enabled': value}));
  }

  /// Android: pide el permiso para "escuchar" lo que suena (no graba).
  Future<bool> ensureRecordPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('ensureRecordPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Prende o apaga la vibración al ritmo. En Android pide el permiso para
  /// "escuchar" lo que suena (no graba nada). Devuelve false si no se pudo.
  Future<bool> setHapticBeat(bool value) async {
    if (value && !kIsWeb && Platform.isAndroid) {
      bool ok = false;
      try {
        ok = await _channel.invokeMethod<bool>('ensureRecordPermission') ?? false;
      } catch (_) {}
      if (!ok) {
        hapticBeat = false;
        notifyListeners();
        return false;
      }
    }
    hapticBeat = value;
    notifyListeners();
    unawaited(_save());
    await _pushHaptics();
    return true;
  }

  Timer? _hapticDebounce;

  void setHapticStrength(double value) {
    hapticStrength = value.clamp(0.0, 1.0).toDouble();
    _hapticChanged();
  }

  void setHapticSensitivity(double value) {
    hapticSensitivity = value.clamp(0.0, 1.0).toDouble();
    _hapticChanged();
  }

  void _hapticChanged() {
    notifyListeners();
    _hapticDebounce?.cancel();
    _hapticDebounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(_save());
      unawaited(_pushHaptics());
    });
  }

  final Map<AudioPlayer, String> _deckKeys = {};

  /// Modo DJ (Android): recorta bajos/agudos de cada reproductor. La canción
  /// que entra es la que va en sus primeros segundos.
  void setDeckTrims(bool active, GhostDjTrims t) {
    if (!fullEngine) return;
    for (final player in _players.keys) {
      final session = _sessions[player];
      if (session == null) continue;
      final incoming = player.position < const Duration(seconds: 20);
      final low = !active ? 0.0 : (incoming ? t.inLow : t.outLow);
      final high = !active ? 0.0 : (incoming ? t.inHigh : t.outHigh);
      final key = '${low.toStringAsFixed(1)}|${high.toStringAsFixed(1)}';
      if (_deckKeys[player] == key) continue;
      _deckKeys[player] = key;
      unawaited(_invoke('setDeckTrim', {'session': session, 'low': low, 'high': high}));
    }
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
          'autoEqModel': autoEqModel,
          'room': room,
          'roomMix': roomMix,
          'orbit': orbit,
          'orbitSpeed': orbitSpeed,
          'hapticBeat': hapticBeat,
          'hapticStrength': hapticStrength,
          'hapticSensitivity': hapticSensitivity,
          'speed': speed,
          'pitch': pitch,
        }),
      );
    } catch (_) {}
  }

  /// Lo llama el servicio del reproductor por cada AudioPlayer que crea.
  void trackPlayer(AudioPlayer player) {
    _allPlayers.add(player);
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
    _allPlayers.remove(player);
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

  /// Velocidad general: en Android la del Audio Lab; en iPhone y PC la del
  /// botón "1x" (son la misma para el usuario).
  double get globalSpeed =>
      fullEngine ? speed : GhostSoundSettings.instance.playbackRate;

  /// Lo que suena de verdad: los ajustes de la canción (si tiene) o los
  /// generales.
  double get effectiveSpeed =>
      GhostSongTuning.instance.speed ??
      (fullEngine ? (enabled ? speed : 1.0) : globalSpeed);

  double get effectivePitch =>
      GhostSongTuning.instance.pitch ?? (enabled ? pitch : 1.0);

  List<double>? get _songEq => GhostSongTuning.instance.eqGains;

  /// La canción cambió o se tocaron sus ajustes.
  void refreshSongTuning() {
    if (!kIsWeb && !fullEngine) {
      GhostSoundSettings.instance.applySongTuning(
        GhostSongTuning.instance.speed,
        effectivePitch,
      );
    }
    notifyListeners();
    _push();
  }

  GhostRoomPreset? get roomPreset =>
      ghostRoomPresets.where((r) => r.id == room).firstOrNull;

  /// Lo que de verdad suena (con el Audio Lab apagado no hay sala ni 8D).
  GhostRoomPreset? get _activeRoom =>
      enabled && roomMix > 0.01 ? roomPreset : null;
  bool get _orbitOn => enabled && orbit;

  Map<String, Object?> get _roomParams {
    final r = _activeRoom;
    return {
      'reverbMix': r == null ? 0.0 : roomMix,
      'reverbSize': r?.size ?? 0.5,
      'reverbDamp': r?.damp ?? 0.5,
      'reverbPredelay': r?.predelayMs ?? 0.0,
      'orbit': _orbitOn,
      'orbitHz': orbitSpeed,
    };
  }

  /// PC (mpv): filtros de sala y 8D ('' = nada).
  String get pcRoomFilter {
    final parts = <String>[];
    if (_orbitOn) {
      parts.add(
        '@gorbit:lavfi=[apulsator=mode=sine:hz=${orbitSpeed.toStringAsFixed(3)}'
        ':amount=0.85:offset_l=0:offset_r=0.5]',
      );
    }
    final r = _activeRoom;
    if (r != null) {
      final scale = 0.4 + 0.9 * roomMix;
      final decays = [
        for (final d in r.pcDecays) (d * scale).clamp(0.01, 0.9).toStringAsFixed(2),
      ];
      parts.add(
        '@groom:lavfi=[aecho=0.85:${(0.95 - 0.25 * roomMix).toStringAsFixed(2)}:'
        '${r.pcDelays.join('|')}:${decays.join('|')}]',
      );
    }
    return parts.join(',');
  }

  Map<String, Object?> _params() => {
    'enabled': enabled || _songEq != null,
    'eqEnabled': eqEnabled || _songEq != null,
    'eqGains': _songEq ?? eqGains,
    'preamp': preamp,
    'normalize': normalize,
    'bass': bass,
    'spatial': spatial,
    'loudnessDb': loudnessDb,
    ..._roomParams,
  };

  void _applyRate(AudioPlayer player) {
    final s = effectiveSpeed;
    final p = effectivePitch;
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
    autoEqModel = null;
    _changed();
  }

  void applyEqPreset(GhostEqPreset preset) {
    eqGains = List<double>.of(preset.gains);
    eqPreset = preset.id;
    eqEnabled = true;
    autoEqModel = null;
    _changed();
  }

  /// AutoEQ: corrige el sonido de unos audífonos medidos para que suenen
  /// neutros. Reemplaza el ecualizador y el preamp.
  void applyAutoEq(
    String model, {
    required double preamp,
    required List<double> gains,
  }) {
    eqGains = [
      for (var i = 0; i < 10; i++)
        (i < gains.length ? gains[i] : 0.0).clamp(-12.0, 12.0).toDouble(),
    ];
    this.preamp = preamp.clamp(-12.0, 6.0).toDouble();
    eqPreset = 'autoeq';
    eqEnabled = true;
    enabled = true;
    autoEqModel = model;
    _changed();
  }

  /// Quita el AutoEQ y deja el ecualizador plano.
  void clearAutoEq() {
    if (autoEqModel == null) return;
    autoEqModel = null;
    eqGains = List<double>.filled(10, 0);
    eqPreset = 'flat';
    eqEnabled = false;
    preamp = 0;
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
    if (!kIsWeb && !fullEngine) {
      // iPhone y PC: es la velocidad del botón "1x".
      GhostSoundSettings.instance.setPlaybackRate(value);
      notifyListeners();
      return;
    }
    speed = value.clamp(0.5, 2.0).toDouble();
    _changed(clearStage: false);
  }

  void setPitch(double value) {
    pitch = value.clamp(0.5, 2.0).toDouble();
    _changed(clearStage: false);
    if (!kIsWeb && !fullEngine) refreshSongTuning();
  }

  void setRoom(String? id) {
    room = id;
    if (id != null) enabled = true;
    _changed(clearStage: false);
  }

  void setRoomMix(double value) {
    roomMix = value.clamp(0.0, 1.0).toDouble();
    _changed(clearStage: false);
  }

  void setOrbit(bool value) {
    orbit = value;
    if (value) enabled = true;
    _changed(clearStage: false);
  }

  void setOrbitSpeed(double value) {
    orbitSpeed = value.clamp(0.04, 0.6).toDouble();
    _changed(clearStage: false);
  }

  void applyStage(GhostStagePreset preset) {
    eqGains = List<double>.of(preset.gains);
    eqPreset = 'custom';
    eqEnabled = true;
    autoEqModel = null;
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
    autoEqModel = null;
    room = null;
    roomMix = 0.35;
    orbit = false;
    orbitSpeed = 0.15;
    speed = 1;
    pitch = 1;
    notifyListeners();
    _push();
    unawaited(_save());
  }

  String get eqPresetLabel {
    if (eqPreset == 'autoeq' && autoEqModel != null) {
      return 'AutoEQ · $autoEqModel';
    }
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
    final song = _songEq;
    if (!enabled) {
      // Ecualizador guardado para esta canción: suena aunque el Audio Lab
      // esté apagado.
      if (song != null) {
        for (var i = 0; i < 10 && i < song.length; i++) {
          gains[i] = song[i].clamp(-12.0, 12.0).toDouble();
        }
      }
      return gains;
    }
    for (var i = 0; i < 10; i++) {
      var g = 0.0;
      if (song != null) {
        if (i < song.length) g += song[i];
      } else if (eqEnabled && i < eqGains.length) {
        g += eqGains[i];
      }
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
            .invokeMethod<void>('setPitch', {'ratio': effectivePitch})
            .catchError((Object _) {}),
      );
      unawaited(
        _iosChannel
            .invokeMethod<void>('setRoom', _roomParams)
            .catchError((Object _) {}),
      );
      unawaited(
        _iosChannel
            .invokeMethod<void>('setEq', {
              'enabled': enabled || _songEq != null,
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
    // La sala y el 8D cambian la cadena de filtros (reinicia el audio un
    // instante), así que se esperan a que dejes de mover el slider.
    _roomDebounce?.cancel();
    _roomDebounce = Timer(const Duration(milliseconds: 450), () {
      GhostSoundSettings.instance.setRoomFilter(pcRoomFilter);
    });
  }

  Timer? _roomDebounce;
}
