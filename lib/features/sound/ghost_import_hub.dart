// Importar playlists a GhostMusic desde otros lugares: Spotify (con cuenta o
// enlace), YouTube / YouTube Music, Deezer, Apple Music, SoundCloud, una lista
// pegada como texto o un CSV. "Cualquier enlace" reconoce solo de dónde es.
// Cada canción se busca en YouTube Music y se crea la playlist en tu
// Biblioteca. Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/visual_track_identity.dart';
import '../../services/youtube_music/innertube_search_service.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_spotify.dart';

typedef GhostImportTrack = ({String title, String artist, Duration duration});
typedef GhostImportPlaylist = ({String name, List<GhostImportTrack> tracks});

enum GhostImportSource {
  any('Cualquier enlace', 'Pegá un enlace y GhostMusic reconoce de qué app es', Icons.link_rounded, Color(0xFFFFB547)),
  spotify('Spotify', 'Con tu cuenta o pegando el enlace', Icons.circle, Color(0xFF1ED760)),
  deezer('Deezer', 'Enlace de playlist o álbum público', Icons.graphic_eq_rounded, Color(0xFFA238FF)),
  apple('Apple Music', 'Enlace de playlist pública (beta)', Icons.apple, Color(0xFFFA2D48)),
  youtube('YouTube / YT Music', 'Enlace de playlist o álbum', Icons.smart_display_rounded, Color(0xFFFF0033)),
  soundcloud('SoundCloud', 'Enlace de playlist, álbum o set público', Icons.cloud_rounded, Color(0xFFFF5500)),
  text('Lista de texto', 'Pegá "Artista - Canción", una por línea', Icons.notes_rounded, Color(0xFF7FB2FF));

  const GhostImportSource(this.label, this.subtitle, this.icon, this.color);
  final String label;
  final String subtitle;
  final IconData icon;
  final Color color;
}

Future<void> openGhostImportHub(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostImportHubPage()),
  );
}

class GhostImportHubPage extends StatelessWidget {
  const GhostImportHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, padding.top + 8, 16, padding.bottom + 30),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton.filledTonal(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Importar\nmúsica',
            style: TextStyle(
              color: Colors.white,
              fontSize: 44,
              height: 1,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Traé tus playlists de otras apps. Cada canción se busca y se guarda en tu Biblioteca.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
          ),
          const SizedBox(height: 22),
          for (final source in GhostImportSource.values)
            _SourceCard(
              source: source,
              onTap: () {
                HapticFeedback.selectionClick();
                if (source == GhostImportSource.spotify) {
                  unawaited(openGhostSpotifyLogin(context));
                } else {
                  unawaited(_openImporter(context, source));
                }
              },
            ),
        ],
      ),
    );
  }
}

Future<void> _openImporter(BuildContext context, GhostImportSource source) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF111116),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: _LinkImporter(source: source),
    ),
  );
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.source, required this.onTap});

  final GhostImportSource source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xFF15151B),
        borderRadius: BorderRadius.circular(26),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: source.color.withValues(alpha: 0.18),
                  ),
                  child: source == GhostImportSource.spotify
                      ? const CustomPaint(painter: _SpotifyMarkPainter())
                      : Icon(source.icon, color: source.color, size: 26),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        source.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        source.subtitle,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white38),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Las tres ondas verdes (dibujo propio, no el logo oficial).
class _SpotifyMarkPainter extends CustomPainter {
  const _SpotifyMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF1ED760);
    final c = size.center(Offset.zero);
    for (var i = 0; i < 3; i++) {
      p.strokeWidth = 3.2 - i * 0.5;
      final w = size.width * (0.5 - i * 0.1);
      final y = c.dy - size.height * 0.12 + i * size.height * 0.13;
      final path = Path()
        ..moveTo(c.dx - w / 2, y)
        ..quadraticBezierTo(c.dx, y - size.height * 0.1, c.dx + w / 2, y + 2);
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ---------------------------------------------------------------------------
// Pantalla de inicio de sesión de Spotify (estilo propio, verde y negro)
// ---------------------------------------------------------------------------

Future<void> openGhostSpotifyLogin(BuildContext context) {
  unawaited(GhostSpotifyAccount.instance.load());
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 500),
      pageBuilder: (_, _, _) => const _SpotifyLoginPage(),
      transitionsBuilder: (context, a, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: child,
      ),
    ),
  );
}

class _SpotifyLoginPage extends ConsumerStatefulWidget {
  const _SpotifyLoginPage();

