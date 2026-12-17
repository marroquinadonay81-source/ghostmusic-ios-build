import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/local_track.dart';
import '../music/domain/entities/lyrics.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_file_tags.dart';
import 'ghost_lock_artwork.dart';

/// Normaliza título/artista para reconocer la misma canción aunque venga
/// escrita un poco distinto (mayúsculas, "(Official Video)", "feat.", etc.).
String ghostSongKey(String? title, String? artist) {
  String norm(String? text) => (text ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .replaceAll(RegExp(r'\b(feat|ft)\..*$'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9áéíóúñü ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return '${norm(title)}|${norm(artist)}';
}

// ---------------------------------------------------------------------------
// Registro de diagnóstico (lo que pasa por debugPrint queda guardado para
// poder verlo desde el iPhone sin Xcode).
// ---------------------------------------------------------------------------

class GhostLog {
  GhostLog._();

  static final List<String> _lines = <String>[];
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);
  static File? _file;
  static Timer? _flush;
  static bool _installed = false;

  static List<String> get lines => List.unmodifiable(_lines);

  static void install() {
    if (_installed) return;
    _installed = true;
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) add(message);
      original(message, wrapWidth: wrapWidth);
    };
    unawaited(_open());
  }

  static Future<void> _open() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/ghost_log.txt');
      _file = file;
      if (await file.exists()) {
        final previous = (await file.readAsLines())
            .where((line) => !line.startsWith('— sesión'))
            .toList();
        final tail = previous.length > 150
            ? previous.sublist(previous.length - 150)
            : previous;
        _lines.insertAll(0, ['— sesión anterior —', ...tail, '— sesión actual —']);
        changes.value++;
      }
    } catch (_) {}
  }

  static void add(String message) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp = '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    for (final line in message.split('\n')) {
      if (line.trim().isEmpty) continue;
      _lines.add('$stamp $line');
    }
    if (_lines.length > 400) _lines.removeRange(0, _lines.length - 400);
    changes.value++;
    _flush ??= Timer(const Duration(seconds: 2), () {
      _flush = null;
      final file = _file;
      if (file == null) return;
      unawaited(
        file.writeAsString(_lines.join('\n')).then((_) {}, onError: (_) {}),
      );
    });
  }

  static void clear() {
    _lines.clear();
    changes.value++;
    final file = _file;
    if (file != null) unawaited(file.writeAsString('').then((_) {}, onError: (_) {}));
  }
}

// ---------------------------------------------------------------------------
// ¿Hay internet? (rápido, sin bloquear la app)
// ---------------------------------------------------------------------------

class GhostNet {
  GhostNet._();

  static bool? _last;
  static DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<bool>? _pending;

  static bool get lastKnownOnline => _last ?? true;

  static Future<bool> isOnline() {
    // Con proxy de empresa el DNS externo puede no responder aunque sí haya
    // internet (a través del proxy).
    if (GhostProxy.rule != 'DIRECT') return Future.value(true);
    if (_last != null &&
        DateTime.now().difference(_checkedAt) < const Duration(seconds: 20)) {
      return Future.value(_last);
    }
    return _pending ??= _check().whenComplete(() => _pending = null);
  }

  static Future<bool> _check() async {
    var online = false;
    try {
      final result = await InternetAddress.lookup(
        'music.youtube.com',
      ).timeout(const Duration(seconds: 2));
      online = result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      online = false;
    }
    _last = online;
    _checkedAt = DateTime.now();
    return online;
  }
}

// ---------------------------------------------------------------------------
// Letras guardadas en el teléfono
// ---------------------------------------------------------------------------

class GhostOfflineLyrics {
  GhostOfflineLyrics._();

  static Directory? _dir;

  static Future<Directory> _folder() async {
    final cached = _dir;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/ghost_lyrics');
    await dir.create(recursive: true);
    return _dir = dir;
  }

  static String _name(String title, String artist) =>
      sha1.convert(utf8.encode(ghostSongKey(title, artist))).toString();

  static Future<bool> has(String title, String artist) async {
    try {
      final dir = await _folder();
      return File('${dir.path}/${_name(title, artist)}.json').exists();
    } catch (_) {
      return false;
    }
  }

