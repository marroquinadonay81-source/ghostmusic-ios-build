import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/youtube_music/innertube_models.dart';
import '../../services/visual_track_identity.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_import_hub.dart';
import 'ghost_sound_widgets.dart';
import 'ghost_spotify_web.dart';

/// Login oficial de Spotify (OAuth con PKCE) solo para leer tus playlists y
/// pasarlas a GhostMusic. La música se sigue reproduciendo desde YouTube Music.
class GhostSpotifyAccount extends ChangeNotifier {
  GhostSpotifyAccount._();

  static final GhostSpotifyAccount instance = GhostSpotifyAccount._();

  /// Client ID de la app "GhostMusic" en developer.spotify.com.
  static const defaultClientId = '94c70bf12796494fb3a0563c54e1f32a';
  static const redirectPort = 43821;
  static const redirectUri = 'http://127.0.0.1:43821/callback';
  static const _scopes =
      'playlist-read-private playlist-read-collaborative user-library-read';
  static const _prefsKey = 'ghost_spotify_account_v1';

  String clientId = defaultClientId;
  String? _accessToken;
  String? _refreshToken;
  /// Cookie `sp_dc` del login dentro de la app (modo web, como BitChord).
  String? _webCookie;
  DateTime _expires = DateTime.fromMillisecondsSinceEpoch(0);
  String? displayName;
  bool _loaded = false;

