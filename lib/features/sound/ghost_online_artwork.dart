// Portadas por internet para la música local que no trae portada adentro.
// Se busca en el catálogo público de iTunes (sin cuenta) por artista y
// título (o por álbum), y el resultado se guarda para no volver a buscar.
// Solo se busca cuando la canción se ve en pantalla y su portada propia no
// cargó, así no se gastan datos en las que ya tienen portada.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/presentation/widgets/source_image.dart';

class GhostOnlineArtwork {
  GhostOnlineArtwork._();

  static final GhostOnlineArtwork instance = GhostOnlineArtwork._();

  static const _prefsKey = 'ghost_online_artwork_v1';
  // Si no se encontró, se vuelve a intentar después de unos días.
  static const _retryAfter = Duration(days: 5);
  static const _maxParallel = 2;

  /// clave → url, o "none:<díasDesdeEpoch>" si no se encontró.
  final Map<String, String> _cache = <String, String>{};
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};
  final List<Completer<void>> _waiting = <Completer<void>>[];
  int _running = 0;
  bool _loaded = false;
  Future<void>? _loading;
  Timer? _saveTimer;

  static String norm(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .replaceAll(RegExp(r'\b(feat|ft)\..*$'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9áéíóúñü ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Quita cosas de nombre de archivo: "01 - ", ".mp3", "(Official Video)".
  static String _cleanTitle(String title) {
    var t = title.trim();
    t = t.replaceFirst(RegExp(r'\.(mp3|m4a|flac|wav|ogg|opus|aac|alac)$', caseSensitive: false), '');
    t = t.replaceFirst(RegExp(r'^\d{1,3}\s*[-._)]\s*'), '');
    t = t.replaceAll(
      RegExp(r'\((official|video|audio|lyric|letra|oficial)[^)]*\)', caseSensitive: false),
      '',
    );
    return t.trim();
  }

  static bool _unknownArtist(String artist) {
    final a = norm(artist);
    return a.isEmpty ||
        a.contains('desconocido') ||
        a.contains('unknown') ||
        a == 'ghostmusic';
  }

  /// Separa "Artista - Título" cuando el archivo no trae etiquetas.
  static (String, String) _split(String title, String artist) {
    var t = _cleanTitle(title);
    var a = artist.trim();
    if (_unknownArtist(a) && t.contains(' - ')) {
      final at = t.indexOf(' - ');
      a = t.substring(0, at).trim();
      t = t.substring(at + 3).trim();
    }
    if (_unknownArtist(a)) a = '';
    return (t, a);
  }

  String _key(String kind, String title, String artist) =>
      '$kind|${norm(artist)}|${norm(title)}';

  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_prefsKey);
        if (raw != null && raw.isNotEmpty) {
          final data = jsonDecode(raw);
          if (data is Map) {
            data.forEach((k, v) {
              if (k is String && v is String) _cache[k] = v;
            });
          }
        }
      } catch (_) {}
      _loaded = true;
    }();
  }

  /// Carga lo guardado (llamar al abrir la app o la biblioteca).
  Future<void> warmUp() => _ensureLoaded();

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsKey, jsonEncode(_cache));
      } catch (_) {}
    });
  }

  static int _today() =>
      DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

  String? _fromCache(String key) {
    final v = _cache[key];
    if (v == null || v.startsWith('none:')) return null;
    return v;
  }

  bool _missRecently(String key) {
    final v = _cache[key];
    if (v == null || !v.startsWith('none:')) return false;
    final day = int.tryParse(v.substring(5)) ?? 0;
    return _today() - day < _retryAfter.inDays;
  }

  /// Portada ya encontrada (sin esperar). null si no hay todavía.
  String? cachedSong(String title, String artist) {
    if (!_loaded) return null;
    final (t, a) = _split(title, artist);
    return _fromCache(_key('song', t, a));
  }

  String? cachedAlbum(String album, String artist) {
    if (!_loaded) return null;
    final (t, a) = _split(album, artist);
    return _fromCache(_key('album', t, a));
  }

  Future<String?> song(String title, String artist) =>
      _lookup('song', title, artist);

  Future<String?> album(String album, String artist) =>
      _lookup('album', album, artist);

  Future<String?> _lookup(String kind, String rawTitle, String rawArtist) async {
    if (kIsWeb) return null;
    await _ensureLoaded();
    final (title, artist) = _split(rawTitle, rawArtist);
    if (norm(title).length < 2) return null;
    final key = _key(kind, title, artist);
    final hit = _fromCache(key);
    if (hit != null) return hit;
    if (_missRecently(key)) return null;
    return _inFlight[key] ??= () async {
      try {
        await _acquire();
        String? url;
        try {
          url = await _search(kind, title, artist);
        } finally {
          _release();
        }
        _cache[key] = url ?? 'none:${_today()}';
        _scheduleSave();
        return url;
      } finally {
        _inFlight.remove(key);
      }
    }();
  }

  Future<void> _acquire() async {
    if (_running < _maxParallel) {
      _running++;
      return;
    }
    final c = Completer<void>();
    _waiting.add(c);
    await c.future;
    _running++;
  }

  void _release() {
    _running--;
    if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
  }

  Future<String?> _search(String kind, String title, String artist) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': artist.isEmpty ? title : '$artist $title',
        'entity': kind == 'album' ? 'album' : 'song',
        'limit': '10',
      });
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(
        const Duration(seconds: 7),
      );
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join();
      final data = jsonDecode(body);
      final results = data is Map ? data['results'] : null;
      if (results is! List) return null;
      final wantTitle = norm(title);
      final wantArtist = norm(artist);
      for (final item in results) {
        if (item is! Map) continue;
        final gotTitle = norm(
          '${item[kind == 'album' ? 'collectionName' : 'trackName'] ?? ''}',
        );
        final gotArtist = norm('${item['artistName'] ?? ''}');
        final art = item['artworkUrl100'];
        if (art is! String || gotTitle.isEmpty) continue;
        final titleOk =
            gotTitle == wantTitle ||
            gotTitle.startsWith(wantTitle) ||
            wantTitle.startsWith(gotTitle);
        // Sin artista: solo si el título coincide exacto.
        final artistOk = wantArtist.isEmpty
            ? gotTitle == wantTitle
            : gotArtist.isNotEmpty &&
                  (gotArtist.contains(wantArtist) ||
                      wantArtist.contains(gotArtist));
        if (titleOk && artistOk) {
          return art.replaceFirst(RegExp(r'/\d+x\d+bb\.'), '/600x600bb.');
        }
      }
      return null;
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Va como `fallback` de una portada local: si la portada propia no carga
/// en un momento, busca una por internet y la muestra. Mientras tanto (o si
/// no hay) muestra [child].
class GhostOnlineArtFallback extends StatefulWidget {
  const GhostOnlineArtFallback({
    required this.title,
    required this.artist,
    required this.child,
    this.isAlbum = false,
    this.cacheWidth = 300,
    super.key,
  });

  final String title;
  final String artist;
  final bool isAlbum;
  final int cacheWidth;
  final Widget child;

  @override
  State<GhostOnlineArtFallback> createState() => _GhostOnlineArtFallbackState();
}

class _GhostOnlineArtFallbackState extends State<GhostOnlineArtFallback> {
  String? _url;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final online = GhostOnlineArtwork.instance;
    _url = widget.isAlbum
        ? online.cachedAlbum(widget.title, widget.artist)
        : online.cachedSong(widget.title, widget.artist);
    if (_url == null) {
      // La portada propia puede tardar un poco en leerse: solo si después
      // de esto sigue sin aparecer, se busca por internet.
      _timer = Timer(const Duration(milliseconds: 1400), _search);
    }
  }

  Future<void> _search() async {
    final online = GhostOnlineArtwork.instance;
    final url = widget.isAlbum
        ? await online.album(widget.title, widget.artist)
        : await online.song(widget.title, widget.artist);
    if (!mounted || url == null) return;
    setState(() => _url = url);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    if (url == null) return widget.child;
    return SourceImage(
      source: url,
      cacheWidth: widget.cacheWidth,
      fallback: widget.child,
    );
  }
}
