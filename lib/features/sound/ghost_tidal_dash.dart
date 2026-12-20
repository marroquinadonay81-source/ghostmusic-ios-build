// Tidal por pedazos (DASH) armado en el teléfono.
//
// El servidor ghostmusic-tidal (Cloudflare) sabe pedirle a Tidal la lista de
// pedazos de una canción (/trackManifests), pero el CDN de Tidal le contesta
// 403 cuando el servidor intenta bajarlos. Aquí la app pide esa lista al
// servidor (con la misma dirección y llave que ya tiene guardada), baja los
// pedazos ella misma y los une en un .flac normal en la carpeta temporal.
// El proxy local (127.0.0.1) sirve ese archivo al reproductor, con soporte de
// partes (Range) para poder adelantar.
//
// El armado es el mismo que hacía el servidor: la cabecera FLAC sale de la
// caja `dfLa` del pedazo inicial y de cada pedazo se copia solo el audio
// (cajas `mdat`).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Qué canción armar: el servidor (con su llave en la ruta), el id de Tidal
/// y si se pide Hi-Res.
@immutable
class GhostTidalDashJob {
  const GhostTidalDashJob({
    required this.base,
    required this.trackId,
    required this.hiRes,
  });

  /// Dirección del servidor tal como está en Fuentes de audio (sin `/` al
  /// final). Si la llave va en la ruta, viaja aquí.
  final String base;
  final String trackId;
  final bool hiRes;

  static const String scheme = 'ghosttidal';

  /// Dirección interna que entiende el proxy local.
  Uri toUri() => Uri(
    scheme: scheme,
    host: 'dash',
    path: '/',
    queryParameters: {'base': base, 'id': trackId, 'hires': hiRes ? '1' : '0'},
  );

  static GhostTidalDashJob? fromUri(Uri uri) {
    if (uri.scheme != scheme) return null;
    final base = uri.queryParameters['base']?.trim() ?? '';
    final id = uri.queryParameters['id']?.trim() ?? '';
    if (base.isEmpty || !RegExp(r'^\d+$').hasMatch(id)) return null;
    return GhostTidalDashJob(
      base: base,
      trackId: id,
      hiRes: uri.queryParameters['hires'] == '1',
    );
  }

  String get fileKey => '${trackId}_${hiRes ? 'hr' : 'cd'}';

  @override
  bool operator ==(Object other) =>
      other is GhostTidalDashJob &&
      other.base == base &&
      other.trackId == trackId &&
      other.hiRes == hiRes;

  @override
  int get hashCode => Object.hash(base, trackId, hiRes);
}

/// La lista de pedazos sacada del manifiesto DASH.
@visibleForTesting
class GhostDashPlan {
  const GhostDashPlan({
    required this.init,
    required this.segments,
    required this.codecs,
    required this.timescale,
    required this.duration,
  });

  final String init;
  final List<String> segments;
  final String codecs;
  final int timescale;

  /// Duración total en unidades de [timescale].
  final int duration;
}

class GhostTidalDash {
  GhostTidalDash._();

  static final GhostTidalDash instance = GhostTidalDash._();

  static const String _userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 '
      'Safari/604.1';

  /// Pedazos que se bajan a la vez.
  static const int _parallel = 6;

  /// Canciones armadas que se guardan (las más viejas se borran).
  static const int _keepFiles = 6;

  /// Canciones que se arman a la vez (la que suena y la siguiente).
  static const int _maxJobs = 2;

  final Map<GhostTidalDashJob, Future<File?>> _jobs = {};
  final Map<GhostTidalDashJob, String> _lastError = {};
  final Map<GhostTidalDashJob, DateTime> _failedAt = {};

  /// Por qué falló la última vez (para el reporte de fuentes).
  String? lastErrorFor(GhostTidalDashJob job) => _lastError[job];

