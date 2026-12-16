import 'dart:async';

import '../../features/sound/ghost_video_choice.dart';
import '../visual_track_identity.dart';
import '../youtube_music/innertube_models.dart';
import 'clip_debug_log.dart';
import '../youtube_music/innertube_search_service.dart';
import '../youtube_music/playback/innertube_playback_service.dart';
import 'spotify_canvas_resolver.dart';

/// "Canvas" al estilo Spotify hecho con un fragmento de unos 10 segundos del
/// video musical de la canción (sin sonido y repitiéndose).
///
/// La dirección que devuelve lleva al final `#ghostclip=inicio,largo` (en
/// milisegundos) para que el reproductor de video sepa qué parte repetir.
class YouTubeClipCanvasResolver {
  YouTubeClipCanvasResolver({
    required YouTubeMusicSearch search,
    required InnerTubePlaybackService playback,
  }) : _search = search,
       _playback = playback;

  static const clipLength = Duration(seconds: 10);
  static const fragmentPrefix = 'ghostclip=';

  /// Cabeceras HTTP que necesita cada video (se buscan por la dirección).
  static final Map<String, Map<String, String>> headersByUrl = {};

  /// Id de YouTube del video de cada enlace (para SponsorBlock).
  static final Map<String, String> videoIdByUrl = {};

  final YouTubeMusicSearch _search;
  final InnerTubePlaybackService _playback;
  final Map<SpotifyCanvasTrack, _CachedClip> _cache = {};
  final Map<SpotifyCanvasTrack, Future<Uri?>> _inFlight = {};

  /// Video elegido para cada canción y desde dónde empieza el fragmento.
  final Map<SpotifyCanvasTrack, (String, Duration)> _picked = {};

  /// Para compartir la carátula con la canción: el audio (M4A) del video
  /// de la canción y desde dónde empezar (la parte central).
  Future<GhostShareAudio?> resolveShareAudio(SpotifyCanvasTrack track) async {
    await resolve(track);
    final picked = _picked[track];
    if (picked == null) return null;
    final (videoId, start) = picked;
    final audio = await _playback.resolve(
      videoId,
      requireAudioOnly: true,
      forShare: true,
    );
    clipLog('Compartir: audio itag=${audio.format.itag}');
    return GhostShareAudio(
      uri: audio.uri,
      headers: audio.headers,
      start: start,
    );
  }

  /// Para compartir: el audio de LA CANCIÓN (no del video que se eligió de
  /// fondo), desde [start].
  Future<GhostShareAudio?> resolveSongAudio(
    String videoId,
    Duration start,
  ) async {
    try {
      final audio = await _playback.resolve(
        videoId,
        requireAudioOnly: true,
        forShare: true,
      );
      clipLog(
        'Compartir: audio de la canción $videoId itag=${audio.format.itag}',
      );
      return GhostShareAudio(
        uri: audio.uri,
        headers: audio.headers,
        start: start,
      );
    } on Object catch (error) {
      // Sin M4A para compartir: el mismo audio con el que suena (si es Opus
      // se convierte en el iPhone).
      clipLog('Compartir: sin M4A ($error), se usa el audio normal');
    }
    final audio = await _playback.resolve(videoId, requireAudioOnly: true);
    final mime = audio.format.mimeType.toLowerCase();
    return GhostShareAudio(
      uri: audio.uri,
      headers: audio.headers,
      start: start,
      extension: mime.contains('webm') ? '.webm' : '.m4a',
    );
  }

  /// Canciones de fuentes HiFi (sin dirección de YouTube): busca la misma
  /// canción en YouTube Music por nombre y usa su audio.
  Future<GhostShareAudio?> resolveSongAudioByName(
    SpotifyCanvasTrack track,
    Duration start,
  ) async {
    final title = cleanVisualTrackTitle(track.title);
    final artist = primaryVisualArtist(track.artist);
    if (title.isEmpty) return null;
    String norm(String text) => text
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9áéíóúñü ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final want = norm(title);
    final wantArtist = norm(artist);
    final songs = await _search.searchSongs(
      artist.isEmpty ? title : '$title $artist',
      limit: 8,
    );
    for (final song in songs) {
      final got = norm(song.title);
      if (got.isEmpty || want.isEmpty) continue;
      final titleOk =
          got == want || got.startsWith(want) || want.startsWith(got);
      final gotArtist = norm(song.artist);
      final artistOk =
          wantArtist.isEmpty ||
          gotArtist.contains(wantArtist) ||
          wantArtist.contains(gotArtist);
      if (!titleOk || !artistOk) continue;
      final length = song.duration;
      if (track.duration > Duration.zero &&
          length != null &&
          (length - track.duration).abs() > const Duration(seconds: 12)) {
        continue;
      }
      clipLog('Compartir: canción encontrada por nombre ${song.videoId}');
      return resolveSongAudio(song.videoId, start);
    }
    return null;
  }