  bool get isLoggedIn => _refreshToken != null || _webCookie != null;
  bool get _useWebLogin => Platform.isAndroid || Platform.isIOS;
  bool get hasClientId =>
      clientId.isNotEmpty && clientId != 'PEGAR_CLIENT_ID_SPOTIFY';

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      _refreshToken = data['refresh'] as String?;
      _webCookie = data['web'] as String?;
      displayName = data['name'] as String?;
      final storedId = data['clientId'] as String?;
      if (storedId != null && storedId.isNotEmpty) clientId = storedId;
    } on Object {
      // nada
    }
    notifyListeners();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode({
        'refresh': _refreshToken,
        'web': _webCookie,
        'name': displayName,
        'clientId': clientId,
      }),
    );
  }

  Future<void> setClientId(String value) async {
    clientId = value.trim();
    await _save();
    notifyListeners();
  }

  Future<void> logout() async {
    _accessToken = null;
    _refreshToken = null;
    _webCookie = null;
    displayName = null;
    GhostSpotifyWebSession.instance.token = null;
    unawaited(GhostSpotifyWebSession.instance.close());
    if (_useWebLogin) unawaited(clearGhostSpotifyWebSession());
    await _save();
    notifyListeners();
  }

  String _randomString(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final random = Random.secure();
    return List.generate(length, (_) => chars[random.nextInt(chars.length)])
        .join();
  }

  /// Inicia sesión. En Android/iPhone se abre la página de Spotify dentro de
  /// la app; en PC se usa el OAuth del navegador.
  Future<void> login(BuildContext context) async {
    if (_useWebLogin) {
      final result = await showGhostSpotifyWebLogin(context);
      if (result == null) throw StateError('Inicio de sesión cancelado.');
      _webCookie = result.cookie;
      _refreshToken = null;
      GhostSpotifyWebSession.instance.adoptToken(result.token);
      try {
        final me = await _get('/v1/me');
        displayName = me['display_name'] as String? ?? me['id'] as String?;
      } on Object {
        displayName ??= 'Spotify';
      }
      await _save();
      notifyListeners();
      return;
    }
    await _loginOAuth();
  }

  Future<void> _loginOAuth() async {
    if (!hasClientId) {
      throw StateError('Falta el Client ID de Spotify.');
    }
    final verifier = _randomString(64);
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    final state = _randomString(16);
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      redirectPort,
    );
    try {
      final authorize = Uri.https('accounts.spotify.com', '/authorize', {
        'client_id': clientId,
        'response_type': 'code',
        'redirect_uri': redirectUri,
        'code_challenge_method': 'S256',
        'code_challenge': challenge,
        'scope': _scopes,
        'state': state,
      });
      await launchUrl(authorize, mode: LaunchMode.externalApplication);
      String? code;
      await for (final request in server.timeout(const Duration(minutes: 5))) {
        if (request.uri.path != '/callback') {
          request.response.statusCode = 404;
          await request.response.close();
          continue;
        }
        final params = request.uri.queryParameters;
        final ok = params['state'] == state && params['code'] != null;
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<html><body style="font-family:sans-serif;background:#111;color:#fff;'
          'text-align:center;padding-top:80px"><h2>${ok ? 'Listo: ya podés volver a GhostMusic' : 'No se pudo iniciar sesión'}</h2></body></html>',
        );
        await request.response.close();
        if (ok) code = params['code'];
        break;
      }
      if (code == null) throw StateError('Spotify no devolvió el código.');
      final response = await _post({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirectUri,
        'client_id': clientId,
        'code_verifier': verifier,
      });
      _takeTokens(response);
      final me = await _get('/v1/me');
      displayName = me['display_name'] as String? ?? me['id'] as String?;
      await _save();
      notifyListeners();
    } finally {
      await server.close(force: true);
    }
  }

  void _takeTokens(Map<String, dynamic> data) {
    _accessToken = data['access_token'] as String?;
    final refresh = data['refresh_token'] as String?;
    if (refresh != null) _refreshToken = refresh;
    final seconds = (data['expires_in'] as num?)?.toInt() ?? 3600;
    _expires = DateTime.now().add(Duration(seconds: seconds - 60));
  }

  Future<Map<String, dynamic>> _post(Map<String, String> body) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(
        Uri.https('accounts.spotify.com', '/api/token'),
      );
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      request.write(Uri(queryParameters: body).query);
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw HttpException('Spotify token ${response.statusCode}: $text');
      }
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  Future<String> _token() async {
    if (_accessToken != null && DateTime.now().isBefore(_expires)) {
      return _accessToken!;
    }
    final refresh = _refreshToken;
    if (refresh == null) throw StateError('No hay sesión de Spotify.');
    final data = await _post({
      'grant_type': 'refresh_token',
      'refresh_token': refresh,
      'client_id': clientId,
    });
    _takeTokens(data);
    await _save();
    return _accessToken!;
  }

  Future<Map<String, dynamic>> _get(String pathOrUrl) async {
    final cookie = _webCookie;
    if (cookie != null) return _getWeb(cookie, pathOrUrl);
    final token = await _token();
    final uri = pathOrUrl.startsWith('http')
        ? Uri.parse(pathOrUrl)
        : Uri.parse('https://api.spotify.com$pathOrUrl');
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.headers.set('Authorization', 'Bearer $token');
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw HttpException('Spotify ${response.statusCode}: $text');
      }
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> _getWeb(String cookie, String pathOrUrl) async {
    final url = pathOrUrl.startsWith('http')
        ? pathOrUrl
        : 'https://api.spotify.com$pathOrUrl';
    final session = GhostSpotifyWebSession.instance;
    for (var attempt = 0; attempt < 3; attempt++) {
      final token = await session.accessToken(cookie);
      if (token == null) {
        throw StateError(
          'Tu sesión de Spotify venció. Volvé a iniciar sesión.',
        );
      }
      // Primero directo; si Spotify lo rechaza, desde la página web.
      var status = 0;
      var body = '';
      final client = HttpClient();
      try {
        final request = await client.getUrl(Uri.parse(url));
        request.headers.set('Authorization', 'Bearer ${token.value}');
        request.headers.set('Accept', 'application/json');
        final response = await request.close();
        status = response.statusCode;
        body = await response.transform(utf8.decoder).join();
      } on Object {
        status = 0;
      } finally {
        client.close();
      }
      if (status != 200) {
        final viaPage = await session.fetchFromPage(cookie, url, token.value);
        if (viaPage != null) {
          status = viaPage.status;
          body = viaPage.body;
        }
      }
      if (status == 200) return jsonDecode(body) as Map<String, dynamic>;
      if (status == 401) {
        session.token = null;
        continue;
      }
      if (status == 429) {
        await Future<void>.delayed(Duration(seconds: 2 + attempt * 3));
        continue;
      }
      throw HttpException('Spotify $status');
    }
    throw const HttpException('Spotify está ocupado, probá en un momento.');
  }

  /// Tus playlists (y "Tus me gusta" al inicio).
  Future<List<GhostSpotifyPlaylist>> playlists() async {
    final result = <GhostSpotifyPlaylist>[
      const GhostSpotifyPlaylist('liked', 'Tus me gusta de Spotify', null, -1),
    ];
    String? next = '/v1/me/playlists?limit=50';
    while (next != null) {
      final page = await _get(next);
      for (final item in (page['items'] as List? ?? const [])) {
        if (item is! Map) continue;
        final images = item['images'] as List?;
        result.add(
          GhostSpotifyPlaylist(
            '${item['id']}',
            '${item['name']}',
            images != null && images.isNotEmpty
                ? '${(images.first as Map)['url']}'
                : null,
            ((item['tracks'] as Map?)?['total'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      next = page['next'] as String?;
    }
    return result;
  }

  Future<List<({String title, String artist, Duration duration})>> tracks(
    String playlistId,
  ) async {
    final result = <({String title, String artist, Duration duration})>[];
    String? next = playlistId == 'liked'
        ? '/v1/me/tracks?limit=50'
        : '/v1/playlists/$playlistId/tracks?limit=100';
    while (next != null && result.length < 2000) {
      final page = await _get(next);
      for (final item in (page['items'] as List? ?? const [])) {
        final track = item is Map ? item['track'] : null;
        if (track is! Map || track['name'] == null) continue;
        final artists = (track['artists'] as List? ?? const [])
            .whereType<Map>()
            .map((artist) => '${artist['name']}')
            .toList();
        result.add((
          title: '${track['name']}',
          artist: artists.join(', '),
          duration: Duration(
            milliseconds: (track['duration_ms'] as num?)?.toInt() ?? 0,
          ),
        ));
      }
      next = page['next'] as String?;
    }
    return result;
  }
}

class GhostSpotifyPlaylist {
  const GhostSpotifyPlaylist(this.id, this.name, this.imageUrl, this.total);
  final String id;
  final String name;
  final String? imageUrl;
  final int total;
}

/// Fila en Ajustes: iniciar sesión e importar playlists.
class GhostSpotifyImportTile extends ConsumerWidget {
  const GhostSpotifyImportTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = GhostSpotifyAccount.instance;
    unawaited(account.load());
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) => GhostSettingsTile(
        icon: Icons.move_down_rounded,
        color: const Color(0xFF1ED760),
        title: 'Importar playlists',
        subtitle: account.isLoggedIn
            ? 'Spotify conectado (${account.displayName ?? 'tu cuenta'}) · YouTube · Apple Music · Deezer · SoundCloud'
            : 'Spotify, YouTube, Apple Music, Deezer, SoundCloud o una lista de texto',
        onTap: () => openGhostImportHub(context),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Importar con enlace (sin cuenta)',
              icon: const Icon(Icons.link_rounded),
              onPressed: () => openGhostSpotifyLinkImporter(context),
            ),
            if (account.isLoggedIn)
              IconButton(
                tooltip: 'Cerrar sesión de Spotify',
                icon: const Icon(Icons.logout_rounded),
                onPressed: account.logout,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseMode(BuildContext context, WidgetRef ref) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.link_rounded, color: Color(0xFF1ED760)),
              title: const Text('Pegar enlace de playlist'),
              subtitle: const Text(
                'Sin cuenta: copiá el enlace en Spotify (Compartir → Copiar enlace)',
              ),
              onTap: () => Navigator.pop(context, 'link'),
            ),
            ListTile(
              leading: const Icon(Icons.login_rounded),
              title: const Text('Iniciar sesión en Spotify'),
              subtitle: const Text('Para importar varias playlists y tus me gusta'),
              onTap: () => Navigator.pop(context, 'login'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'link') await openGhostSpotifyLinkImporter(context);
    if (choice == 'login') await _login(context, ref);
  }

  Future<void> _login(BuildContext context, WidgetRef ref) async {
    final account = GhostSpotifyAccount.instance;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!account.hasClientId) {
      final controller = TextEditingController();
      final id = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Client ID de Spotify'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: 'Pegá el Client ID de developer.spotify.com',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Guardar'),
            ),
          ],
        ),
      );
      if (id == null || id.trim().isEmpty) return;
      await account.setClientId(id);
    }
    try {
      await account.login(context);
      messenger?.showSnackBar(
        SnackBar(content: Text('Conectado a Spotify: ${account.displayName}')),
      );
      if (context.mounted) await _openImporter(context, ref);
    } on Object catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text('No se pudo conectar con Spotify: $error')),
      );
    }
  }

  Future<void> _openImporter(BuildContext context, WidgetRef ref) {
    return showDialog<void>(
      context: context,
      builder: (context) => const Dialog(
        insetPadding: EdgeInsets.all(24),
        child: SizedBox(width: 560, height: 620, child: _SpotifyImporter()),
      ),
    );
  }
}

