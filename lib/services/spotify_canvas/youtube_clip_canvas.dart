import 'dart:async';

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

  final YouTubeMusicSearch _search;
  final InnerTubePlaybackService _playback;
  final Map<SpotifyCanvasTrack, _CachedClip> _cache = {};
  final Map<SpotifyCanvasTrack, Future<Uri?>> _inFlight = {};

  /// Video elegido para cada canción y desde dónde empieza el fragmento.
  final Map<SpotifyCanvasTrack, (String, Duration)> _picked = {};

  /// Para compartir como video: un MP4 que se puede bajar completo (en
  /// iPhone el Canvas usa HLS, que no se puede bajar ni editar) y, si ese
  /// MP4 no trae sonido, el audio del mismo video aparte.
  Future<GhostShareStreams?> resolveShare(SpotifyCanvasTrack track) async {
    await resolve(track);
    final picked = _picked[track];
    if (picked == null) return null;
    final (videoId, start) = picked;
    final video = await _playback.resolve(
      videoId,
      requireMuxedVideo: true,
      forShare: true,
    );
    clipLog('Compartir: video itag=${video.format.itag} audio=${video.format.hasAudio}');
    Uri? audioUri;
    var audioHeaders = const <String, String>{};
    if (!video.format.hasAudio) {
      try {
        final audio = await _playback.resolve(videoId, requireAudioOnly: true);
        audioUri = audio.uri;
        audioHeaders = audio.headers;
      } on Object catch (error) {
        clipLog('Compartir: sin audio aparte: $error');
      }
    }
    return GhostShareStreams(
      video: video.uri,
      videoHeaders: video.headers,
      audio: audioUri,
      audioHeaders: audioHeaders,
      start: start,
    );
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
    final title = cleanVisualTrackTitle(track.title);
    final artist = primaryVisualArtist(track.artist);
    if (title.isEmpty || artist.isEmpty) return null;

    final catalog = search as YouTubeMusicCatalogSearch;
    final videos = await catalog.searchVideos('$artist $title', limit: 10);
    clipLog('Videos encontrados: ${videos.length} ${videos.take(4).map((v) => '${v.videoId}:${v.title}').join(' | ')}');
    var picked = _pickVideo(videos, title, track.artist, track.duration);
    // Si lo mejor no parece el video oficial, se busca otra vez pidiéndolo.
    if (picked == null || picked.$2 < 30) {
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

    final resolved = await _playback.resolve(
      video.videoId,
      requireMuxedVideo: true,
    );

    final length = video.duration ?? track.duration;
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
    _picked[track] = (video.videoId, start);
    if (_picked.length > 60) _picked.remove(_picked.keys.first);
    final uri = resolved.uri.replace(
      fragment:
          '$fragmentPrefix${start.inMilliseconds},${clipLength.inMilliseconds}',
    );
    headersByUrl[uri.removeFragment().toString()] = resolved.headers;
    clipLog('Clip listo ${uri.host} inicio=${start.inSeconds}s headers=${resolved.headers.keys.join(',')}');
    if (headersByUrl.length > 40) headersByUrl.remove(headersByUrl.keys.first);
    return uri;
  }

  static final RegExp _officialWords = RegExp(
    r'official\s*(music\s*)?video|video\s*oficial|videoclip|music\s*video|\(mv\)|\bm/v\b',
  );
  static final RegExp _lyricWords = RegExp(
    r'lyric|letra|karaoke|sub\s*español|subtitulad',
  );
  static final RegExp _otherVersionWords = RegExp(
    r'\baudio\b|visuali[sz]er|\b8d\b|slowed|sped\s*up|speed\s*up|reverb|\bcover\b|remix|\blive\b|en\s*vivo|ac[uú]stic|acoustic|instrumental|nightcore|tiktok|reacci[oó]n|reaction|tutorial|loop|1\s*hora|1\s*hour',
  );

  /// Elige el video con mejor puntaje: el oficial arriba; videos de letra,
  /// "audio", visualizer, en vivo, covers, etc. abajo. Devuelve el video y
  /// su puntaje.
  (InnerTubeSong, int)? _pickVideo(
    List<InnerTubeSong> videos,
    String title,
    String artist,
    Duration trackDuration,
  ) {
    final wantedTitle = normalVisualText(title);
    final rawTrackTitle = title.toLowerCase();

    bool titleMatches(InnerTubeSong video) {
      final found = normalVisualText(cleanVisualTrackTitle(video.title));
      return wantedTitle.isNotEmpty &&
          (sameVisualTitle(title, video.title) ||
              found.contains(wantedTitle) ||
              normalVisualText(video.title).contains(wantedTitle));
    }

    bool artistMatches(InnerTubeSong video) =>
        video.artists.any((name) => sameVisualArtist(artist, name)) ||
        normalVisualText(video.title).contains(
          normalVisualText(primaryVisualArtist(artist)),
        );

    (InnerTubeSong, int)? best;
    for (final (index, video) in videos.indexed) {
      if (!titleMatches(video)) continue;
      final lower = video.title.toLowerCase();
      var score = 0;
      if (artistMatches(video)) score += 40;
      if (_officialWords.hasMatch(lower)) score += 30;
      if (video.artists.any((name) => name.toLowerCase().contains('vevo'))) {
        score += 15;
      }
      if (_lyricWords.hasMatch(lower) && !_lyricWords.hasMatch(rawTrackTitle)) {
        score -= 70;
      }
      final other = _otherVersionWords.firstMatch(lower)?.group(0);
      if (other != null && !rawTrackTitle.contains(other)) score -= 45;
      final length = video.duration;
      if (length != null && trackDuration > Duration.zero) {
        final diff = (length - trackDuration).inSeconds.abs();
        if (diff > 90) score -= 15;
      }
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

/// Lo necesario para armar el video de compartir.
class GhostShareStreams {
  const GhostShareStreams({
    required this.video,
    required this.videoHeaders,
    required this.audio,
    required this.audioHeaders,
    required this.start,
  });

  final Uri video;
  final Map<String, String> videoHeaders;
  final Uri? audio;
  final Map<String, String> audioHeaders;
  final Duration start;
}