  static Future<LyricsDocument?> read(String title, String artist) async {
    try {
      final dir = await _folder();
      final file = File('${dir.path}/${_name(title, artist)}.json');
      if (!await file.exists()) return null;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return null;
      final lines = <LyricLine>[
        for (final item in (data['lines'] as List? ?? const []))
          if (item is List && item.length == 2)
            LyricLine(
              timestamp: Duration(milliseconds: (item[0] as num).toInt()),
              text: '${item[1]}',
            ),
      ];
      final ms = data['duration'];
      return LyricsDocument(
        provider: '${data['provider'] ?? 'offline'}',
        providerId: data['providerId'] as String?,
        trackName: '${data['trackName'] ?? title}',
        artistName: '${data['artistName'] ?? artist}',
        albumName: data['albumName'] as String?,
        duration: ms is num ? Duration(milliseconds: ms.toInt()) : null,
        instrumental: data['instrumental'] == true,
        plainLyrics: data['plainLyrics'] as String?,
        syncedLyrics: data['syncedLyrics'] as String?,
        lines: lines,
      );
    } catch (error) {
      debugPrint('[GhostOffline] no se pudo leer la letra guardada: $error');
      return null;
    }
  }

  static Future<void> write(
    String title,
    String artist,
    LyricsDocument doc,
  ) async {
    if (!doc.hasContent) return;
    try {
      final dir = await _folder();
      final file = File('${dir.path}/${_name(title, artist)}.json');
      await file.writeAsString(
        jsonEncode({
          'provider': doc.provider,
          'providerId': doc.providerId,
          'trackName': doc.trackName,
          'artistName': doc.artistName,
          'albumName': doc.albumName,
          'duration': doc.duration?.inMilliseconds,
          'instrumental': doc.instrumental,
          'plainLyrics': doc.plainLyrics,
          'syncedLyrics': doc.syncedLyrics,
          'lines': [
            for (final line in doc.lines)
              [line.timestamp.inMilliseconds, line.text],
          ],
        }),
      );
    } catch (error) {
      debugPrint('[GhostOffline] no se pudo guardar la letra: $error');
    }
  }
}

/// Busca la letra en internet y la guarda; sin conexión usa la guardada.
Future<LyricsDocument?> ghostFindLyricsWithOffline(
  LyricsLookup lookup,
  Future<LyricsDocument?> Function() online,
) async {
  final title = lookup.title;
  final artist = lookup.artist;
  if (!await GhostNet.isOnline()) {
    final cached = await GhostOfflineLyrics.read(title, artist);
    if (cached != null) return cached;
  }
  Object? failure;
  StackTrace? failureStack;
  LyricsDocument? found;
  try {
    found = await online().timeout(const Duration(seconds: 12));
  } catch (error, stack) {
    failure = error;
    failureStack = stack;
  }
  if (found != null && found.hasContent) {
    unawaited(GhostOfflineLyrics.write(title, artist, found));
    return found;
  }
  final cached = await GhostOfflineLyrics.read(title, artist);
  if (cached != null) return cached;
  if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  return found;
}

// ---------------------------------------------------------------------------
// Al descargar: deja guardadas la letra y la portada animada para usarlas
// sin internet.
// ---------------------------------------------------------------------------