/// Abre la lista de playlists de tu cuenta de Spotify para importarlas.
Future<void> openGhostSpotifyAccountImporter(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => const Dialog(
      insetPadding: EdgeInsets.all(24),
      child: SizedBox(width: 560, height: 620, child: _SpotifyImporter()),
    ),
  );
}

class _SpotifyImporter extends ConsumerStatefulWidget {
  const _SpotifyImporter();

  @override
  ConsumerState<_SpotifyImporter> createState() => _SpotifyImporterState();
}

class _SpotifyImporterState extends ConsumerState<_SpotifyImporter> {
  late final Future<List<GhostSpotifyPlaylist>> _future =
      GhostSpotifyAccount.instance.playlists();
  final Set<String> _selected = {};
  bool _working = false;
  String _status = '';

  Future<void> _import(List<GhostSpotifyPlaylist> all) async {
    setState(() => _working = true);
    final account = GhostSpotifyAccount.instance;
    final search = ref.read(youtubeMusicSearchProvider);
    final playlists = ref.read(playlistsControllerProvider.notifier);
    var done = 0;
    var missing = 0;
    for (final playlist in all.where((p) => _selected.contains(p.id))) {
      setState(() => _status = 'Leyendo "${playlist.name}"…');
      final tracks = await account.tracks(playlist.id);
      final found = <TrackInfo>[];
      for (var i = 0; i < tracks.length; i++) {
        final track = tracks[i];
        if (mounted) {
          setState(
            () => _status =
                '"${playlist.name}": ${i + 1} de ${tracks.length} canciones',
          );
        }
        try {
          final results = await search.searchSongs(
            '${primaryVisualArtist(track.artist)} ${track.title}',
            limit: 5,
          );
          final song = _bestMatch(results, track.title, track.artist);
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
              duration: song.duration ?? track.duration,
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
      if (found.isEmpty) continue;
      final created = await playlists.create(playlist.name);
      if (created != null) {
        await playlists.addRemoteTracksToPlaylist(created.id, found);
        done++;
      }
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      _status =
          'Listo: $done playlist(s) importada(s).${missing > 0 ? ' $missing canción(es) no se encontraron en YouTube Music.' : ''}';
    });
  }

  InnerTubeSong? _bestMatch(
    List<InnerTubeSong> results,
    String title,
    String artist,
  ) {
    for (final song in results) {
      if (sameVisualTitle(title, song.title) &&
          song.artists.any((name) => sameVisualArtist(artist, name))) {
        return song;
      }
    }
    for (final song in results) {
      if (sameVisualTitle(title, song.title)) return song;
    }
    return results.isEmpty ? null : results.first;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Importar desde Spotify',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Elegí las playlists. Cada canción se busca en YouTube Music y se crea la playlist en tu Biblioteca.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder<List<GhostSpotifyPlaylist>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text('Error: ${snapshot.error}'));
                }
                final items = snapshot.data;
                if (items == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return ListView(
                  children: [
                    for (final playlist in items)
                      CheckboxListTile(
                        value: _selected.contains(playlist.id),
                        onChanged: _working
                            ? null
                            : (on) => setState(
                                () => on == true
                                    ? _selected.add(playlist.id)
                                    : _selected.remove(playlist.id),
                              ),
                        secondary: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: playlist.imageUrl == null
                              ? Container(
                                  width: 44,
                                  height: 44,
                                  color: const Color(0xFF1ED760),
                                  child: const Icon(
                                    Icons.favorite_rounded,
                                    color: Colors.black,
                                  ),
                                )
                              : Image.network(
                                  playlist.imageUrl!,
                                  width: 44,
                                  height: 44,
                                  fit: BoxFit.cover,
                                ),
                        ),
                        title: Text(playlist.name),
                        subtitle: playlist.total >= 0
                            ? Text('${playlist.total} canciones')
                            : null,
                      ),
                  ],
                );
              },
            ),
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_status),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _working ? null : () => Navigator.pop(context),
                child: const Text('Cerrar'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _working || _selected.isEmpty
                    ? null
                    : () async {
                        final items = await _future;
                        await _import(items);
                      },
                icon: _working
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded),
                label: Text(_working ? 'Importando…' : 'Importar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Importar con enlace (sin iniciar sesión)
// ---------------------------------------------------------------------------

typedef GhostSpotifyTrack = ({String title, String artist, Duration duration});

/// Lee una playlist o álbum público de Spotify desde su enlace, sin cuenta.
Future<({String name, List<GhostSpotifyTrack> tracks})> readSpotifyLink(
  String link,
) async {
  final match = RegExp(
    r'(playlist|album)[/:]([A-Za-z0-9]{10,})',
  ).firstMatch(link.trim());
  if (match == null) {
    throw const FormatException('Ese no parece un enlace de playlist de Spotify');
  }
  final kind = match.group(1)!;
  final id = match.group(2)!;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(
      Uri.parse('https://open.spotify.com/embed/$kind/$id'),
    );
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1',
    );
    request.headers.set(HttpHeaders.acceptLanguageHeader, 'es-ES,es;q=0.9,en;q=0.8');
    final response = await request.close().timeout(const Duration(seconds: 15));
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode == 404) {
      throw const FormatException(
        'Spotify no encontró esa playlist. ¿Es pública?',
      );
    }
    if (response.statusCode != 200) {
      throw HttpException('Spotify respondió ${response.statusCode}');
    }
    final script = RegExp(
      r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>',
      dotAll: true,
    ).firstMatch(body);
    if (script == null) {
      throw const FormatException('No se pudo leer la playlist (formato nuevo de Spotify)');
    }
    final data = jsonDecode(script.group(1)!);
    final entity = _dig(data, ['props', 'pageProps', 'state', 'data', 'entity']);
    if (entity is! Map) {
      throw const FormatException('La playlist es privada o no existe');
    }
    final name = '${entity['name'] ?? entity['title'] ?? 'Playlist de Spotify'}';
    final list = entity['trackList'];
    final tracks = <GhostSpotifyTrack>[];
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final title = '${item['title'] ?? ''}'.trim();
        final artist = '${item['subtitle'] ?? ''}'.replaceAll('\u00a0', ' ').trim();
        final ms = item['duration'];
        if (title.isEmpty) continue;
        tracks.add((
          title: title,
          artist: artist,
          duration: Duration(milliseconds: ms is num ? ms.toInt() : 0),
        ));
      }
    }
    if (tracks.isEmpty) {
      throw const FormatException('La playlist está vacía o es privada');
    }
    return (name: name, tracks: tracks);
  } finally {
    client.close(force: true);
  }
}

