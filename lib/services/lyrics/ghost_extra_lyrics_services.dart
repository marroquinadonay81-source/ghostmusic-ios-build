// Más proveedores de letras para GhostMusic (respaldo cuando LRCLIB,
// LyricsPlus y Better Lyrics no tienen la canción).
// - NetEase Cloud Music: letras sincronizadas (LRC) de un catálogo enorme,
//   con mucha música latina y asiática.
// - Genius: letra completa sin tiempos (solo cuando nadie más la tiene).
// Las dos son públicas y no piden llave. Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../features/music/domain/entities/lyrics_candidate.dart';
import '../../features/music/domain/entities/lyrics_document.dart';
import '../../features/music/domain/entities/lyrics_lookup.dart';
import 'lyrics_service.dart';
import 'remote_lyrics_parsing.dart';

const _browserUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';

Future<String?> _getText(
  Uri uri, {
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 7),
  void Function(List<Cookie> cookies)? onCookies,
  List<Cookie> cookies = const [],
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set('User-Agent', _browserUserAgent);
    headers.forEach(request.headers.set);
    request.cookies.addAll(cookies);
    final response = await request.close().timeout(timeout);
    onCookies?.call(response.cookies);
    if (response.statusCode != 200) {
      await response.drain<void>();
      return null;
    }
    return await response.transform(utf8.decoder).join().timeout(timeout);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

String _plainKey(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
    .replaceAll(RegExp(r'[^a-z0-9áéíóúñü ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool _looselySame(String a, String b) {
  final x = _plainKey(a);
  final y = _plainKey(b);
  if (x.isEmpty || y.isEmpty) return false;
  return x == y || x.contains(y) || y.contains(x);
}

// ------------------------------------------------------------- NetEase ----

class NetEaseLyricsService implements LyricsService {
  NetEaseLyricsService();

  final Map<String, Future<LyricsDocument?>> _cache = {};
  List<Cookie> _cookies = const [];
  bool _disposed = false;

  static const _headers = {
    'Referer': 'https://music.163.com/',
    'Accept': 'application/json',
  };

  @override
  Future<LyricsDocument?> findLyrics(LyricsLookup lookup) {
    if (_disposed) return Future.value(null);
    final key = '${lookup.title}|${lookup.artist}|${lookup.duration?.inSeconds}';
    final cached = _cache.putIfAbsent(key, () => _find(lookup));
    if (_cache.length > 200) _cache.remove(_cache.keys.first);
    return cached;
  }

  Future<void> _ensureCookies() async {
    if (_cookies.isNotEmpty) return;
    await _getText(
      Uri.parse('https://music.163.com/'),
      timeout: const Duration(seconds: 5),
      onCookies: (cookies) => _cookies = List.of(cookies),
    );
  }

  Future<LyricsDocument?> _find(LyricsLookup lookup) async {
    await _ensureCookies();
    final normalized = normalizedRemoteLyricsLookup(lookup);
    final query = '${normalized.title} ${normalized.artist}'.trim();
    final body = await _getText(
      Uri.https('music.163.com', '/api/search/get/web', {
        's': query,
        'type': '1',
        'limit': '8',
        'offset': '0',
      }),
      headers: _headers,
      cookies: _cookies,
    );
    if (body == null) return null;
    final json = jsonDecode(body);
    final songs = (json is Map && json['result'] is Map)
        ? (json['result'] as Map)['songs']
        : null;
    if (songs is! List) return null;
    for (final raw in songs) {
      if (raw is! Map) continue;
      final id = raw['id'];
      final name = '${raw['name'] ?? ''}';
      final artists = raw['artists'] is List
          ? (raw['artists'] as List)
                .whereType<Map>()
                .map((a) => '${a['name'] ?? ''}')
                .where((a) => a.isNotEmpty)
                .join(', ')
          : '';
      final ms = raw['duration'];
      final duration = ms is num ? Duration(milliseconds: ms.round()) : null;
      if (id == null || !_looselySame(name, normalized.title)) continue;
      final expected = lookup.duration;
      if (expected != null &&
          duration != null &&
          (duration - expected).inSeconds.abs() > 8) {
        continue;
      }
      final lyricBody = await _getText(
        Uri.https('music.163.com', '/api/song/lyric', {
          'id': '$id',
          'lv': '1',
          'kv': '1',
          'tv': '-1',
        }),
        headers: _headers,
        cookies: _cookies,
      );
      if (lyricBody == null) continue;
      final lyricJson = jsonDecode(lyricBody);
      final lrc = (lyricJson is Map && lyricJson['lrc'] is Map)
          ? '${(lyricJson['lrc'] as Map)['lyric'] ?? ''}'
          : '';
      if (lrc.trim().isEmpty) continue;
      // NetEase pone créditos al inicio ("作词 : ..."): se quitan.
      final cleaned = lrc
          .split('\n')
          .where(
            (row) => !RegExp(
              r'^\s*(\[[^\]]*\])+\s*(作词|作曲|编曲|制作人|混音|母带|和声|吉他|贝斯|鼓|Lyricist|Composer|Arranger|Producer)\s*[:：]',
            ).hasMatch(row),
          )
          .join('\n');
      final text = parseRemoteLyricsLrc(cleaned);
      try {
        final document = buildRemoteLyricsDocument(
          provider: 'NetEase',
          providerId: 'netease:$id',
          lookup: lookup,
          lines: text.lines,
          plainLines: text.plainLines,
          // El nombre del artista puede venir en otro idioma: solo se
          // compara el título y la duración.
          title: null,
          artist: null,
          duration: duration,
        );
        if (document != null) {
          return LyricsDocument(
            provider: document.provider,
            providerId: document.providerId,
            trackName: name.isEmpty ? document.trackName : name,
            artistName: artists.isEmpty ? document.artistName : artists,
            albumName: document.albumName,
            duration: document.duration,
            plainLyrics: document.plainLyrics,
            syncedLyrics: document.syncedLyrics,
            lines: document.lines,
          );
        }
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  @override
  Future<List<LyricsCandidate>> findSimilarLyrics(
    LyricsLookup lookup, {
    int limit = 8,
  }) async => const <LyricsCandidate>[];

  @override
  Future<List<LyricsCandidate>> searchLyricsByTitle(
    String title, {
    required LyricsLookup context,
    int limit = 8,
  }) async => const <LyricsCandidate>[];

  @override
  void dispose() {
    _disposed = true;
    _cache.clear();
  }
}

// -------------------------------------------------------------- Genius ----

class GeniusLyricsService implements LyricsService {
  GeniusLyricsService();

  final Map<String, Future<LyricsDocument?>> _cache = {};
  bool _disposed = false;

  @override
  Future<LyricsDocument?> findLyrics(LyricsLookup lookup) {
    if (_disposed) return Future.value(null);
    final key = '${lookup.title}|${lookup.artist}';
    final cached = _cache.putIfAbsent(key, () => _find(lookup));
    if (_cache.length > 200) _cache.remove(_cache.keys.first);
    return cached;
  }

  Future<LyricsDocument?> _find(LyricsLookup lookup) async {
    final normalized = normalizedRemoteLyricsLookup(lookup);
    final body = await _getText(
      Uri.https('genius.com', '/api/search/song', {
        'q': '${normalized.title} ${normalized.artist}'.trim(),
        'per_page': '5',
      }),
      headers: const {'Accept': 'application/json'},
    );
    if (body == null) return null;
    final json = jsonDecode(body);
    final sections = (json is Map && json['response'] is Map)
        ? (json['response'] as Map)['sections']
        : null;
    if (sections is! List) return null;
    for (final section in sections.whereType<Map>()) {
      final hits = section['hits'];
      if (hits is! List) continue;
      for (final hit in hits.whereType<Map>()) {
        final result = hit['result'];
        if (result is! Map) continue;
        final title = '${result['title'] ?? ''}';
        final artist = result['primary_artist'] is Map
            ? '${(result['primary_artist'] as Map)['name'] ?? ''}'
            : '';
        final url = '${result['url'] ?? ''}';
        if (url.isEmpty ||
            !_looselySame(title, normalized.title) ||
            !_looselySame(artist.split(RegExp(r'[,&]')).first,
                normalized.artist.split(RegExp(r'[,&]')).first)) {
          continue;
        }
        final page = await _getText(Uri.parse(url));
        if (page == null) continue;
        final lines = _extractLyrics(page);
        if (lines.isEmpty) continue;
        return LyricsDocument(
          provider: 'Genius',
          providerId: 'genius:${result['id'] ?? url}',
          trackName: title,
          artistName: artist,
          albumName: lookup.album,
          duration: lookup.duration,
          plainLyrics: lines.join('\n'),
          syncedLyrics: null,
          lines: const [],
        );
      }
    }
    return null;
  }

  /// Saca el texto de los bloques `data-lyrics-container` de la página.
  static List<String> _extractLyrics(String html) {
    final out = <String>[];
    final start = RegExp(r'<div[^>]*data-lyrics-container="true"[^>]*>');
    for (final match in start.allMatches(html)) {
      // El bloque termina donde se cierran todos sus <div>.
      var depth = 1;
      var i = match.end;
      final buffer = StringBuffer();
      while (i < html.length && depth > 0) {
        final nextOpen = html.indexOf('<div', i);
        final nextClose = html.indexOf('</div>', i);
        if (nextClose < 0) break;
        if (nextOpen >= 0 && nextOpen < nextClose) {
          buffer.write(html.substring(i, nextOpen));
          depth++;
          i = html.indexOf('>', nextOpen) + 1;
          if (i <= 0) break;
        } else {
          buffer.write(html.substring(i, nextClose));
          depth--;
          i = nextClose + 6;
        }
      }
      var text = buffer
          .toString()
          .replaceAll(RegExp(r'<br\s*/?>'), '\n')
          .replaceAll(RegExp(r'<[^>]+>'), '');
      text = _decodeEntities(text);
      for (final row in text.split('\n')) {
        final line = row.trim();
        // "[Coro]", "[Verso 1]": son marcas de Genius, no letra.
        if (line.isEmpty || RegExp(r'^\[.*\]$').hasMatch(line)) continue;
        out.add(line);
      }
    }
    return out;
  }

  static String _decodeEntities(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#x27;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAllMapped(
        RegExp(r'&#(\d+);'),
        (m) => String.fromCharCode(int.tryParse(m.group(1)!) ?? 32),
      );

  @override
  Future<List<LyricsCandidate>> findSimilarLyrics(
    LyricsLookup lookup, {
    int limit = 8,
  }) async => const <LyricsCandidate>[];

  @override
  Future<List<LyricsCandidate>> searchLyricsByTitle(
    String title, {
    required LyricsLookup context,
    int limit = 8,
  }) async => const <LyricsCandidate>[];

  @override
  void dispose() {
    _disposed = true;
    _cache.clear();
  }
}
