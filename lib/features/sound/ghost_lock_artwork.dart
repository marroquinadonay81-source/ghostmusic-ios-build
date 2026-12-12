import 'dart:async';
import 'dart:io';

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/image_source.dart';
import '../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import 'ghost_artwork_file.dart';

/// Portada animada de Apple Music en la pantalla de bloqueo del iPhone
/// (iOS 26 o más nuevo). En canciones sin portada animada, o en iOS viejo,
/// iOS muestra la portada normal (sin marco).
class GhostLockArtwork {
  GhostLockArtwork._();

  static final GhostLockArtwork instance = GhostLockArtwork._();
  static const MethodChannel _channel = MethodChannel(
    'ghost_music/lock_artwork',
  );

  final AppleAnimatedArtworkResolver _resolver = AppleAnimatedArtworkResolver();
  static const _cacheKey = 'ghost_lock_art_cache_v2';
  static const _oldCacheKey = 'ghost_lock_art_cache_v1';
  final Map<String, int> _missAt = <String, int>{};
  Map<String, Map<String, Object?>>? _cache;
  Set<String> _downloaded = <String>{};
  String? _lastKey;
  int _generation = 0;
  bool? _supported;

  void onTrack({
    required String? title,
    required String? artist,
    required String? album,
    required Duration? duration,
    String? thumbnail,
  }) {
    if (kIsWeb || !Platform.isIOS) return;
    final key = '${title ?? ''}\u0000${artist ?? ''}\u0000${album ?? ''}';
    if (key == _lastKey) return;
    _lastKey = key;
    final generation = ++_generation;
    unawaited(
      _updateStatic(
        generation,
        title?.trim() ?? '',
        artist?.trim() ?? '',
        thumbnail?.trim() ?? '',
      ),
    );
    unawaited(
      _update(
        generation,
        key,
        title?.trim() ?? '',
        artist?.trim() ?? '',
        album?.trim() ?? '',
        duration ?? Duration.zero,
      ),
    );
  }

  /// Portada fija nítida para la pantalla de bloqueo. Si YouTube solo tiene
  /// la miniatura del video, se busca la portada del álbum en Apple Music
  /// (1200×1200).
  Future<void> _updateStatic(
    int generation,
    String title,
    String artist,
    String thumbnail,
  ) async {
    try {
      await _channel.invokeMethod<void>('clearStatic');
      // Música local: la portada que trae el archivo (o, si no trae, la que
      // se encuentre por internet). Antes iOS recibía una dirección interna
      // de la app que no podía abrir y se quedaba sin portada.
      if (isDeviceAudioArtworkSource(thumbnail)) {
        final usable = await ghostUsableArtwork(
          <String>[thumbnail],
          title: title,
          artist: artist,
        );
        if (generation != _generation) return;
        if (usable != null) {
          await _channel.invokeMethod<void>('setStatic', {
            'urls': <String>[usable],
          });
          return;
        }
        // Nada en el archivo ni en internet: se intenta con Apple Music
        // (más abajo), sin la dirección interna.
        thumbnail = '';
      }
      final isLocalThumb =
          thumbnail.isNotEmpty &&
          (thumbnail.startsWith('/') || thumbnail.startsWith('file:'));
      // Si ya tenemos portada local (descargada), mostrarla al instante sin
      // esperar red (en modo sin internet evitaba que cargara la portada).
      if (isLocalThumb) {
        final localFile = imageFileFromSource(thumbnail);
        if (localFile != null && localFile.existsSync()) {
          if (generation != _generation) return;
          await _channel.invokeMethod<void>('setStatic', {
            'urls': <String>[localFile.path],
          });
          return;
        }
        // La portada guardada ya no está: se busca por internet.
        thumbnail = '';
      }
      final urls = <String>[];
      if (title.isNotEmpty && artist.isNotEmpty) {
        final apple = await _appleCover(title, artist);
        if (generation != _generation) return;
        if (apple != null) urls.add(apple);
      }
      if (thumbnail.isNotEmpty) {
        urls.addAll(artworkSourceCandidates(thumbnail));
      }
      if (urls.isEmpty && title.isNotEmpty) {
        // Último intento: la búsqueda de portadas de la música local.
        final online = await ghostUsableArtwork(
          const <String>[],
          title: title,
          artist: artist,
        );
        if (generation != _generation) return;
        if (online != null) urls.add(online);
      }
      final unique = urls.toSet().toList(growable: false);
      if (unique.isEmpty || generation != _generation) return;
      await _channel.invokeMethod<void>('setStatic', {'urls': unique});
    } on MissingPluginException {
      return;
    } on Object catch (error) {
      debugPrint('[GhostLockArtwork] portada fija: $error');
    }
  }

