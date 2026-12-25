import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../features/music/domain/entities/track_info.dart';
import '../../services/downloader/audio_stream_resolver.dart';
import 'ghost_audio_sources.dart';
import 'ghost_license.dart';
import 'ghost_sound.dart';
import 'ghost_tidal_dash.dart';

/// Etiqueta técnica real de una canción (sin textos genéricos como "Normal").
class GhostTrackQualityInfo {
  const GhostTrackQualityInfo({
    required this.tier,
    required this.bitDepth,
    required this.sampleRate,
    this.isYoutubeFallback = false,
  });

  /// 'HI-RES FLAC', 'FLAC LOSSLESS', 'ALAC LOSSLESS', 'HIFI', o 'YOUTUBE'
  final String tier;
  final int bitDepth;
  final int sampleRate;
  final bool isYoutubeFallback;

  String get khzLabel {
    final whole = sampleRate ~/ 1000;
    final rem = (sampleRate % 1000) ~/ 100;
    return rem == 0 ? '$whole kHz' : '$whole.$rem kHz';
  }

  /// Ejemplo: "24-bit · 48 kHz" o "16-bit · 44.1 kHz"
  String get specLabel => '$bitDepth-bit · $khzLabel';

  /// Ejemplo: "HI-RES FLAC · 24-bit · 48 kHz"
  String get fullLabel => '$tier · $specLabel';
}

/// Resultado de un stream HiFi resuelto y verificado por cabecera binaria
/// (`fLaC` STREAMINFO / `ftyp` M4A) desde el catálogo Lossless (`tracks.monochrome.st`),
/// Qobuz/Tidal HiFi-API o Mornye 320 kbps DES.
class GhostHiFiResolvedStream {
  const GhostHiFiResolvedStream({
    required this.uri,
    required this.extension,
    required this.mimeType,
    required this.codec,
    required this.bitrate,
    required this.sampleRate,
    required this.channels,
    required this.providerKey,
    this.bitDepth = 16,
    this.isrc,
    this.headers = const <String, String>{},
  });

  final Uri uri;
  final String extension;
  final String mimeType;
  final String codec;
  final int bitrate;
  final int sampleRate;
  final int channels;
  final int bitDepth;
  final String? isrc;
  final String providerKey;
  final Map<String, String> headers;

  GhostTrackQualityInfo get qualityInfo {
    final lowerCodec = codec.toLowerCase();
    final lowerExt = extension.toLowerCase();
    final isFlac = lowerCodec.contains('flac') || lowerExt == 'flac';
    if (isFlac) {
      final hiRes = bitDepth > 16 || sampleRate > 44100;
      return GhostTrackQualityInfo(
        tier: hiRes ? 'HI-RES FLAC' : 'FLAC LOSSLESS',
        bitDepth: bitDepth,
        sampleRate: sampleRate,
      );
    }
    if (lowerCodec.contains('alac') ||
        lowerCodec.contains('pcm') ||
        lowerExt == 'wav' ||
        lowerExt == 'alac') {
      final hiRes = bitDepth > 16 || sampleRate > 48000;
      return GhostTrackQualityInfo(
        tier: hiRes ? 'HI-RES FLAC' : 'ALAC LOSSLESS',
        bitDepth: bitDepth,
        sampleRate: sampleRate,
      );
    }
    return GhostTrackQualityInfo(
      tier: 'HIFI',
      bitDepth: bitDepth,
      sampleRate: sampleRate,
    );
  }
}

/// Motor HiFi / FLAC 100% real para GhostMusic:
/// 1) Catálogo y streaming directo Lossless FLAC / Hi-Res (`https://tracks.monochrome.st`)
///    con inspección en tiempo real de los primeros 128 bytes (`Range: bytes=0-127`)
///    para decodificar el bloque binario `fLaC` STREAMINFO (frecuencia real en Hz
///    y profundidad real de 16-bit o 24-bit, sin falsos positivos).
/// 2) Búsqueda de catálogo e ISRC en Qobuz (`api.json/0.2/track/search`).
/// 3) Soporte para servidores personalizados `qobuz-rest-api` y `hifi-api` (Tidal BTS).
/// 4) Respaldo directo 320 kbps AAC Master (`_320.mp4`) con desencriptación
///    DES-ECB local portada de `Mornye-Extension/sources/jiosaavn/index.js`.
/// Cómo le fue a cada fuente al buscar una canción (para explicar por qué
/// suena en FLAC o en Opus).
class GhostResolveAttempt {
  const GhostResolveAttempt({
    required this.sourceId,
    required this.sourceName,
    required this.ok,
    required this.note,
  });

  final String sourceId;
  final String sourceName;
  final bool ok;
  final String note;
}

class GhostResolveReport {
  const GhostResolveReport({
    required this.title,
    required this.artist,
    required this.attempts,
    required this.summary,
    this.providerKey,
    this.forced = false,
  });

  final String title;
  final String artist;
  final List<GhostResolveAttempt> attempts;

  /// Frase corta: por qué suena así.
  final String summary;
  final String? providerKey;

  /// La persona eligió la fuente a mano.
  final bool forced;
}

class GhostFlacResolver extends ChangeNotifier {
  GhostFlacResolver._();

  static final GhostFlacResolver instance = GhostFlacResolver._();

  /// Último motivo de red (lo llena _getJson) para explicar fallas.
  String? _lastNetNote;
  final Map<String, GhostResolveReport> _reports = {};
  GhostResolveReport? _lastReport;

  /// Lo que pasó con la última canción que se buscó.
  GhostResolveReport? get lastReport => _lastReport;

  /// Lo que pasó con [track] (si ya se buscó en esta sesión).
  GhostResolveReport? reportFor(TrackInfo track) =>
      _reports[_keyFor(track.title.trim(), track.artist.trim())];

  void _saveReport(String titleKey, GhostResolveReport report) {
    _lastReport = report;
    if (titleKey.isNotEmpty) {
      _reports[titleKey] = report;
      if (_reports.length > 200) _reports.remove(_reports.keys.first);
    }
  }

  /// Servidor tipo Monochrome principal: el primero activo en Fuentes de
  /// audio (por defecto tracks.monochrome.st).
  static String get monochromeBaseUrl =>
      GhostAudioSources.instance.primaryMonochromeUrl;

  /// Servidores HiFi (`hifi-api`), los mismos que usa Monochrome hoy
  /// (github.com/monochrome-music/monochrome, INSTANCES.md y storage.js).
  /// Son el RESPALDO: primero se usa la ruta clásica de tracks.monochrome.st
  /// (archivo FLAC completo, a veces Hi-Res 24 bits). Los qqdl.site se
  /// quitaron: redirigían a páginas ajenas.
  /// (dic 2026) api.monochrome.tf dejó de responder y tracks.monochrome.st
  /// no es hifi-api, así que ya no van aquí: solo los servidores hifi-api
  /// que el usuario agregue en Fuentes de audio.
  static List<String> get hifiApiInstances =>
      GhostAudioSources.instance.enabledHiFiApiUrls;

  String? _preferredHiFiInstance;
  final Map<String, DateTime> _hifiInstanceRestUntil = <String, DateTime>{};

  List<String> _hifiInstancesInOrder() {
    final now = DateTime.now();
    final ready = hifiApiInstances.where((url) {
      final until = _hifiInstanceRestUntil[url];
      return until == null || now.isAfter(until);
    }).toList();
    // Si todos están descansando, igual se intenta con todos.
    if (ready.isEmpty) ready.addAll(hifiApiInstances);
    final preferred = _preferredHiFiInstance;
    if (preferred != null && ready.remove(preferred)) {
      ready.insert(0, preferred);
    }
    return ready;
  }

  void _hifiInstanceWorked(String base) {
    _baseWorked(base);
    _preferredHiFiInstance = base;
    _hifiInstanceRestUntil.remove(base);
  }

  void _hifiInstanceFailed(String base) {
    _baseFailed(base);
    _hifiInstanceRestUntil[base] = DateTime.now().add(
      const Duration(minutes: 3),
    );
    if (_preferredHiFiInstance == base) _preferredHiFiInstance = null;
  }
  static const String hifiIdPrefix = 'hifi:';
  static const String _qobuzWidgetAppId = '735532640';
  /// (dic 2026) Se probó presentarse como "GhostMusic/x" ante los
  /// servidores (como Mochy), pero con eso el HiFi dejó de salir: se volvió
  /// al mismo agente de siempre.

  /// HiFi que llegó tarde: la canción ya había arrancado en Opus porque el
  /// FLAC tardó más de lo que se espera (Audio Lab). El reproductor escucha
  /// esto y, si es la que suena, se pasa a HiFi con un fundido.
  /// Enlace directo `/track/<id>` de Monochrome como último recurso, igual
  /// que antes de la 1.6.85 (con eso sí sonaban las canciones del catálogo
  /// HiFi cuando no aparecían en YouTube).
  static bool monochromeDirectStillWorks = true;

  static final StreamController<TrackInfo> _lateHiFi =
      StreamController<TrackInfo>.broadcast();
  static Stream<TrackInfo> get lateHiFi => _lateHiFi.stream;

  void announceLateHiFi(TrackInfo track) {
    if (!_lateHiFi.isClosed) _lateHiFi.add(track);
  }
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';
  static const String _jioCookie =
      'DL=english; geo=19.0760%2C72.8777%2CIN%2CMaharashtra%2CMumbai%2C400001; L=english';

  final Map<String, GhostHiFiResolvedStream> _cache =
      <String, GhostHiFiResolvedStream>{};
  final Map<String, GhostTrackQualityInfo> _qualityByTrackKey =
      <String, GhostTrackQualityInfo>{};
  final Map<String, GhostTrackQualityInfo> _qualityByVideoId =
      <String, GhostTrackQualityInfo>{};
  final Map<String, List<TrackInfo>> _catalogSearchCache =
      <String, List<TrackInfo>>{};
  final Set<String> _probingKeys = <String>{};
  int _activeProbes = 0;
  HttpServer? _iosProxyServer;
  Future<HttpServer?>? _iosProxyServerFuture;
  DateTime _monochromeBackoffUntil = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isMonochromeTemporarilyDown => _isMonochromeDegraded;

  bool get _isMonochromeDegraded =>
      _playbackResolving == 0 &&
      DateTime.now().isBefore(_monochromeBackoffUntil);

  /// Mientras se busca el FLAC de la canción que vas a escuchar, el servidor
  /// nunca se da por caído: la pausa por lentitud solo aplica a las revisiones
  /// de calidad en segundo plano.
  int _playbackResolving = 0;

  int _monochromeFailures = 0;
  DateTime _monochromeFirstFailure = DateTime.fromMillisecondsSinceEpoch(0);

  /// Antes un solo fallo apagaba el servidor FLAC 15 minutos y la siguiente
  /// búsqueda salía vacía. Ahora hacen falta 3 fallos seguidos en menos de
  /// un minuto, y la pausa es de solo 1 minuto.
  void _markMonochromeDegraded() {
    final now = DateTime.now();
    if (now.difference(_monochromeFirstFailure) > const Duration(minutes: 1)) {
      _monochromeFirstFailure = now;
      _monochromeFailures = 0;
    }
    _monochromeFailures++;
    if (_monochromeFailures >= 3) {
      _monochromeBackoffUntil = now.add(const Duration(minutes: 1));
      _monochromeFailures = 0;
    }
  }

  void _markMonochromeHealthy() {
    _monochromeFailures = 0;
  }

  /// Un "solo YouTube" por error o lentitud se olvida a los 2 minutos para
  /// volver a probar (antes quedaba marcado hasta cerrar la app).
  void _forgetSoftFailureLater(String titleKey, String id) {
    Timer(const Duration(minutes: 2), () {
      final byKey = _qualityByTrackKey[titleKey];
      if (byKey != null && byKey.isYoutubeFallback) {
        _qualityByTrackKey.remove(titleKey);
      }
      if (id.isNotEmpty) {
        final byId = _qualityByVideoId[id];
        if (byId != null && byId.isYoutubeFallback) {
          _qualityByVideoId.remove(id);
        }
      }
    });
  }

  GhostTrackQualityInfo? _lastActiveStreamQuality;
  String? _lastActiveStreamUrl;

  /// Calidad real verificada del último stream que se envió al reproductor.
  GhostTrackQualityInfo? get lastActiveStreamQuality =>
      _lastActiveStreamQuality;
  String? get lastActiveStreamUrl => _lastActiveStreamUrl;

  bool get _usesLocalLoopbackProxy =>
      !kIsWeb && (Platform.isIOS || Platform.isWindows);

  /// El proxy local también corre en Android, pero ahí solo se usa para
  /// Tidal por pedazos (el resto de fuentes HiFi va directo como antes).
  bool get _canServeLocalProxy =>
      _usesLocalLoopbackProxy || (!kIsWeb && Platform.isAndroid);

  Future<String> wrapStreamUrlForLocalProxy(
    String rawUrl, {
    String extension = 'flac',
  }) async {
    if (!_usesLocalLoopbackProxy) return rawUrl;
    final server = await _ensureIosProxyServer();
    if (server == null) return rawUrl;
    final cleanExt = extension.trim().replaceFirst('.', '');
    final ext = cleanExt.isEmpty ? 'flac' : cleanExt;
    return 'http://127.0.0.1:${server.port}/ghost_hifi.$ext?u=${Uri.encodeQueryComponent(rawUrl)}';
  }

  /// Puerto fijo del proxy local (ver [_ensureIosProxyServer]).
  static const int _proxyPort = 47823;

