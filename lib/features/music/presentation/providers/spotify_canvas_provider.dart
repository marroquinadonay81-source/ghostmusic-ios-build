import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/spotify_canvas/clip_debug_log.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/spotify_canvas/youtube_clip_canvas.dart';
import 'music_providers.dart';

final spotifyCanvasResolverProvider = Provider<SpotifyCanvasResolver>(
  (ref) => SpotifyCanvasResolver(),
);

/// Canvas al estilo Spotify: un fragmento de ~10 s del video musical.
/// (El servicio que daba el Canvas original de Spotify ya no funciona.)
final youtubeClipCanvasResolverProvider = Provider<YouTubeClipCanvasResolver>(
  (ref) => YouTubeClipCanvasResolver(
    search: ref.watch(youtubeMusicSearchProvider),
    playback: ref.watch(innerTubePlaybackServiceProvider),
  ),
);

final spotifyCanvasUrlProvider = FutureProvider.autoDispose
    .family<Uri?, SpotifyCanvasTrack>((ref, track) async {
      clipLog('Proveedor: ${track.artist} - ${track.title} dur=${track.duration}');
      if (track.duration <= Duration.zero) {
        // Native desktop decoders may publish title/artist before duration,
        // or never report duration for some streams. Allow the latter too,
        // while avoiding two requests when metadata arrives during startup.
        final ready = Completer<void>();
        final timer = Timer(const Duration(milliseconds: 400), ready.complete);
        ref.onDispose(() {
          timer.cancel();
          if (!ready.isCompleted) ready.complete();
        });
        await ready.future;
        if (!ref.mounted) return null;
      }
      return ref.read(youtubeClipCanvasResolverProvider).resolve(track);
    });
