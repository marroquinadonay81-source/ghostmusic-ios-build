// Créditos de la canción (como en Spotify): quién la canta, quién la
// compuso, quién la produjo, el álbum y el año. Se buscan gratis en
// MusicBrainz (base de datos abierta de música). Si no aparece, se muestra
// lo que ya sabe GhostMusic (artista y álbum).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

class GhostCredit {
  const GhostCredit(this.role, this.names);
  final String role;
  final List<String> names;
}

class GhostCredits {
  const GhostCredits({
    required this.performers,
    required this.credits,
    this.album,
    this.year,
    this.isrc,
    this.found = false,
  });

  final List<String> performers;
  final List<GhostCredit> credits;
  final String? album;
  final String? year;
  final String? isrc;
  final bool found;
}

class GhostCreditsService {
  GhostCreditsService._();

  static final GhostCreditsService instance = GhostCreditsService._();
  static const _base = 'https://musicbrainz.org/ws/2';
  static const _agent =
      'GhostMusic/1.6 ( https://github.com/ghostmusic-app )';
  final Map<String, GhostCredits> _cache = <String, GhostCredits>{};

  static const Map<String, String> _roleNames = <String, String>{
    'composer': 'Composición',
    'lyricist': 'Letra',
    'writer': 'Autoría',
    'producer': 'Producción',
    'co-producer': 'Coproducción',
    'mix': 'Mezcla',
    'mastering': 'Masterización',
    'recording': 'Grabación',
    'engineer': 'Ingeniería de sonido',
    'audio': 'Ingeniería de audio',
    'arranger': 'Arreglos',
    'vocal': 'Voces',
    'instrument': 'Músicos',
    'performer': 'Intérpretes',
    'programming': 'Programación',
    'remixer': 'Remix',
    'conductor': 'Dirección',
    'orchestrator': 'Orquestación',
    'publishing': 'Editora',
  };

  Future<Map<String, dynamic>?> _get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, _agent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final text = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String _clean(String value) => value
      .replaceAll(RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'), '')
      .replaceAll('"', '')
      .trim();

  Future<GhostCredits> fetch({
    required String title,
    required String artist,
    String? album,
  }) async {
    final key = '${title.toLowerCase()}|${artist.toLowerCase()}';
    final cached = _cache[key];
    if (cached != null) return cached;
    final mainArtist = artist.split(RegExp(r',|&| feat\.? | ft\.? ')).first;
    final fallback = GhostCredits(
      performers: artist
          .split(RegExp(r',|&'))
          .map((name) => name.trim())
          .where((name) => name.isNotEmpty)
          .toList(),
      credits: const <GhostCredit>[],
      album: album,
    );
    final query =
        'recording:"${_clean(title)}" AND artist:"${_clean(mainArtist)}"';
    final search = await _get(
      Uri.parse('$_base/recording').replace(
        queryParameters: <String, String>{
          'query': query,
          'fmt': 'json',
          'limit': '5',
        },
      ),
    );
    final recordings = search?['recordings'];
    if (recordings is! List || recordings.isEmpty) return fallback;
    Map<String, dynamic>? best;
    for (final raw in recordings) {
      if (raw is! Map<String, dynamic>) continue;
      final score = (raw['score'] as num?)?.toInt() ?? 0;
      if (score >= 80) {
        best = raw;
        break;
      }
    }
    final id = best?['id'] as String?;
    if (id == null) return fallback;
    // MusicBrainz pide como mucho una consulta por segundo.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final detail = await _get(
      Uri.parse('$_base/recording/$id').replace(
        queryParameters: <String, String>{
          'inc':
              'artist-credits releases isrcs artist-rels work-rels '
              'work-level-rels',
          'fmt': 'json',
        },
      ),
    );
    if (detail == null) return fallback;

    final performers = <String>[
      for (final credit in (detail['artist-credit'] as List? ?? const []))
        if (credit is Map && (credit['name'] as String?)?.isNotEmpty == true)
          credit['name'] as String,
    ];
    final roles = <String, List<String>>{};
    void addRole(String? type, Object? artistRaw) {
      if (type == null || artistRaw is! Map) return;
      final name = (artistRaw['name'] as String?)?.trim();
      if (name == null || name.isEmpty) return;
      final role = _roleNames[type] ?? type;
      final list = roles.putIfAbsent(role, () => <String>[]);
      if (!list.contains(name)) list.add(name);
    }

    for (final rel in (detail['relations'] as List? ?? const [])) {
      if (rel is! Map) continue;
      if (rel['target-type'] == 'artist') {
        addRole(rel['type'] as String?, rel['artist']);
      } else if (rel['target-type'] == 'work' && rel['work'] is Map) {
        final work = rel['work'] as Map;
        for (final workRel in (work['relations'] as List? ?? const [])) {
          if (workRel is Map && workRel['target-type'] == 'artist') {
            addRole(workRel['type'] as String?, workRel['artist']);
          }
        }
      }
    }
    String? releaseTitle;
    String? year;
    final releases = detail['releases'];
    if (releases is List && releases.isNotEmpty) {
      final sorted = releases.whereType<Map>().toList()
        ..sort(
          (a, b) => ((a['date'] as String?) ?? '9999').compareTo(
            (b['date'] as String?) ?? '9999',
          ),
        );
      if (sorted.isNotEmpty) {
        releaseTitle = sorted.first['title'] as String?;
        final date = sorted.first['date'] as String?;
        if (date != null && date.length >= 4) year = date.substring(0, 4);
      }
    }
    final isrcs = detail['isrcs'];
    final result = GhostCredits(
      performers: performers.isEmpty ? fallback.performers : performers,
      credits: [
        for (final entry in roles.entries) GhostCredit(entry.key, entry.value),
      ],
      album: album ?? releaseTitle,
      year: year,
      isrc: isrcs is List && isrcs.isNotEmpty ? '${isrcs.first}' : null,
      found: true,
    );
    _cache[key] = result;
    return result;
  }
}