Object? _dig(Object? data, List<String> path) {
  var node = data;
  for (final key in path) {
    if (node is Map) {
      node = node[key];
    } else {
      return null;
    }
  }
  return node;
}

Future<void> openGhostSpotifyLinkImporter(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => const Dialog(
      insetPadding: EdgeInsets.all(20),
      child: SizedBox(width: 520, child: _SpotifyLinkImporter()),
    ),
  );
}

class _SpotifyLinkImporter extends ConsumerStatefulWidget {
  const _SpotifyLinkImporter();

  @override
  ConsumerState<_SpotifyLinkImporter> createState() => _SpotifyLinkImporterState();
}

class _SpotifyLinkImporterState extends ConsumerState<_SpotifyLinkImporter> {
  final _controller = TextEditingController();
  bool _working = false;
  String _status = '';
  double? _progress;

  @override
  void initState() {
    super.initState();
    unawaited(() async {
      try {
        final clip = await Clipboard.getData(Clipboard.kTextPlain);
        final text = clip?.text ?? '';
        if (text.contains('open.spotify.com') || text.startsWith('spotify:')) {
          if (mounted && _controller.text.isEmpty) {
            setState(() => _controller.text = text.trim());
          }
        }
      } catch (_) {}
    }());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _working = true;
      _status = 'Leyendo la playlist de Spotify…';
      _progress = null;
    });
    try {
      final playlist = await readSpotifyLink(_controller.text);
      final search = ref.read(youtubeMusicSearchProvider);
      final playlists = ref.read(playlistsControllerProvider.notifier);
      final found = <TrackInfo>[];
      var missing = 0;
      final tracks = playlist.tracks;
      for (var i = 0; i < tracks.length; i++) {
        final track = tracks[i];
        if (mounted) {
          setState(() {
            _status = '"${playlist.name}": ${i + 1} de ${tracks.length} canciones';
            _progress = (i + 1) / tracks.length;
          });
        }
        try {
          final results = await search.searchSongs(
            '${primaryVisualArtist(track.artist)} ${track.title}',
            limit: 5,
          );
          InnerTubeSong? song;
          for (final r in results) {
            if (sameVisualTitle(track.title, r.title) &&
                r.artists.any((name) => sameVisualArtist(track.artist, name))) {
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
              duration: song.duration ?? track.duration,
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
        throw const FormatException('No se encontró ninguna canción en YouTube Music');
      }
      final created = await playlists.create(playlist.name);
      if (created != null) {
        await playlists.addRemoteTracksToPlaylist(created.id, found);
      }
      if (!mounted) return;
      setState(() {
        _working = false;
        _progress = 1;
        _status =
            'Listo: "${playlist.name}" con ${found.length} canciones.${missing > 0 ? ' $missing no se encontraron.' : ''}';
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
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: const [
              Icon(Icons.link_rounded, color: Color(0xFF1ED760)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Importar playlist de Spotify',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'En Spotify: abrí la playlist → ⋯ → Compartir → Copiar enlace, y pegalo aquí. No necesitás cuenta (la playlist debe ser pública).',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            enabled: !_working,
            decoration: InputDecoration(
              hintText: 'https://open.spotify.com/playlist/…',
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
            if (_working || _progress != null)
              LinearProgressIndicator(value: _progress),
            const SizedBox(height: 8),
            Text(_status, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 10),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _working ? null : () => Navigator.pop(context),
                child: const Text('Cerrar'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _working ? null : _run,
                icon: const Icon(Icons.download_rounded),
                label: const Text('Importar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
