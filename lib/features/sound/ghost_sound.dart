import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show AndroidEqualizer;
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/just_audio_player_service.dart'
    show JustAudioPlayerService;
import '../../services/spotify_canvas/clip_debug_log.dart';
import 'ghost_audio_lab.dart' show GhostAudioLab;

/// Calidad de audio preferida para lo que viene de YouTube Music / HiFi.
enum GhostAudioQuality {
  hifi(
    'HiFi / FLAC',
    'Prioriza streams Lossless FLAC / ALAC / 320 kbps y el mejor perfil 48 kHz sin pérdidas de detalle',
  ),
  high('Alta', 'Lo mejor disponible: Opus ~160 kbps (256 kbps con Premium)'),
  normal('Normal', 'Unos 128 kbps: buen sonido y menos datos'),
  saver('Ahorro', 'La más liviana (~50-70 kbps) para datos o internet lento');

  const GhostAudioQuality(this.label, this.description);
  final String label;
  final String description;
}

/// Ver solo la portada/Canvas o el video musical completo.
enum GhostWatchMode { music, video }

/// Presets del ecualizador (10 bandas, en dB).
class GhostEqPreset {
  const GhostEqPreset(this.id, this.label, this.gains);
  final String id;
  final String label;
  final List<double> gains;
}