  Future<HttpServer?> _ensureIosProxyServer() async {
    if (!_canServeLocalProxy) return null;
    if (_iosProxyServer != null) return _iosProxyServer;
    final inflight = _iosProxyServerFuture;
    if (inflight != null) return inflight;
    final future = () async {
      try {
        // Siempre el mismo puerto: al reabrir la app, las direcciones que el
        // reproductor ya tenía guardadas (127.0.0.1:<puerto>) siguen
        // sirviendo. Antes el puerto cambiaba y la canción no abría
        // ("Connection to tcp://127.0.0.1:53701 failed"). Si está ocupado,
        // se usa uno libre como antes.
        HttpServer server;
        try {
          server = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            _proxyPort,
          );
        } on SocketException {
          server = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            0,
            shared: true,
          );
        }
        _iosProxyServer = server;
        server.listen(
          (req) => unawaited(_handleIosProxyRequest(req)),
          onError: (_) {},
        );
        return server;
      } catch (_) {
        return null;
      } finally {
        _iosProxyServerFuture = null;
      }
    }();
    _iosProxyServerFuture = future;
    return future;
  }

  Future<void> _handleIosProxyRequest(HttpRequest request) async {
    HttpClient? client;
    try {
      final rawTarget = request.uri.queryParameters['u']?.trim();
      var targetUri = rawTarget != null ? Uri.tryParse(rawTarget) : null;
      if (targetUri == null || !targetUri.hasScheme) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }

      // Tidal por pedazos: se espera a que el .flac quede armado en el
      // teléfono y se sirve como archivo (con partes, para adelantar).
      final dashJob = GhostTidalDashJob.fromUri(targetUri);
      if (dashJob != null) {
        final file = await GhostTidalDash.instance.fileFor(dashJob);
        if (file == null) {
          request.response.statusCode = HttpStatus.badGateway;
          await request.response.close();
          return;
        }
        targetUri = file.uri;
      }

      final pathLower = request.uri.path.toLowerCase();
      final mime = pathLower.endsWith('.flac')
          ? 'audio/flac'
          : (pathLower.endsWith('.m4a') || pathLower.endsWith('.mp4'))
          ? 'audio/mp4'
          : pathLower.endsWith('.wav')
          ? 'audio/wav'
          : 'audio/mpeg';

      if (targetUri.scheme == 'file') {
        final file = File(targetUri.toFilePath());
        if (!await file.exists()) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final totalLen = await file.length();
        request.response.headers.set(HttpHeaders.contentTypeHeader, mime);
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
        if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
          final parts = rangeHeader.substring(6).split('-');
          final start = int.tryParse(parts.first.trim()) ?? 0;
          final end = (parts.length > 1 && parts[1].trim().isNotEmpty)
              ? (int.tryParse(parts[1].trim()) ?? (totalLen - 1))
              : (totalLen - 1);
          final clampedStart = start.clamp(0, totalLen > 0 ? totalLen - 1 : 0);
          final clampedEnd = end.clamp(
            clampedStart,
            totalLen > 0 ? totalLen - 1 : 0,
          );
          final sliceLen = (clampedEnd - clampedStart) + 1;
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $clampedStart-$clampedEnd/$totalLen',
          );
          request.response.contentLength = sliceLen;
          if (request.method.toUpperCase() != 'HEAD') {
            await request.response.addStream(
              file.openRead(clampedStart, clampedEnd + 1),
            );
          }
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.contentLength = totalLen;
        if (request.method.toUpperCase() != 'HEAD') {
          await request.response.addStream(file.openRead());
        }
        await request.response.close();
        return;
      }

      client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      final method = request.method.toUpperCase() == 'HEAD' ? 'HEAD' : 'GET';
      final upstreamReq = await client.openUrl(method, targetUri);
      upstreamReq.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null && range.isNotEmpty) {
        upstreamReq.headers.set(HttpHeaders.rangeHeader, range);
      }
      final upstreamRes = await upstreamReq.close();

      request.response.statusCode = upstreamRes.statusCode;
      request.response.headers.set(HttpHeaders.contentTypeHeader, mime);
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      final contentRange = upstreamRes.headers.value(
        HttpHeaders.contentRangeHeader,
      );
      if (contentRange != null && contentRange.isNotEmpty) {
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          contentRange,
        );
      }
      if (upstreamRes.contentLength >= 0) {
        request.response.contentLength = upstreamRes.contentLength;
      }
      if (method != 'HEAD') {
        await request.response.addStream(upstreamRes);
      }
      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    } finally {
      client?.close(force: false);
    }
  }

  static String _keyFor(String title, String artist) =>
      '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';

  /// Extrae el `trackId` nativo de Monochrome si el [track] o [url] proviene
  /// directamente del catálogo HiFi/FLAC.
  static String? extractMonochromeTrackId(TrackInfo track) {
    final id = track.id.trim();
    if (id.startsWith(hifiIdPrefix)) {
      final raw = id.substring(hifiIdPrefix.length).trim();
      if (raw.isNotEmpty) return raw;
    }
    return extractMonochromeTrackIdFromUrl(track.url);
  }

  static String? extractMonochromeTrackIdFromUrl(String url) {
    final clean = url.trim();
    for (final base in GhostAudioSources.instance.allMonochromeUrls) {
      final prefix = '$base/track/';
      if (clean.startsWith(prefix)) {
        final rest = clean.substring(prefix.length).split('?').first.trim();
        if (rest.isNotEmpty) return rest;
      }
    }
    return null;
  }

  static final Map<String, GhostTrackQualityInfo> _localFileHeaderCache =
      <String, GhostTrackQualityInfo>{};

  /// Lee sincrónicamente los primeros 64 bytes de un archivo `.flac` descargado
  /// en el teléfono/PC para extraer de su bloque binario `fLaC` `STREAMINFO`
  /// la profundidad de bits real (`16-bit` o `24-bit`) y frecuencia real
  /// (`44.1 kHz`, `48 kHz`, `96 kHz`, `192 kHz`).
  static GhostTrackQualityInfo? inspectLocalFlacHeaderSync(String filePath) {
    final cleanPath = filePath.trim();
    if (cleanPath.isEmpty || !cleanPath.toLowerCase().endsWith('.flac')) {
      return null;
    }
    final cached = _localFileHeaderCache[cleanPath];
    if (cached != null) return cached;
    RandomAccessFile? raf;
    try {
      final file = File(cleanPath);
      if (!file.existsSync()) return null;
      raf = file.openSync(mode: FileMode.read);
      var bytes = raf.readSync(64);
      if (bytes.length >= 10 &&
          bytes[0] == 0x49 &&
          bytes[1] == 0x44 &&
          bytes[2] == 0x33) {
        // Algunos FLAC traen etiquetas ID3 antes: se saltan para leer los
        // bits y kHz de verdad.
        final tagSize =
            ((bytes[6] & 0x7F) << 21) |
            ((bytes[7] & 0x7F) << 14) |
            ((bytes[8] & 0x7F) << 7) |
            (bytes[9] & 0x7F);
        raf.setPositionSync(10 + tagSize);
        bytes = raf.readSync(64);
      }
      if (bytes.length < 26) return null;
      int flacOffset = -1;
      for (var i = 0; i <= bytes.length - 22; i++) {
        if (bytes[i] == 0x66 &&
            bytes[i + 1] == 0x4C &&
            bytes[i + 2] == 0x61 &&
            bytes[i + 3] == 0x43) {
          flacOffset = i;
          break;
        }
      }
      if (flacOffset >= 0 && flacOffset + 22 <= bytes.length) {
        final b18 = bytes[flacOffset + 18];
        final b19 = bytes[flacOffset + 19];
        final b20 = bytes[flacOffset + 20];
        final b21 = bytes[flacOffset + 21];
        final sampleRate = (b18 << 12) | (b19 << 4) | ((b20 & 0xF0) >> 4);
        final bpsMinus1 = ((b20 & 0x01) << 4) | ((b21 & 0xF0) >> 4);
        final bitDepth = bpsMinus1 + 1;
        final validRate =
            (sampleRate >= 8000 && sampleRate <= 384000) ? sampleRate : 44100;
        final validBits =
            (bitDepth == 16 || bitDepth == 24 || bitDepth == 32)
            ? bitDepth
            : 16;
        final hiRes = validBits > 16 || validRate > 44100;
        final info = GhostTrackQualityInfo(
          tier: hiRes ? 'HI-RES FLAC' : 'FLAC LOSSLESS',
          bitDepth: validBits,
          sampleRate: validRate,
        );
        _localFileHeaderCache[cleanPath] = info;
        return info;
      }
    } catch (_) {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
    return null;
  }

  /// Devuelve `true` si la canción ya fue verificada y NO está en HiFi
  /// (es decir, solo existe en YouTube).
  bool isConfirmedYoutubeOnly(TrackInfo track) {
    final id = track.id.trim();
    if (id.startsWith(hifiIdPrefix)) return false;
    final byId = id.isNotEmpty ? _qualityByVideoId[id] : null;
    if (byId != null) return byId.isYoutubeFallback;
    final byKey = _qualityByTrackKey[_keyFor(track.title, track.artist)];
    if (byKey != null) return byKey.isYoutubeFallback;
    return false;
  }

  /// Devuelve `true` si la canción ya fue verificada como HiFi / FLAC / Hi-Res.
  bool isConfirmedHiFi(TrackInfo track) {
    final id = track.id.trim();
    if (id.startsWith(hifiIdPrefix)) return true;
    final byId = id.isNotEmpty ? _qualityByVideoId[id] : null;
    if (byId != null) return !byId.isYoutubeFallback;
    final byKey = _qualityByTrackKey[_keyFor(track.title, track.artist)];
    if (byKey != null) return !byKey.isYoutubeFallback;
    return false;
  }

  /// Obtiene la etiqueta de calidad conocida para un [track] o `null` si aún
  /// se está verificando la cabecera binaria.
  GhostTrackQualityInfo? qualityForTrack(TrackInfo track) {
    final settings = GhostSoundSettings.instance;
    if (!settings.hifiMultiSource || !GhostLicenseService.instance.isUnlocked) {
      return const GhostTrackQualityInfo(
        tier: 'YOUTUBE',
        bitDepth: 16,
        sampleRate: 48000,
        isYoutubeFallback: true,
      );
    }
    final id = track.id.trim();
    if (id.isNotEmpty && _qualityByVideoId.containsKey(id)) {
      return _qualityByVideoId[id];
    }
    final key = _keyFor(track.title, track.artist);
    return _qualityByTrackKey[key];
  }

  /// Obtiene la etiqueta verificada por `trackId` o `title`/`artist` para el reproductor.
  GhostTrackQualityInfo? qualityForPlayback({
    String? trackId,
    String? title,
    String? artist,
  }) {
    final settings = GhostSoundSettings.instance;
    if (!settings.hifiMultiSource || !GhostLicenseService.instance.isUnlocked) {
      return const GhostTrackQualityInfo(
        tier: 'YOUTUBE',
        bitDepth: 16,
        sampleRate: 48000,
        isYoutubeFallback: true,
      );
    }
    if (trackId != null &&
        trackId.trim().isNotEmpty &&
        _qualityByVideoId.containsKey(trackId.trim())) {
      return _qualityByVideoId[trackId.trim()];
    }
    if (title != null && artist != null) {
      final key = _keyFor(title, artist);
      if (_qualityByTrackKey.containsKey(key)) {
        return _qualityByTrackKey[key];
      }
    }
    return _lastActiveStreamQuality;
  }

  /// Busca canciones EXCLUSIVAMENTE en el catálogo HiFi / FLAC Lossless
  /// (`tracks.monochrome.st`). No devuelve ningún video ni canción de YouTube.
  Future<List<TrackInfo>> searchHiFiCatalog(
    String query, {
    int limit = 24,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const <TrackInfo>[];
    // Aunque el servidor esté marcado como lento, la búsqueda sí lo intenta.

    final cacheKey = '${cleanQuery.toLowerCase()}|$limit';
    final cached = _catalogSearchCache[cacheKey];
    if (cached != null && cached.isNotEmpty) {
      for (final track in cached.take(10)) {
        unawaited(probeTrackQuality(track));
      }
      return cached;
    }

    // Solo se busca en las fuentes encendidas: sin Monochrome encendida se
    // va directo a tu servidor (antes se esperaba a Monochrome primero).
    await GhostAudioSources.instance.ensureLoaded();
    if (!GhostAudioSources.instance.hasEnabledMonochrome) {
      if (hifiApiInstances.isEmpty) return const <TrackInfo>[];
      return _searchHiFiApiCatalog(cleanQuery, limit, cacheKey);
    }

    try {
      final uri = Uri.parse(
        '$monochromeBaseUrl/search/tracks?q=${Uri.encodeQueryComponent(cleanQuery)}&limit=$limit',
      );
      final json = await _getJson(
        uri,
        headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
        timeout: const Duration(milliseconds: 3500),
      );
      final rawList = json?['tracks'];
      if (json == null) {
        // La ruta clásica no respondió: se prueban los servidores nuevos.
        return _searchHiFiApiCatalog(cleanQuery, limit, cacheKey);
      }
      if (rawList is! List || rawList.isEmpty) {
        return const <TrackInfo>[];
      }

      final tracks = <TrackInfo>[];
      final seenIds = <String>{};
      for (final item in rawList) {
        if (item is! Map) continue;
        if (item['playable'] == false) continue;
        final rawId = '${item['trackId'] ?? item['id'] ?? ''}'.trim();
        final title = '${item['title'] ?? ''}'.trim();
        if (rawId.isEmpty || title.isEmpty || !seenIds.add(rawId)) continue;

        final artists = <String>[];
        final rawArtistNames = item['artistNames'];
        if (rawArtistNames is List) {
          for (final a in rawArtistNames) {
            final name = '$a'.trim();
            if (name.isNotEmpty && !artists.contains(name)) {
              artists.add(name);
            }
          }
        }
        if (artists.isEmpty && item['artists'] is List) {
          for (final a in item['artists'] as List) {
            if (a is Map) {
              final name = '${a['name'] ?? a['displayName'] ?? ''}'.trim();
              if (name.isNotEmpty && !artists.contains(name)) {
                artists.add(name);
              }
            }
          }
        }
        final artistDisplay = artists.isEmpty
            ? 'Artista HiFi'
            : artists.join(', ');
        final artwork = '${item['artwork'] ?? item['cover'] ?? ''}'.trim();
        final albumTitle =
            '${item['albumTitle'] ?? item['releaseTitle'] ?? ''}'.trim();
        final rawDur = (item['duration'] as num?)?.toInt() ?? 0;
        final durationMs = rawDur > 1000 ? rawDur : rawDur * 1000;
        final streamUrl = '$monochromeBaseUrl/track/$rawId';
        final trackId = '$hifiIdPrefix$rawId';

        final track = TrackInfo(
          id: trackId,
          title: title,
          artist: artistDisplay,
          artists: artists,
          album: albumTitle.isEmpty ? null : albumTitle,
          duration: durationMs > 0 ? Duration(milliseconds: durationMs) : null,
          thumbnailUrl: artwork.isEmpty ? null : artwork,
          catalogThumbnailUrl: artwork.isEmpty ? null : artwork,
          url: streamUrl,
          streamUrl: streamUrl,
          streamExtension: 'flac',
          streamMimeType: 'audio/flac',
          streamCodec: 'flac',
          metadataSource: TrackMetadataSource.youtubeMusic,
        );
        tracks.add(track);
      }

      if (tracks.isNotEmpty) {
        _catalogSearchCache[cacheKey] = List<TrackInfo>.unmodifiable(tracks);
        // Verificar las cabeceras binarias reales (16-bit vs 24-bit, 44.1 vs 48/96 kHz)
        // en segundo plano para las canciones encontradas.
        for (final track in tracks.take(12)) {
          unawaited(probeTrackQuality(track));
        }
      }
      return tracks;
    } catch (_) {
      return _searchHiFiApiCatalog(cleanQuery, limit, cacheKey);
    }
  }

  /// Búsqueda de respaldo en los servidores hifi-api (cuando la ruta clásica
  /// de tracks.monochrome.st no respondió).
  Future<List<TrackInfo>> _searchHiFiApiCatalog(
    String cleanQuery,
    int limit,
    String cacheKey,
  ) async {
    for (final base in _hifiInstancesInOrder().take(1)) {
      final items = await _hifiSearchItems(
        base,
        cleanQuery,
        timeout: const Duration(milliseconds: 2200),
      );
      if (items == null) {
        _hifiInstanceFailed(base);
        continue;
      }
      _hifiInstanceWorked(base);
      final tracks = <TrackInfo>[];
      final seenIds = <String>{};
      for (final item in items) {
        if (tracks.length >= limit) break;
        if (item['streamReady'] == false || item['allowStreaming'] == false) {
          continue;
        }
        final rawId = '${item['id'] ?? ''}'.trim();
        var title = '${item['title'] ?? ''}'.trim();
        if (rawId.isEmpty || title.isEmpty || !seenIds.add(rawId)) continue;
        final version = '${item['version'] ?? ''}'.trim();
        if (version.isNotEmpty && !title.contains(version)) {
          title = '$title ($version)';
        }
        final artistDisplay = _hifiItemArtist(item);
        final artists = artistDisplay.isEmpty
            ? <String>[]
            : artistDisplay.split(', ');
        final album = item['album'];
        final albumTitle = album is Map ? '${album['title'] ?? ''}'.trim() : '';
        final artwork = _hifiItemCover(item);
        final seconds = (item['duration'] as num?)?.toInt() ?? 0;
        final legacyUrl = '$monochromeBaseUrl/track/$rawId';
        tracks.add(
          TrackInfo(
            id: '$hifiIdPrefix$rawId',
            title: title,
            artist: artistDisplay.isEmpty ? 'Artista HiFi' : artistDisplay,
            artists: artists,
            album: albumTitle.isEmpty ? null : albumTitle,
            duration: seconds > 0 ? Duration(seconds: seconds) : null,
            thumbnailUrl: artwork,
            catalogThumbnailUrl: artwork,
            url: legacyUrl,
            // Sin dirección directa: al reproducir se pide el FLAC a los
            // servidores nuevos.
            streamExtension: 'flac',
            streamMimeType: 'audio/flac',
            streamCodec: 'flac',
            metadataSource: TrackMetadataSource.youtubeMusic,
          ),
        );
      }
      if (tracks.isEmpty) return const <TrackInfo>[];
      _catalogSearchCache[cacheKey] = List<TrackInfo>.unmodifiable(tracks);
      // Etiqueta sin pedir cada canción (pedir 12 a la vez hace que el
      // servidor nos frene). Al reproducir se muestran los bits y kHz reales.
      for (final track in tracks) {
        _qualityByVideoId.putIfAbsent(
          track.id,
          () => const GhostTrackQualityInfo(
            tier: 'FLAC LOSSLESS',
            bitDepth: 16,
            sampleRate: 44100,
          ),
        );
      }
      notifyListeners();
      return tracks;
    }

    return const <TrackInfo>[];
  }

  /// Verifica en segundo plano la calidad real disponible (inspeccionando los
  /// primeros 128 bytes del stream FLAC/HiFi) para mostrar su etiqueta exacta:
  /// `HI-RES FLAC · 24-bit · 48 kHz`, `FLAC LOSSLESS · 16-bit · 44.1 kHz`,
  /// `HIFI · 24-bit · 44.1 kHz` o `YOUTUBE · 16-bit · 48 kHz`.
  Future<GhostTrackQualityInfo> probeTrackQuality(TrackInfo track) async {
    final existing = qualityForTrack(track);
    if (existing != null) return existing;

    final title = track.title.trim();
    final artist = track.artist.trim();
    final id = track.id.trim();
    final directMonoId = extractMonochromeTrackId(track);

    if (directMonoId == null &&
        (title.isEmpty ||
            title.startsWith('YouTube ') ||
            artist.toLowerCase() == 'desconocido')) {
      const yt = GhostTrackQualityInfo(
        tier: 'YOUTUBE',
        bitDepth: 16,
        sampleRate: 48000,
        isYoutubeFallback: true,
      );
      if (id.isNotEmpty) _qualityByVideoId[id] = yt;
      return yt;
    }

    final key = directMonoId != null
        ? 'mono:$directMonoId'
        : _keyFor(title, artist);
    final titleKey = _keyFor(title, artist);

    if (_probingKeys.contains(key)) {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      return (id.isNotEmpty ? _qualityByVideoId[id] : null) ??
          _qualityByTrackKey[titleKey] ??
          const GhostTrackQualityInfo(
            tier: 'FLAC LOSSLESS',
            bitDepth: 16,
            sampleRate: 44100,
          );
    }

    while (_activeProbes >= 4) {
      await Future<void>.delayed(const Duration(milliseconds: 140));
      final cached =
          (id.isNotEmpty ? _qualityByVideoId[id] : null) ??
          _qualityByTrackKey[titleKey];
      if (cached != null) return cached;
    }

    _probingKeys.add(key);
    _activeProbes++;
    try {
      final resolved = directMonoId != null
          ? await _resolveMonochromeById(
              rawTrackId: directMonoId,
              durationSeconds: track.duration?.inSeconds ?? 0,
              title: title,
              artist: artist,
            ).timeout(const Duration(seconds: 8))
          : await _resolveInternal(
              title: title,
              artist: artist,
              durationSeconds: track.duration?.inSeconds ?? 0,
              customEndpoint: GhostSoundSettings.instance.flacEndpoint.trim(),
            ).timeout(const Duration(seconds: 8));

      final info = resolved != null
          ? resolved.qualityInfo
          : const GhostTrackQualityInfo(
              tier: 'YOUTUBE',
              bitDepth: 16,
              sampleRate: 48000,
              isYoutubeFallback: true,
            );
      if (resolved != null) {
        _cache[key] = resolved;
        if (title.isNotEmpty) {
          _cache[titleKey] = resolved;
        }
      }
      if (title.isNotEmpty) {
        _qualityByTrackKey[titleKey] = info;
      }
      if (id.isNotEmpty) _qualityByVideoId[id] = info;
      // Si no se encontró porque el servidor estaba en pausa, se reintenta.
      if (resolved == null && _isMonochromeDegraded) {
        _forgetSoftFailureLater(titleKey, id);
      }
      notifyListeners();
      return info;
    } catch (_) {
      final fallback = directMonoId != null
          ? const GhostTrackQualityInfo(
              tier: 'FLAC LOSSLESS',
              bitDepth: 16,
              sampleRate: 44100,
            )
          : const GhostTrackQualityInfo(
              tier: 'YOUTUBE',
              bitDepth: 16,
              sampleRate: 48000,
              isYoutubeFallback: true,
            );
      if (title.isNotEmpty) {
        _qualityByTrackKey[titleKey] = fallback;
      }
      if (id.isNotEmpty) _qualityByVideoId[id] = fallback;
      if (fallback.isYoutubeFallback) _forgetSoftFailureLater(titleKey, id);
      notifyListeners();
      return fallback;
    } finally {
      _activeProbes = (_activeProbes - 1).clamp(0, 10);
      _probingKeys.remove(key);
    }
  }

  /// Resuelve un stream HiFi/FLAC real (FLAC 16/24-bit o 320 kbps Master) para [track].
  /// Devuelve `null` si el usuario eligió el modo YouTube o si la canción no existe
  /// en ningún catálogo HiFi.
  Future<AudioStreamResolution?> resolveForTrack(
    TrackInfo track, {
    bool Function()? shouldContinue,
  }) async {
    final settings = GhostSoundSettings.instance;
    final id = track.id.trim();
    final title = track.title.trim();
    final artist = track.artist.trim();
    final directMonoId = extractMonochromeTrackId(track);
    final cacheKey = directMonoId != null
        ? 'mono:$directMonoId'
        : _keyFor(title, artist);
    final titleKey = _keyFor(title, artist);

    if (!settings.hifiMultiSource || !GhostLicenseService.instance.isUnlocked) {
      _saveReport(
        titleKey,
        GhostResolveReport(
          title: title,
          artist: artist,
          attempts: const [],
          summary: 'Estás en modo Opus (se cambia en el Audio Lab).',
        ),
      );
      const yt = GhostTrackQualityInfo(
        tier: 'YOUTUBE',
        bitDepth: 16,
        sampleRate: 48000,
        isYoutubeFallback: true,
      );
      _lastActiveStreamQuality = yt;
      _lastActiveStreamUrl = null;
      if (title.isNotEmpty) _qualityByTrackKey[titleKey] = yt;
      if (id.isNotEmpty) _qualityByVideoId[id] = yt;
      notifyListeners();
      return null;
    }

    if (directMonoId == null &&
        (title.isEmpty ||
            title.startsWith('YouTube ') ||
            artist.toLowerCase() == 'desconocido')) {
      const yt = GhostTrackQualityInfo(
        tier: 'YOUTUBE',
        bitDepth: 16,
        sampleRate: 48000,
        isYoutubeFallback: true,
      );
      _lastActiveStreamQuality = yt;
      _lastActiveStreamUrl = null;
      if (id.isNotEmpty) _qualityByVideoId[id] = yt;
      notifyListeners();
      return null;
    }

    var cached = _cache[cacheKey] ?? _cache[titleKey];
    // Tidal por pedazos que no se pudo armar hace poco: se olvida y se busca
    // de nuevo en las otras fuentes.
    final cachedDash =
        cached != null ? GhostTidalDashJob.fromUri(cached.uri) : null;
    if (cachedDash != null &&
        GhostTidalDash.instance.recentlyFailed(cachedDash)) {
      _cache.remove(cacheKey);
      _cache.remove(titleKey);
      cached = null;
    }
    if (cached != null) {
      await _ensureIosProxyServer();
      final info = cached.qualityInfo;
      _lastActiveStreamQuality = info;
      _lastActiveStreamUrl = cached.uri.toString();
      if (title.isNotEmpty) _qualityByTrackKey[titleKey] = info;
      if (id.isNotEmpty) _qualityByVideoId[id] = info;
      notifyListeners();
      return _toResolution(track, cached);
    }

    _playbackResolving++;
    try {
      await GhostAudioSources.instance.ensureLoaded();
      await _ensureIosProxyServer();
      // Un solo intento de hasta 7 s: más espera trababa el cambio de
      // canción (adelantar no cargaba la siguiente). Cada fuente tiene su
      // propio tope, así una caída no se come todo el tiempo y se pasa de
      // una vez a la siguiente (o a YouTube).
      Future<GhostHiFiResolvedStream?> attempt() => directMonoId != null
          ? _resolveMonochromeById(
              rawTrackId: directMonoId,
              durationSeconds: track.duration?.inSeconds ?? 0,
              title: title,
              artist: artist,
            ).timeout(const Duration(seconds: 7))
          : _resolveInternal(
              title: title,
              artist: artist,
              durationSeconds: track.duration?.inSeconds ?? 0,
              customEndpoint: settings.flacEndpoint.trim(),
              shouldContinue: shouldContinue,
            ).timeout(const Duration(seconds: 8));
      // Cada búsqueda anota sus intentos en su propia lista (las pruebas de
      // calidad de las listas corren al mismo tiempo y no se mezclan).
      final collected = <GhostResolveAttempt>[];
      final resolved = await runZoned(
        attempt,
        zoneValues: {_attemptsZoneKey: collected},
      );
      final attempts = List<GhostResolveAttempt>.unmodifiable(collected);
      _saveReport(
        titleKey,
        GhostResolveReport(
          title: title,
          artist: artist,
          attempts: attempts,
          providerKey: resolved?.providerKey,
          summary: resolved != null
              ? 'Encontrada en ${attempts.where((a) => a.ok).firstOrNull?.sourceName ?? 'una fuente HiFi'}.'
              : _fallbackSummary(attempts, direct: directMonoId != null),
        ),
      );

      if (resolved == null) {
        const yt = GhostTrackQualityInfo(
          tier: 'YOUTUBE',
          bitDepth: 16,
          sampleRate: 48000,
          isYoutubeFallback: true,
        );
        if (title.isNotEmpty) _qualityByTrackKey[titleKey] = yt;
        if (id.isNotEmpty) _qualityByVideoId[id] = yt;
        notifyListeners();
        return null;
      }
      _cache[cacheKey] = resolved;
      if (title.isNotEmpty) {
        _cache[titleKey] = resolved;
      }
      final info = resolved.qualityInfo;
      _lastActiveStreamQuality = info;
      _lastActiveStreamUrl = resolved.uri.toString();
      if (title.isNotEmpty) _qualityByTrackKey[titleKey] = info;
      if (id.isNotEmpty) _qualityByVideoId[id] = info;
      notifyListeners();
      return _toResolution(track, resolved);
    } catch (error) {
      const attempts = <GhostResolveAttempt>[];
      _saveReport(
        titleKey,
        GhostResolveReport(
          title: title,
          artist: artist,
          attempts: attempts,
          summary: error is TimeoutException
              ? 'Las fuentes HiFi tardaron demasiado, así que suena en Opus.'
              : _fallbackSummary(attempts, direct: directMonoId != null),
        ),
      );
      const yt = GhostTrackQualityInfo(
        tier: 'YOUTUBE',
        bitDepth: 16,
        sampleRate: 48000,
        isYoutubeFallback: true,
      );
      if (title.isNotEmpty) _qualityByTrackKey[titleKey] = yt;
      if (id.isNotEmpty) _qualityByVideoId[id] = yt;
      _forgetSoftFailureLater(titleKey, id);
      notifyListeners();
      return null;
    } finally {
      _playbackResolving = (_playbackResolving - 1).clamp(0, 1 << 20);
    }
  }

  AudioStreamResolution _toResolution(
    TrackInfo track,
    GhostHiFiResolvedStream stream,
  ) {
    var effectiveUrl = stream.uri.toString();
    // Tidal por pedazos: se empieza a armar ya (la que va a sonar o la
    // siguiente de la cola), así cuando el reproductor la pide está lista o
    // casi.
    final dashJob = GhostTidalDashJob.fromUri(stream.uri);
    if (dashJob != null) GhostTidalDash.instance.prepare(dashJob);
    final localServer = (_usesLocalLoopbackProxy || dashJob != null)
        ? _iosProxyServer
        : null;
    if (localServer != null) {
      final cleanExt = stream.extension.trim().replaceFirst('.', '');
      final ext = cleanExt.isEmpty ? 'flac' : cleanExt;
      effectiveUrl =
          'http://127.0.0.1:${localServer.port}/ghost_hifi.$ext?u=${Uri.encodeQueryComponent(effectiveUrl)}';
    }
    return AudioStreamResolution(
      source: AudioStreamSource.innerTube,
      streamUrl: effectiveUrl,
      streamExtension: stream.extension,
      streamMimeType: stream.mimeType,
      httpHeaders: stream.headers,
      videoId: track.id.isEmpty ? null : track.id,
      formatId: stream.providerKey,
      codec: stream.codec,
      bitrate: stream.bitrate,
      sampleRate: stream.sampleRate,
      channels: stream.channels,
      clientProfileKey: stream.providerKey,
      expiresAt: DateTime.now().add(const Duration(minutes: 45)),
    );
  }

  Future<GhostHiFiResolvedStream?> _resolveInternal({
    required String title,
    required String artist,
    required int durationSeconds,
    required String customEndpoint,
    bool Function()? shouldContinue,
  }) async {
    final store = GhostAudioSources.instance;
    await store.ensureLoaded();
    // El "Servidor FLAC (opcional)" viejo ahora vive en Fuentes de audio.
    if (customEndpoint.isNotEmpty) {
      unawaited(store.migrateLegacyEndpoint(customEndpoint));
    }

    // Todas las fuentes activas se prueban A LA VEZ (antes era una tras
    // otra y, si las primeras estaban caídas, había que esperar a cada una).
    // Gana la primera de la lista que tenga la canción. Si una fuente de
    // arriba sigue pensando después de 2.5 s y otra FLAC de más abajo ya la
    // encontró, se usa esa. JioSaavn (320 kbps) solo gana si ninguna FLAC
    // la tiene.
    final sources = store.enabledInOrder;
    if (sources.isEmpty) return null;
    if (shouldContinue != null && !shouldContinue()) return null;
    final n = sources.length;
    final results = List<GhostHiFiResolvedStream?>.filled(n, null);
    final done = List<bool>.filled(n, false);
    final completer = Completer<GhostHiFiResolvedStream?>();
    final watch = Stopwatch()..start();
    // GhostMusic: antes se esperaba 2.5 s a la fuente de arriba; ahora 1.2 s
    // y, si otra FLAC ya la tiene, se usa esa (el FLAC llega más rápido).
    const patience = Duration(milliseconds: 1200);

    void decide() {
      if (completer.isCompleted) return;
      if (shouldContinue != null && !shouldContinue()) {
        completer.complete(null);
        return;
      }
      for (var i = 0; i < n; i++) {
        if (done[i] && results[i] == null) continue;
        if (done[i]) {
          completer.complete(results[i]);
          return;
        }
        // La i todavía no contesta: ¿alguna FLAC de más abajo ya la tiene?
        if (watch.elapsed >= patience) {
          for (var j = i + 1; j < n; j++) {
            if (done[j] &&
                results[j] != null &&
                sources[j].kind != GhostSourceKind.jiosaavn) {
              completer.complete(results[j]);
              return;
            }
          }
        }
        return; // hay que esperarla
      }
      completer.complete(null); // ninguna la tiene
    }

    for (var i = 0; i < n; i++) {
      final index = i;
      unawaited(
        _trySource(
              sources[index],
              title: title,
              artist: artist,
              durationSeconds: durationSeconds,
              shouldContinue: shouldContinue,
            )
            .then<void>(
              (stream) {
                results[index] = stream;
              },
              onError: (Object _) {},
            )
            .whenComplete(() {
              done[index] = true;
              decide();
            }),
      );
    }
    final patienceTimer = Timer(patience, decide);
    try {
      return await completer.future;
    } finally {
      patienceTimer.cancel();
    }
  }

  /// Llave de la zona donde cada búsqueda anota sus intentos.
  static const Symbol _attemptsZoneKey = #ghostResolveAttempts;

  /// Prueba UNA fuente y anota cómo le fue.
  /// Prueba de verdad una fuente (Fuentes de audio): le pide una canción
  /// conocida y revisa que el audio que manda sea FLAC (o ALAC) sin pérdida.
  Future<String> testSourceForReal(GhostAudioSource source) async {
    final watch = Stopwatch()..start();
    GhostHiFiResolvedStream? stream;
    try {
      stream = await _trySource(
        source,
        title: 'Blinding Lights',
        artist: 'The Weeknd',
        durationSeconds: 200,
        ignoreRest: true,
        timeScale: 2,
      );
    } catch (_) {
      stream = null;
    }
    final ms = watch.elapsedMilliseconds;
    if (stream == null) return '❌ No dio la canción ($ms ms)';
    final codec = stream.codec.toLowerCase();
    if (codec != 'flac' && codec != 'alac') {
      final kbps = stream.bitrate > 0 ? ' ${stream.bitrate ~/ 1000} kbps' : '';
      return '⚠️ Da$kbps, no es HiFi ($ms ms)';
    }
    final khz = (stream.sampleRate / 1000)
        .toStringAsFixed(stream.sampleRate % 1000 == 0 ? 0 : 1);
    return '✅ ${codec.toUpperCase()} ${stream.bitDepth}-bit · $khz kHz ($ms ms)';
  }

  Future<GhostHiFiResolvedStream?> _trySource(
    GhostAudioSource source, {
    required String title,
    required String artist,
    required int durationSeconds,
    bool Function()? shouldContinue,
    bool ignoreRest = false,
    double timeScale = 1,
  }) async {
    final store = GhostAudioSources.instance;
    void note(bool ok, String text) {
      final list = Zone.current[_attemptsZoneKey];
      if (list is! List<GhostResolveAttempt>) return;
      list.add(
        GhostResolveAttempt(
          sourceId: source.id,
          sourceName: source.name,
          ok: ok,
          note: text,
        ),
      );
    }

    if (!ignoreRest &&
        source.kind != GhostSourceKind.jiosaavn &&
        _isBaseResting(source.url)) {
      note(false, 'está descansando (falló varias veces seguidas)');
      return null;
    }
    Duration limit(int ms) => Duration(milliseconds: (ms * timeScale).round());
    final budget = switch (source.kind) {
      GhostSourceKind.monochrome => limit(5200),
      GhostSourceKind.hifiApi => limit(3500),
      GhostSourceKind.custom => limit(4000),
      // Respaldo rápido 320 kbps (tope corto para no atrasar Opus).
      GhostSourceKind.jiosaavn => limit(1800),
    };
    _lastNetNote = null;
    var timedOut = false;
    GhostHiFiResolvedStream? onTimeout() {
      timedOut = true;
      return null;
    }

    GhostHiFiResolvedStream? stream;
    String? errorNote;
    try {
      switch (source.kind) {
        case GhostSourceKind.monochrome:
          stream = await _resolveMonochromeFlac(
            base: source.url,
            title: title,
            artist: artist,
            durationSeconds: durationSeconds,
          ).timeout(budget, onTimeout: onTimeout);
        case GhostSourceKind.hifiApi:
          stream = await _resolveViaHiFiApi(
            title: title,
            artist: artist,
            durationSeconds: durationSeconds,
            shouldContinue: shouldContinue,
            bases: <String>[source.url],
          ).timeout(budget, onTimeout: onTimeout);
        case GhostSourceKind.custom:
          stream = await _resolveCustomServer(
            baseUrl: source.url,
            title: title,
            artist: artist,
            durationSeconds: durationSeconds,
          ).timeout(budget, onTimeout: onTimeout);
        case GhostSourceKind.jiosaavn:
          stream = await _resolveJioSaavn320(
            title: title,
            artist: artist,
            durationSeconds: durationSeconds,
          ).timeout(budget, onTimeout: onTimeout);
      }
    } on SocketException {
      stream = null;
      errorNote = 'no se pudo conectar (¿sin internet?)';
    } catch (_) {
      stream = null;
    }
    if (stream != null) {
      store.report(source.id, ok: true, note: null);
      note(true, 'la encontró (${stream.qualityInfo.tier})');
      return stream;
    }
    final why =
        errorNote ??
        (timedOut
            ? 'tardó demasiado en contestar'
            : (_lastNetNote ?? 'no tiene esta canción'));
    if (why.startsWith('pidió verificación')) {
      store.report(source.id, ok: false, note: why);
      // Ese servidor ya no deja entrar apps externas: se salta por un buen
      // rato para no perder tiempo y pasar rápido a la siguiente fuente.
      _baseRestUntil[source.url] = DateTime.now().add(const Duration(hours: 6));
    }
    note(false, why);
    return null;
  }

  String _fallbackSummary(
    List<GhostResolveAttempt> attempts, {
    bool direct = false,
  }) {
    if (attempts.isEmpty && direct) {
      return 'El FLAC de Monochrome ${_lastNetNote ?? 'no respondió'}, así '
          'que suena en Opus.';
    }
    if (attempts.isEmpty) {
      return 'No hay fuentes HiFi activas, así que suena en Opus.';
    }
    if (attempts.every((a) => a.note.startsWith('no se pudo conectar'))) {
      return 'Parece que no hay internet o las fuentes no responden.';
    }
    final parts = attempts.map((a) => '${a.sourceName} ${a.note}').join('; ');
    return 'Suena en Opus porque: $parts.';
  }

  /// Busca la canción SOLO en [source] (elegida a mano) y, si la encuentra,
  /// la deja lista para que el reproductor la use. Devuelve el reporte.
  Future<GhostResolveReport> forceSource(
    TrackInfo track,
    GhostAudioSource source,
  ) async {
    final title = track.title.trim();
    final artist = track.artist.trim();
    final titleKey = _keyFor(title, artist);
    final directMonoId = extractMonochromeTrackId(track);
    final cacheKey = directMonoId != null ? 'mono:$directMonoId' : titleKey;
    await GhostAudioSources.instance.ensureLoaded();
    await _ensureIosProxyServer();
    final collected = <GhostResolveAttempt>[];
    final stream = await runZoned(
      () => _trySource(
        source,
        title: title,
        artist: artist,
        durationSeconds: track.duration?.inSeconds ?? 0,
        ignoreRest: true,
        timeScale: 2.5,
      ),
      zoneValues: {_attemptsZoneKey: collected},
    );
    final attempts = List<GhostResolveAttempt>.unmodifiable(collected);
    if (stream != null) {
      _cache[cacheKey] = stream;
      _cache[titleKey] = stream;
      final info = stream.qualityInfo;
      _qualityByTrackKey[titleKey] = info;
      if (track.id.trim().isNotEmpty) _qualityByVideoId[track.id.trim()] = info;
    }
    final report = GhostResolveReport(
      title: title,
      artist: artist,
      attempts: attempts,
      providerKey: stream?.providerKey,
      forced: true,
      summary: stream != null
          ? 'Elegiste ${source.name}: ${attempts.firstOrNull?.note ?? 'listo'}.'
          : '${source.name} ${attempts.firstOrNull?.note ?? 'no la tiene'}.',
    );
    _saveReport(titleKey, report);
    notifyListeners();
    return report;
  }

  /// Servidor propio sin detectar: se prueba como Qobuz y como Tidal.
  Future<GhostHiFiResolvedStream?> _resolveCustomServer({
    required String baseUrl,
    required String title,
    required String artist,
    required int durationSeconds,
  }) async {
    final qobuzMatch = await _searchQobuzCatalog(
      title: title,
      artist: artist,
      durationSeconds: durationSeconds,
    );
    if (qobuzMatch != null) {
      final qobuzFlac = await _tryQobuzRestEndpoint(
        baseUrl: baseUrl,
        trackId: qobuzMatch.id,
        bitDepth: qobuzMatch.bitDepth,
        sampleRate: qobuzMatch.sampleRate,
        isrc: qobuzMatch.isrc,
      );
      if (qobuzFlac != null) return qobuzFlac;
    }
    return _tryTidalHiFiEndpoint(
      baseUrl: baseUrl,
      title: title,
      artist: artist,
      durationSeconds: durationSeconds,
      isrc: qobuzMatch?.isrc,
    );
  }

  /// Servidores que fallaron 3 veces seguidas descansan 1 minuto (cada uno
  /// por su lado): así uno caído no hace esperar en cada canción.
  final Map<String, int> _baseFailures = <String, int>{};
  final Map<String, DateTime> _baseRestUntil = <String, DateTime>{};

  bool _isBaseResting(String base) {
    final until = _baseRestUntil[base];
    return until != null && DateTime.now().isBefore(until);
  }

  void _baseWorked(String base) {
    _baseFailures.remove(base);
    _baseRestUntil.remove(base);
  }

  void _baseFailed(String base) {
    final count = (_baseFailures[base] ?? 0) + 1;
    if (count >= 3) {
      _baseFailures.remove(base);
      _baseRestUntil[base] = DateTime.now().add(const Duration(minutes: 1));
    } else {
      _baseFailures[base] = count;
    }
  }

  Future<GhostHiFiResolvedStream?> _resolveMonochromeFlac({
    String? base,
    required String title,
    required String artist,
    required int durationSeconds,
  }) async {
    try {
      final cleanTitle = _cleanSearchQueryTitle(title, artist);
      final cleanArtist = _cleanSearchQueryArtist(artist);
      final queries = <String>{
        '$cleanTitle $cleanArtist'.trim(),
        '$title $artist'.trim(),
        if (cleanTitle.isNotEmpty) cleanTitle,
      }.where((q) => q.isNotEmpty).take(2).toList(growable: false);

      for (final query in queries) {
        final searchUri = Uri.parse(
          '${base ?? monochromeBaseUrl}/search/tracks?q=${Uri.encodeQueryComponent(query)}&limit=10',
        );
        final json = await _getJson(
          searchUri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': _userAgent,
          },
          timeout: const Duration(milliseconds: 3000),
        );
        if (json == null) {
          // El servidor no respondió: no vale la pena la segunda búsqueda.
          _baseFailed(base ?? monochromeBaseUrl);
          return null;
        }
        _baseWorked(base ?? monochromeBaseUrl);
        final tracks = json['tracks'];
        if (tracks is! List || tracks.isEmpty) continue;

        for (final checkDuration in const [true, false]) {
          for (final raw in tracks) {
            if (raw is! Map) continue;
            if (raw['playable'] == false) continue;
            final rawId = '${raw['trackId'] ?? raw['id'] ?? ''}'.trim();
            final foundTitle = '${raw['title'] ?? ''}'.trim();
            if (rawId.isEmpty || foundTitle.isEmpty) continue;

            final artistNames = <String>[];
            if (raw['artistNames'] is List) {
              for (final a in raw['artistNames'] as List) {
                final name = '$a'.trim();
                if (name.isNotEmpty) artistNames.add(name);
              }
            }
            final foundArtist = artistNames.join(', ');
            final rawDur = (raw['duration'] as num?)?.toInt() ?? 0;
            final foundDurationSec = rawDur > 1000 ? (rawDur ~/ 1000) : rawDur;

            if (!_trackMatches(
              expectedTitle: cleanTitle.isNotEmpty ? cleanTitle : title,
              foundTitle: foundTitle,
              expectedArtist: cleanArtist.isNotEmpty ? cleanArtist : artist,
              foundArtist: foundArtist,
              expectedDurationSec: checkDuration ? durationSeconds : 0,
              foundDurationSec: foundDurationSec,
            )) {
              continue;
            }

            final isrc = '${raw['isrc'] ?? ''}'.trim().toUpperCase();
            final stream = await _resolveMonochromeLegacyById(
              base: base,
              rawTrackId: rawId,
              durationSeconds: foundDurationSec > 0
                  ? foundDurationSec
                  : durationSeconds,
              isrc: isrc.isEmpty ? null : isrc,
            );
            if (stream != null) return stream;
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<GhostHiFiResolvedStream?> _resolveMonochromeById({
    required String rawTrackId,
    required int durationSeconds,
    String? isrc,
    String title = '',
    String artist = '',
  }) async {
    final store = GhostAudioSources.instance;
    await store.ensureLoaded();
    // La ruta clásica de Monochrome solo si tenés una Monochrome encendida
    // (antes se probaba siempre y hacía esperar hasta caer en AAC).
    if (store.hasEnabledMonochrome) {
      final legacy = await _resolveMonochromeLegacyById(
        rawTrackId: rawTrackId,
        durationSeconds: durationSeconds,
        isrc: isrc,
      );
      if (legacy != null) return legacy;
    }
    // El id es el de Tidal: tu servidor hifi-api lo da directo.
    if (hifiApiInstances.isNotEmpty) {
      final byId = await _resolveHiFiApiById(rawTrackId, isrc: isrc);
      if (byId != null) return byId;
    }
    // Si no, se busca por nombre en las demás fuentes encendidas.
    if (title.trim().isEmpty) return null;
    return _resolveInternal(
      title: title,
      artist: artist,
      durationSeconds: durationSeconds,
      customEndpoint: '',
    );
  }

  Future<GhostHiFiResolvedStream?> _resolveMonochromeLegacyById({
    String? base,
    required String rawTrackId,
    required int durationSeconds,
    String? isrc,
  }) async {
    if (base == null && _isMonochromeDegraded) return null;
    final streamUri = Uri.parse('${base ?? monochromeBaseUrl}/track/$rawTrackId');
    final inspected = await _inspectBinaryStreamHeader(
      streamUri,
      durationSeconds: durationSeconds,
      isrc: isrc,
    );
    if (inspected == null) {
      _markMonochromeDegraded();
    } else {
      _markMonochromeHealthy();
    }
    return inspected;
  }

  /// Lee los primeros 128 bytes (`Range: bytes=0-127`) del stream para
  /// verificar matemáticamente si es un archivo `fLaC` real y extraer de su
  /// cabecera `STREAMINFO` los bits (`16-bit` o `24-bit`) y kHz (`44.1 kHz`,
  /// `48 kHz`, `96 kHz`, `192 kHz`) reales.
  Future<GhostHiFiResolvedStream?> _inspectBinaryStreamHeader(
    Uri streamUri, {
    required int durationSeconds,
    String? isrc,
  }) async {
    const timeout = Duration(milliseconds: 4500);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(streamUri).timeout(timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Range', 'bytes=0-127');
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.partialContent &&
          response.statusCode != HttpStatus.ok) {
        return null;
      }

      int totalBytes = 0;
      final contentRange = response.headers.value('content-range') ?? '';
      final slashIndex = contentRange.lastIndexOf('/');
      if (slashIndex >= 0 && slashIndex + 1 < contentRange.length) {
        totalBytes =
            int.tryParse(contentRange.substring(slashIndex + 1).trim()) ?? 0;
      }
      if (totalBytes <= 0 && response.contentLength > 128) {
        totalBytes = response.contentLength;
      }

      final builder = BytesBuilder(copy: false);
      await () async {
        await for (final chunk in response) {
          builder.add(chunk);
          if (builder.length >= 128) break;
        }
      }().timeout(const Duration(milliseconds: 2200));
      final bytes = builder.takeBytes();
      if (bytes.length < 16) return null;

      // Buscar la firma mágica 'fLaC' (0x66 0x4C 0x61 0x43)
      int flacOffset = -1;
      for (var i = 0; i <= bytes.length - 22; i++) {
        if (bytes[i] == 0x66 &&
            bytes[i + 1] == 0x4C &&
            bytes[i + 2] == 0x61 &&
            bytes[i + 3] == 0x43) {
          flacOffset = i;
          break;
        }
      }

      if (flacOffset >= 0 && flacOffset + 22 <= bytes.length) {
        final b18 = bytes[flacOffset + 18];
        final b19 = bytes[flacOffset + 19];
        final b20 = bytes[flacOffset + 20];
        final b21 = bytes[flacOffset + 21];

        final sampleRate = (b18 << 12) | (b19 << 4) | (b20 >> 4);
        final channels = ((b20 >> 1) & 0x07) + 1;
        final bitDepth = (((b20 & 0x01) << 4) | (b21 >> 4)) + 1;

        final validRate =
            sampleRate >= 8000 && sampleRate <= 384000 ? sampleRate : 44100;
        final validDepth = (bitDepth == 16 || bitDepth == 24 || bitDepth == 32)
            ? bitDepth
            : 16;
        final validChannels = (channels >= 1 && channels <= 8) ? channels : 2;
        final calculatedBitrate = (totalBytes > 0 && durationSeconds > 0)
            ? ((totalBytes * 8) / durationSeconds).round()
            : (validRate * validDepth * validChannels * 0.68).round();

        return GhostHiFiResolvedStream(
          uri: streamUri,
          extension: 'flac',
          mimeType: 'audio/flac',
          codec: 'flac',
          bitrate: calculatedBitrate,
          sampleRate: validRate,
          channels: validChannels,
          bitDepth: validDepth,
          isrc: isrc,
          providerKey: validDepth > 16 || validRate > 44100
              ? 'monochrome-hires-flac'
              : 'monochrome-flac-lossless',
          headers: const {'User-Agent': _userAgent},
        );
      }

      // Verificar si es contenedor MP4/M4A ('ftyp' en bytes 4..7). Solo
      // sirve si es ALAC (sin pérdida): si el servidor manda AAC en vez de
      // FLAC, no cuenta como HiFi (antes se aceptaba, decía AAC y muchas
      // veces no sonaba); la canción sigue en Opus.
      if (bytes.length >= 12 &&
          bytes[4] == 0x66 &&
          bytes[5] == 0x74 &&
          bytes[6] == 0x79 &&
          bytes[7] == 0x70) {
        final calculatedBitrate = (totalBytes > 0 && durationSeconds > 0)
            ? ((totalBytes * 8) / durationSeconds).round()
            : 320000;
        final isAlac = calculatedBitrate >= 550000;
        if (!isAlac) return null;
        return GhostHiFiResolvedStream(
          uri: streamUri,
          extension: 'm4a',
          mimeType: 'audio/mp4',
          codec: isAlac ? 'alac' : 'mp4a.40.2',
          bitrate: calculatedBitrate >= 256000 ? calculatedBitrate : 320000,
          sampleRate: 44100,
          channels: 2,
          bitDepth: isAlac ? 24 : 24,
          isrc: isrc,
          providerKey: isAlac ? 'monochrome-alac' : 'monochrome-hifi-320',
          headers: const {'User-Agent': _userAgent},
        );
      }

      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<_QobuzTrackMatch?> _searchQobuzCatalog({
    required String title,
    required String artist,
    required int durationSeconds,
  }) async {
    try {
      final query = '$title $artist'.trim();
      final uri = Uri.https('www.qobuz.com', '/api.json/0.2/track/search', {
        'query': query,
        'limit': '10',
      });
      final json = await _getJson(
        uri,
        headers: const {
          'X-App-Id': _qobuzWidgetAppId,
          'Accept': 'application/json',
          'User-Agent': _userAgent,
        },
        timeout: const Duration(milliseconds: 2500),
      );
      if (json == null) return null;
      final tracksObj = json['tracks'];
      if (tracksObj is! Map) return null;
      final items = tracksObj['items'];
      if (items is! List) return null;

      _QobuzTrackMatch? best;
      for (final raw in items) {
        if (raw is! Map) continue;
        final id = '${raw['id'] ?? ''}'.trim();
        final foundTitle = '${raw['title'] ?? ''}'.trim();
        final performer = raw['performer'];
        final foundArtist = performer is Map
            ? '${performer['name'] ?? ''}'.trim()
            : '';
        final foundDuration = (raw['duration'] as num?)?.toInt() ?? 0;
        if (id.isEmpty || foundTitle.isEmpty) continue;
        if (!_trackMatches(
          expectedTitle: title,
          foundTitle: foundTitle,
          expectedArtist: artist,
          foundArtist: foundArtist,
          expectedDurationSec: durationSeconds,
          foundDurationSec: foundDuration,
        )) {
          continue;
        }
        final bitDepth = (raw['maximum_bit_depth'] as num?)?.toInt() ?? 16;
        final samplingRateKhz =
            (raw['maximum_sampling_rate'] as num?)?.toDouble() ?? 44.1;
        final sampleRate = (samplingRateKhz * 1000).round();
        final isrc = '${raw['isrc'] ?? ''}'.trim().toUpperCase();
        final candidate = _QobuzTrackMatch(
          id: id,
          isrc: isrc.isEmpty ? null : isrc,
          bitDepth: bitDepth,
          sampleRate: sampleRate,
        );
        if (best == null || candidate.bitDepth > best.bitDepth) {
          best = candidate;
        }
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  Future<GhostHiFiResolvedStream?> _tryQobuzRestEndpoint({
    required String baseUrl,
    required String trackId,
    required int bitDepth,
    required int sampleRate,
    String? isrc,
  }) async {
    try {
      final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
      final quality = sampleRate > 48000
          ? 'hi96'
          : (bitDepth > 16 ? 'hi24' : 'flac');
      final uri = Uri.parse(
        '$cleanBase/download-url/${Uri.encodeComponent(trackId)}?quality=$quality',
      );
      final json = await _getJson(
        uri,
        headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
        timeout: const Duration(milliseconds: 3000),
      );
      if (json == null) return null;
      final directUrl = '${json['url'] ?? ''}'.trim();
      final resolvedUri = Uri.tryParse(directUrl);
      if (resolvedUri == null || !resolvedUri.hasScheme) return null;

      final actualDepth = (json['bit_depth'] as num?)?.toInt() ?? bitDepth;
      final rawRate = (json['sampling_rate'] as num?)?.toDouble();
      final actualRate = rawRate != null
          ? (rawRate < 1000 ? (rawRate * 1000).round() : rawRate.round())
          : sampleRate;
      final estimatedBitrate = actualRate * actualDepth * 2;

      return GhostHiFiResolvedStream(
        uri: resolvedUri,
        extension: 'flac',
        mimeType: 'audio/flac',
        codec: 'flac',
        bitrate: estimatedBitrate,
        sampleRate: actualRate,
        channels: 2,
        bitDepth: actualDepth,
        isrc: isrc,
        providerKey: 'qobuz-flac',
        headers: const {'User-Agent': _userAgent},
      );
    } catch (_) {
      return null;
    }
  }

  /// `/search/?s=` de un servidor hifi-api. Devuelve null si el servidor no
  /// respondió (para saltarlo) y una lista (quizá vacía) si respondió.
  Future<List<Map>?> _hifiSearchItems(
    String base,
    String query, {
    Duration timeout = const Duration(milliseconds: 2800),
  }) async {
    final json = await _getJson(
      Uri.parse('$base/search/?s=${Uri.encodeQueryComponent(query)}'),
      headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
      timeout: timeout,
    );
    if (json == null) return null;
    final data = json['data'] is Map ? json['data'] as Map : json;
    Object? items = data['items'];
    if (items is! List && data['tracks'] is Map) {
      items = (data['tracks'] as Map)['items'];
    }
    if (items is! List && json['items'] is List) items = json['items'];
    if (items is! List) return const <Map>[];
    return items.whereType<Map>().toList(growable: false);
  }

  static String _hifiItemArtist(Map item) {
    final names = <String>[];
    final list = item['artists'];
    if (list is List) {
      for (final a in list) {
        if (a is Map) {
          final name = '${a['name'] ?? ''}'.trim();
          if (name.isNotEmpty && !names.contains(name)) names.add(name);
        }
      }
    }
    if (names.isEmpty && item['artist'] is Map) {
      final name = '${(item['artist'] as Map)['name'] ?? ''}'.trim();
      if (name.isNotEmpty) names.add(name);
    }
    return names.join(', ');
  }

  static bool _hifiItemIsHiRes(Map item) {
    final meta = item['mediaMetadata'];
    final tags = meta is Map ? meta['tags'] : null;
    if (tags is List && tags.any((t) => '$t'.toUpperCase().contains('HIRES'))) {
      return true;
    }
    return '${item['audioQuality'] ?? ''}'.toUpperCase().contains('HI_RES');
  }

  static String? _hifiItemCover(Map item) {
    final album = item['album'];
    final cover = album is Map ? '${album['cover'] ?? ''}'.trim() : '';
    if (cover.isEmpty) return null;
    return 'https://resources.tidal.com/images/${cover.replaceAll('-', '/')}/640x640.jpg';
  }

  /// Elige la canción que coincide (por ISRC, o por título, artista y
  /// duración).
  ({String id, String? isrc, bool hiRes})? _pickHiFiItem(
    List<Map> items, {
    required String title,
    required String artist,
    required int durationSeconds,
    String? isrc,
  }) {
    for (final checkDuration in const [true, false]) {
      for (final raw in items) {
        final id = '${raw['id'] ?? ''}'.trim();
        if (id.isEmpty) continue;
        if (raw['streamReady'] == false || raw['allowStreaming'] == false) {
          continue;
        }
        final foundIsrc = '${raw['isrc'] ?? ''}'.trim().toUpperCase();
        final pick = (
          id: id,
          isrc: foundIsrc.isEmpty ? null : foundIsrc,
          hiRes: _hifiItemIsHiRes(raw),
        );
        if (isrc != null && isrc.isNotEmpty && foundIsrc == isrc) return pick;
        if (_trackMatches(
          expectedTitle: title,
          foundTitle: '${raw['title'] ?? ''}'.trim(),
          expectedArtist: artist,
          foundArtist: _hifiItemArtist(raw),
          expectedDurationSec: checkDuration ? durationSeconds : 0,
          foundDurationSec: (raw['duration'] as num?)?.toInt() ?? 0,
        )) {
          return pick;
        }
      }
    }
    return null;
  }

  /// El servidor ghostmusic-tidal, cuando Tidal da la canción por pedazos
  /// (DASH), contesta con su propia dirección `/<llave>/stream/?id=`, donde
  /// el servidor baja y une los pedazos. El CDN de Tidal le dice 403 a ese
  /// servidor, así que en el teléfono (con el proxy local) se cambia por el
  /// armado local de [GhostTidalDash]: la app pide `/trackManifests`, baja
  /// los pedazos y los une. Hi-Res se pide si la canción lo tiene.
  /// `handled: false` si no aplica (se deja la dirección como venía);
  /// `handled: true` sin stream si el armado falló hace poco (esta fuente
  /// no la puede dar ahora y se pasa a la siguiente).
  ({bool handled, GhostHiFiResolvedStream? stream}) _tidalDashOnPhone({
    required String base,
    required Uri resolvedUri,
    required Map trackData,
    required int bitDepth,
    required int sampleRate,
    required String? isrc,
    required String providerKey,
  }) {
    const notMine = (handled: false, stream: null);
    if (!_canServeLocalProxy || _iosProxyServer == null) return notMine;
    final baseUri = Uri.tryParse(base.replaceAll(RegExp(r'/+$'), ''));
    if (baseUri == null || baseUri.host != resolvedUri.host) return notMine;
    final path = resolvedUri.path.replaceAll(RegExp(r'/+$'), '');
    if (!path.endsWith('/stream')) return notMine;
    var trackId = resolvedUri.queryParameters['id']?.trim() ?? '';
    if (trackId.isEmpty) trackId = '${trackData['trackId'] ?? ''}'.trim();
    if (!RegExp(r'^\d+$').hasMatch(trackId)) return notMine;
    final quality = '${trackData['audioQuality'] ?? ''}'.toUpperCase();
    final hiRes =
        quality == 'HI_RES_LOSSLESS' || bitDepth > 16 || sampleRate > 48000;
    final job = GhostTidalDashJob(
      base: baseUri.toString(),
      trackId: trackId,
      hiRes: hiRes,
    );
    if (GhostTidalDash.instance.recentlyFailed(job)) {
      _lastNetNote = GhostTidalDash.instance.lastErrorFor(job) ??
          'no se pudieron bajar los pedazos';
      return (handled: true, stream: null);
    }
    final stream = GhostHiFiResolvedStream(
      uri: job.toUri(),
      extension: 'flac',
      mimeType: 'audio/flac',
      codec: 'flac',
      bitrate: (sampleRate * bitDepth * 2 * 0.68).round(),
      sampleRate: sampleRate,
      channels: 2,
      bitDepth: bitDepth,
      isrc: isrc,
      providerKey: providerKey,
      headers: const {'User-Agent': _userAgent},
    );
    return (handled: true, stream: stream);
  }

  /// Tidal a veces contesta AAC ("HIGH") en `/track` aunque la canción
  /// esté en FLAC (pasa con FLAC normal de 16-bit, ej. "Whistle" de Flo
  /// Rida). La lista de pedazos (`/trackManifests`) sí trae el FLAC: si
  /// lo tiene y no viene cifrado, se arma en el teléfono como el Hi-Res.
  Future<GhostHiFiResolvedStream?> _tidalManifestFlacFallback({
    required String base,
    required String trackId,
    required String? isrc,
    required String providerKey,
  }) async {
    if (!_canServeLocalProxy || _iosProxyServer == null) return null;
    if (!RegExp(r'^\d+$').hasMatch(trackId)) return null;
    final cleanBase = base.replaceAll(RegExp(r'/+$'), '');
    final payload = await _getJson(
      Uri.parse(
        '$cleanBase/trackManifests?id=${Uri.encodeQueryComponent(trackId)}'
        '&formats=FLAC_HIRES&formats=FLAC&adaptive=false'
        '&manifestType=MPEG_DASH&uriScheme=HTTPS&usage=PLAYBACK',
      ),
      headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
      timeout: const Duration(milliseconds: 2500),
    );
    if (payload == null) return null;
    Object? node = payload;
    Map? attributes;
    for (var depth = 0; depth < 4 && node is Map; depth++) {
      if (node['attributes'] is Map) {
        attributes = node['attributes'] as Map;
        break;
      }
      node = node['data'];
    }
    if (attributes == null) return null;
    final drm = attributes['drmData'];
    if (drm is Map && drm.isNotEmpty) return null;
    final formats = attributes['formats'] is List
        ? (attributes['formats'] as List).map((f) => '$f'.toUpperCase()).toList()
        : const <String>[];
    if (!formats.any((f) => f.startsWith('FLAC'))) return null;
    final hiRes = formats.contains('FLAC_HIRES');
    final job = GhostTidalDashJob(
      base: cleanBase,
      trackId: trackId,
      hiRes: hiRes,
    );
    if (GhostTidalDash.instance.recentlyFailed(job)) {
      _lastNetNote = GhostTidalDash.instance.lastErrorFor(job) ??
          'no se pudieron bajar los pedazos';
      return null;
    }
    final bitDepth = hiRes ? 24 : 16;
    const sampleRate = 44100;
    return GhostHiFiResolvedStream(
      uri: job.toUri(),
      extension: 'flac',
      mimeType: 'audio/flac',
      codec: 'flac',
      bitrate: (sampleRate * bitDepth * 2 * 0.68).round(),
      sampleRate: sampleRate,
      channels: 2,
      bitDepth: bitDepth,
      isrc: isrc,
      providerKey: providerKey,
      headers: const {'User-Agent': _userAgent},
    );
  }

  /// `/track/?id=&quality=` de un servidor hifi-api: el manifiesto trae la
  /// dirección directa del FLAC. Si el servidor es ghostmusic-tidal y la
  /// canción viene por pedazos (DASH), en el teléfono se arma localmente
  /// (ver [_tidalDashOnPhone]), también en Hi-Res.
  Future<GhostHiFiResolvedStream?> _hifiTrackStream(
    String base,
    String trackId, {
    bool tryHiRes = true,
    String? isrc,
    String providerKey = 'monochrome-hifi',
  }) async {
    for (final tier in [if (tryHiRes) 'HI_RES_LOSSLESS', 'LOSSLESS']) {
      final payload = await _getJson(
        Uri.parse(
          '$base/track/?id=${Uri.encodeQueryComponent(trackId)}&quality=$tier',
        ),
        headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
        timeout: const Duration(milliseconds: 2600),
      );
      if (payload == null) {
        // Hi-Res puede no existir; el FLAC normal sí debe responder.
        if (tier == 'LOSSLESS') return null;
        continue;
      }
      try {
        final data = payload['data'] is Map ? payload['data'] as Map : payload;
        final manifestB64 = '${data['manifest'] ?? ''}'.trim();
        if (manifestB64.isEmpty) continue;
        final manifestText = utf8.decode(base64.decode(manifestB64));
        if (!manifestText.trimLeft().startsWith('{')) continue;
        final bts = jsonDecode(manifestText);
        if (bts is! Map) continue;
        final mimeType = '${bts['mimeType'] ?? 'audio/flac'}'.toLowerCase();
        if (!mimeType.contains('flac')) continue;
        final urls = bts['urls'];
        if (urls is! List || urls.isEmpty) continue;
        final resolvedUri = Uri.tryParse('${urls.first}'.trim());
        if (resolvedUri == null || !resolvedUri.hasScheme) continue;
        final bitDepth = (data['bitDepth'] as num?)?.toInt() ?? 16;
        final sampleRate = (data['sampleRate'] as num?)?.toInt() ?? 44100;
        final dash = _tidalDashOnPhone(
          base: base,
          resolvedUri: resolvedUri,
          trackData: data,
          bitDepth: bitDepth,
          sampleRate: sampleRate,
          isrc: isrc,
          providerKey: providerKey,
        );
        if (dash.handled) return dash.stream;
        return GhostHiFiResolvedStream(
          uri: resolvedUri,
          extension: 'flac',
          mimeType: 'audio/flac',
          codec: 'flac',
          bitrate: (sampleRate * bitDepth * 2 * 0.68).round(),
          sampleRate: sampleRate,
          channels: 2,
          bitDepth: bitDepth,
          isrc: isrc,
          providerKey: providerKey,
          headers: const {'User-Agent': _userAgent},
        );
      } on Object {
        continue;
      }
    }
    // `/track` no dio FLAC (Tidal a veces responde AAC "HIGH"): probar la
    // lista de pedazos, que sí puede traer el FLAC.
    return _tidalManifestFlacFallback(
      base: base,
      trackId: trackId,
      isrc: isrc,
      providerKey: providerKey,
    );
  }

  /// Busca la canción en los servidores HiFi y devuelve su FLAC.
  Future<GhostHiFiResolvedStream?> _resolveViaHiFiApi({
    required String title,
    required String artist,
    required int durationSeconds,
    bool Function()? shouldContinue,
    List<String>? bases,
  }) async {
    final cleanTitle = _cleanSearchQueryTitle(title, artist);
    final cleanArtist = _cleanSearchQueryArtist(artist);
    final query = '${cleanTitle.isEmpty ? title : cleanTitle} '
            '${cleanArtist.isEmpty ? artist : cleanArtist}'
        .trim();
    for (final base in bases ?? _hifiInstancesInOrder().take(1)) {
      if (shouldContinue != null && !shouldContinue()) return null;
      final items = await _hifiSearchItems(base, query);
      if (items == null) {
        _hifiInstanceFailed(base);
        continue;
      }
      final pick = _pickHiFiItem(
        items,
        title: cleanTitle.isEmpty ? title : cleanTitle,
        artist: cleanArtist.isEmpty ? artist : cleanArtist,
        durationSeconds: durationSeconds,
      );
      // El servidor respondió pero la canción no está: los demás tienen el
      // mismo catálogo, no vale la pena seguir.
      if (pick == null) {
        _hifiInstanceWorked(base);
        return null;
      }
      final stream = await _hifiTrackStream(
        base,
        pick.id,
        tryHiRes: pick.hiRes,
        isrc: pick.isrc,
      );
      if (stream != null) {
        _hifiInstanceWorked(base);
        return stream;
      }
      _hifiInstanceFailed(base);
    }
    return null;
  }

  /// FLAC de una canción HiFi por su id (el id es el mismo en todos los
  /// servidores).
  Future<GhostHiFiResolvedStream?> _resolveHiFiApiById(
    String trackId, {
    String? isrc,
  }) async {
    for (final base in _hifiInstancesInOrder().take(1)) {
      final stream = await _hifiTrackStream(base, trackId, isrc: isrc);
      if (stream != null) {
        _hifiInstanceWorked(base);
        return stream;
      }
      _hifiInstanceFailed(base);
    }
    return null;
  }

  Future<GhostHiFiResolvedStream?> _tryTidalHiFiEndpoint({
    required String baseUrl,
    required String title,
    required String artist,
    required int durationSeconds,
    String? isrc,
  }) async {
    try {
      final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
      final query = Uri.encodeQueryComponent('$title $artist'.trim());
      final searchUri = Uri.parse('$cleanBase/search/?s=$query');
      final searchJson = await _getJson(
        searchUri,
        headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
        timeout: const Duration(milliseconds: 2800),
      );
      if (searchJson == null) return null;

      final data =
          searchJson['data'] is Map ? searchJson['data'] as Map : searchJson;
      final items = data['items'] is List
          ? data['items'] as List
          : (searchJson['items'] is List ? searchJson['items'] as List : null);
      if (items == null || items.isEmpty) return null;

      String? matchedTrackId;
      for (final raw in items) {
        if (raw is! Map) continue;
        final id = '${raw['id'] ?? ''}'.trim();
        final foundTitle = '${raw['title'] ?? ''}'.trim();
        final foundIsrc = '${raw['isrc'] ?? ''}'.trim().toUpperCase();
        final artistObj = raw['artist'];
        final foundArtist = artistObj is Map
            ? '${artistObj['name'] ?? ''}'.trim()
            : '';
        final foundDuration = (raw['duration'] as num?)?.toInt() ?? 0;

        if (isrc != null && isrc.isNotEmpty && foundIsrc == isrc) {
          matchedTrackId = id;
          break;
        }
        if (_trackMatches(
          expectedTitle: title,
          foundTitle: foundTitle,
          expectedArtist: artist,
          foundArtist: foundArtist,
          expectedDurationSec: durationSeconds,
          foundDurationSec: foundDuration,
        )) {
          matchedTrackId = id;
          break;
        }
      }
      if (matchedTrackId == null || matchedTrackId.isEmpty) return null;

      for (final tier in const ['HI_RES_LOSSLESS', 'LOSSLESS']) {
        final trackUri = Uri.parse(
          '$cleanBase/track/?id=${Uri.encodeQueryComponent(matchedTrackId)}&quality=$tier',
        );
        final payload = await _getJson(
          trackUri,
          headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
          timeout: const Duration(milliseconds: 3000),
        );
        if (payload == null) continue;

        final trackData =
            payload['data'] is Map ? payload['data'] as Map : payload;
        final manifestB64 = '${trackData['manifest'] ?? ''}'.trim();
        if (manifestB64.isEmpty) continue;

        final manifestText = utf8.decode(base64.decode(manifestB64));
        if (!manifestText.trimLeft().startsWith('{')) continue;
        final bts = jsonDecode(manifestText);
        if (bts is! Map) continue;
        final urls = bts['urls'];
        if (urls is! List || urls.isEmpty) continue;
        final directUrl = '${urls.first}'.trim();
        final resolvedUri = Uri.tryParse(directUrl);
        if (resolvedUri == null || !resolvedUri.hasScheme) continue;

        final mimeType = '${bts['mimeType'] ?? 'audio/flac'}'.trim();
        if (!mimeType.toLowerCase().contains('flac')) continue;

        final bitDepth = (trackData['bitDepth'] as num?)?.toInt() ?? 16;
        final sampleRate = (trackData['sampleRate'] as num?)?.toInt() ?? 44100;
        final bitrate = (sampleRate * bitDepth * 2 * 0.68).round();

        final dash = _tidalDashOnPhone(
          base: cleanBase,
          resolvedUri: resolvedUri,
          trackData: trackData,
          bitDepth: bitDepth,
          sampleRate: sampleRate,
          isrc: isrc,
          providerKey: 'tidal-flac',
        );
        if (dash.handled) return dash.stream;

        return GhostHiFiResolvedStream(
          uri: resolvedUri,
          extension: 'flac',
          mimeType: 'audio/flac',
          codec: 'flac',
          bitrate: bitrate,
          sampleRate: sampleRate,
          channels: 2,
          bitDepth: bitDepth,
          isrc: isrc,
          providerKey: 'tidal-flac',
          headers: const {'User-Agent': _userAgent},
        );
      }
      return await _tidalManifestFlacFallback(
        base: cleanBase,
        trackId: matchedTrackId,
        isrc: isrc,
        providerKey: 'tidal-flac',
      );
    } catch (_) {
      return null;
    }
  }

  Future<GhostHiFiResolvedStream?> _resolveJioSaavn320({
    required String title,
    required String artist,
    required int durationSeconds,
    String? expectedIsrc,
    int catalogBitDepth = 24,
  }) async {
    try {
      final query = '$title $artist'.trim();
      final uri = Uri.https('www.jiosaavn.com', '/api.php', {
        '__call': 'search.getResults',
        'q': query,
        'p': '1',
        'n': '8',
        '_format': 'json',
        '_marker': '0',
        'api_version': '4',
        'ctx': 'web6dot0',
      });

      final json = await _getJson(
        uri,
        headers: const {
          'Accept': 'application/json, text/plain, */*',
          'Accept-Language': 'en-US,en;q=0.9',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': 'https://www.jiosaavn.com/',
          'User-Agent': _userAgent,
          'Cookie': _jioCookie,
        },
        timeout: const Duration(milliseconds: 3200),
      );
      if (json == null) return null;
      final results = json['results'];
      if (results is! List) return null;

      for (final raw in results) {
        if (raw is! Map) continue;
        final foundTitle =
            _decodeHtmlEntities('${raw['title'] ?? raw['song'] ?? ''}');
        final more = raw['more_info'] is Map ? raw['more_info'] as Map : const {};
        final foundArtist = _extractJioArtists(raw, more);
        final foundDuration =
            int.tryParse('${more['duration'] ?? raw['duration'] ?? 0}') ?? 0;
        final encryptedUrl = '${more['encrypted_media_url'] ?? ''}'.trim();
        if (encryptedUrl.isEmpty) continue;

        final foundIsrc = '${more['isrc'] ?? raw['isrc'] ?? ''}'
            .trim()
            .toUpperCase();
        final isrcMatch =
            expectedIsrc != null &&
            expectedIsrc.isNotEmpty &&
            foundIsrc == expectedIsrc;

        if (!isrcMatch &&
            !_trackMatches(
              expectedTitle: title,
              foundTitle: foundTitle,
              expectedArtist: artist,
              foundArtist: foundArtist,
              expectedDurationSec: durationSeconds,
              foundDurationSec: foundDuration,
            )) {
          continue;
        }

        final decrypted = _JioDesDecryptor.decryptMediaUrl(encryptedUrl);
        if (decrypted.isEmpty) continue;

        final has320 =
            '${more['320kbps'] ?? ''}'.toLowerCase() == 'true' ||
            more['320kbps'] == true;
        final targetBitrate = has320 ? '320' : '160';
        final finalUrl = decrypted.replaceFirst(
          RegExp(r'_\d+\.mp4(?=[?#]|$)'),
          '_$targetBitrate.mp4',
        );
        final streamUri = Uri.tryParse(finalUrl);
        if (streamUri == null || !streamUri.hasScheme) continue;

        return GhostHiFiResolvedStream(
          uri: streamUri,
          extension: 'm4a',
          mimeType: 'audio/mp4',
          codec: 'mp4a.40.2',
          bitrate: has320 ? 320000 : 160000,
          sampleRate: 44100,
          channels: 2,
          bitDepth: catalogBitDepth >= 24 ? 24 : 16,
          isrc: foundIsrc.isEmpty ? expectedIsrc : foundIsrc,
          providerKey: 'mornye-320kbps',
          headers: const {
            'User-Agent': _userAgent,
            'Referer': 'https://www.jiosaavn.com/',
          },
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  String _extractJioArtists(Map raw, Map more) {
    final artistMap = more['artistMap'];
    if (artistMap is Map) {
      final primary = artistMap['primary_artists'];
      final featured = artistMap['featured_artists'];
      final names = <String>[];
      if (primary is List) {
        for (final a in primary) {
          if (a is Map && a['name'] != null) {
            names.add(_decodeHtmlEntities('${a['name']}'));
          }
        }
      }
      if (featured is List) {
        for (final a in featured) {
          if (a is Map && a['name'] != null) {
            names.add(_decodeHtmlEntities('${a['name']}'));
          }
        }
      }
      if (names.isNotEmpty) return names.join(', ');
    }
    return _decodeHtmlEntities(
      '${raw['primary_artists'] ?? more['primary_artists'] ?? raw['subtitle'] ?? ''}',
    );
  }

  bool _trackMatches({
    required String expectedTitle,
    required String foundTitle,
    required String expectedArtist,
    required String foundArtist,
    required int expectedDurationSec,
    required int foundDurationSec,
  }) {
    if (expectedDurationSec > 0 && foundDurationSec > 0) {
      if ((expectedDurationSec - foundDurationSec).abs() > 45) {
        return false;
      }
    }
    final normExpectedTitle = _normalizeText(expectedTitle);
    final normFoundTitle = _normalizeText(foundTitle);
    if (normExpectedTitle.isEmpty || normFoundTitle.isEmpty) return false;

    const versionKeywords = [
      'remix',
      'live',
      'karaoke',
      'instrumental',
      'slowed',
      'sped up',
      'nightcore',
      '8d',
      'cover',
    ];
    for (final kw in versionKeywords) {
      final expHas = normExpectedTitle.contains(kw);
      final fndHas = normFoundTitle.contains(kw);
      if (expHas != fndHas) return false;
    }

    final titleMatches =
        normExpectedTitle == normFoundTitle ||
        normExpectedTitle.contains(normFoundTitle) ||
        normFoundTitle.contains(normExpectedTitle);
    if (!titleMatches) return false;

    final expArtists = _splitArtists(expectedArtist);
    final fndArtists = _splitArtists(foundArtist);
    if (expArtists.isEmpty || fndArtists.isEmpty) return true;

    for (final ea in expArtists) {
      for (final fa in fndArtists) {
        if (ea == fa || ea.contains(fa) || fa.contains(ea)) {
          return true;
        }
      }
    }
    return false;
  }

  String _cleanSearchQueryTitle(String title, String artist) {
    var cleaned = title
        .replaceAll(
          RegExp(
            r'\((?:official|oficial|lyric|lyrics|letra|letras|audio|video|videoclip|hd|hq|4k|visualizer|remaster|prod|feat|ft)[^)]*\)',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\[(?:official|oficial|lyric|lyrics|letra|letras|audio|video|videoclip|hd|hq|4k|visualizer|remaster|prod|feat|ft)[^\]]*\]',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'\b(?:feat|ft|featuring)\.?\s+.*$', caseSensitive: false),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Si el título de YouTube venía como "Artista - Canción", quitar el prefijo del artista.
    final dashIndex = cleaned.indexOf(' - ');
    if (dashIndex > 0 && dashIndex + 3 < cleaned.length) {
      final left = _normalizeText(cleaned.substring(0, dashIndex));
      final normArt = _normalizeText(artist);
      if (left.isNotEmpty &&
          normArt.isNotEmpty &&
          (left == normArt || left.contains(normArt) || normArt.contains(left))) {
        cleaned = cleaned.substring(dashIndex + 3).trim();
      }
    }
    return cleaned.isEmpty ? title.trim() : cleaned;
  }

  String _cleanSearchQueryArtist(String artist) {
    final cleaned = artist
        .replaceAll(RegExp(r'\s*-\s*topic\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bvevo\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bofficial\b', caseSensitive: false), '')
        .split(RegExp(r'[,&;/]|\b(?:feat|ft|featuring)\b', caseSensitive: false))
        .first
        .trim();
    return cleaned.isEmpty ? artist.trim() : cleaned;
  }

  List<String> _splitArtists(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'\s*-\s*topic\b'), ' ')
        .replaceAll(RegExp(r'\bvevo\b'), ' ')
        .replaceAll(RegExp(r'\b(feat|ft|featuring|with|and|x)\b'), '|')
        .replaceAll(RegExp(r'[,&;/]'), '|')
        .split('|')
        .map(_normalizeText)
        .where((s) => s.isNotEmpty && s != 'topic')
        .toList();
  }

  String _normalizeText(String value) {
    return value
        .toLowerCase()
        .replaceAll(
          RegExp(
            r'\((?:official|oficial|lyric|lyrics|letra|letras|audio|video|videoclip|hd|hq|4k|visualizer|remaster|prod|feat|ft)[^)]*\)',
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\[(?:official|oficial|lyric|lyrics|letra|letras|audio|video|videoclip|hd|hq|4k|visualizer|remaster|prod|feat|ft)[^\]]*\]',
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\b(?:feat|ft|featuring)\.?\s+.*$'), ' ')
        .replaceAll(RegExp(r'[áàäâ]'), 'a')
        .replaceAll(RegExp(r'[éèëê]'), 'e')
        .replaceAll(RegExp(r'[íìïî]'), 'i')
        .replaceAll(RegExp(r'[óòöô]'), 'o')
        .replaceAll(RegExp(r'[úùüû]'), 'u')
        .replaceAll('ñ', 'n')
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _decodeHtmlEntities(String input) {
    return input
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#039;', "'")
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
  }

  Future<Map<String, dynamic>?> _getJson(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != 200) {
        _lastNetNote = switch (response.statusCode) {
          401 || 403 => 'pidió verificación (ya no deja entrar apps externas)',
          429 => 'recibió demasiadas peticiones, hay que esperar',
          404 => 'no la encontró',
          >= 500 => 'está caído (error ${response.statusCode})',
          _ => 'contestó ${response.statusCode}',
        };
        unawaited(response.drain<void>().catchError((Object _) {}));
        return null;
      }
      final body =
          await response.transform(utf8.decoder).join().timeout(timeout);
      final trimmed = body.trimLeft();
      if (trimmed.startsWith('<') || !trimmed.startsWith('{')) return null;
      final decoded = jsonDecode(trimmed);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on SocketException {
      _lastNetNote = 'no se pudo conectar (¿sin internet?)';
      return null;
    } on TimeoutException {
      _lastNetNote = 'tardó demasiado en contestar';
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

class _QobuzTrackMatch {
  const _QobuzTrackMatch({
    required this.id,
    required this.bitDepth,
    required this.sampleRate,
    this.isrc,
  });

  final String id;
  final String? isrc;
  final int bitDepth;
  final int sampleRate;
}

abstract final class _JioDesDecryptor {
  static const List<int> _desKey = <int>[
    36443656, 338827529, 170141697, 338826299, 170272797, 875566612, 170276616, 941097494,
    153487137, 941103620, 154281006, 940128288, 221380890, 688468270, 621941049, 688727305,
    622007300, 151861785, 890309646, 184882698, 874054925, 50799890, 874062625, 117842443,
    805908001, 119942188, 839720978, 102894652, 302780946, 103954180, 302782501, 338829583,
  ];

  static const List<int> _s1 = <int>[
    0x1010400, 0, 0x10000, 0x1010404, 0x1010004, 0x10404, 0x4, 0x10000, 0x400, 0x1010400,
    0x1010404, 0x400, 0x1000404, 0x1010004, 0x1000000, 0x4, 0x404, 0x1000400, 0x1000400, 0x10400,
    0x10400, 0x1010000, 0x1010000, 0x1000404, 0x10004, 0x1000004, 0x1000004, 0x10004, 0, 0x404,
    0x10404, 0x1000000, 0x10000, 0x1010404, 0x4, 0x1010000, 0x1010400, 0x1000000, 0x1000000, 0x400,
    0x1010004, 0x10000, 0x10400, 0x1000004, 0x400, 0x4, 0x1000404, 0x10404, 0x1010404, 0x10004,
    0x1010000, 0x1000404, 0x1000004, 0x404, 0x10404, 0x1010400, 0x404, 0x1000400, 0x1000400, 0,
    0x10004, 0x10400, 0, 0x1010004,
  ];
  static const List<int> _s2 = <int>[
    -0x7FEF7FE0, -0x7FFF8000, 0x8000, 0x108020, 0x100000, 0x20, -0x7FEFFFE0, -0x7FFF7FE0,
    -0x7FFFFFE0, -0x7FEF7FE0, -0x7FEF8000, -0x80000000, -0x7FFF8000, 0x100000, 0x20, -0x7FEFFFE0,
    0x108000, 0x100020, -0x7FFF7FE0, 0, -0x80000000, 0x8000, 0x108020, -0x7FF00000,
    0x100020, -0x7FFFFFE0, 0, 0x108000, 0x8020, -0x7FEF8000, -0x7FF00000, 0x8020,
    0, 0x108020, -0x7FEFFFE0, 0x100000, -0x7FFF7FE0, -0x7FF00000, -0x7FEF8000, 0x8000,
    -0x7FF00000, -0x7FFF8000, 0x20, -0x7FEF7FE0, 0x108020, 0x20, 0x8000, -0x80000000,
    0x8020, -0x7FEF8000, 0x100000, -0x7FFFFFE0, 0x100020, -0x7FFF7FE0, -0x7FFFFFE0, 0x100020,
    0x108000, 0, -0x7FFF8000, 0x8020, -0x80000000, -0x7FEFFFE0, -0x7FEF7FE0, 0x108000,
  ];
  static const List<int> _s3 = <int>[
    0x208, 0x8020200, 0, 0x8020008, 0x8000200, 0, 0x20208, 0x8000200, 0x20008, 0x8000008,
    0x8000008, 0x20000, 0x8020208, 0x20008, 0x8020000, 0x208, 0x8000000, 0x8, 0x8020200, 0x200,
    0x20200, 0x8020000, 0x8020008, 0x20208, 0x8000208, 0x20200, 0x20000, 0x8000208, 0x8, 0x8020208,
    0x200, 0x8000000, 0x8020200, 0x8000000, 0x20008, 0x208, 0x20000, 0x8020200, 0x8000200, 0,
    0x200, 0x20008, 0x8020208, 0x8000200, 0x8000008, 0x200, 0, 0x8020008, 0x8000208, 0x20000,
    0x8000000, 0x8020208, 0x8, 0x20208, 0x20200, 0x8000008, 0x8020000, 0x8000208, 0x208, 0x8020000,
    0x20208, 0x8, 0x8020008, 0x20200,
  ];
  static const List<int> _s4 = <int>[
    0x802001, 0x2081, 0x2081, 0x80, 0x802080, 0x800081, 0x800001, 0x2001, 0, 0x802000, 0x802000,
    0x802081, 0x81, 0, 0x800080, 0x800001, 0x1, 0x2000, 0x800000, 0x802001, 0x80, 0x800000,
    0x2001, 0x2080, 0x800081, 0x1, 0x2080, 0x800080, 0x2000, 0x802080, 0x802081, 0x81, 0x800080,
    0x800001, 0x802000, 0x802081, 0x81, 0, 0, 0x802000, 0x2080, 0x800080, 0x800081, 0x1,
    0x802001, 0x2081, 0x2081, 0x80, 0x802081, 0x81, 0x1, 0x2000, 0x800001, 0x2001, 0x802080,
    0x800081, 0x2001, 0x2080, 0x800000, 0x802001, 0x80, 0x800000, 0x2000, 0x802080,
  ];
  static const List<int> _s5 = <int>[
    0x100, 0x2080100, 0x2080000, 0x42000100, 0x80000, 0x100, 0x40000000, 0x2080000, 0x40080100, 0x80000,
    0x2000100, 0x40080100, 0x42000100, 0x42080000, 0x80100, 0x40000000, 0x2000000, 0x40080000, 0x40080000, 0,
    0x40000100, 0x42080100, 0x42080100, 0x2000100, 0x42080000, 0x40000100, 0, 0x42000000, 0x2080100, 0x2000000,
    0x42000000, 0x80100, 0x80000, 0x42000100, 0x100, 0x2000000, 0x40000000, 0x2080000, 0x42000100, 0x40080100,
    0x2000100, 0x40000000, 0x42080000, 0x2080100, 0x40080100, 0x100, 0x2000000, 0x42080000, 0x42080100, 0x80100,
    0x42000000, 0x42080100, 0x2080000, 0, 0x40080000, 0x42000000, 0x80100, 0x2000100, 0x40000100, 0x80000,
    0, 0x40080000, 0x2080100, 0x40000100,
  ];
  static const List<int> _s6 = <int>[
    0x20000010, 0x20400000, 0x4000, 0x20404010, 0x20400000, 0x10, 0x20404010, 0x400000, 0x20004000, 0x404010,
    0x400000, 0x20000010, 0x400010, 0x20004000, 0x20000000, 0x4010, 0, 0x400010, 0x20004010, 0x4000,
    0x404000, 0x20004010, 0x10, 0x20400010, 0x20400010, 0, 0x404010, 0x20404000, 0x4010, 0x404000,
    0x20404000, 0x20000000, 0x20004000, 0x10, 0x20400010, 0x404000, 0x20404010, 0x400000, 0x4010, 0x20000010,
    0x400000, 0x20004000, 0x20000000, 0x4010, 0x20000010, 0x20404010, 0x404000, 0x20400000, 0x404010, 0x20404000,
    0, 0x20400010, 0x10, 0x4000, 0x20400000, 0x404010, 0x4000, 0x400010, 0x20004010, 0,
    0x20404000, 0x20000000, 0x400010, 0x20004010,
  ];
  static const List<int> _s7 = <int>[
    0x200000, 0x4200002, 0x4000802, 0, 0x800, 0x4000802, 0x200802, 0x4200800, 0x4200802, 0x200000,
    0, 0x4000002, 0x2, 0x4000000, 0x4200002, 0x802, 0x4000800, 0x200802, 0x200002, 0x4000800,
    0x4000002, 0x4200000, 0x4200800, 0x200002, 0x4200000, 0x800, 0x802, 0x4200802, 0x200800, 0x2,
    0x4000000, 0x200800, 0x4000000, 0x200800, 0x200000, 0x4000802, 0x4000802, 0x4200002, 0x4200002, 0x2,
    0x200002, 0x4000000, 0x4000800, 0x200000, 0x4200800, 0x802, 0x200802, 0x4200800, 0x802, 0x4000002,
    0x4200802, 0x4200000, 0x200800, 0, 0x2, 0x4200802, 0, 0x200802, 0x4200000, 0x800,
    0x4000002, 0x4000800, 0x800, 0x200002,
  ];
  static const List<int> _s8 = <int>[
    0x10001040, 0x1000, 0x40000, 0x10041040, 0x10000000, 0x10001040, 0x40, 0x10000000, 0x40040, 0x10040000,
    0x10041040, 0x41000, 0x10041000, 0x41040, 0x1000, 0x40, 0x10040000, 0x10000040, 0x10001000, 0x1040,
    0x41000, 0x40040, 0x10040040, 0x10041000, 0x1040, 0, 0, 0x10040040, 0x10000040, 0x10001000,
    0x41040, 0x40000, 0x41040, 0x40000, 0x10041000, 0x1000, 0x40, 0x10040040, 0x1000, 0x41040,
    0x10001000, 0x40, 0x10000040, 0x10040000, 0x10040040, 0x10000000, 0x40000, 0x10001040, 0, 0x10041040,
    0x40040, 0x10000040, 0x10040000, 0x10001000, 0x10001040, 0, 0x10041040, 0x41000, 0x41000, 0x1040,
    0x1040, 0x40040, 0x10000000, 0x10041000,
  ];

  static int _u32(int v) => v.toUnsigned(32);
  static int _s32(int v) => v.toSigned(32);
  static int _shr(int v, int n) => _u32(v) >> n;

  static String decryptMediaUrl(String encryptedBase64) {
    try {
      final clean = encryptedBase64.replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
      final bytes = base64.decode(clean);
      if (bytes.length < 8) return '';

      final words = List<int>.filled((bytes.length + 3) ~/ 4, 0);
      for (var i = 0; i < bytes.length; i++) {
        words[i >> 2] = _s32(words[i >> 2] | ((bytes[i] & 0xff) << (24 - 8 * (i % 4))));
      }

      var b = 0;
      var c = bytes.length;
      while (c >= 8) {
        var d = words[b];
        var e = words[b + 1];

        var f = ((_shr(d, 4) ^ e) & 0x0f0f0f0f);
        e ^= f;
        d ^= _s32(f << 4);
        f = ((_shr(d, 16) ^ e) & 0x0000ffff);
        e ^= f;
        d ^= _s32(f << 16);
        f = ((_shr(e, 2) ^ d) & 0x33333333);
        d ^= f;
        e ^= _s32(f << 2);
        f = ((_shr(e, 8) ^ d) & 0x00ff00ff);
        d ^= f;
        e ^= _s32(f << 8);
        f = ((_shr(d, 1) ^ e) & 0x55555555);
        e ^= f;
        d ^= _s32(f << 1);

        d = _s32((d << 1) | _shr(d, 31));
        e = _s32((e << 1) | _shr(e, 31));

        for (var g = 0; g < 32; g += 4) {
          final k0 = _desKey[30 - g];
          final k1 = _desKey[31 - g];
          var h = e ^ k0;
          var m = ((_shr(e, 4) | _s32(e << 28)) ^ k1);
          f = d;
          d = e;
          e = _s32(
            f ^
                (_s2[_shr(h, 24) & 0x3f] |
                    _s4[_shr(h, 16) & 0x3f] |
                    _s6[_shr(h, 8) & 0x3f] |
                    _s8[h & 0x3f] |
                    _s1[_shr(m, 24) & 0x3f] |
                    _s3[_shr(m, 16) & 0x3f] |
                    _s5[_shr(m, 8) & 0x3f] |
                    _s7[m & 0x3f]),
          );

          final k2 = _desKey[28 - g];
          final k3 = _desKey[29 - g];
          h = e ^ k2;
          m = ((_shr(e, 4) | _s32(e << 28)) ^ k3);
          f = d;
          d = e;
          e = _s32(
            f ^
                (_s2[_shr(h, 24) & 0x3f] |
                    _s4[_shr(h, 16) & 0x3f] |
                    _s6[_shr(h, 8) & 0x3f] |
                    _s8[h & 0x3f] |
                    _s1[_shr(m, 24) & 0x3f] |
                    _s3[_shr(m, 16) & 0x3f] |
                    _s5[_shr(m, 8) & 0x3f] |
                    _s7[m & 0x3f]),
          );
        }

        d = _s32(_shr(d, 1) | (d << 31));
        e = _s32(_shr(e, 1) | (e << 31));

        f = ((_shr(d, 1) ^ e) & 0x55555555);
        e ^= f;
        d ^= _s32(f << 1);
        f = ((_shr(e, 8) ^ d) & 0x00ff00ff);
        d ^= f;
        e ^= _s32(f << 8);
        f = ((_shr(e, 2) ^ d) & 0x33333333);
        d ^= f;
        e ^= _s32(f << 2);
        f = ((_shr(d, 16) ^ e) & 0x0000ffff);
        e ^= f;
        d ^= _s32(f << 16);
        f = ((_shr(d, 4) ^ e) & 0x0f0f0f0f);
        e ^= f;
        d ^= _s32(f << 4);

        words[b] = e;
        words[b + 1] = d;
        b += 2;
        c -= 8;
      }

      final out = Uint8List(bytes.length);
      for (var i = 0; i < bytes.length; i++) {
        out[i] = _shr(words[i >> 2], 24 - 8 * (i % 4)) & 0xff;
      }

      var end = out.length;
      if (end > 0) {
        final pad = out[end - 1];
        if (pad >= 1 && pad <= 8 && pad <= end) {
          var validPad = true;
          for (var i = end - pad; i < end; i++) {
            if (out[i] != pad) {
              validPad = false;
              break;
            }
          }
          if (validPad) end -= pad;
        }
      }
      while (end > 0 && out[end - 1] < 32) {
        end--;
      }
      return utf8.decode(out.sublist(0, end), allowMalformed: true).trim();
    } catch (_) {
      return '';
    }
  }
}