/// Hoja con los créditos de la canción.
Future<void> showGhostCredits(
  BuildContext context, {
  required String title,
  required String artist,
  String? album,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF111116),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) => _CreditsSheet(
      title: title,
      artist: artist,
      album: album,
    ),
  );
}

class _CreditsSheet extends StatefulWidget {
  const _CreditsSheet({required this.title, required this.artist, this.album});

  final String title;
  final String artist;
  final String? album;

  @override
  State<_CreditsSheet> createState() => _CreditsSheetState();
}

class _CreditsSheetState extends State<_CreditsSheet> {
  late final Future<GhostCredits> _future = GhostCreditsService.instance.fetch(
    title: widget.title,
    artist: widget.artist,
    album: widget.album,
  );

  Widget _row(String role, String names) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          names,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(role, style: const TextStyle(color: Colors.white60)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: FutureBuilder<GhostCredits>(
            future: _future,
            builder: (context, snapshot) {
              final credits = snapshot.data;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Créditos',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.title,
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 20),
                  if (credits == null) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    const Text(
                      'Buscando los créditos…',
                      style: TextStyle(color: Colors.white60),
                    ),
                  ] else ...[
                    _row(
                      'Interpretada por',
                      credits.performers.isEmpty
                          ? widget.artist
                          : credits.performers.join(', '),
                    ),
                    for (final credit in credits.credits)
                      _row(credit.role, credit.names.join(', ')),
                    if (credits.album != null && credits.album!.isNotEmpty)
                      _row(
                        'Álbum',
                        credits.year == null
                            ? credits.album!
                            : '${credits.album!} · ${credits.year}',
                      )
                    else if (credits.year != null)
                      _row('Año', credits.year!),
                    if (credits.isrc != null) _row('ISRC', credits.isrc!),
                    if (!credits.found || credits.credits.isEmpty)
                      const Text(
                        'No hay más datos de esta canción en MusicBrainz '
                        '(base de datos abierta de música).',
                        style: TextStyle(color: Colors.white54),
                      )
                    else
                      const Text(
                        'Datos de MusicBrainz.',
                        style: TextStyle(color: Colors.white38, fontSize: 12),
                      ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