class GhostOfflinePrefetcher extends ConsumerStatefulWidget {
  const GhostOfflinePrefetcher({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<GhostOfflinePrefetcher> createState() =>
      _GhostOfflinePrefetcherState();
}

class _GhostOfflinePrefetcherState
    extends ConsumerState<GhostOfflinePrefetcher> {
  static const _triedKey = 'ghost_offline_prefetch_v2';
  final List<LocalTrack> _pending = <LocalTrack>[];
  final Set<String> _queued = <String>{};
  Map<String, int>? _tried;
  bool _running = false;

  // Letras sin internet en todas las plataformas; la portada animada solo
  // aplica en iPhone (prefetch devuelve false en las demás).
  bool get _active => !kIsWeb;

  @override
  void initState() {
    super.initState();
    if (_active) {
      Future<void>.delayed(const Duration(seconds: 8), () {
        if (!mounted) return;
        final current = ref.read(libraryTracksProvider).asData?.value;
        if (current != null) _onLibrary(current);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Mantiene viva la sincronización con la cuenta de YouTube Music desde que
    // abre la app (playlists y "Me gusta" entre equipos).
    ref.listen(youtubeMusicPlaylistSyncControllerProvider, (_, _) {});
    if (_active) {
      ref.listen<AsyncValue<List<LocalTrack>>>(libraryTracksProvider, (
        previous,
        next,
      ) {
        final tracks = next.asData?.value;
        if (tracks != null) _onLibrary(tracks);
      });
    }
    return widget.child;
  }

  void _onLibrary(List<LocalTrack> tracks) {
    final keys = <String>{};
    for (final track in tracks) {
      if (track.isExternal) continue;
      final key = ghostSongKey(track.title, track.artist);
      keys.add(key);
      if (_queued.add(key)) _pending.add(track);
    }
    GhostLockArtwork.instance.setDownloadedKeys(keys);
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _tried ??= () {
        try {
          final raw = prefs.getString(_triedKey);
          if (raw == null) return <String, int>{};
          return Map<String, int>.from(jsonDecode(raw) as Map);
        } catch (_) {
          return <String, int>{};
        }
      }();
      final tried = _tried!;
      final week = const Duration(days: 7).inMilliseconds;
      while (_pending.isNotEmpty && mounted) {
        final track = _pending.removeAt(0);
        final key = ghostSongKey(track.title, track.artist);
        // Canciones bajadas antes: portada y letra adentro del archivo
        // (M4A / FLAC) con lo que ya está guardado en el teléfono.
        if (GhostFileTags.canTag(track.filePath)) {
          await GhostFileTags.tag(
            track,
            lyrics: await GhostOfflineLyrics.read(track.title, track.artist),
          );
        }
        final last = tried[key];
        final now = DateTime.now().millisecondsSinceEpoch;
        if (last != null && now - last < week) continue;
        if (!await GhostNet.isOnline()) {
          _pending.insert(0, track);
          break;
        }
        var lyricsOk = await GhostOfflineLyrics.has(track.title, track.artist);
        if (!lyricsOk) {
          try {
            final lookup = LyricsLookup(
              title: track.title,
              artist: track.artist,
              album: track.album,
              duration: track.duration,
              sourceId: track.sourceId ?? track.id,
            );
            final doc = await ref
                .read(lyricsServiceProvider)
                .findLyrics(lookup)
                .timeout(const Duration(seconds: 15));
            if (doc != null && doc.hasContent) {
              await GhostOfflineLyrics.write(track.title, track.artist, doc);
              lyricsOk = true;
            }
          } catch (_) {}
        }
        final artOk = await GhostLockArtwork.instance.prefetch(
          title: track.title,
          artist: track.artist,
          album: track.album ?? '',
          duration: track.duration ?? Duration.zero,
        );
        // Si faltó algo se vuelve a intentar en un día (no en una semana).
        tried[key] = (lyricsOk && artOk)
            ? now
            : now - week + const Duration(days: 1).inMilliseconds;
        await prefs.setString(_triedKey, jsonEncode(tried));
        debugPrint(
          '[GhostOffline] "${track.title}": letra ${lyricsOk ? 'sí' : 'no'}, '
          'portada animada ${artOk ? 'sí' : 'no'}',
        );
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    } catch (error) {
      debugPrint('[GhostOffline] $error');
    } finally {
      _running = false;
    }
  }
}

// ---------------------------------------------------------------------------
// Proxy del sistema (redes de empresa). Las apps de Apple/Chrome lo usan
// solas; el cliente HTTP de Dart no, por eso la app "no cargaba nada".
// ---------------------------------------------------------------------------

class GhostProxy {
  GhostProxy._();

  static const _channel = MethodChannel('ghost_music/lock_artwork');
  static const manualKey = 'ghost_proxy_manual_v1';
  static String _rule = 'DIRECT';
  static String description = 'Sin proxy (conexión directa)';
  static bool _installed = false;

  static String get rule => _rule;

  static void install() {
    if (_installed || kIsWeb) return;
    _installed = true;
    HttpOverrides.global = _GhostHttpOverrides(HttpOverrides.current);
    unawaited(refresh());
    // Si cambia de red (casa ↔ otra red), se vuelve a revisar sola.
    Timer.periodic(const Duration(minutes: 5), (_) => unawaited(refresh()));
  }

  static Future<void> refresh() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final manual = prefs.getString(manualKey)?.trim() ?? '';
      if (manual.toUpperCase() == 'DIRECT') {
        _rule = 'DIRECT';
        description = 'Proxy desactivado a mano (conexión directa)';
        return;
      }
      if (manual.isNotEmpty) {
        _set(manual, 'Manual: $manual');
        return;
      }
      final detected = await _detect();
      if (detected != null) {
        _set(detected.$1, detected.$2);
      } else if (await GhostTunnel.needsAlternateRoute()) {
        // La red no deja conectar directo a YouTube pero sí a otros
        // servidores de Google: todo pasa por la ruta alterna (también mpv).
        final port = await GhostTunnel.start();
        _rule = 'PROXY 127.0.0.1:$port';
        description = 'Ruta alterna activa (esta red bloquea la conexión directa)';
      } else {
        _rule = 'DIRECT';
        description = 'Sin proxy (conexión directa)';
      }
    } catch (error) {
      debugPrint('[GhostProxy] $error');
    }
    debugPrint('[GhostProxy] $description');
  }

  static void _set(String hostPort, String label) {
    final clean = hostPort.replaceFirst(RegExp(r'^[a-z]+://'), '').trim();
    _rule = clean.isEmpty ? 'DIRECT' : 'PROXY $clean; DIRECT';
    description = label;
  }

  static Future<(String, String)?> _detect() async {
    if (Platform.isIOS || Platform.isMacOS) return _detectApple();
    if (Platform.isAndroid) return _detectAndroid();
    if (Platform.isWindows) return _detectWindows();
    return null;
  }

  static Future<(String, String)?> _detectApple() async {
    final raw = await _channel.invokeMapMethod<String, Object?>('systemProxy');
    if (raw == null) return null;
    String? hp(String hostKey, String portKey) {
      final host = raw[hostKey]?.toString().trim() ?? '';
      if (host.isEmpty) return null;
      final port = raw[portKey]?.toString().trim() ?? '';
      return port.isEmpty ? '$host:80' : '$host:$port';
    }

    final https = hp('httpsHost', 'httpsPort');
    if (https != null) return (https, 'Proxy del Wi-Fi: $https');
    final http = hp('httpHost', 'httpPort');
    if (http != null) return (http, 'Proxy del Wi-Fi: $http');
    final pac = raw['pac']?.toString().trim() ?? '';
    if (pac.isNotEmpty) {
      final fromPac = await _fromPac(pac);
      if (fromPac != null) return (fromPac, 'Proxy automático (PAC): $fromPac');
    }
    if (raw['autoDiscovery'] == true) {
      final fromWpad = await _fromPac('http://wpad/wpad.dat');
      if (fromWpad != null) return (fromWpad, 'Proxy automático (WPAD): $fromWpad');
    }
    return null;
  }

  static Future<(String, String)?> _detectAndroid() async {
    final raw = await const MethodChannel(
      'ghost_music/net',
    ).invokeMapMethod<String, Object?>('systemProxy');
    if (raw == null) return null;
    final host = raw['httpsHost']?.toString().trim() ?? '';
    if (host.isNotEmpty) {
      final port = raw['httpsPort']?.toString().trim() ?? '80';
      return ('$host:$port', 'Proxy del Wi-Fi: $host:$port');
    }
    final pac = raw['pac']?.toString().trim() ?? '';
    if (pac.isNotEmpty) {
      final fromPac = await _fromPac(pac);
      if (fromPac != null) return (fromPac, 'Proxy automático (PAC): $fromPac');
    }
    return null;
  }

  static Future<(String, String)?> _detectWindows() async {
    final result = await Process.run('reg', [
      'query',
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
    ]);
    final text = '${result.stdout}';
    String? value(String name) {
      final match = RegExp(
        '^\\s*$name\\s+REG_\\w+\\s+(.*)\$',
        multiLine: true,
        caseSensitive: false,
      ).firstMatch(text);
      return match?.group(1)?.trim();
    }

    final enabled = value('ProxyEnable');
    final server = value('ProxyServer');
    if (enabled != null &&
        (enabled == '0x1' || enabled == '1') &&
        server != null &&
        server.isNotEmpty) {
      var chosen = server;
      if (server.contains('=')) {
        final parts = {
          for (final part in server.split(';'))
            if (part.contains('='))
              part.split('=').first.trim().toLowerCase():
                  part.split('=').last.trim(),
        };
        chosen = parts['https'] ?? parts['http'] ?? parts.values.first;
      }
      return (chosen, 'Proxy de Windows: $chosen');
    }
    final pac = value('AutoConfigURL');
    if (pac != null && pac.isNotEmpty) {
      final fromPac = await _fromPac(pac);
      if (fromPac != null) return (fromPac, 'Proxy automático (PAC): $fromPac');
    }
    return null;
  }

  /// Lee el archivo PAC y toma el primer "PROXY host:puerto".
  static Future<String?> _fromPac(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    if (uri.scheme == 'file') {
      try {
        return _pickPac(await File(uri.toFilePath()).readAsString());
      } catch (_) {
        return null;
      }
    }
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(seconds: 4);
    try {
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != 200) return null;
      return _pickPac(await response.transform(utf8.decoder).join());
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String? _pickPac(String body) {
    final match = RegExp(
      r'PROXY\s+([A-Za-z0-9.\-]+:\d+)',
    ).firstMatch(body);
    return match?.group(1);
  }

  /// mpv (PC) no usa el proxy de Windows por su cuenta: se le pasa aquí.
  static Future<void> applyToMpv(Object? platform) async {
    if (platform == null) return;
    try {
      final match = RegExp(r'^PROXY\s+([^;\s]+)').firstMatch(_rule);
      final value = match == null ? '' : 'http://${match.group(1)}';
      await ((platform as dynamic).setProperty('http-proxy', value) as Future);
    } catch (error) {
      debugPrint('[GhostProxy] mpv: $error');
    }
  }

  static bool _isLocal(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.') ||
        host.endsWith('.local');
  }

  /// Prueba de conexión para la pantalla de diagnóstico.
  static Future<List<String>> test() async {
    await refresh();
    final out = <String>['Proxy: $description'];
    const hosts = [
      'https://redirector.googlevideo.com/',
      'https://lh3.googleusercontent.com/',
      'https://music.youtube.com/',
      'https://youtubei.googleapis.com/',
      'https://www.youtube.com/',
      'https://i.ytimg.com/',
      'https://lrclib.net/',
      'https://itunes.apple.com/',
    ];
    for (final host in hosts) {
      for (final viaProxy in [true, false]) {
        if (!viaProxy && _rule == 'DIRECT') continue;
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 6);
        client.findProxy = (uri) => viaProxy ? _rule : 'DIRECT';
        final watch = Stopwatch()..start();
        try {
          final request = await client.getUrl(Uri.parse(host));
          final response = await request.close().timeout(
            const Duration(seconds: 8),
          );
          await response.drain<void>();
          out.add(
            '✓ ${Uri.parse(host).host}${viaProxy && _rule != 'DIRECT' ? ' (proxy)' : _rule != 'DIRECT' ? ' (directo)' : ''}'
            ' → ${response.statusCode} en ${watch.elapsedMilliseconds} ms',
          );
        } catch (error) {
          final text = '$error'.split('\n').first;
          out.add(
            '✗ ${Uri.parse(host).host}${viaProxy && _rule != 'DIRECT' ? ' (proxy)' : _rule != 'DIRECT' ? ' (directo)' : ''}'
            ' → ${text.length > 90 ? text.substring(0, 90) : text}',
          );
        } finally {
          client.close(force: true);
        }
      }
    }
    if (GhostTunnel.routes.isNotEmpty) {
      out.add('Rutas usadas:');
      GhostTunnel.routes.forEach((host, route) => out.add('  $host → $route'));
    }
    for (final line in out) {
      debugPrint('[GhostNetTest] $line');
    }
    return out;
  }
}

class _GhostHttpOverrides extends HttpOverrides {
  _GhostHttpOverrides(this._previous);

  final HttpOverrides? _previous;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = _previous != null
        ? _previous.createHttpClient(context)
        : super.createHttpClient(context);
    client.findProxy = (uri) {
      if (GhostProxy._isLocal(uri)) return 'DIRECT';
      return GhostProxy._rule;
    };
    return client;
  }
}

// ---------------------------------------------------------------------------
// Pantalla de diagnóstico (red de la empresa, descargas y registro)
// ---------------------------------------------------------------------------

Future<void> showGhostDiagnostics(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF0D0D0D),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => const _GhostDiagnosticsSheet(),
  );
}

