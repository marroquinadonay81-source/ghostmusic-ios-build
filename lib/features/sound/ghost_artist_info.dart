// Biografía y redes del artista para su página (idea de Monochrome, código
// propio de GhostMusic).
// - Biografía corta: Wikipedia (primero en español, si no en inglés).
// - Redes: Wikidata (Instagram, X, TikTok, YouTube, Facebook, Spotify y su
//   página oficial). No necesita llaves ni cuentas.
// Para no confundir artistas con el mismo nombre, solo se usa la página si
// Wikipedia dice que es de un músico, cantante, banda o similar.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class GhostArtistLink {
  const GhostArtistLink(this.label, this.icon, this.url);

  final String label;
  final IconData icon;
  final Uri url;
}

class GhostArtistInfo {
  const GhostArtistInfo({this.bio, this.wikiUrl, this.links = const []});

  final String? bio;
  final Uri? wikiUrl;
  final List<GhostArtistLink> links;

  bool get isEmpty => (bio == null || bio!.isEmpty) && links.isEmpty;
}

class GhostArtistInfoService {
  GhostArtistInfoService._();

  static final GhostArtistInfoService instance = GhostArtistInfoService._();

  final Map<String, Future<GhostArtistInfo?>> _cache = {};

  static final RegExp _musicWords = RegExp(
    r'cantante|m[uú]sic|banda|grupo|rapero|rapera|cantautor|dj\b|productor|'
    r'compositor|reggaet|singer|band|musician|rapper|songwriter|producer|'
    r'duo|dúo|orquesta|orchestra',
    caseSensitive: false,
  );

  Future<GhostArtistInfo?> lookup(String artistName) {
    final name = artistName.trim();
    if (name.isEmpty) return Future.value(null);
    return _cache.putIfAbsent(name.toLowerCase(), () async {
      try {
        for (final lang in const ['es', 'en']) {
          final info = await _fromWikipedia(lang, name);
          if (info != null) return info;
        }
      } catch (_) {}
      return null;
    });
  }

  Future<GhostArtistInfo?> _fromWikipedia(String lang, String name) async {
    final title = Uri.encodeComponent(name.replaceAll(' ', '_'));
    final summary = await _getJson(
      Uri.parse('https://$lang.wikipedia.org/api/rest_v1/page/summary/$title'),
    );
    if (summary is! Map) return null;
    if (summary['type'] == 'disambiguation') return null;
    final description = '${summary['description'] ?? ''}';
    final extract = '${summary['extract'] ?? ''}'.trim();
    if (!_musicWords.hasMatch(description) &&
        !_musicWords.hasMatch(extract.split('.').first)) {
      return null; // no es de un músico: mejor nada que el artista equivocado
    }
    final pageUrl = (summary['content_urls'] is Map &&
            (summary['content_urls'] as Map)['mobile'] is Map)
        ? '${((summary['content_urls'] as Map)['mobile'] as Map)['page'] ?? ''}'
        : '';
    final qid = '${summary['wikibase_item'] ?? ''}'.trim();
    final links = qid.isEmpty ? const <GhostArtistLink>[] : await _links(qid);
    return GhostArtistInfo(
      bio: extract.isEmpty ? null : extract,
      wikiUrl: pageUrl.isEmpty ? null : Uri.tryParse(pageUrl),
      links: links,
    );
  }

