import 'dart:async';

import '../../features/music/domain/entities/track_info.dart';
import '../../features/sound/ghost_audio_sources.dart';
import '../../features/sound/ghost_flac_resolver.dart';
import '../../features/sound/ghost_sound.dart';
import '../youtube_music/playback/innertube_playback_service.dart';
import '../youtube_music/playback/innertube_video_id.dart';
import 'audio_stream_resolver.dart';

/// Application adapter for the Dart-only InnerTube playback engine.
final class InnerTubeAudioResolver
    implements
        AudioStreamResolver,
        ContinuationAwareAudioStreamResolver,
        FallbackAwareAudioStreamResolver {
  InnerTubeAudioResolver(
    this._playback, {
    this.disposePlaybackService = false,
    this.findYouTubeVideoId,
  });

  final InnerTubePlaybackService _playback;

  /// Busca en YouTube el video de una canción HiFi (que no trae id de
  /// YouTube) para poder sonar en AAC cuando el FLAC no responde.
  final Future<String?> Function(TrackInfo track)? findYouTubeVideoId;
  final bool disposePlaybackService;
  bool _disposed = false;

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) =>
      resolveWithMode(track);

  @override
  Future<AudioStreamResolution> resolveWhileCurrent(
    TrackInfo track, {
    AudioResolverContinuationCallback? shouldContinue,
  }) => resolveWithMode(track, shouldContinue: shouldContinue);

  @override
  Future<AudioStreamResolution> resolveWithMode(
    TrackInfo track, {
    AudioResolutionMode mode = AudioResolutionMode.primaryThenFallback,
    AudioResolverFailureCallback? onResolverFailure,
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    if (_disposed) {
      throw const AudioStreamResolverException(
        'The InnerTube audio resolver is disposed.',
      );
    }
    if (mode != AudioResolutionMode.fallbackOnly) {
      final hifiFuture = GhostFlacResolver.instance.resolveForTrack(
        track,
        shouldContinue: shouldContinue,
      );
      // Se espera al HiFi solo un rato (Ajustes del Audio Lab). Si tarda
      // más, la canción arranca ya en Opus y el HiFi se sigue buscando por
      // detrás: cuando llega, la canción se pasa sola (con fundido).
      final waitMs = (GhostSoundSettings.instance.hifiWaitSeconds * 1000)
          .round();
      AudioStreamResolution? hifiResolved;
      try {
        hifiResolved = await hifiFuture.timeout(
          Duration(milliseconds: waitMs),
        );
      } on TimeoutException {
        unawaited(
          hifiFuture.then(
            (late) {
              if (late != null && late.isUsable) {
                GhostFlacResolver.instance.announceLateHiFi(track);
              }
            },
            onError: (Object _) {},
          ),
        );
      }
      if (hifiResolved != null && hifiResolved.isUsable) {
        return hifiResolved;
      }
    }
    final directMonoId = GhostFlacResolver.extractMonochromeTrackId(track);
    String? youtubeForHiFi;
    if (directMonoId != null && findYouTubeVideoId != null) {
      // El FLAC no respondió: se busca la misma canción en YouTube para que
      // suene de todos modos (antes se mandaba el FLAC caído y la canción
      // no cargaba, regresando a la anterior).
      // Dos intentos (la búsqueda a veces tarda o falla una vez).
      for (var attempt = 0; attempt < 2 && youtubeForHiFi == null; attempt++) {
        try {
          youtubeForHiFi = await findYouTubeVideoId!(
            track,
          ).timeout(Duration(seconds: attempt == 0 ? 8 : 10));
        } on Object {
          youtubeForHiFi = null;
        }
        if (shouldContinue != null && !shouldContinue()) break;
      }
      if (shouldContinue != null && !shouldContinue()) {
        throw const AudioStreamResolverException(
          'Audio stream resolution was superseded.',
        );
      }
    }
    if (directMonoId != null && youtubeForHiFi == null) {
      // (dic 2026) Monochrome ya no entrega el audio directo a otras apps
      // (pide una verificación en su página), así que mandar su enlace
      // dejaba la canción sin sonar. Si no hay FLAC ni se encontró en Opus,
      // se avisa del error y el reproductor sigue con la siguiente.
      if (mode == AudioResolutionMode.fallbackOnly ||
          !GhostFlacResolver.monochromeDirectStillWorks ||
          !GhostAudioSources.instance.hasEnabledMonochrome) {
        throw const AudioStreamResolverException(
          'No se encontró esta canción en HiFi ni en Opus.',
        );
      }
      final rawUrl = '${GhostFlacResolver.monochromeBaseUrl}/track/$directMonoId';
      final proxiedUrl = await GhostFlacResolver.instance
          .wrapStreamUrlForLocalProxy(rawUrl, extension: 'flac');
      return AudioStreamResolution(
        source: AudioStreamSource.innerTube,
        streamUrl: proxiedUrl,
        streamExtension: 'flac',
        streamMimeType: 'audio/flac',
        videoId: track.id.isEmpty ? 'hifi:$directMonoId' : track.id,
        formatId: 'monochrome-flac-lossless',
        codec: 'flac',
        bitrate: 1411000,
        sampleRate: 44100,
        channels: 2,
        clientProfileKey: 'monochrome-flac-lossless',
        expiresAt: DateTime.now().add(const Duration(minutes: 45)),
      );
    }
    final sourceReference = track.url.trim();
    final idReference = track.id.trim();
    final reference = youtubeForHiFi ??
        (InnerTubeVideoId.extract(sourceReference) != null
            ? sourceReference
            : idReference);
    if (InnerTubeVideoId.extract(reference) == null) {
      throw const AudioStreamResolverException(
        'InnerTube requires a YouTube URL or video ID.',
      );
    }
    final source = mode == AudioResolutionMode.fallbackOnly
        ? AudioStreamSource.innerTubeFallback
        : AudioStreamSource.innerTube;
    try {
      final previousProfile = track.streamClientProfileKey?.trim();
      final resolved = await _playback.resolve(
        reference,
        skipPrimary: mode == AudioResolutionMode.fallbackOnly,
        excludedProfileKeys:
            mode == AudioResolutionMode.fallbackOnly &&
                previousProfile != null &&
                previousProfile.isNotEmpty
            ? <String>{previousProfile}
            : const <String>{},
        shouldContinue: shouldContinue,
      );
      return AudioStreamResolution(
        source: source,
        streamUrl: resolved.uri.toString(),
        streamExtension: resolved.extension,
        streamMimeType: resolved.format.mimeType,
        httpHeaders: resolved.headers,
        // Una canción HiFi conserva su id para que el reproductor la siga
        // reconociendo como la misma.
        videoId: youtubeForHiFi != null && track.id.isNotEmpty
            ? track.id
            : resolved.videoId,
        formatId: resolved.format.itag.toString(),
        codec: resolved.codec,
        // A muxed format's bitrate includes video, so it cannot be shown as
        // the quality of its audio track.
        bitrate:
            resolved.format.isAudioOnly && resolved.format.effectiveBitrate > 0
            ? resolved.format.effectiveBitrate
            : null,
        sampleRate: resolved.format.audioSampleRate,
        channels: resolved.format.audioChannels,
        clientProfileKey: resolved.profile.key,
        expiresAt: resolved.expiresAt,
      );
    } catch (error) {
      onResolverFailure?.call(source, error);
      if (error is AudioStreamResolverException) rethrow;
      throw AudioStreamResolverException(
        'InnerTube could not resolve a playable audio stream.',
        cause: error,
      );
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (disposePlaybackService) await _playback.dispose();
  }
}