class _GhostDiagnosticsSheet extends ConsumerStatefulWidget {
  const _GhostDiagnosticsSheet();

  @override
  ConsumerState<_GhostDiagnosticsSheet> createState() =>
      _GhostDiagnosticsSheetState();
}

class _GhostDiagnosticsSheetState
    extends ConsumerState<_GhostDiagnosticsSheet> {
  final TextEditingController _manual = TextEditingController();
  List<String> _result = const [];
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      _manual.text = prefs.getString(GhostProxy.manualKey) ?? '';
    });
  }

  @override
  void dispose() {
    _manual.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(GhostProxy.manualKey, _manual.text.trim());
    final lines = await GhostProxy.test();
    // Si se cerró la hoja mientras probaba, ya no se puede usar ref.
    if (!mounted) return;
    final library = ref.read(libraryTracksProvider).asData?.value ?? const [];
    var missing = 0;
    var total = 0;
    final examples = <String>[];
    for (final track in library) {
      if (track.isExternal) continue;
      total++;
      if (!File(track.filePath).existsSync()) {
        missing++;
        if (examples.length < 3) examples.add(track.filePath);
      }
    }
    lines.add('Descargas: $total · archivos que faltan: $missing');
    for (final path in examples) {
      lines.add('  falta: $path');
    }
    for (final line in lines.skip(lines.length - examples.length - 1)) {
      debugPrint('[GhostNetTest] $line');
    }
    if (!mounted) return;
    setState(() {
      _result = lines;
      _testing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(color: Color(0xFF9A9A9A), fontSize: 12);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          14,
          18,
          18 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Diagnóstico de Wi-Fi',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(GhostProxy.description, style: label),
              const SizedBox(height: 12),
              TextField(
                controller: _manual,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Proxy manual (vacío = automático)',
                  hintText: 'ej. 10.0.0.1:8080  ·  DIRECT para desactivar',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _testing ? null : _test,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check_rounded),
                      label: const Text('Guardar y probar'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Copiar registro',
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(
                          text: [..._result, '', ...GhostLog.lines].join('\n'),
                        ),
                      );
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(content: Text('Registro copiado')),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: 'Borrar registro',
                    onPressed: GhostLog.clear,
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              if (_result.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final line in _result)
                  Text(
                    line,
                    style: TextStyle(
                      color: line.startsWith('✗')
                          ? const Color(0xFFFF6B6B)
                          : line.startsWith('✓')
                          ? const Color(0xFF4DE3A1)
                          : Colors.white,
                      fontSize: 12,
                    ),
                  ),
              ],
              const SizedBox(height: 10),
              const Text('Registro', style: label),
              const SizedBox(height: 4),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF161616),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ValueListenableBuilder<int>(
                    valueListenable: GhostLog.changes,
                    builder: (context, _, _) {
                      final lines = GhostLog.lines.reversed.toList();
                      return ListView.builder(
                        padding: const EdgeInsets.all(10),
                        itemCount: lines.length,
                        itemBuilder: (context, index) => Text(
                          lines[index],
                          style: const TextStyle(
                            color: Color(0xFFCFCFCF),
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Ruta alterna: un pequeño túnel local (127.0.0.1) que conecta a YouTube por
// otro camino cuando la red no deja conectar directo:
//   1) directo; 2) IPs obtenidas por DNS seguro (DoH); 3) por la entrada de
//   otro servidor de Google que sí responde (youtubei.googleapis.com).
// La app y mpv (PC) usan este túnel como si fuera un proxy normal; el cifrado
// HTTPS sigue siendo de punta a punta.
// ---------------------------------------------------------------------------

class GhostTunnel {
  GhostTunnel._();

  static ServerSocket? _server;
  static final Map<String, DateTime> _blocked = <String, DateTime>{};
  static final Map<String, (DateTime, List<InternetAddress>)> _doh =
      <String, (DateTime, List<InternetAddress>)>{};

  /// Último camino que funcionó para cada servidor (para el diagnóstico).
  static final Map<String, String> routes = <String, String>{};

  /// Prueba completa (conexión + saludo cifrado): algunas redes dejan
  /// conectar pero cortan el saludo cuando ven el nombre del servidor.
  static Future<bool> _canConnect(String host, Duration timeout) async {
    try {
      final socket = await SecureSocket.connect(
        host,
        443,
        timeout: timeout,
      ).timeout(timeout + const Duration(seconds: 2));
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// ¿Esta red bloquea la conexión directa a YouTube?
  static Future<bool> needsAlternateRoute() async {
    if (kIsWeb) return false;
    final results = await Future.wait<bool>([
      _canConnect('music.youtube.com', const Duration(seconds: 4)),
      _canConnect('youtubei.googleapis.com', const Duration(seconds: 4)),
    ]);
    final youtube = results[0];
    final google = results[1];
    return !youtube && google;
  }

  static Future<int> start() async {
    final existing = _server;
    if (existing != null) return existing.port;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handle, onError: (Object _) {});
    debugPrint('[GhostTunnel] ruta alterna en 127.0.0.1:${server.port}');
    return server.port;
  }

  static bool _isGoogleFront(String host) {
    const suffixes = <String>[
      'youtube.com',
      'ytimg.com',
      'ggpht.com',
      'googleusercontent.com',
      'google.com',
      'gstatic.com',
      'googleapis.com',
      'youtube-nocookie.com',
      'youtu.be',
    ];
    final h = host.toLowerCase();
    for (final suffix in suffixes) {
      if (h == suffix || h.endsWith('.$suffix')) return true;
    }
    return false;
  }

  static Future<List<InternetAddress>> _resolveDoh(String host) async {
    final cached = _doh[host];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 10)) {
      return cached.$2;
    }
    final endpoints = <Uri>[
      Uri.parse('https://1.1.1.1/dns-query?name=$host&type=A'),
      Uri.parse('https://8.8.8.8/resolve?name=$host&type=A'),
      Uri.parse('https://dns.google/resolve?name=$host&type=A'),
      Uri.parse('https://cloudflare-dns.com/dns-query?name=$host&type=A'),
    ];
    for (final endpoint in endpoints) {
      final client = HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionTimeout = const Duration(seconds: 3);
      try {
        final request = await client.getUrl(endpoint);
        request.headers.set('accept', 'application/dns-json');
        final response = await request.close().timeout(
          const Duration(seconds: 4),
        );
        if (response.statusCode != 200) continue;
        final body = await response.transform(utf8.decoder).join();
        final data = jsonDecode(body);
        final answers = data is Map ? data['Answer'] : null;
        final out = <InternetAddress>[];
        if (answers is List) {
          for (final answer in answers) {
            if (answer is Map && answer['type'] == 1) {
              final ip = InternetAddress.tryParse('${answer['data']}');
              if (ip != null) out.add(ip);
            }
          }
        }
        if (out.isNotEmpty) {
          _doh[host] = (DateTime.now(), out);
          return out;
        }
      } catch (_) {
        // se prueba el siguiente
      } finally {
        client.close(force: true);
      }
    }
    return const <InternetAddress>[];
  }

  /// Abre una conexión TCP al servidor por el primer camino que funcione.
  static Future<Socket> connect(String host, int port) async {
    final blockedAt = _blocked[host];
    final knownBlocked =
        blockedAt != null &&
        DateTime.now().difference(blockedAt) < const Duration(minutes: 30);
    if (!knownBlocked) {
      try {
        final socket = await Socket.connect(
          host,
          port,
          timeout: const Duration(seconds: 4),
        );
        routes[host] = 'directo';
        return socket;
      } catch (_) {
        _blocked[host] = DateTime.now();
      }
    }
    for (final ip in (await _resolveDoh(host)).take(4)) {
      try {
        final socket = await Socket.connect(
          ip,
          port,
          timeout: const Duration(seconds: 3),
        );
        routes[host] = 'DNS seguro (${ip.address})';
        return socket;
      } catch (_) {}
    }
    if (_isGoogleFront(host)) {
      for (final front in const <String>[
        'youtubei.googleapis.com',
        'www.googleapis.com',
      ]) {
        try {
          final ips = await InternetAddress.lookup(
            front,
          ).timeout(const Duration(seconds: 3));
          for (final ip in ips.take(3)) {
            try {
              final socket = await Socket.connect(
                ip,
                port,
                timeout: const Duration(seconds: 3),
              );
              routes[host] = 'vía $front';
              return socket;
            } catch (_) {}
          }
        } catch (_) {}
      }
    }
    if (knownBlocked) {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 6),
      );
      routes[host] = 'directo';
      _blocked.remove(host);
      return socket;
    }
    routes[host] = 'sin ruta';
    throw SocketException('Sin ruta a $host');
  }

  /// Manda el saludo TLS partido en dos registros (y dos paquetes), cortando
  /// por la mitad el nombre del servidor.
  static Future<void> _sendSplitHello(
    Socket upstream,
    List<int> data,
    String host,
  ) async {
    try {
      if (data.length > 5 && data[0] == 0x16 && data[1] == 0x03) {
        final length = (data[3] << 8) | data[4];
        if (data.length >= 5 + length && length > 8) {
          final payload = data.sublist(5, 5 + length);
          final name = ascii.encode(host);
          var at = -1;
          for (var i = 0; i + name.length <= payload.length; i++) {
            var same = true;
            for (var j = 0; j < name.length; j++) {
              if (payload[i + j] != name[j]) {
                same = false;
                break;
              }
            }
            if (same) {
              at = i;
              break;
            }
          }
          final split = at >= 0
              ? at + (name.length ~/ 2).clamp(1, name.length - 1)
              : length ~/ 2;
          List<int> record(List<int> part) => <int>[
            0x16,
            data[1],
            data[2],
            (part.length >> 8) & 0xff,
            part.length & 0xff,
            ...part,
          ];
          final first = record(payload.sublist(0, split));
          final second = record(payload.sublist(split));
          // Primer pedazo, en dos paquetes chiquitos.
          upstream.add(first.sublist(0, 3));
          await upstream.flush();
          await Future<void>.delayed(const Duration(milliseconds: 15));
          upstream.add(first.sublist(3));
          await upstream.flush();
          await Future<void>.delayed(const Duration(milliseconds: 15));
          upstream.add(second);
          if (data.length > 5 + length) upstream.add(data.sublist(5 + length));
          await upstream.flush();
          return;
        }
      }
      upstream.add(data);
    } catch (_) {
      _safeAdd(upstream, data);
    }
  }

  static int _headEnd(Uint8List bytes) {
    for (var i = 0; i + 3 < bytes.length; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  static (String, int) _hostPort(String text, int fallbackPort) {
    final index = text.lastIndexOf(':');
    if (index > 0 && !text.endsWith(']')) {
      final port = int.tryParse(text.substring(index + 1));
      if (port != null) return (text.substring(0, index), port);
    }
    return (text, fallbackPort);
  }

  static void _safeAdd(Socket socket, List<int> data) {
    try {
      socket.add(data);
    } catch (_) {}
  }

  static void _handle(Socket client) {
    final buffer = BytesBuilder(copy: false);
    late final StreamSubscription<Uint8List> subscription;
    var headerRead = false;
    subscription = client.listen(
      (data) {
        if (headerRead) return;
        buffer.add(data);
        final bytes = buffer.toBytes();
        final end = _headEnd(bytes);
        if (end < 0) {
          if (bytes.length > 32 * 1024) client.destroy();
          return;
        }
        headerRead = true;
        subscription.pause();
        final head = latin1.decode(bytes.sublist(0, end));
        final rest = bytes.sublist(end + 4);
        unawaited(_open(client, subscription, head, rest));
      },
      onError: (Object _) => client.destroy(),
      cancelOnError: true,
    );
  }

  static Future<void> _open(
    Socket client,
    StreamSubscription<Uint8List> clientSub,
    String head,
    Uint8List rest,
  ) async {
    final requestLine = head.split('\r\n').first.split(' ');
    try {
      if (requestLine.length < 2) {
        client.destroy();
        return;
      }
      Socket upstream;
      if (requestLine[0].toUpperCase() == 'CONNECT') {
        final target = _hostPort(requestLine[1], 443);
        upstream = await connect(target.$1, target.$2);
        try {
          upstream.setOption(SocketOption.tcpNoDelay, true);
        } catch (_) {}
        _safeAdd(
          client,
          ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'),
        );
        // El primer mensaje cifrado (el "saludo") lleva el nombre del
        // servidor a la vista; se manda partido en dos pedazos para que la
        // red no lo reconozca y lo corte. El resto va normal.
        final pending = <List<int>>[];
        var helloSent = false;
        final host = target.$1;
        Future<void> sendFirst(List<int> data) async {
          await _sendSplitHello(upstream, data, host);
          helloSent = true;
          for (final chunk in pending) {
            _safeAdd(upstream, chunk);
          }
          pending.clear();
        }

        var firstSeen = false;
        void onClientData(List<int> data) {
          if (!firstSeen) {
            firstSeen = true;
            unawaited(sendFirst(data));
            return;
          }
          if (!helloSent) {
            pending.add(data);
          } else {
            _safeAdd(upstream, data);
          }
        }

        if (rest.isNotEmpty) onClientData(rest);
        clientSub.onData(onClientData);
        clientSub.onDone(upstream.destroy);
        clientSub.onError((Object _) => upstream.destroy());
        clientSub.resume();
        upstream.listen(
          (data) => _safeAdd(client, data),
          onDone: client.destroy,
          onError: (Object _) => client.destroy(),
          cancelOnError: true,
        );
        return;
      } else {
        final uri = Uri.parse(requestLine[1]);
        upstream = await connect(uri.host, uri.hasPort ? uri.port : 80);
        final path = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
        final rewritten = head.replaceFirst(
          requestLine[1],
          path.isEmpty ? '/' : path,
        );
        _safeAdd(upstream, latin1.encode('$rewritten\r\n\r\n'));
        if (rest.isNotEmpty) _safeAdd(upstream, rest);
      }
      clientSub.onData((data) => _safeAdd(upstream, data));
      clientSub.onDone(upstream.destroy);
      clientSub.onError((Object _) => upstream.destroy());
      clientSub.resume();
      upstream.listen(
        (data) => _safeAdd(client, data),
        onDone: client.destroy,
        onError: (Object _) => client.destroy(),
        cancelOnError: true,
      );
    } catch (error) {
      _safeAdd(
        client,
        ascii.encode(
          'HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n',
        ),
      );
      client.destroy();
    }
  }
}
