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

    final videos = await (search as YouTubeMusicCatalogSearch).searchVideos(
      '$artist $title',
      limit: 8,
    );
    clipLog('Videos encontrados: ${videos.length} ${videos.take(4).map((v) => '${v.videoId}:${v.title}').join(' | ')}');
    final video = _pickVideo(videos, title, track.artist);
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
    final uri = resolved.uri.replace(
      fragment:
          '$fragmentPrefix${start.inMilliseconds},${clipLength.inMilliseconds}',
    );
    headersByUrl[uri.removeFragment().toString()] = resolved.headers;
    clipLog('Clip listo ${uri.host} inicio=${start.inSeconds}s headers=${resolved.headers.keys.join(',')}');
    if (headersByUrl.length > 40) headersByUrl.remove(headersByUrl.keys.first);
    return uri;
  }

  InnerTubeSong? _pickVideo(
    List<InnerTubeSong> videos,
    String title,
    String artist,
  ) {
    bool titleMatches(InnerTubeSong video) {
      final found = normalVisualText(cleanVisualTrackTitle(video.title));
      final wanted = normalVisualText(title);
      return wanted.isNotEmpty &&
          (sameVisualTitle(title, video.title) || found.contains(wanted));
    }

    bool artistMatches(InnerTubeSong video) =>
        video.artists.any((name) => sameVisualArtist(artist, name)) ||
        normalVisualText(video.title).contains(
          normalVisualText(primaryVisualArtist(artist)),
        );

    for (final video in videos) {
      if (titleMatches(video) && artistMatches(video)) return video;
    }
    for (final video in videos) {
      if (titleMatches(video)) return video;
    }
    return null;
  }
}

class _CachedClip {
  const _CachedClip(this.url, this.expires);

  final Uri? url;
  final DateTime expires;
}