  Future<List<GhostArtistLink>> _links(String qid) async {
    final data = await _getJson(
      Uri.parse('https://www.wikidata.org/wiki/Special:EntityData/$qid.json'),
    );
    if (data is! Map) return const [];
    final entity = (data['entities'] as Map?)?[qid];
    final claims = entity is Map ? entity['claims'] : null;
    if (claims is! Map) return const [];
    String? first(String property) {
      final list = claims[property];
      if (list is! List || list.isEmpty) return null;
      final value = (((list.first as Map)['mainsnak'] as Map?)?['datavalue']
          as Map?)?['value'];
      final text = value is String ? value.trim() : null;
      return text == null || text.isEmpty ? null : text;
    }

    final links = <GhostArtistLink>[];
    void add(String label, IconData icon, String? url) {
      final uri = url == null ? null : Uri.tryParse(url);
      if (uri != null && uri.hasScheme) links.add(GhostArtistLink(label, icon, uri));
    }

    final instagram = first('P2003');
    final x = first('P2002');
    final tiktok = first('P7085');
    final youtube = first('P2397');
    final facebook = first('P2013');
    final spotify = first('P1902');
    final web = first('P856');
    if (instagram != null) {
      add('Instagram', Icons.camera_alt_rounded, 'https://instagram.com/$instagram');
    }
    if (tiktok != null) {
      add('TikTok', Icons.music_video_rounded, 'https://www.tiktok.com/@$tiktok');
    }
    if (x != null) add('X', Icons.alternate_email_rounded, 'https://x.com/$x');
    if (youtube != null) {
      add('YouTube', Icons.smart_display_rounded, 'https://www.youtube.com/channel/$youtube');
    }
    if (facebook != null) {
      add('Facebook', Icons.facebook_rounded, 'https://www.facebook.com/$facebook');
    }
    if (spotify != null) {
      add('Spotify', Icons.graphic_eq_rounded, 'https://open.spotify.com/artist/$spotify');
    }
    add('Página oficial', Icons.language_rounded, web);
    return links;
  }

  static Future<Object?> _getJson(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      request.headers.set('Accept', 'application/json');
      request.headers.set('User-Agent', 'GhostMusic/1.0 (app de música)');
      final response = await request.close().timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      return jsonDecode(body);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Bloque para la página del artista: biografía (si YouTube Music no trae
/// una) y botones a sus redes.
class GhostArtistInfoSection extends StatefulWidget {
  const GhostArtistInfoSection({
    required this.artistName,
    required this.hasOwnDescription,
    this.center = false,
    super.key,
  });

  final String artistName;
  final bool hasOwnDescription;
  final bool center;

  @override
  State<GhostArtistInfoSection> createState() => _GhostArtistInfoSectionState();
}

class _GhostArtistInfoSectionState extends State<GhostArtistInfoSection> {
  late Future<GhostArtistInfo?> _info = GhostArtistInfoService.instance.lookup(
    widget.artistName,
  );
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant GhostArtistInfoSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artistName != widget.artistName) {
      _info = GhostArtistInfoService.instance.lookup(widget.artistName);
    }
  }

  Future<void> _open(Uri url) async {
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<GhostArtistInfo?>(
      future: _info,
      builder: (context, snapshot) {
        final info = snapshot.data;
        if (info == null || info.isEmpty) return const SizedBox.shrink();
        final bio = widget.hasOwnDescription ? null : info.bio;
        final align = widget.center ? CrossAxisAlignment.center : CrossAxisAlignment.start;
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: align,
            children: [
              if (bio != null && bio.isNotEmpty)
                GestureDetector(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Text(
                    bio,
                    maxLines: _expanded ? null : 3,
                    overflow: _expanded ? null : TextOverflow.ellipsis,
                    textAlign: widget.center ? TextAlign.center : TextAlign.start,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ),
              if (info.links.isNotEmpty || info.wikiUrl != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  alignment: widget.center ? WrapAlignment.center : WrapAlignment.start,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final link in info.links)
                      ActionChip(
                        avatar: Icon(link.icon, size: 18),
                        label: Text(link.label),
                        onPressed: () => unawaited(_open(link.url)),
                      ),
                    if (info.wikiUrl != null)
                      ActionChip(
                        avatar: const Icon(Icons.menu_book_rounded, size: 18),
                        label: const Text('Wikipedia'),
                        onPressed: () => unawaited(_open(info.wikiUrl!)),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
