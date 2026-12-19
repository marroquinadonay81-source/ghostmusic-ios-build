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
import '../../services/player/ghost_loudness.dart';
import '../../services/spotify_canvas/clip_debug_log.dart';
import 'ghost_audio_lab.dart' show GhostAudioLab;
import 'ghost_dj.dart' show GhostDjTrims;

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

  // Todo empieza en Opus. HiFi / FLAC solo se activa desde el Audio Lab.
  GhostAudioQuality quality = GhostAudioQuality.high;
  GhostWatchMode watchMode = GhostWatchMode.music;
  bool eqEnabled = false;
  String eqPreset = 'flat';
  List<double> eqGains = List<double>.filled(10, 0);
  bool karaoke = false;

  /// "Cantar" (como Apple Music): cuánta voz de la canción queda. 0 = nada.
  double karaokeVocals = 0.15;

  /// Descargas en M4A (AAC) en vez de Opus: se abren en cualquier
  /// reproductor y llevan la portada y la letra adentro (como BitChord).
  /// Con HiFi las descargas siguen siendo FLAC (también con portada y letra).
  bool downloadM4a = false;

  /// Calidad con datos móviles (como Mochy). null = la misma que en Wi-Fi.
  GhostAudioQuality? dataQuality;

  /// La calidad que vale ahora mismo según la conexión.
  GhostAudioQuality get streamQuality =>
      (!onWifi && dataQuality != null) ? dataQuality! : quality;

  void setDownloadM4a(bool value) {
    downloadM4a = value;
    _changed();
  }

  void setDataQuality(GhostAudioQuality? value) {
    dataQuality = value;
    _changed();
  }

  /// Realce acústico HiFi (sub-bajo limpio + aire y detalle en 8–16 kHz).
  bool hifiEnhance = true;

  /// Motor multi-fuente HiFi/FLAC (Monochrome FLAC / Qobuz / Tidal HiFi-API / 320 kbps Master).
  bool hifiMultiSource = false;

  /// HiFi / FLAC según la conexión. Las dos empiezan en Opus; se cambian en
  /// el Audio Lab. [hifiMultiSource] es lo que vale ahora mismo.
  bool hifiOnWifi = false;
  bool hifiOnData = false;

  /// Cuánto esperar al HiFi / FLAC antes de arrancar la canción en Opus (como
  /// el "provider wait" de Mochy). Si el FLAC llega después, la canción se
  /// pasa sola a HiFi con un fundido.
  double hifiWaitSeconds = 4;

  /// Volumen parejo entre canciones (como "Normalizar volumen" de Spotify).
  bool normalizeVolume = false;

  void setNormalizeVolume(bool value) {
    normalizeVolume = value;
    GhostLoudness.enabled = value;
    JustAudioPlayerService.reapplyLoudness();
    _changed();
  }

  /// true = en Wi-Fi (en PC siempre, porque ahí no hay datos móviles).
  bool onWifi = true;
  Timer? _networkTimer;

  void _refreshHifi() {
    final value = onWifi ? hifiOnWifi : hifiOnData;
    if (value == hifiMultiSource) return;
    hifiMultiSource = value;
    notifyListeners();
  }

  /// Cambia la calidad para Wi-Fi ([wifi] true) o para datos móviles.
  void setHifiFor({required bool wifi, required bool value}) {
    if (wifi) {
      hifiOnWifi = value;
    } else {
      hifiOnData = value;
    }
    hifiMultiSource = onWifi ? hifiOnWifi : hifiOnData;
    _changed();
  }

  /// Revisa cada rato si el teléfono está en Wi-Fi o en datos.
  void _watchNetwork() {
    if (kIsWeb || !(Platform.isIOS || Platform.isAndroid)) return;
    _networkTimer?.cancel();
    unawaited(_checkNetwork());
    _networkTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_checkNetwork()),
    );
  }

  Future<void> _checkNetwork() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      if (interfaces.isEmpty) return; // sin internet: se queda como estaba
      var wifi = false;
      var cellular = false;
      for (final item in interfaces) {
        final name = item.name.toLowerCase();
        final usable = item.addresses.any(
          (address) =>
              !address.isLoopback && !address.address.startsWith('169.254.'),
        );
        if (!usable) continue;
        if (Platform.isIOS ? name == 'en0' : name.startsWith('wlan')) {
          wifi = true;
        } else if (name.startsWith('pdp_ip') ||
            name.startsWith('rmnet') ||
            name.startsWith('ccmni') ||
            name.startsWith('v4-rmnet')) {
          cellular = true;
        }
      }
      if (!wifi && !cellular) return;
      if (wifi != onWifi) {
        onWifi = wifi;
        _refreshHifi();
        notifyListeners();
      }
    } catch (_) {}
  }

  /// URL opcional de instancia HiFi-API / Qobuz-REST-API personalizada.
  String flacEndpoint = '';

  /// Quitar silencios (PC). Lo controla Ajustes › Saltar silencios.
  bool skipSilence = false;
  String outputDevice = 'auto';
  /// Nombre de la salida como lo muestra Windows (ej. "Altavoces (Realtek)").
  String outputDeviceName = '';
  bool exclusive = false;

  /// PC: bit-perfect (exclusivo, sin filtros, sin cambio de velocidad).
  bool bitPerfect = false;

  /// Velocidad de la música (PC): 0.5x a 2x, sin cambiar el tono.
  double playbackRate = 1.0;

  /// Velocidad guardada para la canción que suena (null = la general).
  double? rateOverride;

  /// Tono (1 = normal). En PC lo aplica mpv con un filtro.
  double pitchRatio = 1.0;

  double get effectiveRate => rateOverride ?? playbackRate;

  /// Sonido por canción (lo llama el Audio Lab al cambiar de canción).
  void applySongTuning(double? rate, double pitch) {
    final pitchChanged = (pitch - pitchRatio).abs() > 0.001;
    rateOverride = rate == null ? null : rate.clamp(0.5, 2.0).toDouble();
    pitchRatio = pitch.clamp(0.5, 2.0).toDouble();
    notifyListeners();
    if (Platform.isIOS) {
      JustAudioPlayerService.applyGhostSpeed(effectiveRate);
      return;
    }
    GhostAudioFx.instance.applyRateAll();
    if (pitchChanged) GhostAudioFx.instance.applyAll();
  }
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
      if (raw == null) {
        _watchNetwork();
        return;
      }
      final data = jsonDecode(raw) as Map<String, dynamic>;
      // 1.6.77: todos pasan a Opus una vez (también quienes habían elegido
      // HiFi / FLAC). Después, HiFi solo se activa desde el Audio Lab.
      final opusDefault = data['opusDefaultV3'] == true;
      final migratedV2 = opusDefault;
      quality = GhostAudioQuality.values.firstWhere(
        (value) => value.name == data['quality'],
        orElse: () => GhostAudioQuality.high,
      );
      watchMode = data['watchMode'] == 'video'
          ? GhostWatchMode.video
          : GhostWatchMode.music;
      eqEnabled = data['eqEnabled'] == true;
      eqPreset = data['eqPreset'] as String? ?? 'flat';
      final gains = (data['eqGains'] as List?)
          ?.map((value) => (value as num).toDouble())
          .toList();
      if (gains != null && gains.length == 10) eqGains = gains;
      // "Cantar" se prende desde la letra y no se queda prendido al abrir
      // la app (así nunca te quedás sin voz sin saber por qué).
      karaoke = false;
      downloadM4a = data['downloadM4a'] == true;
      final dataQ = data['dataQuality'] as String?;
      dataQuality = dataQ == null
          ? null
          : GhostAudioQuality.values
                .where((value) => value.name == dataQ && value != GhostAudioQuality.hifi)
                .firstOrNull;
      karaokeVocals = ((data['karaokeVocals'] as num?)?.toDouble() ?? 0.15)
          .clamp(0.0, 0.9)
          .toDouble();
      hifiEnhance = data['hifiEnhance'] as bool? ?? true;
      hifiMultiSource = data['hifiMultiSource'] as bool? ?? false;
      hifiOnWifi = data['hifiOnWifi'] as bool? ?? hifiMultiSource;
      hifiOnData = data['hifiOnData'] as bool? ?? hifiMultiSource;
      normalizeVolume = data['normalizeVolume'] == true;
      GhostLoudness.enabled = normalizeVolume;
      hifiWaitSeconds = ((data['hifiWaitSeconds'] as num?)?.toDouble() ?? 4)
          .clamp(1.0, 10.0)
          .toDouble();
      if (!opusDefault) {
        hifiOnWifi = false;
        hifiOnData = false;
        if (quality == GhostAudioQuality.hifi) {
          quality = GhostAudioQuality.high;
        }
      }
      hifiMultiSource = onWifi ? hifiOnWifi : hifiOnData;
      flacEndpoint = data['flacEndpoint'] as String? ?? '';
      outputDevice = data['outputDevice'] as String? ?? 'auto';
      outputDeviceName = data['outputDeviceName'] as String? ?? '';
      exclusive = data['exclusive'] == true;
      bitPerfect = data['bitPerfect'] == true;
      final rate = (data['playbackRate'] as num?)?.toDouble() ?? 1.0;
      playbackRate = rate.clamp(0.5, 2.0).toDouble();
      discordEnabled = data['discordEnabled'] == true;
      discordAppId = data['discordAppId'] as String? ?? '';
      _syncAndroidKaraoke();
      if (Platform.isIOS) JustAudioPlayerService.applyGhostSpeed(effectiveRate);
      if (!migratedV2) {
        unawaited(_save());
      }
    } on Object {
      // Ajustes dañados: se usan los valores por defecto.
    }
    _watchNetwork();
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
          'opusDefaultV3': true,
          'watchMode': watchMode.name,
          'eqEnabled': eqEnabled,
          'eqPreset': eqPreset,
          'eqGains': eqGains,
          'karaoke': karaoke,
          'karaokeVocals': karaokeVocals,
          'downloadM4a': downloadM4a,
          'dataQuality': dataQuality?.name,
          'hifiEnhance': hifiEnhance,
          'hifiMultiSource': hifiMultiSource,
          'hifiOnWifi': hifiOnWifi,
          'hifiOnData': hifiOnData,
          'hifiWaitSeconds': hifiWaitSeconds,
          'normalizeVolume': normalizeVolume,
          'flacEndpoint': flacEndpoint,
          'outputDevice': outputDevice,
          'outputDeviceName': outputDeviceName,
          'exclusive': exclusive,
          'bitPerfect': bitPerfect,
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
    if (Platform.isIOS) JustAudioPlayerService.applyGhostSpeed(effectiveRate);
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
    if (value == karaoke) return;
    karaoke = value;
    _changed(structural: true);
    _syncAndroidKaraoke();
  }

  /// Cuánta voz queda al cantar. [commit] = soltaste el deslizador (se
  /// guarda; en la PC se rearma el filtro).
  void setKaraokeVocals(double value, {bool commit = true}) {
    karaokeVocals = value.clamp(0.0, 0.9).toDouble();
    if (Platform.isIOS || Platform.isAndroid) _syncAndroidKaraoke();
    if (commit) {
      _changed(structural: karaoke && !Platform.isIOS && !Platform.isAndroid);
    } else {
      notifyListeners();
    }
  }

  void setHifiWaitSeconds(double value) {
    hifiWaitSeconds = value.clamp(1.0, 10.0).toDouble();
    _changed();
  }

  void setHifiEnhance(bool value) {
    hifiEnhance = value;
    _changed(audio: true);
  }

  /// Las dos conexiones a la vez (Wi-Fi y datos).
  void setHifiMultiSource(bool value) {
    hifiOnWifi = value;
    hifiOnData = value;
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
            .invokeMethod<void>('setKaraoke', {
              'enabled': karaoke,
              'vocals': karaokeVocals,
            })
            .catchError((Object _) {}),
      );
      return;
    }
    if (!Platform.isAndroid) return;
    unawaited(
      _karaokeChannel
          .invokeMethod<void>('setEnabled', {
            'enabled': karaoke,
            'vocals': karaokeVocals,
          })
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

  void setBitPerfect(bool value) {
    bitPerfect = value;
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
    // Bit-perfect: el audio va directo, sin ningún filtro.
    if (bitPerfect) return '';
    final filters = <String>[
      if (skipSilence)
        // Quita el silencio del inicio y los silencios largos (más de 2 s),
        // como "Saltar silencios" de Android.
        '@gsil:lavfi-silenceremove=start_periods=1:start_threshold=-50dB:'
            'stop_periods=-1:stop_duration=2:stop_threshold=-50dB',
      if (karaoke)
        // Quita lo que suena igual en ambos canales (normalmente la voz).
        // Con "Cantar" se deja un poquito de voz si así lo querés.
        '@gkar:lavfi-pan=args=[stereo|c0=c0-${(1 - karaokeVocals).toStringAsFixed(2)}*c1|'
            'c1=c1-${(1 - karaokeVocals).toStringAsFixed(2)}*c0]',
      if ((pitchRatio - 1).abs() > 0.001)
        // Tono sin cambiar la velocidad: sube/baja el tono y lo devuelve a
        // su tiempo normal.
        '@gpitch:lavfi=[aresample=48000,asetrate=${(48000 * pitchRatio).round()},'
            'aresample=48000,atempo=${(1 / pitchRatio).toStringAsFixed(6)}]',
      '@gpre:lavfi-volume=volume=0dB',
      for (var i = 0; i < ghostEqBands.length; i++)
        '@geq$i:lavfi-equalizer=f=${ghostEqBands[i]}:t=o:w=1:g=0',
      // Sala (reverb) y sonido 8D del Audio Lab.
      if (roomFilter.isNotEmpty) roomFilter,
      // Modo DJ: medidor de volumen (no cambia el sonido).
      if (djMeter) '@gloud:lavfi=[astats=metadata=1:reset=8]',
    ];
    return filters.join(',');
  }

  /// Modo DJ: medidor de volumen en la cadena de mpv.
  bool djMeter = false;

  void setDjMeter(bool value) {
    if (value == djMeter) return;
    djMeter = value;
    GhostAudioFx.instance.applyAll();
  }

  /// Filtros de sala/8D que arma el Audio Lab.
  String roomFilter = '';

  void setRoomFilter(String value) {
    if (value == roomFilter) return;
    roomFilter = value;
    GhostAudioFx.instance.applyAll();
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
          settings.bitPerfect = false;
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

  /// Reproductores de mpv (Mix It los usa para saltar la intro).
  Iterable<Player> get players => _players.toList();

  void applyAll() {
    for (final player in _players.toList()) {
      unawaited(_apply(player, resume: true));
    }
  }

  void applyRateAll() {
    final settings = GhostSoundSettings.instance;
    final rate = settings.bitPerfect ? 1.0 : settings.effectiveRate;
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
        settings.exclusive || settings.bitPerfect ? 'yes' : 'no',
      );
      // Bit-perfect: la frecuencia y el formato de la canción, sin tocar.
      await native.setProperty('audio-samplerate', '0');
      await native.setProperty('replaygain', 'no');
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
      await player.setRate(settings.bitPerfect ? 1.0 : settings.effectiveRate);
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
    if (filtersBroken || GhostSoundSettings.instance.bitPerfect) {
      GhostAndroidEq.instance.apply();
      return;
    }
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

  final Map<Player, String> _deckKeys = {};

  /// Modo DJ (PC): recorta bajos/agudos de cada reproductor durante el
  /// cambio. La canción que entra es la que va en sus primeros segundos.
  Future<void> setDeckTrims(bool active, GhostDjTrims t) async {
    if (filtersBroken || GhostSoundSettings.instance.bitPerfect) return;
    const lowW = <double>[1, 0.9, 0.6, 0.2, 0, 0, 0, 0, 0, 0];
    const highW = <double>[0, 0, 0, 0, 0, 0, 0.2, 0.5, 0.85, 1];
    final gains = GhostSoundSettings.instance.effectiveGains;
    for (final player in _players.toList()) {
      final platform = player.platform;
      if (platform == null) continue;
      final incoming = player.state.position < const Duration(seconds: 20);
      final low = !active ? 0.0 : (incoming ? t.inLow : t.outLow);
      final high = !active ? 0.0 : (incoming ? t.inHigh : t.outHigh);
      final key = '${low.toStringAsFixed(1)}|${high.toStringAsFixed(1)}';
      if (_deckKeys[player] == key) continue;
      _deckKeys[player] = key;
      final dynamic native = platform;
      try {
        for (var i = 0; i < gains.length && i < lowW.length; i++) {
          if (lowW[i] == 0 && highW[i] == 0) continue;
          final g = (gains[i] + low * lowW[i] + high * highW[i]).clamp(-30.0, 12.0);
          await native.command(['af-command', 'geq$i', 'g', g.toStringAsFixed(1)]);
        }
      } on Object catch (error) {
        debugPrint('GhostAudioFx dj: $error');
      }
    }
  }

  static final _rmsPattern = RegExp(r'Overall\.RMS_level\D{0,6}?(-?[0-9]+(?:\.[0-9]+)?|-inf)');

  /// Modo DJ (PC): volumen actual de la canción que suena (la que ya pasó
  /// sus primeros segundos) y su posición.
  Future<({double rms, double position})?> readDjLevel() async {
    if (filtersBroken) return null;
    for (final player in _players.toList()) {
      final platform = player.platform;
      if (platform == null || !player.state.playing) continue;
      final position = player.state.position.inMilliseconds / 1000;
      if (position < 20) continue;
      try {
        final dynamic native = platform;
        final raw = '${await native.getProperty('af-metadata/gloud')}';
        final match = _rmsPattern.firstMatch(raw);
        if (match == null) return null;
        final text = match.group(1)!;
        final db = text == '-inf' ? -120.0 : double.parse(text);
        return (rms: math.pow(10, db / 20).toDouble(), position: position);
      } on Object catch (_) {
        return null;
      }
    }
    return null;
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