  @override
  ConsumerState<_SpotifyLoginPage> createState() => _SpotifyLoginPageState();
}

class _SpotifyLoginPageState extends ConsumerState<_SpotifyLoginPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  )..repeat(reverse: true);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await GhostSpotifyAccount.instance.login(context);
    } on Object catch (error) {
      _error = error is StateError
          ? error.message
          : 'No se pudo conectar: $error';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final account = GhostSpotifyAccount.instance;
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: account,
        builder: (context, _) => Stack(
          children: [
            // Brillo verde que respira.
            AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) => Positioned(
                top: -120 + 30 * _pulse.value,
                left: -80,
                right: -80,
                height: 460,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      colors: [
                        const Color(0xFF1ED760).withValues(alpha: 0.35 + 0.1 * _pulse.value),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(24, padding.top + 8, 24, padding.bottom + 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                  const Spacer(),
                  const SizedBox(
                    width: 72,
                    height: 72,
                    child: DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, color: Color(0xFF121212)),
                      child: CustomPaint(painter: _SpotifyMarkPainter()),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    account.isLoggedIn
                        ? 'Hola, ${account.displayName ?? 'ya estás conectado'}'
                        : 'Traé tu música\nde Spotify',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 38,
                      height: 1.05,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    account.isLoggedIn
                        ? 'Elegí qué playlists querés pasar a GhostMusic.'
                        : 'Iniciá sesión para ver tus playlists y tus canciones que te gustan. '
                              'Solo se leen; la música suena desde GhostMusic.',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 15),
                  ),
                  const Spacer(),
                  if (_error != null) ...[
                    Text(_error!, style: const TextStyle(color: Color(0xFFFF6B6B))),
                    const SizedBox(height: 10),
                  ],
                  SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF1ED760),
                        foregroundColor: Colors.black,
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      onPressed: _busy
                          ? null
                          : account.isLoggedIn
                          ? () {
                              Navigator.of(context).pop();
                              unawaited(openGhostSpotifyAccountImporter(context));
                            }
                          : _login,
                      child: _busy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.black),
                            )
                          : Text(account.isLoggedIn ? 'Elegir playlists' : 'Continuar con Spotify'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white24),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () => unawaited(openGhostSpotifyLinkImporter(context)),
                      icon: const Icon(Icons.link_rounded),
                      label: const Text('Pegar enlace (sin cuenta)'),
                    ),
                  ),
                  if (account.isLoggedIn)
                    Center(
                      child: TextButton(
                        onPressed: account.logout,
                        child: const Text('Cerrar sesión', style: TextStyle(color: Colors.white54)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Importar con enlace (Deezer / Apple Music) o texto
// ---------------------------------------------------------------------------

class _LinkImporter extends ConsumerStatefulWidget {
  const _LinkImporter({required this.source});

  final GhostImportSource source;

  @override
  ConsumerState<_LinkImporter> createState() => _LinkImporterState();
}

class _LinkImporterState extends ConsumerState<_LinkImporter> {
  final _controller = TextEditingController();
  final _name = TextEditingController(text: 'Mi playlist importada');
  bool _working = false;
  String _status = '';
  double? _progress;

  bool get _isText => widget.source == GhostImportSource.text;

  @override
  void dispose() {
    _controller.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _working = true;
      _status = 'Leyendo la lista…';
      _progress = null;
    });
    try {
      final source = widget.source == GhostImportSource.any
          ? ghostDetectImportSource(_controller.text)
          : widget.source;
      if (source == null) {
        throw const FormatException(
          'No reconozco ese enlace. Sirven de Spotify, YouTube, Apple Music, Deezer y SoundCloud.',
        );
      }
      if (source == GhostImportSource.youtube) {
        // Ya son canciones de YouTube: se guardan directo, sin buscar.
        final yt = await ghostImportYouTubeLink(
          ref,
          _controller.text,
          onStatus: (text) {
            if (mounted) setState(() => _status = text);
          },
        );
        if (!mounted) return;
        setState(() {
          _working = false;
          _progress = 1;
          _status = 'Listo: "${yt.name}" con ${yt.found} canciones.';
        });
        return;
      }
      final GhostImportPlaylist playlist = switch (source) {
        GhostImportSource.spotify => await readSpotifyLink(_controller.text),
        GhostImportSource.deezer => await readDeezerLink(_controller.text),
        GhostImportSource.apple => await readAppleMusicLink(_controller.text),
        GhostImportSource.soundcloud => await readSoundCloudLink(_controller.text),
        _ => parseTextPlaylist(_controller.text, _name.text),
      };
      final result = await ghostImportPlaylist(
        ref,
        playlist,
        onProgress: (i, total) {
          if (!mounted) return;
          setState(() {
            _status = '"${playlist.name}": $i de $total canciones';
            _progress = total == 0 ? null : i / total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _working = false;
        _progress = 1;
        _status =
            'Listo: "${playlist.name}" con ${result.found} canciones.${result.missing > 0 ? ' ${result.missing} no se encontraron.' : ''}';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _progress = null;
        _status = error is FormatException ? error.message : 'No se pudo importar: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(source.icon, color: source.color),
                const SizedBox(width: 10),
                Text(
                  source == GhostImportSource.any ? 'Importar un enlace' : 'Importar de ${source.label}',
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _isText
                  ? 'Una canción por línea, por ejemplo: Bad Bunny - Tití Me Preguntó'
                  : source == GhostImportSource.any
                  ? 'Abrí la playlist en cualquier app → Compartir → Copiar enlace, y pegalo aquí.'
                  : 'Abrí la playlist en ${source.label} → Compartir → Copiar enlace, y pegalo aquí.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
            ),
            const SizedBox(height: 14),
            if (_isText) ...[
              TextField(
                controller: _name,
                enabled: !_working,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Nombre de la playlist',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _controller,
              enabled: !_working,
              minLines: _isText ? 5 : 1,
              maxLines: _isText ? 10 : 1,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: switch (source) {
                  GhostImportSource.any => 'https://…',
                  GhostImportSource.deezer => 'https://www.deezer.com/playlist/…',
                  GhostImportSource.apple => 'https://music.apple.com/…/playlist/…',
                  GhostImportSource.youtube => 'https://music.youtube.com/playlist?list=…',
                  GhostImportSource.soundcloud => 'https://soundcloud.com/…/sets/…',
                  _ => 'Artista - Canción',
                },
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Pegar',
                  icon: const Icon(Icons.content_paste_rounded),
                  onPressed: _working
                      ? null
                      : () async {
                          final clip = await Clipboard.getData(Clipboard.kTextPlain);
                          if (clip?.text != null) {
                            setState(() => _controller.text = clip!.text!.trim());
                          }
                        },
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_status.isNotEmpty) ...[
              if (_working || _progress != null) LinearProgressIndicator(value: _progress),
              const SizedBox(height: 8),
              Text(_status, style: const TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 10),
            ],
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: source.color,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(50),
                shape: const StadiumBorder(),
              ),
              onPressed: _working ? null : _run,
              child: Text(_working ? 'Importando…' : 'Importar'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Lectores
// ---------------------------------------------------------------------------

Future<String> _httpGet(String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final request = await client.getUrl(Uri.parse(url));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126 Mobile Safari/537.36',
    );
    request.headers.set(HttpHeaders.acceptLanguageHeader, 'es-ES,es;q=0.9,en;q=0.8');
    final response = await request.close().timeout(const Duration(seconds: 20));
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode >= 400) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    return body;
  } finally {
    client.close(force: true);
  }
}

/// Playlist o álbum público de Deezer (API pública, sin cuenta).
Future<GhostImportPlaylist> readDeezerLink(String link) async {
  var text = link.trim();
  if (text.contains('deezer.page.link') || text.contains('link.deezer.com')) {
    // Enlace corto: se sigue la redirección para leer el id real.
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(text));
      req.followRedirects = false;
      final res = await req.close();
      text = res.headers.value(HttpHeaders.locationHeader) ?? text;
      await res.drain<void>();
    } finally {
      client.close(force: true);
    }
  }
  final match = RegExp(r'(playlist|album)/(\d+)').firstMatch(text);
  if (match == null) {
    throw const FormatException('Ese no parece un enlace de playlist o álbum de Deezer');
  }
  final kind = match.group(1)!;
  final id = match.group(2)!;
  final info = jsonDecode(await _httpGet('https://api.deezer.com/$kind/$id')) as Map<String, dynamic>;
  if (info['error'] != null) {
    throw const FormatException('Deezer no dejó leer esa lista (¿es pública?)');
  }
  final name = (info['title'] as String?) ?? 'Deezer';
  final tracks = <GhostImportTrack>[];
  String? next = 'https://api.deezer.com/$kind/$id/tracks?limit=200';
  var guard = 0;
  while (next != null && guard++ < 30) {
    final page = jsonDecode(await _httpGet(next)) as Map<String, dynamic>;
    for (final item in (page['data'] as List? ?? const [])) {
      if (item is! Map) continue;
      final title = item['title']?.toString() ?? '';
      final artist = (item['artist'] is Map ? item['artist']['name'] : null)?.toString() ?? '';
      if (title.isEmpty) continue;
      tracks.add((
        title: title,
        artist: artist,
        duration: Duration(seconds: (item['duration'] as num?)?.toInt() ?? 0),
      ));
    }
    next = page['next'] as String?;
  }
  if (tracks.isEmpty) throw const FormatException('La lista de Deezer está vacía');
  return (name: name, tracks: tracks);
}

/// Playlist pública de Apple Music (lee los datos de la página).
Future<GhostImportPlaylist> readAppleMusicLink(String link) async {
  final url = link.trim();
  if (!url.contains('music.apple.com')) {
    throw const FormatException('Ese no parece un enlace de Apple Music');
  }
  final html = await _httpGet(url);
  final nameMatch = RegExp(r'<meta property="og:title" content="([^"]+)"').firstMatch(html);
  var name = _unescape(nameMatch?.group(1) ?? 'Apple Music');
  name = name.replaceAll(RegExp(r'\s+(en|on) Apple Music$'), '');
  final tracks = <GhostImportTrack>[];
  final seen = <String>{};
  // Los datos van en un JSON dentro de la página: se buscan pares
  // título / artista de cada canción.
  final pattern = RegExp(
    r'"title":"((?:[^"\\]|\\.){1,200})"(?:(?!"title":).){0,600}?"artistName":"((?:[^"\\]|\\.){1,200})"',
  );
  for (final m in pattern.allMatches(html)) {
    final title = _unescape(m.group(1)!);
    final artist = _unescape(m.group(2)!);
    if (title == name) continue;
    final key = '${title.toLowerCase()}|${artist.toLowerCase()}';
    if (!seen.add(key)) continue;
    tracks.add((title: title, artist: artist, duration: Duration.zero));
  }
  if (tracks.isEmpty) {
    throw const FormatException(
      'No pude leer las canciones de esa playlist de Apple Music. Probá con la lista de texto.',
    );
  }
  return (name: name, tracks: tracks);
}

String _unescape(String s) {
  try {
    return (jsonDecode('"$s"') as String)
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  } catch (_) {
    return s;
  }
}

/// "Artista - Canción" por línea (también acepta "Canción by Artista").
GhostImportPlaylist parseTextPlaylist(String text, String name) {
  final tracks = <GhostImportTrack>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.replaceFirst(RegExp(r'^\s*\d+[\.\)]\s*'), '').trim();
    if (line.isEmpty) continue;
    final dash = RegExp(r'\s[-–—]\s').firstMatch(line);
    if (dash != null) {
      tracks.add((
        title: line.substring(dash.end).trim(),
        artist: line.substring(0, dash.start).trim(),
        duration: Duration.zero,
      ));
      continue;
    }
    final by = RegExp(r'\s(by|de)\s', caseSensitive: false).firstMatch(line);
    if (by != null) {
      tracks.add((
        title: line.substring(0, by.start).trim(),
        artist: line.substring(by.end).trim(),
        duration: Duration.zero,
      ));
      continue;
    }
    tracks.add((title: line, artist: '', duration: Duration.zero));
  }
  if (tracks.isEmpty) throw const FormatException('La lista está vacía');
  return (name: name.trim().isEmpty ? 'Playlist importada' : name.trim(), tracks: tracks);
}

/// Busca cada canción en YouTube Music y crea la playlist.
Future<({int found, int missing})> ghostImportPlaylist(
  WidgetRef ref,
  GhostImportPlaylist playlist, {
  void Function(int index, int total)? onProgress,
}) async {
  final search = ref.read(youtubeMusicSearchProvider);
  final playlists = ref.read(playlistsControllerProvider.notifier);
  final found = <TrackInfo>[];
  var missing = 0;
  final tracks = playlist.tracks;
  for (var i = 0; i < tracks.length; i++) {
    final track = tracks[i];
    onProgress?.call(i + 1, tracks.length);
    try {
      final query = track.artist.isEmpty
          ? track.title
          : '${primaryVisualArtist(track.artist)} ${track.title}';
      final results = await search.searchSongs(query, limit: 5);
      InnerTubeSong? song;
      for (final r in results) {
        if (sameVisualTitle(track.title, r.title) &&
            (track.artist.isEmpty || r.artists.any((n) => sameVisualArtist(track.artist, n)))) {
          song = r;
          break;
        }
      }
      song ??= results.where((r) => sameVisualTitle(track.title, r.title)).firstOrNull;
      song ??= results.isEmpty ? null : results.first;
      if (song == null) {
        missing++;
        continue;
      }
      found.add(
        TrackInfo(
          id: song.videoId,
          title: song.title,
          artist: song.artist,
          url: 'https://music.youtube.com/watch?v=${song.videoId}',
          thumbnailUrl: song.thumbnailUrl,
          catalogThumbnailUrl: song.thumbnailUrl,
          duration: song.duration ?? (track.duration > Duration.zero ? track.duration : null),
          album: song.album,
          albumBrowseId: song.albumBrowseId,
          artists: song.artists,
          artistBrowseIds: song.artistBrowseIds,
          metadataSource: TrackMetadataSource.youtubeMusic,
        ),
      );
    } on Object {
      missing++;
    }
  }
  if (found.isEmpty) {
    throw const FormatException('No se encontró ninguna canción');
  }
  final created = await playlists.create(playlist.name);
  if (created != null) {
    await playlists.addRemoteTracksToPlaylist(created.id, found);
  }
  return (found: found.length, missing: missing);
}


// ---------------------------------------------------------------------------
// Cualquier enlace, YouTube y SoundCloud
// ---------------------------------------------------------------------------

/// De qué app es un enlace (null = no se reconoce).
GhostImportSource? ghostDetectImportSource(String link) {
  final l = link.trim().toLowerCase();
  if (l.isEmpty) return null;
  if (l.contains('spotify.com') || l.startsWith('spotify:') || l.contains('spotify.link')) {
    return GhostImportSource.spotify;
  }
  if (l.contains('youtube.com') || l.contains('youtu.be')) return GhostImportSource.youtube;
  if (l.contains('music.apple.com')) return GhostImportSource.apple;
  if (l.contains('deezer.com') || l.contains('deezer.page.link')) return GhostImportSource.deezer;
  if (l.contains('soundcloud.com')) return GhostImportSource.soundcloud;
  return null;
}

/// Playlist o álbum de YouTube / YouTube Music (hasta 100 canciones).
Future<({String name, int found})> ghostImportYouTubeLink(
  WidgetRef ref,
  String link, {
  void Function(String status)? onStatus,
}) async {
  final text = link.trim();
  final search = ref.read(youtubeMusicSearchProvider);
  String name;
  List<InnerTubeSong> songs;
  final album = RegExp(r'(MPREb[A-Za-z0-9_-]+)').firstMatch(text)?.group(1);
  final list = RegExp(r'[?&]list=([A-Za-z0-9_-]+)').firstMatch(text)?.group(1) ??
      RegExp(r'browse/VL([A-Za-z0-9_-]+)').firstMatch(text)?.group(1);
  onStatus?.call('Leyendo la lista de YouTube…');
  if (album != null && search is YouTubeMusicAlbumLookup) {
    songs = await (search as YouTubeMusicAlbumLookup).getAlbumSongs(album);
    name = songs.isNotEmpty && (songs.first.album ?? '').isNotEmpty ? songs.first.album! : 'Álbum de YouTube';
  } else if (list != null && search is YouTubeMusicCollectionDetailLookup) {
    if (list.startsWith('RD')) {
      throw const FormatException('Los "mix" automáticos de YouTube no se pueden importar; usá una playlist.');
    }
    final detail = await (search as YouTubeMusicCollectionDetailLookup).getCollectionDetail('VL$list');
    songs = detail.songs;
    name = (detail.title ?? '').trim().isEmpty ? 'Playlist de YouTube' : detail.title!.trim();
  } else {
    throw const FormatException('Ese enlace de YouTube no es de una playlist ni de un álbum.');
  }
  if (songs.isEmpty) throw const FormatException('La lista está vacía o es privada.');
  onStatus?.call('Guardando ${songs.length} canciones…');
  final tracks = [
    for (final song in songs)
      TrackInfo(
        id: song.videoId,
        title: song.title,
        artist: song.artist,
        url: 'https://music.youtube.com/watch?v=${song.videoId}',
        thumbnailUrl: song.thumbnailUrl,
        catalogThumbnailUrl: song.thumbnailUrl,
        duration: song.duration,
        album: song.album,
        albumBrowseId: song.albumBrowseId,
        artists: song.artists,
        artistBrowseIds: song.artistBrowseIds,
        metadataSource: TrackMetadataSource.youtubeMusic,
      ),
  ];
  final playlists = ref.read(playlistsControllerProvider.notifier);
  final created = await playlists.create(name);
  if (created != null) {
    await playlists.addRemoteTracksToPlaylist(created.id, tracks);
  }
  return (name: name, found: tracks.length);
}

String? _soundCloudClientId;

/// SoundCloud no tiene llave pública: se toma la que usa su propia página.
Future<String> _soundCloudClient() async {
  final cached = _soundCloudClientId;
  if (cached != null) return cached;
  final html = await _httpGet('https://soundcloud.com/');
  final scripts = RegExp(r'src="(https://a-v2\.sndcdn\.com/assets/[^"]+\.js)"')
      .allMatches(html)
      .map((m) => m.group(1)!)
      .toList()
      .reversed;
  for (final url in scripts) {
    try {
      final js = await _httpGet(url);
      final m = RegExp(r'client_id\s*[:=]\s*"([A-Za-z0-9]{20,40})"').firstMatch(js);
      if (m != null) return _soundCloudClientId = m.group(1)!;
    } on Object {
      continue;
    }
  }
  throw const FormatException('SoundCloud no respondió. Probá otra vez en un rato.');
}

/// Playlist, álbum o set público de SoundCloud.
Future<GhostImportPlaylist> readSoundCloudLink(String link) async {
  var url = link.trim();
  final found = RegExp(r'https?://[^\s]*soundcloud\.com/[^\s]+').firstMatch(url);
  if (found == null) throw const FormatException('Ese no parece un enlace de SoundCloud');
  url = found.group(0)!;
  if (url.contains('on.soundcloud.com')) {
    // Enlace corto: la página trae el enlace largo.
    final html = await _httpGet(url);
    final canonical = RegExp(r'<link rel="canonical" href="([^"]+)"').firstMatch(html)?.group(1);
    if (canonical != null) url = canonical;
  }
  final id = await _soundCloudClient();
  final data = jsonDecode(
    await _httpGet(
      'https://api-v2.soundcloud.com/resolve?url=${Uri.encodeComponent(url)}&client_id=$id',
    ),
  ) as Map<String, dynamic>;
  final kind = data['kind'];
  final raw = kind == 'track'
      ? [data]
      : [for (final t in (data['tracks'] as List? ?? const [])) t as Map<String, dynamic>];
  if (raw.isEmpty) throw const FormatException('La lista está vacía o es privada.');
  // Muchas pistas vienen solo con su número: se piden completas de 50 en 50.
  final full = <int, Map<String, dynamic>>{};
  final missing = <int>[];
  for (final t in raw) {
    final tid = (t['id'] as num?)?.toInt();
    if (tid == null) continue;
    if (t['title'] != null) {
      full[tid] = t;
    } else {
      missing.add(tid);
    }
  }
  for (var i = 0; i < missing.length; i += 50) {
    final ids = missing.skip(i).take(50).join(',');
    try {
      final list = jsonDecode(
        await _httpGet('https://api-v2.soundcloud.com/tracks?ids=$ids&client_id=$id'),
      ) as List;
      for (final t in list) {
        final m = t as Map<String, dynamic>;
        final tid = (m['id'] as num?)?.toInt();
        if (tid != null) full[tid] = m;
      }
    } on Object {
      continue;
    }
  }
  final tracks = <GhostImportTrack>[];
  for (final t in raw) {
    final tid = (t['id'] as num?)?.toInt();
    final m = tid == null ? null : full[tid];
    if (m == null) continue;
    var title = (m['title'] as String? ?? '').trim();
    var artist = ((m['publisher_metadata'] as Map?)?['artist'] as String? ?? '').trim();
    if (artist.isEmpty) {
      // "Artista - Canción" en el título, o el nombre de quien la subió.
      final dash = title.indexOf(' - ');
      if (dash > 0) {
        artist = title.substring(0, dash).trim();
        title = title.substring(dash + 3).trim();
      } else {
        artist = (((m['user'] as Map?)?['username']) as String? ?? '').trim();
      }
    }
    if (title.isEmpty) continue;
    tracks.add((
      title: title,
      artist: artist,
      duration: Duration(milliseconds: (m['duration'] as num?)?.toInt() ?? 0),
    ));
  }
  if (tracks.isEmpty) throw const FormatException('No se pudieron leer las canciones.');
  final name = (data['title'] as String? ?? '').trim();
  return (name: name.isEmpty ? 'Playlist de SoundCloud' : name, tracks: tracks);
}