  /// Para compartir con el video detrás: un MP4 (H.264) que se pueda bajar
  /// al teléfono. En iPhone el fondo del reproductor usa HLS (.m3u8), que es
  /// una lista de pedazos y no un video: por eso el iPhone "no podía armar
  /// el video" al compartir.
  Future<(Uri, Map<String, String>)?> resolveShareVideo(
    SpotifyCanvasTrack track,
  ) async {
    await resolve(track);
    final picked = _picked[track];
    if (picked == null) return null;
    final video = await _playback.resolve(
      picked.$1,
      requireMuxedVideo: true,
      forShare: true,
    );
    clipLog('Compartir: video itag=${video.format.itag}');
    return (video.uri, video.headers);
  }

  /// Olvida el video de una canción (cuando se elige otro).
  void forget(String title, String artist) {
    bool same(SpotifyCanvasTrack t) => t.title == title && t.artist == artist;
    _cache.removeWhere((t, _) => same(t));
    _picked.removeWhere((t, _) => same(t));
  }

  static bool isClip(Uri? uri) =>
      uri != null && uri.fragment.startsWith(fragmentPrefix);

  /// Devuelve (inicio, largo) del fragmento, o null si no es un fragmento.
  static (Duration, Duration)? clipWindow(Uri uri) {
    if (!isClip(uri)) return null;
    final parts = uri.fragment.substring(fragmentPrefix.length).split(',');
    if (parts.length != 2) return null;
    final start = int.tryParse(parts[0]);
    final length = int.tryParse(parts[1]);
    if (start == null || length == null || length <= 0) return null;
    return (Duration(milliseconds: start), Duration(milliseconds: length));
  }