const ghostEqBands = <int>[32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// Curva sutil de Claridad HiFi (+dB en sub-bajo limpio y aire 8-16 kHz)
/// que se suma cuando [GhostSoundSettings.hifiEnhance] está activo.
const _hifiEnhanceCurve = <double>[
  1.8,
  1.4,
  0.6,
  -0.3,
  0.0,
  0.5,
  1.2,
  1.8,
  2.2,
  2.5,
];

const ghostEqPresets = <GhostEqPreset>[
  GhostEqPreset('flat', 'Plano', [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  GhostEqPreset('bass', 'Más bajos', [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
  GhostEqPreset('treble', 'Agudo brillante', [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
  GhostEqPreset('vocal', 'Realce vocal', [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1]),
  GhostEqPreset('pop', 'Pop', [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
  GhostEqPreset('rock', 'Rock', [5, 4, 2, -1, -2, -1, 2, 3, 4, 5]),
  GhostEqPreset('reggaeton', 'Reggaetón', [6, 6, 3, 0, -1, 0, 1, 2, 2, 1]),
  GhostEqPreset('acoustic', 'Acústico', [3, 2, 1, 1, 2, 2, 3, 3, 2, 1]),
  GhostEqPreset('night', 'Noche suave', [-2, -1, 0, 0, 0, 0, -1, -2, -3, -4]),
];

/// Ajustes de sonido de GhostMusic (se guardan en el equipo).
class GhostSoundSettings extends ChangeNotifier {
  GhostSoundSettings._();

  static final GhostSoundSettings instance = GhostSoundSettings._();

  static const _key = 'ghost_sound_settings_v1';

  GhostAudioQuality quality = GhostAudioQuality.hifi;
  GhostWatchMode watchMode = GhostWatchMode.music;
  bool eqEnabled = false;
  String eqPreset = 'flat';
  List<double> eqGains = List<double>.filled(10, 0);
  bool karaoke = false;

  /// Realce acústico HiFi (sub-bajo limpio + aire y detalle en 8–16 kHz).
  bool hifiEnhance = true;

  /// Motor multi-fuente HiFi/FLAC (Monochrome FLAC / Qobuz / Tidal HiFi-API / 320 kbps Master).
  bool hifiMultiSource = true;

  /// URL opcional de instancia HiFi-API / Qobuz-REST-API personalizada.
  String flacEndpoint = '';

  /// Quitar silencios (PC). Lo controla Ajustes › Saltar silencios.
  bool skipSilence = false;
  String outputDevice = 'auto';
  /// Nombre de la salida como lo muestra Windows (ej. "Altavoces (Realtek)").
  String outputDeviceName = '';
  bool exclusive = false;

  /// Velocidad de la música (PC): 0.5x a 2x, sin cambiar el tono.
  double playbackRate = 1.0;
  static const playbackRates = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
  bool discordEnabled = false;
  String discordAppId = '';
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final migratedV2 = data['hifiMigratedV2'] == true;
      quality = migratedV2
          ? GhostAudioQuality.values.firstWhere(
              (value) => value.name == data['quality'],
              orElse: () => GhostAudioQuality.hifi,
            )
          : GhostAudioQuality.hifi;
      watchMode = data['watchMode'] == 'video'
          ? GhostWatchMode.video
          : GhostWatchMode.music;
      eqEnabled = data['eqEnabled'] == true;
      eqPreset = data['eqPreset'] as String? ?? 'flat';
      final gains = (data['eqGains'] as List?)
          ?.map((value) => (value as num).toDouble())
          .toList();
      if (gains != null && gains.length == 10) eqGains = gains;
      karaoke = data['karaoke'] == true;
      hifiEnhance = data['hifiEnhance'] as bool? ?? true;
      hifiMultiSource = data['hifiMultiSource'] as bool? ?? true;
      flacEndpoint = data['flacEndpoint'] as String? ?? '';
      outputDevice = data['outputDevice'] as String? ?? 'auto';
      outputDeviceName = data['outputDeviceName'] as String? ?? '';
      exclusive = data['exclusive'] == true;
      final rate = (data['playbackRate'] as num?)?.toDouble() ?? 1.0;
      playbackRate = rate.clamp(0.5, 2.0).toDouble();
      discordEnabled = data['discordEnabled'] == true;
      discordAppId = data['discordAppId'] as String? ?? '';
      _syncAndroidKaraoke();
      if (Platform.isIOS) JustAudioPlayerService.applyGhostSpeed(playbackRate);
      if (!migratedV2) {
        unawaited(_save());
      }
    } on Object {
      // Ajustes dañados: se usan los valores por defecto.
    }
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'quality': quality.name,
          'hifiMigratedV2': true,
          'watchMode': watchMode.name,
          'eqEnabled': eqEnabled,
          'eqPreset': eqPreset,
          'eqGains': eqGains,
          'karaoke': karaoke,
          'hifiEnhance': hifiEnhance,
          'hifiMultiSource': hifiMultiSource,
          'flacEndpoint': flacEndpoint,
          'outputDevice': outputDevice,
          'outputDeviceName': outputDeviceName,
          'exclusive': exclusive,
          'playbackRate': playbackRate,
          'discordEnabled': discordEnabled,
          'discordAppId': discordAppId,
        }),
      );
    } on Object {
      // Guardar es opcional.
    }
  }

  void setPlaybackRate(double rate) {
    playbackRate = rate.clamp(0.5, 2.0).toDouble();
    notifyListeners();
    unawaited(_save());
    GhostAudioFx.instance.applyRateAll();
    if (Platform.isIOS) JustAudioPlayerService.applyGhostSpeed(playbackRate);
  }

  void _changed({bool audio = false, bool structural = false}) {
    notifyListeners();
    unawaited(_save());
    if (structural) {
      GhostAudioFx.instance.filtersBroken = false;
      GhostAudioFx.instance.applyAll();
    } else if (audio) {
      GhostAudioFx.instance.applyGainsAll();
    }
  }

  void setQuality(GhostAudioQuality value) {
    quality = value;
    _changed();
  }

  void setWatchMode(GhostWatchMode value) {
    watchMode = value;
    _changed();
  }

  void setEqEnabled(bool value) {
    eqEnabled = value;
    _changed(audio: true);
  }

  void applyPreset(GhostEqPreset preset) {
    eqPreset = preset.id;
    eqGains = List<double>.of(preset.gains);
    eqEnabled = true;
    _changed(audio: true);
  }

  void setBand(int index, double gain) {
    eqGains = List<double>.of(eqGains)..[index] = gain;
    eqPreset = 'custom';
    _changed(audio: true);
  }

  void setKaraoke(bool value) {
    karaoke = value;
    _changed(structural: true);
    _syncAndroidKaraoke();
  }

  void setHifiEnhance(bool value) {
    hifiEnhance = value;
    _changed(audio: true);
  }

  void setHifiMultiSource(bool value) {
    hifiMultiSource = value;
    _changed();
  }

  void setFlacEndpoint(String value) {
    flacEndpoint = value.trim();
    _changed();
  }

  static const _karaokeChannel = MethodChannel('ghost_music/karaoke');

  static const _iosChannel = MethodChannel('ghost_music/lock_artwork');

  /// En el celular el karaoke lo hace el reproductor (Android o iPhone).
  void _syncAndroidKaraoke() {
    if (Platform.isIOS) {
      unawaited(
        _iosChannel
            .invokeMethod<void>('setKaraoke', {'enabled': karaoke})
            .catchError((Object _) {}),
      );
      return;
    }
    if (!Platform.isAndroid) return;
    unawaited(
      _karaokeChannel
          .invokeMethod<void>('setEnabled', {'enabled': karaoke})
          .catchError((Object _) {}),
    );
  }

  void setOutputDevice(String value, {String? name}) {
    outputDevice = value;
    outputDeviceName = value == 'auto' ? '' : (name ?? '');
    _changed(structural: true);
  }

  /// Guarda el nombre bonito de la salida sin reiniciar el audio.
  void rememberOutputDeviceName(String name) {
    if (name == outputDeviceName) return;
    outputDeviceName = name;
    _changed();
  }

  void setExclusive(bool value) {
    exclusive = value;
    _changed(structural: true);
  }

  void setDiscordAppId(String value) {
    discordAppId = value.trim();
    _changed();
  }

  void setDiscordEnabled(bool value) {
    discordEnabled = value;
    _changed();
  }

  /// Filtro de audio para mpv (ecualizador y/o quitar voz).
  /// Cadena de filtros fija (solo cambia al activar/quitar karaoke). Las
  /// ganancias del ecualizador se cambian después con "af-command", así el
  /// audio no se reinicia ni se pausa.
  String get audioFilter {
    final filters = <String>[
      if (skipSilence)
        // Quita el silencio del inicio y los silencios largos (más de 2 s),
        // como "Saltar silencios" de Android.
        '@gsil:lavfi-silenceremove=start_periods=1:start_threshold=-50dB:'
            'stop_periods=-1:stop_duration=2:stop_threshold=-50dB',
      if (karaoke)
        // Quita lo que suena igual en ambos canales (normalmente la voz).
        '@gkar:lavfi-pan=args=[stereo|c0=c0-c1|c1=c1-c0]',
      '@gpre:lavfi-volume=volume=0dB',
      for (var i = 0; i < ghostEqBands.length; i++)
        '@geq$i:lavfi-equalizer=f=${ghostEqBands[i]}:t=o:w=1:g=0',
    ];
    return filters.join(',');
  }

  /// En PC el ecualizador lo maneja el Audio Lab (si está, manda él).
  List<double>? labGains;
  double labPreamp = 0;

  void setLabOverride(List<double> gains, double preamp) {
    labGains = List<double>.of(gains);
    labPreamp = preamp;
    GhostAudioFx.instance.applyGainsAll();
  }

  /// Ganancias efectivas (suma el ecualizador y la Claridad HiFi si están activos).
  List<double> get effectiveGains {
    final result = List<double>.filled(ghostEqBands.length, 0);
    final lab = labGains;
    for (var i = 0; i < ghostEqBands.length; i++) {
      var gain = 0.0;
      if (lab != null) {
        if (i < lab.length) gain += lab[i];
      } else if (eqEnabled && i < eqGains.length) {
        gain += eqGains[i];
      }
      if (hifiEnhance && i < _hifiEnhanceCurve.length) {
        gain += _hifiEnhanceCurve[i];
      }
      result[i] = gain.clamp(-12.0, 12.0).toDouble();
    }
    return result;
  }

  /// Baja el volumen general lo que más sube una banda (evita distorsión).
  double get preampDb {
    final maxBoost = effectiveGains.fold<double>(0, (a, b) => b > a ? b : a);
    return (labGains != null ? labPreamp : 0) - maxBoost;
  }
}

/// Salida de audio disponible (para DAC USB, audífonos, etc).
class GhostAudioDevice {
  const GhostAudioDevice(this.name, this.description);
  final String name;
  final String description;
}

/// Aplica ecualizador, quitar voz y salida a todos los reproductores mpv.
class GhostAudioFx {
  GhostAudioFx._();

  static final GhostAudioFx instance = GhostAudioFx._();

  final Set<Player> _players = <Player>{};

  /// Si el motor no acepta el filtro, se apaga para que la música siga.
  bool filtersBroken = false;
  String lastError = '';

  void attach(Player player) {
    _players.add(player);
    // Carga el Audio Lab para que su ecualizador se aplique desde el inicio.
    unawaited(GhostAudioLab.instance.load());
    player.stream.error.listen((error) {
      final text = error.toLowerCase();
      // La salida elegida (DAC/audífonos) no está conectada o está ocupada:
      // se vuelve a la salida normal de Windows para que la música suene.
      if (text.contains('audio device') || text.contains('audio output')) {
        final settings = GhostSoundSettings.instance;
        if (settings.outputDevice != 'auto' || settings.exclusive) {
          clipLog('Audio: salida "${settings.outputDevice}" falló ($error); usando la de Windows');
          settings.outputDevice = 'auto';
          settings.exclusive = false;
          unawaited(_apply(player, resume: true));
          return;
        }
      }
      if (text.contains('filter') && !filtersBroken) {
        filtersBroken = true;
        lastError = error;
        clipLog('Audio: filtro rechazado ($error)');
        unawaited(_apply(player, resume: true));
      }
    });
    unawaited(_apply(player));
  }

  void detach(Player player) => _players.remove(player);

  void applyAll() {
    for (final player in _players.toList()) {
      unawaited(_apply(player, resume: true));
    }
  }

  void applyRateAll() {
    final rate = GhostSoundSettings.instance.playbackRate;
    for (final player in _players.toList()) {
      unawaited(player.setRate(rate).catchError((Object _) {}));
    }
  }

  void applyGainsAll() {
    for (final player in _players.toList()) {
      unawaited(_applyGains(player));
    }
  }

  Future<void> _apply(Player player, {bool resume = false}) async {
    final platform = player.platform;
    if (platform == null) return;
    final settings = GhostSoundSettings.instance;
    final dynamic native = platform;
    final wasPlaying = player.state.playing;
    try {
      // Más colchón de audio: evita cortes/distorsión con DAC USB cuando la
      // PC está ocupada (por ejemplo dibujando el video).
      await native.setProperty('audio-buffer', '0.5');
      await native.setProperty(
        'audio-exclusive',
        settings.exclusive ? 'yes' : 'no',
      );
      await native.setProperty('audio-device', settings.outputDevice);
    } on Object catch (error) {
      debugPrint('GhostAudioFx device: $error');
    }
    try {
      final filter = filtersBroken ? '' : settings.audioFilter;
      await native.setProperty('af', filter);
    } on Object catch (error) {
      debugPrint('GhostAudioFx af: $error');
    }
    await _applyGains(player);
    try {
      await player.setRate(settings.playbackRate);
    } on Object catch (error) {
      debugPrint('GhostAudioFx rate: $error');
    }
    // Cambiar la cadena reinicia el audio; si estaba sonando, que siga.
    if (resume && wasPlaying) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!player.state.playing) unawaited(player.play());
    }
  }

  Future<void> _applyGains(Player player) async {
    if (filtersBroken) return;
    final platform = player.platform;
    if (platform == null) return;
    final settings = GhostSoundSettings.instance;
    final dynamic native = platform;
    final gains = settings.effectiveGains;
    try {
      await native.command([
        'af-command',
        'gpre',
        'volume',
        '${settings.preampDb.toStringAsFixed(1)}dB',
      ]);
      for (var i = 0; i < gains.length; i++) {
        await native.command([
          'af-command',
          'geq$i',
          'g',
          gains[i].toStringAsFixed(1),
        ]);
      }
    } on Object catch (error) {
      debugPrint('GhostAudioFx gains: $error');
    }
    GhostAndroidEq.instance.apply();
  }

  /// Lista de salidas de audio que ve mpv (WASAPI en Windows).
  Future<List<GhostAudioDevice>> devices() async {
    final player = _players.isNotEmpty ? _players.first : null;
    final platform = player?.platform;
    if (platform == null) return const [GhostAudioDevice('auto', 'Automático')];
    try {
      final dynamic native = platform;
      final raw = await native.getProperty('audio-device-list') as String;
      final list = jsonDecode(raw) as List;
      return [
        for (final item in list)
          if (item is Map)
            GhostAudioDevice(
              '${item['name']}',
              item['name'] == 'auto'
                  ? 'Automático (el de Windows)'
                  : '${item['description'] ?? item['name']}',
            ),
      ];
    } on Object {
      return const [GhostAudioDevice('auto', 'Automático')];
    }
  }
}

/// Hace que los widgets de Riverpod se redibujen cuando cambian los ajustes
/// de sonido (modo Música/Video, calidad, etc).
final ghostSoundTickProvider = NotifierProvider<GhostSoundTick, int>(
  GhostSoundTick.new,
);

class GhostSoundTick extends Notifier<int> {
  @override
  int build() {
    void listener() => state = state + 1;
    GhostSoundSettings.instance.addListener(listener);
    ref.onDispose(() => GhostSoundSettings.instance.removeListener(listener));
    return 0;
  }
}

/// Ecualizador del celular (Android): usa el ecualizador del sistema que
/// trae just_audio. Las 10 bandas de GhostMusic se reparten en las bandas
/// que tenga el teléfono (normalmente 5).
class GhostAndroidEq {
  GhostAndroidEq._();

  static final GhostAndroidEq instance = GhostAndroidEq._();

  final List<AndroidEqualizer> _equalizers = [];

  /// Crea un ecualizador para un reproductor nuevo (uno por reproductor).
  AndroidEqualizer create() {
    final eq = AndroidEqualizer();
    _equalizers.add(eq);
    unawaited(_applyTo(eq));
    return eq;
  }

  void apply() {
    for (final eq in List<AndroidEqualizer>.of(_equalizers)) {
      unawaited(_applyTo(eq));
    }
  }

  Future<void> _applyTo(AndroidEqualizer eq) async {
    if (!Platform.isAndroid) return;
    final settings = GhostSoundSettings.instance;
    try {
      await eq.setEnabled(settings.eqEnabled);
      if (!settings.eqEnabled) return;
      final params = await eq.parameters.timeout(const Duration(seconds: 3));
      for (final band in params.bands) {
        // Promedio de las bandas de GhostMusic cercanas a esta.
        final hz = band.centerFrequency;
        var total = 0.0;
        var weight = 0.0;
        for (var i = 0; i < ghostEqBands.length; i++) {
          final distance =
              (math.log(ghostEqBands[i]) - math.log(hz)).abs();
          final w = 1 / (1 + distance * distance * 4);
          total += settings.eqGains[i] * w;
          weight += w;
        }
        final gain = (weight == 0 ? 0.0 : total / weight)
            .clamp(params.minDecibels, params.maxDecibels);
        await band.setGain(gain);
      }
    } on Object catch (error) {
      debugPrint('GhostAndroidEq: $error');
    }
  }
}