  /// Falló hace menos de 10 minutos: no vale la pena intentar de nuevo ya.
  bool recentlyFailed(GhostTidalDashJob job) {
    final at = _failedAt[job];
    return at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 10);
  }

  /// Empieza a armar la canción si todavía no está (sin esperar).
  void prepare(GhostTidalDashJob job) {
    if (_jobs.containsKey(job)) return;
    if (_jobs.length >= _maxJobs) return;
    unawaited(fileFor(job));
  }

  /// El .flac armado de [job]; lo baja y lo une si hace falta. `null` si no
  /// se pudo (CDN 403, canción cifrada, sin internet...).
  Future<File?> fileFor(GhostTidalDashJob job) {
    final running = _jobs[job];
    if (running != null) return running;
    final future = _build(job).catchError((Object e) {
      _lastError[job] = 'no se pudo armar ($e)';
      return null;
    }).then((file) {
      if (file == null) {
        _failedAt[job] = DateTime.now();
      } else {
        _failedAt.remove(job);
      }
      return file;
    }).whenComplete(() {
      // Ojo: no usar `=> _jobs.remove(job)`. remove() devuelve este mismo
      // Future y whenComplete lo esperaría: se quedaría esperándose a sí
      // mismo para siempre (la canción no arrancaba nunca).
      _jobs.remove(job);
    });
    _jobs[job] = future;
    return future;
  }

  Future<Directory> _dir() async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}${Platform.pathSeparator}ghost_tidal');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File?> _build(GhostTidalDashJob job) async {
    final dir = await _dir();
    final sep = Platform.pathSeparator;
    final done = File('${dir.path}$sep${job.fileKey}.flac');
    if (await done.exists() && await done.length() > 1024) {
      // Se vuelve a usar: queda como la más nueva.
      try {
        await done.setLastModified(DateTime.now());
      } catch (_) {}
      return done;
    }
    final part = File('${dir.path}$sep${job.fileKey}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 20);
    IOSink? sink;
    try {
      final plan = await _fetchPlan(client, job);
      if (plan == null) return null;

      final initBytes = await _download(
        client,
        plan.init.replaceAll(RegExp(r'\$Number(%0\d+d)?\$'), '0'),
      );
      final sampleRateGuess = _streamInfoSampleRate(initBytes);
      final totalSamples = plan.timescale > 0 && sampleRateGuess > 0
          ? (plan.duration * sampleRateGuess / plan.timescale).round()
          : 0;
      Uint8List? header = flacHeaderFromInit(initBytes, totalSamples);

      sink = part.openWrite();
      // Los pedazos se bajan de a varios, pero se escriben en orden.
      final pending = <int, Future<Uint8List>>{};
      var next = 0;
      void fill() {
        while (pending.length < _parallel && next < plan.segments.length) {
          final index = next++;
          pending[index] = _download(client, plan.segments[index]);
          // Evita "error sin atender" si falla antes de que se espere.
          pending[index]!.ignore();
        }
      }

      fill();
      for (var i = 0; i < plan.segments.length; i++) {
        final bytes = await pending.remove(i)!;
        fill();
        final payloads = mdatPayloads(bytes);
        if (header == null) {
          // El pedazo inicial no trajo dfLa: se arma la cabecera con el
          // primer cuadro FLAC (igual que el servidor).
          if (payloads.isEmpty) throw const _DashError('sin audio en el pedazo 1');
          header = flacHeaderFromFirstFrame(
            payloads.first,
            sampleRate: sampleRateGuess > 0 ? sampleRateGuess : 44100,
            bitDepth: job.hiRes ? 24 : 16,
            totalSamples: totalSamples,
          );
        }
        if (i == 0) sink.add(header);
        for (final p in payloads) {
          sink.add(p);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (await done.exists()) await done.delete();
      await part.rename(done.path);
      _lastError.remove(job);
      unawaited(_trimCache(dir));
      return done;
    } on _DashError catch (e) {
      _lastError[job] = e.message;
      return null;
    } on SocketException {
      _lastError[job] = 'no se pudo conectar (¿sin internet?)';
      return null;
    } on TimeoutException {
      _lastError[job] = 'los pedazos tardaron demasiado';
      return null;
    } catch (e) {
      _lastError[job] = 'no se pudo armar ($e)';
      return null;
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      client.close(force: true);
    }
  }

  /// Pide `/trackManifests` al servidor y saca la lista de pedazos.
  Future<GhostDashPlan?> _fetchPlan(
    HttpClient client,
    GhostTidalDashJob job,
  ) async {
    final formats = job.hiRes ? 'formats=FLAC_HIRES&formats=FLAC' : 'formats=FLAC';
    final uri = Uri.parse(
      '${job.base}/trackManifests?id=${Uri.encodeQueryComponent(job.trackId)}'
      '&$formats&adaptive=false&manifestType=MPEG_DASH&uriScheme=HTTPS'
      '&usage=PLAYBACK',
    );
    final body = await _downloadText(client, uri, accept: 'application/json');
    final json = jsonDecode(body);
    final attributes = _findAttributes(json);
    if (attributes == null) {
      throw const _DashError('el servidor no mandó la lista de pedazos');
    }
    final drm = attributes['drmData'];
    if (drm is Map && drm.isNotEmpty) {
      throw const _DashError('Tidal la manda cifrada (DRM)');
    }
    final rawUri = '${attributes['uri'] ?? ''}'.trim();
    if (rawUri.isEmpty) {
      throw const _DashError('la lista de pedazos vino vacía');
    }
    final String mpd;
    Uri? mpdBase;
    if (rawUri.startsWith('data:')) {
      final data = UriData.parse(rawUri);
      mpd = utf8.decode(data.contentAsBytes(), allowMalformed: true);
    } else {
      mpdBase = Uri.tryParse(rawUri);
      if (mpdBase == null || !mpdBase.hasScheme) {
        throw const _DashError('la lista de pedazos no tiene dirección');
      }
      mpd = await _downloadText(client, mpdBase);
    }
    final plan = parseDashManifest(mpd, base: mpdBase);
    if (plan == null) throw const _DashError('no se entendió la lista de pedazos');
    if (!plan.codecs.toLowerCase().contains('flac')) {
      throw _DashError('no es FLAC (${plan.codecs})');
    }
    return plan;
  }

  /// `attributes` de la respuesta (el servidor la envuelve en `{version, data}`).
  static Map? _findAttributes(Object? json) {
    Object? node = json;
    for (var depth = 0; depth < 4 && node is Map; depth++) {
      final attrs = node['attributes'];
      if (attrs is Map) return attrs;
      node = node['data'];
    }
    return null;
  }

  Future<Uint8List> _download(HttpClient client, String url) async {
    final uri = Uri.parse(url);
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
        req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        final res = await req.close().timeout(const Duration(seconds: 15));
        if (res.statusCode == 403 || res.statusCode == 401) {
          unawaited(res.drain<void>().catchError((Object _) {}));
          throw _DashError(
            'el CDN de Tidal también le dice ${res.statusCode} al teléfono',
          );
        }
        if (res.statusCode != 200) {
          unawaited(res.drain<void>().catchError((Object _) {}));
          lastError = _DashError('un pedazo contestó ${res.statusCode}');
          continue;
        }
        final builder = BytesBuilder(copy: false);
        await res
            .forEach(builder.add)
            .timeout(const Duration(seconds: 30));
        return builder.takeBytes();
      } on _DashError catch (e) {
        if (e.message.contains('CDN')) rethrow;
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError is _DashError) throw lastError;
    if (lastError is SocketException) throw lastError;
    if (lastError is TimeoutException) throw lastError;
    throw _DashError('no se pudo bajar un pedazo ($lastError)');
  }

  Future<String> _downloadText(
    HttpClient client,
    Uri uri, {
    String accept = '*/*',
  }) async {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
    req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
    req.headers.set(HttpHeaders.acceptHeader, accept);
    final res = await req.close().timeout(const Duration(seconds: 12));
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw _DashError(switch (res.statusCode) {
        401 => 'el servidor no aceptó la llave',
        503 => 'el servidor no tiene la cuenta de Tidal conectada',
        _ => 'la lista de pedazos contestó ${res.statusCode}',
      });
    }
    return body;
  }

  Future<void> _trimCache(Directory dir) async {
    try {
      final files = <File>[];
      await for (final e in dir.list()) {
        if (e is File && e.path.endsWith('.flac')) files.add(e);
      }
      if (files.length <= _keepFiles) return;
      final dated = <(File, DateTime)>[
        for (final f in files) (f, await f.lastModified()),
      ]..sort((a, b) => b.$2.compareTo(a.$2));
      for (final (file, _) in dated.skip(_keepFiles)) {
        final busy = _jobs.keys.any((j) => file.path.contains(j.fileKey));
        if (!busy) await file.delete();
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Manifiesto DASH y cajas MP4 (mismo armado que el servidor).
  // ---------------------------------------------------------------------------

  static String _unescapeXml(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  static String? _attr(String tag, String name) =>
      RegExp('\\b$name="([^"]*)"').firstMatch(tag)?.group(1);

  /// Saca de un MPD de Tidal el pedazo inicial y la lista numerada de
  /// pedazos. Si hay varias versiones (Representation), usa la FLAC de mayor
  /// calidad.
  @visibleForTesting
  static GhostDashPlan? parseDashManifest(String mpd, {Uri? base}) {
    // Elegir la Representation FLAC con más bandwidth.
    String scope = mpd;
    var codecs = '';
    var best = -1;
    for (final m in RegExp(
      r'<Representation\b[^>]*?(?:/>|>[\s\S]*?</Representation>)',
    ).allMatches(mpd)) {
      final block = m.group(0)!;
      final open = RegExp(r'<Representation\b[^>]*>').firstMatch(block)!.group(0)!;
      final c = _attr(open, 'codecs') ?? '';
      final bw = int.tryParse(_attr(open, 'bandwidth') ?? '') ?? 0;
      final isFlac = c.toLowerCase().contains('flac');
      final rank = (isFlac ? 1 << 40 : 0) + bw;
      if (rank > best) {
        best = rank;
        codecs = c;
        if (block.contains('<SegmentTemplate')) scope = block;
      }
    }
    if (codecs.isEmpty) {
      codecs = _attr(
            RegExp(r'<AdaptationSet\b[^>]*>').firstMatch(mpd)?.group(0) ?? '',
            'codecs',
          ) ??
          '';
    }

    final templateMatch = RegExp(
      r'<SegmentTemplate\b[^>]*?(?:/>|>[\s\S]*?</SegmentTemplate>)',
    ).firstMatch(scope);
    if (templateMatch == null) return null;
    final templateBlock = templateMatch.group(0)!;
    final open = RegExp(r'<SegmentTemplate\b[^>]*>').firstMatch(templateBlock)!.group(0)!;
    final init = _attr(open, 'initialization');
    final media = _attr(open, 'media');
    if (init == null || media == null) return null;
    final startNumber = int.tryParse(_attr(open, 'startNumber') ?? '1') ?? 1;
    final timescale = int.tryParse(_attr(open, 'timescale') ?? '0') ?? 0;

    var count = 0;
    var duration = 0;
    for (final s in RegExp(r'<S\b[^>]*/?>').allMatches(templateBlock)) {
      final tag = s.group(0)!;
      final r = int.tryParse(_attr(tag, 'r') ?? '0') ?? 0;
      final reps = 1 + (r > 0 ? r : 0);
      count += reps;
      duration += reps * (int.tryParse(_attr(tag, 'd') ?? '0') ?? 0);
    }
    if (count == 0) {
      // Sin SegmentTimeline: duración fija por pedazo.
      final segDur = int.tryParse(_attr(open, 'duration') ?? '') ?? 0;
      final total = _isoDurationSeconds(
        _attr(RegExp(r'<MPD\b[^>]*>').firstMatch(mpd)?.group(0) ?? '',
            'mediaPresentationDuration'),
      );
      if (segDur > 0 && timescale > 0 && total > 0) {
        count = (total * timescale / segDur).ceil();
        duration = (total * timescale).round();
      }
    }
    if (count == 0) return null;

    String resolve(String url) {
      final clean = _unescapeXml(url);
      if (base == null) return clean;
      return base.resolve(clean).toString();
    }

    final mediaUrl = resolve(media);
    final segments = <String>[
      for (var n = startNumber; n < startNumber + count; n++)
        mediaUrl.replaceAllMapped(
          RegExp(r'\$Number(%0(\d+)d)?\$'),
          (m) => m.group(2) != null
              ? '$n'.padLeft(int.parse(m.group(2)!), '0')
              : '$n',
        ),
    ];
    return GhostDashPlan(
      init: resolve(init),
      segments: segments,
      codecs: codecs,
      timescale: timescale,
      duration: duration,
    );
  }

  static double _isoDurationSeconds(String? iso) {
    if (iso == null) return 0;
    final m = RegExp(
      r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:([\d.]+)S)?)?$',
    ).firstMatch(iso.trim());
    if (m == null) return 0;
    double g(int i) => double.tryParse(m.group(i) ?? '') ?? 0;
    return g(1) * 86400 + g(2) * 3600 + g(3) * 60 + g(4);
  }

  static int _u32(Uint8List b, int o) =>
      (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  static String _fourcc(Uint8List b, int o) =>
      String.fromCharCodes(b.sublist(o, o + 4));

  /// Frecuencia de STREAMINFO dentro de `dfLa` (0 si no está).
  static int _streamInfoSampleRate(Uint8List init) {
    final header = flacHeaderFromInit(init, 0);
    if (header == null || header.length < 8 + 18) return 0;
    const i = 8;
    return (header[i + 10] << 12) | (header[i + 11] << 4) | (header[i + 12] >> 4);
  }

  /// `fLaC` + bloques de la caja `dfLa` del pedazo inicial. Si STREAMINFO no
  /// trae el total de muestras, se pone [totalSamples] (así se ve la
  /// duración y se puede adelantar). `null` si no hay `dfLa`.
  @visibleForTesting
  static Uint8List? flacHeaderFromInit(Uint8List t, int totalSamples) {
    for (var r = 4; r + 4 <= t.length; r++) {
      if (t[r] != 0x64 || _fourcc(t, r) != 'dfLa') continue;
      final size = _u32(t, r - 4);
      final end = r - 4 + size;
      if (size < 12 || end > t.length) return null;
      final blocks = t.sublist(r + 8, end);
      final a = Uint8List(4 + blocks.length)
        ..setAll(0, ascii.encode('fLaC'))
        ..setAll(4, blocks);
      const i = 8;
      if ((a[4] & 0x7f) == 0 && a.length >= i + 18) {
        final rate = (a[i + 10] << 12) | (a[i + 11] << 4) | (a[i + 12] >> 4);
        final current = (a[i + 13] & 0x0f) * 4294967296 + _u32(a, i + 14);
        if (current == 0 && totalSamples > 0 && rate > 0) {
          final c = totalSamples;
          a[i + 13] = (a[i + 13] & 0xf0) | ((c ~/ 4294967296) & 0x0f);
          a[i + 14] = (c >> 24) & 0xff;
          a[i + 15] = (c >> 16) & 0xff;
          a[i + 16] = (c >> 8) & 0xff;
          a[i + 17] = c & 0xff;
        }
      }
      return a;
    }
    return null;
  }

  /// El audio (contenido de cada caja `mdat`) de un pedazo.
  @visibleForTesting
  static List<Uint8List> mdatPayloads(Uint8List t) {
    final out = <Uint8List>[];
    var r = 0;
    while (r + 8 <= t.length) {
      var n = _u32(t, r);
      final type = _fourcc(t, r + 4);
      var headerLen = 8;
      if (n == 1) {
        if (r + 16 > t.length) break;
        n = _u32(t, r + 8) * 4294967296 + _u32(t, r + 12);
        headerLen = 16;
      } else if (n == 0) {
        n = t.length - r;
      }
      if (n < headerLen) break;
      if (type == 'mdat') {
        final end = r + n > t.length ? t.length : r + n;
        out.add(Uint8List.sublistView(t, r + headerLen, end));
      }
      r += n;
    }
    return out;
  }

  /// Cabecera FLAC mínima (STREAMINFO) armada con el primer cuadro, para
  /// cuando el pedazo inicial no trae `dfLa`.
  @visibleForTesting
  static Uint8List flacHeaderFromFirstFrame(
    Uint8List t, {
    required int sampleRate,
    required int bitDepth,
    required int totalSamples,
  }) {
    if (t.length < 6 || t[0] != 0xff || (t[1] & 0xfe) != 0xf8) {
      throw const _DashError('no se encontró el primer cuadro FLAC');
    }
    final variable = (t[1] & 1) == 1;
    final bsCode = t[2] >> 4;
    final chCode = t[3] >> 4;
    var utfLen = 1;
    final u = t[4];
    if (u >= 254) {
      utfLen = 7;
    } else if (u >= 252) {
      utfLen = 6;
    } else if (u >= 248) {
      utfLen = 5;
    } else if (u >= 240) {
      utfLen = 4;
    } else if (u >= 224) {
      utfLen = 3;
    } else if (u >= 192) {
      utfLen = 2;
    }
    final c = 4 + utfLen;
    var block = 4096;
    if (bsCode == 1) {
      block = 192;
    } else if (bsCode >= 2 && bsCode <= 5) {
      block = 576 << (bsCode - 2);
    } else if (bsCode == 6) {
      block = t[c] + 1;
    } else if (bsCode == 7) {
      block = ((t[c] << 8) | t[c + 1]) + 1;
    } else if (bsCode >= 8) {
      block = 256 << (bsCode - 8);
    }
    final channels = chCode < 8 ? chCode + 1 : 2;
    final minBlock = variable ? 16 : block;
    final maxBlock = variable ? 65535 : block;
    final d = Uint8List(34);
    d[0] = minBlock >> 8;
    d[1] = minBlock & 0xff;
    d[2] = maxBlock >> 8;
    d[3] = maxBlock & 0xff;
    final p = totalSamples < 0 ? 0 : totalSamples;
    final e = sampleRate;
    final r = bitDepth;
    d[10] = (e >> 12) & 0xff;
    d[11] = (e >> 4) & 0xff;
    d[12] = ((e & 0x0f) << 4) | (((channels - 1) & 7) << 1) | (((r - 1) >> 4) & 1);
    d[13] = (((r - 1) & 0x0f) << 4) | ((p ~/ 4294967296) & 0x0f);
    d[14] = (p >> 24) & 0xff;
    d[15] = (p >> 16) & 0xff;
    d[16] = (p >> 8) & 0xff;
    d[17] = p & 0xff;
    final w = Uint8List(42)
      ..setAll(0, ascii.encode('fLaC'))
      ..[4] = 0x80
      ..[7] = 34
      ..setAll(8, d);
    return w;
  }
}

class _DashError implements Exception {
  const _DashError(this.message);
  final String message;
  @override
  String toString() => message;
}