  Future<Uri?> resolve(SpotifyCanvasTrack track) {
    if (track.title.trim().isEmpty || track.artist.trim().isEmpty) {
      return Future.value(null);
    }
    final cached = _cache[track];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      return Future.value(cached.url);
    }
    return _inFlight.putIfAbsent(track, () async {
      Uri? url;
      var failed = false;
      try {
        url = await _resolveUncached(track).timeout(
          const Duration(seconds: 25),
        );
      } on Object catch (error) {
        clipLog('ERROR ${track.artist} - ${track.title}: $error');
        failed = true;
      } finally {
        _inFlight.remove(track);
      }
      _cache[track] = _CachedClip(
        url,
        DateTime.now().add(
          failed
              ? const Duration(minutes: 1)
              : url == null
              ? const Duration(minutes: 20)
              // Las direcciones de YouTube vencen; se renuevan antes.
              : const Duration(hours: 2),
        ),
      );
      if (_cache.length > 60) _cache.remove(_cache.keys.first);
      return url;
    });
  }

  Future<Uri?> _resolveUncached(SpotifyCanvasTrack track) async {
    final search = _search;
    clipLog('Buscar clip: ${track.artist} - ${track.title} (search=${search.runtimeType})');
    if (search is! YouTubeMusicCatalogSearch) return null;
    // Lo que eligió el usuario para esta canción.
    final choices = GhostVideoChoices.instance;
    await choices.load();
    final choice = choices.choiceFor(track.title, track.artist);
    if (choice == ghostNoVideo) {
      clipLog('Sin video (elegido)');
      return null;
    }
    if (choice != null) {
      clipLog('Video elegido por el usuario: $choice');
      return _clipFor(track, choice, track.duration);
    }
    // El video oficial que YouTube Music liga a la canción (botón
    // "Canción / Video"): es el correcto sin adivinar.
    final trackId = choices.trackIdFor(track.title, track.artist);
    if (trackId != null && search is InnerTubeSearchService) {
      try {
        final official = await search.officialVideoIdFor(trackId);
        if (official != null) {
          clipLog('Video oficial de YouTube Music: $official');
          return _clipFor(track, official, track.duration);
        }
      } on Object catch (error) {
        clipLog('Video oficial: $error');
      }
    }

    final title = cleanVisualTrackTitle(track.title);
    final artist = primaryVisualArtist(track.artist);
    if (title.isEmpty || artist.isEmpty) return null;

    final catalog = search as YouTubeMusicCatalogSearch;
    final videos = await catalog.searchVideos('$artist $title', limit: 10);
    clipLog('Videos encontrados: ${videos.length} ${videos.take(4).map((v) => '${v.videoId}:${v.title}').join(' | ')}');
    var picked = _pickVideo(videos, title, track.artist, track.duration);
    // Si lo mejor no parece el video oficial, se busca otra vez pidiéndolo.
    if (picked == null || picked.$2 < 70) {
      try {
        final more = await catalog.searchVideos(
          '$artist $title official video',
          limit: 10,
        );
        final second = _pickVideo(more, title, track.artist, track.duration);
        if (second != null && (picked == null || second.$2 > picked.$2)) {
          picked = second;
        }
      } on Object catch (error) {
        clipLog('Segunda busqueda fallo: $error');
      }
    }
    final video = picked?.$1;
    if (video == null) {
      clipLog('Ningun video coincide');
      return null;
    }
    clipLog('Video elegido ${video.videoId} ${video.title}');
    return _clipFor(track, video.videoId, video.duration ?? track.duration);
  }

  /// Arma el fragmento de ~10 s de un video.
  Future<Uri?> _clipFor(
    SpotifyCanvasTrack track,
    String videoId,
    Duration length,
  ) async {
    final resolved = await _playback.resolve(
      videoId,
      requireMuxedVideo: true,
    );

    // Un pedazo de la parte central del video (no el inicio, que suele ser
    // una intro o pantalla negra).
    var start = Duration(
      milliseconds: (length.inMilliseconds * 0.32).round(),
    );
    if (length > Duration.zero) {
      final latest = length - clipLength - const Duration(seconds: 3);
      if (start > latest) start = latest;
    }
    if (start < const Duration(seconds: 8)) {
      start = length > const Duration(seconds: 30)
          ? const Duration(seconds: 8)
          : Duration.zero;
    }
    _picked[track] = (videoId, start);
    if (_picked.length > 60) _picked.remove(_picked.keys.first);
    final uri = resolved.uri.replace(
      fragment:
          '$fragmentPrefix${start.inMilliseconds},${clipLength.inMilliseconds}',
    );
    headersByUrl[uri.removeFragment().toString()] = resolved.headers;
    // Para las marcas de SponsorBlock en la barra del video.
    videoIdByUrl[uri.removeFragment().toString()] = videoId;
    if (videoIdByUrl.length > 40) videoIdByUrl.remove(videoIdByUrl.keys.first);
    clipLog('Clip listo ${uri.host} inicio=${start.inSeconds}s headers=${resolved.headers.keys.join(',')}');
    if (headersByUrl.length > 40) headersByUrl.remove(headersByUrl.keys.first);
    return uri;
  }

  static final RegExp _officialWords = RegExp(
    r'official\s*(music\s*)?video|video\s*oficial|videoclip|music\s*video|\(mv\)|\bm/v\b',
  );
  static final RegExp _lyricWords = RegExp(
    r'lyric|letra|karaoke|sub\s*español|sub\s*espanol|subtitulad|traducid|traduccion|traducción|\bsub\b',
  );
  static final RegExp _otherVersionWords = RegExp(
    r'\baudio\b|visuali[sz]er|\b8d\b|slowed|sped\s*up|speed\s*up|reverb|\bcover\b|remix|\blive\b|en\s*vivo|ac[uú]stic|acoustic|instrumental|nightcore|tiktok|reacci[oó]n|reaction|tutorial|loop|1\s*hora|1\s*hour',
  );

  /// Cosas que nunca son el video original: parodias, caricaturas, fans…
  static final RegExp _neverWords = RegExp(
    r'parod|peppa|cartoon|caricatura|animaci[oó]n|animation|fan\s*made|fanmade|\bmeme\b|\bbut\b|pero\s+es|\bai\b|\bia\b|minecraft|roblox|fortnite|gacha|piano|guitar|guitarra|drum|bater[ií]a|dance\s*cover|choreograph|coreograf|kids|niños|ninos|\bmashup\b|\bvs\b',
  );

  /// Nombres de cada artista de la canción, sin espacios ni signos, para
  /// compararlos con el canal que subió el video.
  static List<String> _artistKeys(String artist) {
    final keys = <String>{};
    for (final part in artist.split(
      RegExp(
        r'(?:\s*[,;&]\s*|\s+(?:featuring|feat\.?|ft\.?|x|y|and|con)\s+)',
        caseSensitive: false,
      ),
    )) {
      final key = normalVisualText(
        part.replaceFirst(RegExp(r'\s*-\s*Topic$', caseSensitive: false), ''),
      ).replaceAll(' ', '');
      if (key.isNotEmpty) keys.add(key);
    }
    return keys.toList(growable: false);
  }

  /// ¿Lo subió el artista (su canal, su VEVO)?
  static bool _uploadedByArtist(InnerTubeSong video, List<String> keys) {
    for (final channel in video.artists) {
      final name = normalVisualText(channel).replaceAll(' ', '');
      if (name.isEmpty) continue;
      for (final key in keys) {
        if (name == key) return true;
        if (key.length >= 4 && name.contains(key)) return true;
        if (name == '${key}vevo' || name == '${key}official') return true;
      }
    }
    return false;
  }

  /// Elige el video original. Solo vale un video que subió el propio
  /// artista (su canal o su VEVO), o uno que diga "official video" con el
  /// nombre del artista en el título. Parodias, caricaturas, videos de letra
  /// o traducidos quedan fuera; si no hay uno bueno no se pone video (se
  /// queda la carátula). Devuelve el video y su puntaje.
  (InnerTubeSong, int)? _pickVideo(
    List<InnerTubeSong> videos,
    String title,
    String artist,
    Duration trackDuration,
  ) {
    final wantedTitle = normalVisualText(title);
    final rawTrackTitle = title.toLowerCase();
    final keys = _artistKeys(artist);
    if (keys.isEmpty) return null;

    bool titleMatches(InnerTubeSong video) {
      final found = normalVisualText(cleanVisualTrackTitle(video.title));
      return wantedTitle.isNotEmpty &&
          (sameVisualTitle(title, video.title) ||
              found.contains(wantedTitle) ||
              normalVisualText(video.title).contains(wantedTitle));
    }

    bool artistInTitle(InnerTubeSong video) {
      final compact = normalVisualText(video.title).replaceAll(' ', '');
      return keys.any((key) => key.length >= 3 && compact.contains(key));
    }

    (InnerTubeSong, int)? best;
    for (final (index, video) in videos.indexed) {
      if (!titleMatches(video)) continue;
      final lower = video.title.toLowerCase();
      final channels = video.artists.join(' ').toLowerCase();
      final never = _neverWords.firstMatch(lower)?.group(0);
      if (never != null && !rawTrackTitle.contains(never)) continue;
      if (_lyricWords.hasMatch(lower) && !_lyricWords.hasMatch(rawTrackTitle)) {
        continue;
      }
      final other = _otherVersionWords.firstMatch(lower)?.group(0);
      if (other != null && !rawTrackTitle.contains(other)) continue;

      final byArtist = _uploadedByArtist(video, keys);
      final official = _officialWords.hasMatch(lower);
      // Sin ser del artista, solo se acepta un "official video" que nombre
      // al artista (videos subidos por la disquera).
      if (!byArtist && !(official && artistInTitle(video))) continue;

      final length = video.duration;
      if (length != null && trackDuration > Duration.zero) {
        final diff = (length - trackDuration).inSeconds.abs();
        // Otra versión (extendida, cortada, compilación…).
        if (diff > (byArtist ? 120 : 45)) continue;
      }

      var score = 40;
      if (byArtist) score += 40;
      if (official) score += 30;
      if (channels.contains('vevo')) score += 15;
      // Con puntajes iguales gana el que YouTube puso más arriba.
      score -= index;
      if (best == null || score > best.$2) best = (video, score);
    }
    return best;
  }
}

class _CachedClip {
  const _CachedClip(this.url, this.expires);

  final Uri? url;
  final DateTime expires;
}

/// El audio para compartir la carátula con sonido.
class GhostShareAudio {
  const GhostShareAudio({
    required this.uri,
    required this.headers,
    required this.start,
    this.extension,
  });

  final Uri uri;
  final Map<String, String> headers;
  final Duration start;

  /// Extensión del archivo (".m4a", ".webm"…); null = se deduce.
  final String? extension;
}
