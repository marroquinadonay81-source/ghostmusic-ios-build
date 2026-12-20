import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/errors/app_exception.dart';
import '../../core/utils/image_source.dart';
import '../../core/utils/safe_file_name.dart';
import '../../features/music/data/models/download_result_model.dart';
import '../../features/music/domain/entities/download_options.dart';
import '../../features/music/domain/entities/download_result.dart';
import '../../features/music/domain/entities/track_info.dart';
import '../../features/sound/ghost_flac_resolver.dart';
import '../../features/sound/ghost_opus_caf.dart';
import '../../features/sound/ghost_sound.dart';
import '../youtube_music/innertube_search_service.dart';
import '../youtube_music/playback/innertube_playback_service.dart';
import '../youtube_music/playback/innertube_video_id.dart';
import 'downloader_service.dart';
import 'http_audio_transfer.dart';

/// Downloader and metadata adapter backed only by InnerTube and `dart:io`.
final class InnerTubeDownloadService
    implements DownloaderService, CancellableDownloaderService {
  InnerTubeDownloadService({
    required this.playback,
    required this.catalog,
    HttpAudioTransfer? transfer,
    this.maxStreamRefreshes = 2,
    this.disposePlaybackService = false,
  }) : _transfer = transfer ?? HttpAudioTransfer() {
    if (maxStreamRefreshes < 0) {
      throw ArgumentError.value(
        maxStreamRefreshes,
        'maxStreamRefreshes',
        'Must not be negative.',
      );
    }
  }

  static const Uuid _uuid = Uuid();
  static const int _maximumCdnChunkBytes = 8 * 1024 * 1024;
  static const Duration _cancelledTaskRetention = Duration(minutes: 5);

  final InnerTubePlaybackService playback;
  final YouTubeMusicSearch catalog;
  final HttpAudioTransfer _transfer;
  final int maxStreamRefreshes;
  final bool disposePlaybackService;
  final StreamController<DownloadProgress> _progress =
      StreamController<DownloadProgress>.broadcast(sync: true);
  final Set<String> _cancelledTaskIds = <String>{};
  final Map<String, Timer> _cancelledTaskTimers = <String, Timer>{};
  bool _disposed = false;

  @override
  Stream<DownloadProgress> get progressStream => _progress.stream;

  @override
  Future<void> initialize() async {
    _ensureActive();
  }

  @override
  Future<void> cancelDownload(String taskId) async {
    final normalizedTaskId = taskId.trim();
    if (normalizedTaskId.isEmpty || _disposed) return;
    _cancelledTaskIds.add(normalizedTaskId);
    _cancelledTaskTimers.remove(normalizedTaskId)?.cancel();
    _cancelledTaskTimers[normalizedTaskId] = Timer(_cancelledTaskRetention, () {
      _cancelledTaskIds.remove(normalizedTaskId);
      _cancelledTaskTimers.remove(normalizedTaskId);
    });
  }

  @override
  Future<TrackInfo> getInfo(String url) async {
    _ensureActive();
    final monoId = GhostFlacResolver.extractMonochromeTrackIdFromUrl(url);
    if (monoId != null) {
      return TrackInfo(
        id: 'hifi:$monoId',
        title: 'HiFi Track $monoId',
        artist: 'HiFi Lossless',
        url: '${GhostFlacResolver.monochromeBaseUrl}/track/$monoId',
        streamUrl: '${GhostFlacResolver.monochromeBaseUrl}/track/$monoId',
        streamExtension: 'flac',
        streamMimeType: 'audio/flac',
        streamCodec: 'flac',
        metadataSource: TrackMetadataSource.youtubeMusic,
      );
    }
    final videoId = InnerTubeVideoId.extract(url);
    if (videoId == null) {
      throw const DownloaderException(
        'La referencia no contiene un video de YouTube válido.',
        code: 'innertube_invalid_video',
      );
    }
    final lookup = catalog;
    if (lookup is YouTubeMusicTrackLookup) {
      final song = await (lookup as YouTubeMusicTrackLookup).getSong(
        videoId.value,
      );
      if (song != null) return _trackFromSong(song);
    }
    return TrackInfo(
      id: videoId.value,
      title: 'YouTube ${videoId.value}',
      artist: 'Desconocido',
      url: Uri.https('www.youtube.com', '/watch', <String, String>{
        'v': videoId.value,
      }).toString(),
      thumbnailUrl: youtubeThumbnailSourceForVideoId(videoId.value),
      metadataSource: TrackMetadataSource.youtube,
    );
  }

  @override
  Future<TrackInfo> getPlaybackInfo(String url) async {
    final metadata = await getInfo(url);
    final hifiResolved = await GhostFlacResolver.instance.resolveForTrack(
      metadata,
    );
    if (hifiResolved != null && hifiResolved.isUsable) {
      return metadata.copyWith(
        streamUrl: hifiResolved.streamUrl,
        streamExtension: hifiResolved.streamExtension,
        streamMimeType: hifiResolved.streamMimeType,
        streamSource: 'innerTube',
        streamFormatId: hifiResolved.formatId,
        streamCodec: hifiResolved.codec,
        streamBitrate: hifiResolved.bitrate,
        streamSampleRate: hifiResolved.sampleRate,
        streamChannels: hifiResolved.channels,
        streamClientProfileKey: hifiResolved.clientProfileKey,
        httpHeaders: hifiResolved.httpHeaders,
      );
    }
    final resolved = await playback.resolve(url);
    return metadata.copyWith(
      streamUrl: resolved.uri.toString(),
      streamExtension: resolved.extension,
      streamMimeType: resolved.format.mimeType,
      streamSource: 'innerTube',
      streamFormatId: resolved.format.itag.toString(),
      streamCodec: resolved.codec,
      streamBitrate:
          resolved.format.isAudioOnly && resolved.format.effectiveBitrate > 0
          ? resolved.format.effectiveBitrate
          : null,
      streamSampleRate: resolved.format.audioSampleRate,
      streamChannels: resolved.format.audioChannels,
      streamClientProfileKey: resolved.profile.key,
      httpHeaders: resolved.headers,
    );
  }

  @override
  Future<List<TrackInfo>> search(String query) async {
    _ensureActive();
    final direct = _directVideoReference(query);
    if (direct != null) return <TrackInfo>[await getInfo(direct.value)];
    final normalized = query.trim();
    if (normalized.isEmpty) return const <TrackInfo>[];
    final songs = await catalog.searchSongs(normalized);
    return List<TrackInfo>.unmodifiable(songs.map(_trackFromSong));
  }

  InnerTubeVideoId? _directVideoReference(String query) {
    final normalized = query.trim();
    // Plain eleven-letter search terms (for example, "traicionera") are not
    // necessarily video IDs. Digits and ID separators keep pasted bare IDs
    // fast while regular words continue through the music catalogue.
    final bareId = InnerTubeVideoId.tryParse(normalized);
    if (bareId != null && RegExp(r'[0-9_-]').hasMatch(normalized)) {
      return bareId;
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasScheme) return null;
    return InnerTubeVideoId.extract(normalized);
  }

  @override
  Future<DownloadResult> downloadAudio(
    String url,
    DownloadOptions options,
  ) async {
    if (!GhostOpusCaf.supported || GhostSoundSettings.instance.downloadM4a) {
      return _downloadAudio(url, options, opus: false);
    }
    // iPhone: primero en Opus (~160 kbps) y se pasa a CAF; si el formato no
    // está o el iPhone no lo puede leer, se baja en AAC como siempre.
    final DownloadResult first;
    try {
      first = await _downloadAudio(url, options, opus: true);
    } on DownloaderException catch (error) {
      // Si la descarga en Opus falla, se intenta una vez en AAC antes de
      // darla por perdida.
      if (error.code == 'download_cancelled') rethrow;
      debugPrint('[Descargas] Opus falló, se intenta en AAC: $error');
      return _downloadAudio(url, options, opus: false);
    }
    final path = first.filePath;
    if (!path.toLowerCase().endsWith('.webm')) return first;
    final caf = await GhostOpusCaf.convert(path);
    if (caf != null) {
      return DownloadResultModel.completed(
        sourceUrl: url,
        filePath: caf,
        mediaType: DownloadMediaType.audio,
      );
    }
    await _deleteFileBestEffort(path);
    return _downloadAudio(url, options, opus: false);
  }

  Future<DownloadResult> _downloadAudio(
    String url,
    DownloadOptions options, {
    required bool opus,
  }) async {
    _ensureActive();
    final requestedId = options.taskId?.trim();
    final taskId = requestedId == null || requestedId.isEmpty
        ? _uuid.v4()
        : requestedId;
    final destinationPaths = <String>{};

    try {
      _ensureTaskActive(taskId);
      _emit(
        DownloadProgress(
          taskId: taskId,
          url: url,
          status: DownloadProgressStatus.queued,
          progress: 0,
          message: 'Preparando descarga con InnerTube',
        ),
      );
      final requestedName = options.fileName?.trim();
      final isMonoUrl =
          GhostFlacResolver.extractMonochromeTrackIdFromUrl(url) != null;
      final optTitle = options.title?.trim() ?? '';
      final optArtist = options.artist?.trim() ?? '';
      final hasOptionMetadata =
          optTitle.isNotEmpty &&
          !optTitle.startsWith('YouTube ') &&
          optArtist.isNotEmpty &&
          optArtist.toLowerCase() != 'desconocido';
      final needMetadata =
          requestedName == null ||
          requestedName.isEmpty ||
          (!hasOptionMetadata &&
              (isMonoUrl || GhostSoundSettings.instance.hifiMultiSource));
      final fetchedMetadata = needMetadata ? await getInfo(url) : null;
      _ensureTaskActive(taskId);

      // Si getInfo(url) en iPhone devuelve 'YouTube <id>' / 'Desconocido'
      // (porque WEB_REMIX getSong devuelve null sin PO token), recuperamos el
      // título y artista reales desde options.title/artist o desde options.fileName.
      String resolvedTitle = hasOptionMetadata
          ? optTitle
          : (fetchedMetadata?.title.trim() ?? '');
      String resolvedArtist = hasOptionMetadata
          ? optArtist
          : (fetchedMetadata?.artist.trim() ?? '');
      if ((resolvedTitle.isEmpty ||
              resolvedTitle.startsWith('YouTube ') ||
              resolvedArtist.isEmpty ||
              resolvedArtist.toLowerCase() == 'desconocido') &&
          requestedName != null &&
          requestedName.isNotEmpty) {
        final cleaned = requestedName
            .replaceFirst(RegExp(r'\s*\[[0-9a-fA-F]{6,}\]\s*$'), '')
            .trim();
        final dashIndex = cleaned.indexOf(' - ');
        if (dashIndex > 0 && dashIndex + 3 < cleaned.length) {
          resolvedArtist = cleaned.substring(0, dashIndex).trim();
          resolvedTitle = cleaned.substring(dashIndex + 3).trim();
        }
      }
      final metadata = TrackInfo(
        id:
            fetchedMetadata?.id ??
            (isMonoUrl
                ? 'hifi:${GhostFlacResolver.extractMonochromeTrackIdFromUrl(url)}'
                : (InnerTubeVideoId.extract(url)?.value ?? url)),
        title: resolvedTitle.isNotEmpty ? resolvedTitle : 'Audio',
        artist: resolvedArtist.isNotEmpty ? resolvedArtist : 'Desconocido',
        url: url,
        duration: options.duration ?? fetchedMetadata?.duration,
        thumbnailUrl: fetchedMetadata?.thumbnailUrl,
        catalogThumbnailUrl: fetchedMetadata?.catalogThumbnailUrl,
        metadataSource:
            fetchedMetadata?.metadataSource ?? TrackMetadataSource.youtubeMusic,
      );

      if (isMonoUrl || GhostSoundSettings.instance.hifiMultiSource) {
        final hifiResolved = await GhostFlacResolver.instance.resolveForTrack(
          metadata,
          shouldContinue: () => !_disposed && !_isTaskCancelled(taskId),
        );
        if (hifiResolved != null && hifiResolved.isUsable) {
          _ensureTaskActive(taskId);
          final outputDirectory = Directory(options.outputDirectory);
          await outputDirectory.create(recursive: true);
          final baseName = safeFileName(
            requestedName == null || requestedName.isEmpty
                ? _defaultFileName(metadata)
                : requestedName,
          );
          final ext = (hifiResolved.streamExtension ?? 'flac')
              .trim()
              .replaceFirst('.', '');
          final destination = await _availableDestination(
            outputDirectory,
            baseName,
            ext.isEmpty ? 'flac' : ext,
          );
          destinationPaths.add(destination.path);
          final parsedUri = Uri.parse(hifiResolved.streamUrl);
          final upstreamParam = parsedUri.queryParameters['u'];
          // Tidal por pedazos (`ghosttidal://`) solo lo sabe armar el proxy
          // local: se baja por el proxy, no por la dirección de adentro.
          final downloadUri =
              (parsedUri.host == '127.0.0.1' &&
                  upstreamParam != null &&
                  upstreamParam.isNotEmpty &&
                  (upstreamParam.startsWith('http://') ||
                      upstreamParam.startsWith('https://')))
              ? Uri.parse(upstreamParam)
              : parsedUri;
          final stopwatch = Stopwatch()..start();
          _emit(
            DownloadProgress(
              taskId: taskId,
              url: url,
              status: DownloadProgressStatus.running,
              progress: null,
              message: 'Descargando en calidad HiFi / FLAC',
            ),
          );
          try {
          final result = await _transfer.download(
            uri: downloadUri,
            destination: destination,
            headers: hifiResolved.httpHeaders ?? const <String, String>{},
            isCancelled: () => _disposed || _isTaskCancelled(taskId),
            onProgress: (value) {
              if (_isTaskCancelled(taskId)) return;
              final fraction = value.fraction;
              _emit(
                DownloadProgress(
                  taskId: taskId,
                  url: url,
                  status: DownloadProgressStatus.running,
                  progress: fraction,
                  message: fraction == null
                      ? 'Descargando HiFi / FLAC'
                      : 'Descargando HiFi / FLAC '
                            '${(fraction * 100).toStringAsFixed(1)}%',
                  eta: _estimateEta(
                    stopwatch.elapsed,
                    value.transferredBytes,
                    value.totalBytes,
                  ),
                ),
              );
            },
          );
          _ensureTaskActive(taskId);
          stopwatch.stop();
          _emit(
            DownloadProgress(
              taskId: taskId,
              url: url,
              status: DownloadProgressStatus.completed,
              progress: 1,
              message: 'Descarga HiFi / FLAC completada',
            ),
          );
          return DownloadResultModel.completed(
            sourceUrl: url,
            filePath: result.file.path,
            mediaType: DownloadMediaType.audio,
          );
          } on Object catch (error) {
            // La fuente HiFi falló a medio camino: se baja de YouTube.
            if (_isExplicitTaskCancellation(taskId, error)) rethrow;
            debugPrint('[Descargas] HiFi falló, se usa YouTube: $error');
            await _deleteTransferArtifacts(<String>[destination.path]);
            destinationPaths.remove(destination.path);
          }
        }
      }

      // Canciones que vienen de otra fuente (HiFi, Monochrome…) no tienen
      // dirección de YouTube: se busca la misma canción en YouTube Music para
      // bajarla de ahí (antes fallaba con "Not a valid YouTube video").
      var streamUrl = url;
      if (InnerTubeVideoId.extract(url) == null) {
        final match = await _youtubeEquivalent(metadata);
        _ensureTaskActive(taskId);
        if (match == null) {
          throw const DownloaderException(
            'No se encontró esta canción en YouTube Music para descargarla.',
            code: 'no_youtube_match',
          );
        }
        streamUrl = match;
      }
      final excludedProfileKeys = <String>{};
      var resolved = await _resolveDownloadStream(
        streamUrl,
        excludedProfileKeys: excludedProfileKeys,
        opus: opus,
      );
      _ensureTaskActive(taskId);
      final outputDirectory = Directory(options.outputDirectory);
      await outputDirectory.create(recursive: true);
      final baseName = safeFileName(
        requestedName == null || requestedName.isEmpty
            ? _defaultFileName(metadata)
            : requestedName,
      );
      var destination = await _availableDestination(
        outputDirectory,
        baseName,
        resolved.extension,
      );
      destinationPaths.add(destination.path);
      final stopwatch = Stopwatch()..start();
      // 0 = como siempre, 1 = rangos por cabecera, 2 = de una sola vez.
      // Si YouTube rechaza una forma de pedir los pedazos, se prueba otra.
      var rangeMode = 0;

      for (var refresh = 0; ; refresh += 1) {
        _ensureTaskActive(taskId);
        _emit(
          DownloadProgress(
            taskId: taskId,
            url: url,
            status: DownloadProgressStatus.running,
            progress: null,
            message: refresh == 0
                ? 'Descargando con InnerTube (${resolved.profile.key})'
                : 'Continuando con ${resolved.profile.key}',
          ),
        );
        try {
          final result = await _transfer.download(
            uri: resolved.uri,
            destination: destination,
            headers: resolved.headers,
            rangePlan: _rangePlanFor(resolved, rangeMode),
            isCancelled: () => _disposed || _isTaskCancelled(taskId),
            onProgress: (value) {
              if (_isTaskCancelled(taskId)) return;
              final fraction = value.fraction;
              _emit(
                DownloadProgress(
                  taskId: taskId,
                  url: url,
                  status: DownloadProgressStatus.running,
                  progress: fraction,
                  message: fraction == null
                      ? 'Descargando con ${resolved.profile.key}'
                      : 'Descargando con ${resolved.profile.key} '
                            '${(fraction * 100).toStringAsFixed(1)}%',
                  eta: _estimateEta(
                    stopwatch.elapsed,
                    value.transferredBytes,
                    value.totalBytes,
                  ),
                ),
              );
            },
          );
          _ensureTaskActive(taskId);
          stopwatch.stop();
          _emit(
            DownloadProgress(
              taskId: taskId,
              url: url,
              status: DownloadProgressStatus.completed,
              progress: 1,
              message: 'Descarga completada con InnerTube',
            ),
          );
          return DownloadResultModel.completed(
            sourceUrl: url,
            filePath: result.file.path,
            mediaType: DownloadMediaType.audio,
          );
        } on HttpAudioTransferException catch (error) {
          if (!error.shouldRefreshUrl || refresh >= maxStreamRefreshes) {
            if (rangeMode < 2 && !_isTaskCancelled(taskId)) {
              rangeMode += 1;
              debugPrint(
                '[Descargas] ${resolved.profile.key} falló ($error); '
                'se prueba otra forma (modo $rangeMode)',
              );
              await _deletePartialTransferArtifacts(destination.path);
              continue;
            }
            rethrow;
          }
          // A CDN URL can expire or its PO token can rotate while the client
          // profile itself remains healthy. Refresh that same profile once;
          // only exclude it after the refreshed URL is rejected as well.
          if (refresh > 0) {
            excludedProfileKeys.add(resolved.profile.key);
          }
          final previousFormat = resolved.format;
          final previousExtension = resolved.extension;
          resolved = await _resolveDownloadStream(
            streamUrl,
            excludedProfileKeys: excludedProfileKeys,
            opus: opus,
          );
          if (resolved.format.itag != previousFormat.itag ||
              resolved.extension != previousExtension) {
            await _deletePartialTransferArtifacts(destination.path);
            if (resolved.extension != previousExtension) {
              destination = await _availableDestination(
                outputDirectory,
                baseName,
                resolved.extension,
              );
              destinationPaths.add(destination.path);
            }
          }
        }
      }
    } catch (error, stackTrace) {
      if (_isExplicitTaskCancellation(taskId, error)) {
        await _deleteTransferArtifacts(destinationPaths);
        Error.throwWithStackTrace(
          const DownloaderException(
            'Descarga cancelada.',
            code: 'download_cancelled',
          ),
          stackTrace,
        );
      }
      if (error is FileSystemException) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      _emit(
        DownloadProgress(
          taskId: taskId,
          url: url,
          status: DownloadProgressStatus.failed,
          message: 'No se pudo descargar: ${_displayError(error)}',
        ),
      );
      final wrapped = error is DownloaderException
          ? error
          : DownloaderException(
              'No se pudo descargar el audio con InnerTube.',
              code: 'innertube_download_failed',
              details: error,
            );
      Error.throwWithStackTrace(wrapped, stackTrace);
    } finally {
      _forgetTaskCancellation(taskId);
    }
  }

  bool _isTaskCancelled(String taskId) => _cancelledTaskIds.contains(taskId);

  bool _isExplicitTaskCancellation(String taskId, Object error) {
    if (_isTaskCancelled(taskId)) return true;
    return error is DownloaderException && error.code == 'download_cancelled';
  }

  void _ensureTaskActive(String taskId) {
    _ensureActive();
    if (_isTaskCancelled(taskId)) {
      throw const DownloaderException(
        'Descarga cancelada.',
        code: 'download_cancelled',
      );
    }
  }

  void _forgetTaskCancellation(String taskId) {
    _cancelledTaskIds.remove(taskId);
    _cancelledTaskTimers.remove(taskId)?.cancel();
  }

  Future<void> _deletePartialTransferArtifacts(String destinationPath) async {
    await _deleteFileBestEffort('$destinationPath.part');
    await _deleteFileBestEffort('$destinationPath.part.if-range');
  }

  Future<void> _deleteTransferArtifacts(Iterable<String> paths) async {
    for (final path in paths) {
      await _deleteFileBestEffort(path);
      await _deletePartialTransferArtifacts(path);
    }
  }

  Future<void> _deleteFileBestEffort(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Cancellation cleanup is best effort and must retain the original
      // cancellation result if another process briefly holds an artifact.
    }
  }

  /// Busca en YouTube Music la misma canción (título, artista y duración
  /// parecidos) y devuelve su dirección.
  Future<String?> _youtubeEquivalent(TrackInfo track) async {
    String norm(String text) => text
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
        .replaceAll(RegExp(r'\b(feat|ft)\..*$'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9áéíóúñü ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final title = norm(track.title);
    if (title.isEmpty || track.title == 'Audio') return null;
    final artist = track.artist == 'Desconocido' ? '' : track.artist.trim();
    final firstArtist = norm(artist.split(RegExp(r'[,&]')).first);
    try {
      final results = await search(
        artist.isEmpty ? track.title : '${track.title} $artist',
      );
      String? fallback;
      for (final candidate in results.take(8)) {
        if (InnerTubeVideoId.extract(candidate.url) == null) continue;
        final gotTitle = norm(candidate.title);
        final titleOk =
            gotTitle == title ||
            gotTitle.startsWith(title) ||
            title.startsWith(gotTitle);
        if (!titleOk) continue;
        final gotArtist = norm(candidate.artist);
        final artistOk =
            firstArtist.isEmpty ||
            gotArtist.contains(firstArtist) ||
            firstArtist.contains(gotArtist);
        final want = track.duration;
        final got = candidate.duration;
        final durationOk =
            want == null ||
            got == null ||
            (want - got).abs() <= const Duration(seconds: 10);
        if (artistOk && durationOk) return candidate.url;
        fallback ??= artistOk ? candidate.url : null;
      }
      return fallback;
    } on Object catch (error) {
      debugPrint('[Descargas] búsqueda en YouTube falló: $error');
      return null;
    }
  }

  Future<InnerTubeResolvedAudio> _resolveDownloadStream(
    String url, {
    required Set<String> excludedProfileKeys,
    bool opus = false,
  }) async {
    if (opus) {
      try {
        final resolved = await runZoned(
          () => playback.resolve(
            url,
            requireAudioOnly: true,
            excludedProfileKeys: {
              ...excludedProfileKeys,
              GhostOpusCaf.resolveMarker,
            },
          ),
          zoneValues: {GhostOpusCaf.zoneKey: true},
        );
        return resolved;
      } on Object catch (error) {
        debugPrint('[GhostOpus] sin Opus, se usa AAC: $error');
      }
    }
    if (GhostSoundSettings.instance.downloadM4a) {
      // Descargas en M4A (AAC): el mismo audio que se usa para compartir.
      try {
        return await playback.resolve(
          url,
          requireAudioOnly: true,
          forShare: true,
          excludedProfileKeys: excludedProfileKeys,
        );
      } on Object catch (error) {
        debugPrint('[Descargas] sin M4A, se usa el formato normal: $error');
      }
    }
    try {
      return await playback.resolve(
        url,
        requireAudioOnly: true,
        excludedProfileKeys: excludedProfileKeys,
      );
    } on InnerTubePlaybackException catch (error) {
      // Prefer a compact audio-only representation. Some SDK-less clients
      // expose only a direct muxed MP4 (for example itag 18) under current GVS
      // enforcement; use it only after a playable response proves that this
      // is specifically an audio-only availability issue.
      if (!error.canRetryWithMuxed) rethrow;
      return playback.resolve(
        url,
        requireAudioOnly: false,
        excludedProfileKeys: excludedProfileKeys,
      );
    }
  }

  /// Forma de pedir el audio según el intento (ver rangeMode).
  HttpAudioRangePlan? _rangePlanFor(InnerTubeResolvedAudio resolved, int mode) {
    final plan = _googleVideoRangePlan(resolved);
    if (plan == null || mode == 0) return plan;
    if (mode >= 2) return null;
    return HttpAudioRangePlan(
      totalBytes: plan.totalBytes,
      maximumChunkBytes: plan.maximumChunkBytes,
      transport: plan.transport == HttpAudioRangeTransport.header
          ? HttpAudioRangeTransport.queryParameter
          : HttpAudioRangeTransport.header,
    );
  }

  HttpAudioRangePlan? _googleVideoRangePlan(InnerTubeResolvedAudio resolved) {
    final host = resolved.uri.host.trim().toLowerCase();
    if (host != 'googlevideo.com' && !host.endsWith('.googlevideo.com')) {
      return null;
    }
    final totalBytes =
        resolved.probe.contentLength ??
        resolved.format.contentLength ??
        int.tryParse(resolved.uri.queryParameters['clen'] ?? '');
    if (totalBytes == null || totalBytes <= 0) {
      return null;
    }
    final mediaClient =
        resolved.uri.queryParameters['c'] ?? resolved.profile.clientName;
    final usesHeaderRange = mediaClient.trim().toUpperCase().startsWith(
      'ANDROID',
    );
    return HttpAudioRangePlan(
      totalBytes: totalBytes,
      maximumChunkBytes: _maximumCdnChunkBytes,
      transport: usesHeaderRange
          ? HttpAudioRangeTransport.header
          : HttpAudioRangeTransport.queryParameter,
    );
  }

  TrackInfo _trackFromSong(InnerTubeSong song) => TrackInfo(
    id: song.videoId,
    title: song.title,
    artist: song.artist.isEmpty ? 'Desconocido' : song.artist,
    artists: song.artists,
    artistBrowseIds: song.artistBrowseIds,
    album: song.album,
    albumBrowseId: song.albumBrowseId,
    duration: song.duration,
    thumbnailUrl:
        youtubeThumbnailSourceForVideoId(song.videoId) ?? song.thumbnailUrl,
    catalogThumbnailUrl: song.thumbnailUrl,
    url: song.watchUri.toString(),
    metadataSource: TrackMetadataSource.youtubeMusic,
  );

  String _defaultFileName(TrackInfo track) {
    final artist = track.artist.trim();
    final title = track.title.trim();
    if (artist.isNotEmpty && artist != 'Desconocido' && title.isNotEmpty) {
      return '$artist - $title';
    }
    return title.isNotEmpty ? title : 'GhostMusic - ${track.id}';
  }

  Future<File> _availableDestination(
    Directory directory,
    String baseName,
    String extension,
  ) async {
    for (var suffix = 0; suffix < 10000; suffix += 1) {
      final name = suffix == 0 ? baseName : '$baseName ($suffix)';
      final candidate = File(p.join(directory.path, '$name.$extension'));
      if (!await candidate.exists()) return candidate;
    }
    throw const FileSystemException(
      'No se encontró un nombre de archivo libre.',
    );
  }

  Duration? _estimateEta(Duration elapsed, int received, int? total) {
    if (total == null || received <= 0 || received >= total) return null;
    if (elapsed.inMilliseconds < 250) return null;
    final bytesPerMillisecond = received / elapsed.inMilliseconds;
    if (!bytesPerMillisecond.isFinite || bytesPerMillisecond <= 0) return null;
    return Duration(
      milliseconds: ((total - received) / bytesPerMillisecond).round(),
    );
  }

  String _displayError(Object error) {
    final raw = error is AppException ? error.message : error.toString();
    final oneLine = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (oneLine.length <= 280) return oneLine;
    return '${oneLine.substring(0, 277)}...';
  }

  void _emit(DownloadProgress value) {
    if (!_progress.isClosed) _progress.add(value);
  }

  void _ensureActive() {
    if (_disposed) {
      throw const DownloaderException(
        'El gestor de descargas ya fue cerrado.',
        code: 'downloader_disposed',
      );
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final timer in _cancelledTaskTimers.values) {
      timer.cancel();
    }
    _cancelledTaskTimers.clear();
    _cancelledTaskIds.clear();
    if (disposePlaybackService) await playback.dispose();
    await _progress.close();
  }
}