  static String _norm(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .replaceAll(RegExp(r'feat\..*$|ft\..*$'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9áéíóúñü ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  Future<String?> _appleCover(String title, String artist) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': '$artist $title',
        'entity': 'song',
        'limit': '10',
      });
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join();
      final data = jsonDecode(body);
      final results = data is Map ? data['results'] : null;
      if (results is! List) return null;
      final wantTitle = _norm(title);
      final wantArtist = _norm(artist);
      if (wantTitle.isEmpty || wantArtist.isEmpty) return null;
      for (final item in results) {
        if (item is! Map) continue;
        final gotTitle = _norm('${item['trackName'] ?? ''}');
        final gotArtist = _norm('${item['artistName'] ?? ''}');
        final art = item['artworkUrl100'];
        if (art is! String || gotTitle.isEmpty || gotArtist.isEmpty) continue;
        final titleOk =
            gotTitle == wantTitle ||
            gotTitle.startsWith(wantTitle) ||
            wantTitle.startsWith(gotTitle);
        final artistOk =
            gotArtist.contains(wantArtist) || wantArtist.contains(gotArtist);
        if (titleOk && artistOk) {
          return art.replaceFirst(RegExp(r'/\d+x\d+bb\.'), '/1200x1200bb.');
        }
      }
      return null;
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Canciones descargadas (título|artista normalizados): sus portadas
  /// animadas se guardan para siempre y funcionan sin internet.
  void setDownloadedKeys(Set<String> keys) => _downloaded = keys;

  static String _songKey(String title, String artist) {
    String norm(String text) => text
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
        .replaceAll(RegExp(r'\b(feat|ft)\..*$'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9áéíóúñü ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '${norm(title)}|${norm(artist)}';
  }

  Future<Map<String, Map<String, Object?>>> _loadCache() async {
    final cached = _cache;
    if (cached != null) return cached;
    final map = <String, Map<String, Object?>>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      // Solo se guardan portadas encontradas; los "no tiene" viejos (que
      // podían ser solo falta de internet) se descartan.
      final raw = prefs.getString(_cacheKey) ?? prefs.getString(_oldCacheKey);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is Map) {
          data.forEach((key, value) {
            if (value is Map &&
                (value['tall'] != null || value['square'] != null)) {
              map['$key'] = Map<String, Object?>.from(value);
            }
          });
        }
      }
    } catch (_) {}
    return _cache = map;
  }

  Future<void> _saveCache() async {
    final cached = _cache;
    if (cached == null) return;
    try {
      if (cached.length > 1500) {
        final keys = cached.keys.toList();
        for (final key in keys.take(cached.length - 1500)) {
          cached.remove(key);
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode(cached));
    } catch (_) {}
  }

  /// Busca (o recuerda) las URLs de la portada animada de una canción.
  /// Devuelve null si Apple Music no tiene portada animada para ella.
  Future<Map<String, Object?>?> _resolveUrls(
    String title,
    String artist,
    String album,
    Duration duration,
  ) async {
    final songKey = _songKey(title, artist);
    final cache = await _loadCache();
    final known = cache[songKey];
    if (known != null &&
        (known['tall'] != null || known['square'] != null)) {
      return known;
    }
    // "No tiene portada animada" se recuerda solo 20 minutos y solo en
    // memoria: un fallo de internet no debe esconderla por días.
    final missAt = _missAt[songKey];
    if (missAt != null &&
        DateTime.now().millisecondsSinceEpoch - missAt <
            const Duration(minutes: 20).inMilliseconds) {
      return null;
    }
    AppleAnimatedArtworkTrack track(bool vertical) => AppleAnimatedArtworkTrack(
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      preferVertical: vertical,
    );
    var failed = false;
    final results = await Future.wait<Uri?>([
      _resolver.resolve(track(true)).catchError((Object _) {
        failed = true;
        return null;
      }),
      _resolver.resolve(track(false)).catchError((Object _) {
        failed = true;
        return null;
      }),
    ]);
    final tall = results[0];
    final square = results[1];
    if (tall == null && square == null) {
      // Sin internet no se marca como "no tiene": se reintenta luego.
      if (!failed) _missAt[songKey] = DateTime.now().millisecondsSinceEpoch;
      return null;
    }
    final id = sha1.convert(utf8.encode(songKey)).toString().substring(0, 16);
    final entry = <String, Object?>{
      'id': id,
      if (tall != null && tall != square) 'tall': tall.toString(),
      if (square != null) 'square': square.toString(),
    };
    cache[songKey] = entry;
    unawaited(_saveCache());
    return entry;
  }

  /// Descarga por adelantado la portada animada de una canción descargada.
  Future<bool> prefetch({
    required String title,
    required String artist,
    required String album,
    required Duration duration,
  }) async {
    if (kIsWeb || !Platform.isIOS) return false;
    try {
      _supported ??=
          await _channel.invokeMethod<bool>('isSupported') ?? false;
      if (_supported != true) return false;
      if (title.trim().isEmpty || artist.trim().isEmpty) return false;
      final entry = await _resolveUrls(
        title.trim(),
        artist.trim(),
        album.trim(),
        duration,
      );
      if (entry == null) return false;
      return await _channel.invokeMethod<bool>('prefetch', {
            ...entry,
            'keep': true,
          }) ??
          false;
    } on MissingPluginException {
      _supported = false;
      return false;
    } on Object catch (error) {
      debugPrint('[GhostLockArtwork] prefetch: $error');
      return false;
    }
  }

  Future<void> _update(
    int generation,
    String key,
    String title,
    String artist,
    String album,
    Duration duration,
  ) async {
    try {
      _supported ??=
          await _channel.invokeMethod<bool>('isSupported') ?? false;
      if (_supported != true) return;
      await _channel.invokeMethod<void>('clear');
      if (title.isEmpty || artist.isEmpty) return;
      final songKey = _songKey(title, artist);
      final cache = await _loadCache();
      final known = cache[songKey];
      final hasKnown =
          known != null && (known['tall'] != null || known['square'] != null);
      if (!hasKnown) {
        // Espera corta: si el usuario está saltando canciones no se busca nada.
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      }
      if (generation != _generation) return;
      final entry = await _resolveUrls(title, artist, album, duration);
      if (generation != _generation || entry == null) return;
      await _channel.invokeMethod<void>('set', {
        ...entry,
        'keep': _downloaded.contains(songKey),
      });
    } on MissingPluginException {
      _supported = false;
    } on Object catch (error) {
      debugPrint('[GhostLockArtwork] $error');
    }
  }
}
