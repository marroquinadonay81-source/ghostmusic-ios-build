part of 'music_providers.dart';

final downloadControllerProvider =
    NotifierProvider<DownloadController, Map<String, DownloadTaskState>>(
      DownloadController.new,
    );

const _unsetDownloadTaskValue = Object();

/// Una canción que no se pudo bajar ni con los reintentos.
class DownloadFailure {
  const DownloadFailure(this.track, this.message);

  final TrackInfo track;
  final String message;
}

/// Las canciones que no bajaron (como en Monochrome: al final te dice
/// cuáles fallaron y las podés reintentar todas juntas).
final downloadFailuresProvider =
    NotifierProvider<DownloadFailures, List<DownloadFailure>>(
      DownloadFailures.new,
    );

class DownloadFailures extends Notifier<List<DownloadFailure>> {
  @override
  List<DownloadFailure> build() => const [];

  void add(TrackInfo track, String message) {
    state = [
      for (final failure in state)
        if (failure.track.url != track.url) failure,
      DownloadFailure(track, message),
    ];
  }

  void remove(String url) {
    if (!state.any((failure) => failure.track.url == url)) return;
    state = [
      for (final failure in state)
        if (failure.track.url != url) failure,
    ];
  }

  void clear() => state = const [];
}

final playlistDownloadPreparationsProvider =
    NotifierProvider<_PlaylistDownloadPreparations, Set<String>>(
      _PlaylistDownloadPreparations.new,
    );

class _PlaylistDownloadPreparations extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void start(String id) => state = {...state, id};
  void stop(String id) => state = {...state}..remove(id);
}

class DownloadTaskState {
  const DownloadTaskState({
    required this.url,
    required this.taskId,
    required this.mediaType,
    required this.status,
    this.progress,
    this.result,
    this.localTrack,
    this.errorMessage,
    this.title,
    this.reusedExisting = false,
  });

  final String url;
  final String taskId;
  final DownloadMediaType mediaType;
  final DownloadProgressStatus status;
  final double? progress;
  final DownloadResult? result;
  final LocalTrack? localTrack;
  final String? errorMessage;
  final String? title;
  final bool reusedExisting;

  bool get isCancellable =>
      status == DownloadProgressStatus.queued ||
      status == DownloadProgressStatus.running;

  DownloadTaskState copyWith({
    DownloadProgressStatus? status,
    Object? progress = _unsetDownloadTaskValue,
    Object? result = _unsetDownloadTaskValue,
    Object? localTrack = _unsetDownloadTaskValue,
    Object? errorMessage = _unsetDownloadTaskValue,
    Object? title = _unsetDownloadTaskValue,
    bool? reusedExisting,
  }) {
    return DownloadTaskState(
      url: url,
      taskId: taskId,
      mediaType: mediaType,
      status: status ?? this.status,
      progress: identical(progress, _unsetDownloadTaskValue)
          ? this.progress
          : (progress as num?)?.toDouble(),
      result: identical(result, _unsetDownloadTaskValue)
          ? this.result
          : result as DownloadResult?,
      localTrack: identical(localTrack, _unsetDownloadTaskValue)
          ? this.localTrack
          : localTrack as LocalTrack?,
      errorMessage: identical(errorMessage, _unsetDownloadTaskValue)
          ? this.errorMessage
          : errorMessage as String?,
      title: identical(title, _unsetDownloadTaskValue)
          ? this.title
          : title as String?,
      reusedExisting: reusedExisting ?? this.reusedExisting,
    );
  }
}

/// Una canción en la cola de descargas y la tanda (álbum, playlist o
/// canción suelta) a la que pertenece.
class _QueuedDownload {
  const _QueuedDownload(this.track, this.batch);

  final TrackInfo track;
  final int batch;
}

class DownloadController extends Notifier<Map<String, DownloadTaskState>> {
  /// Se bajan varias canciones a la vez y por turnos entre tandas: si
  /// descargas un álbum y después otro, los dos avanzan (antes el segundo
  /// parecía cancelar al primero).
  ///
  /// 3 a la vez, como antes: con 6 YouTube frenaba las descargas.
  static const _maxParallel = 3;

  /// Intentos por canción antes de darla por fallida.
  static const _maxAttempts = 3;

  /// Una descarga sin avanzar este rato se da por trabada y se reintenta.
  static const _stallLimit = Duration(seconds: 75);
  final _attempts = <String, int>{};
  final _lastActivity = <String, DateTime>{};
  final _stalledTasks = <String>{};
  final _retryTimers = <String, Timer>{};
  Timer? _stallTimer;
  final _queue = <_QueuedDownload>[];
  int _batchCounter = 0;
  int _lastBatch = -1;
  int _active = 0;
  StreamSubscription<DownloadProgress>? _progressSubscription;
  final _cleanupTimers = <String, Timer>{};
  final _playlistEnqueues = <String, _PlaylistDownloadBatch>{};
  final _cancelGenerations = <String, int>{};

  @override
  Map<String, DownloadTaskState> build() {
    // "listen" y no "watch": si el servicio de descargas se vuelve a crear,
    // la lista de descargas NO se borra (antes se reiniciaba y las que iban
    // en camino quedaban canceladas).
    ref.listen<DownloaderService>(
      downloaderServiceProvider,
      (_, service) => _subscribeProgress(service),
      fireImmediately: true,
    );
    ref.onDispose(() => _progressSubscription?.cancel());
    ref.onDispose(() {
      for (final timer in _cleanupTimers.values) {
        timer.cancel();
      }
      _cleanupTimers.clear();
      for (final timer in _retryTimers.values) {
        timer.cancel();
      }
      _retryTimers.clear();
      _stallTimer?.cancel();
      _stallTimer = null;
      for (final batch in _playlistEnqueues.values) {
        batch.cancelled = true;
      }
    });
    return const {};
  }

  void _subscribeProgress(DownloaderService service) {
    unawaited(_progressSubscription?.cancel());
    _progressSubscription = service.progressStream.listen((progress) {
          final taskKey = _taskKeyForProgress(progress);
          final existing = taskKey == null ? null : state[taskKey];
          if (existing == null) {
            return;
          }
          _lastActivity[existing.taskId] = DateTime.now();
          final nextStatus = _nextStatusForProgress(existing, progress);
          final restartingAfterFailure =
              existing.status == DownloadProgressStatus.failed &&
              (progress.status == DownloadProgressStatus.queued ||
                  progress.status == DownloadProgressStatus.running);
          final nextProgress = restartingAfterFailure
              ? progress.progress
              : _nextProgress(existing.progress, progress.progress);
          final nextError = progress.status == DownloadProgressStatus.failed
              ? progress.message
              : null;
          if (nextStatus == existing.status &&
              nextProgress == existing.progress &&
              nextError == existing.errorMessage) {
            return;
          }
          state = {
            ...state,
            taskKey!: existing.copyWith(
              status: nextStatus,
              progress: nextProgress,
              errorMessage: nextError,
            ),
          };
        });
  }

  Future<void> downloadAudio(TrackInfo track, {int? batch}) {
    return _enqueue(track, DownloadMediaType.audio, batch: batch);
  }

  /// Adds only missing audio to the existing queue. File checks are local;
  /// resolution, retries, cancellation and catalog linking stay in _download.
  Future<int> downloadPlaylist(Playlist playlist) {
    final existing = _playlistEnqueues[playlist.id];
    if (existing != null && !existing.cancelled) return existing.operation;
    final batch = _PlaylistDownloadBatch();
    _playlistEnqueues[playlist.id] = batch;
    ref.read(playlistDownloadPreparationsProvider.notifier).start(playlist.id);
    batch.operation = _queuePlaylistDownloads(playlist, batch).whenComplete(() {
      if (identical(_playlistEnqueues[playlist.id], batch)) {
        _playlistEnqueues.remove(playlist.id);
        if (ref.mounted) {
          ref
              .read(playlistDownloadPreparationsProvider.notifier)
              .stop(playlist.id);
        }
      }
    });
    return batch.operation;
  }

  Future<int> _queuePlaylistDownloads(
    Playlist playlist,
    _PlaylistDownloadBatch batch,
  ) async {
    final library = await ref.read(libraryTracksProvider.future);
    if (batch.cancelled) return 0;
    final catalog = await ref.read(catalogPlaylistProvider(playlist.id).future);
    if (batch.cancelled) return 0;
    return _queueMissingDownloads(
      playlistDownloadItems(playlist, catalog, library),
      isCancelled: () => batch.cancelled,
    );
  }

  Future<int> downloadTracks(Iterable<TrackInfo> tracks) async {
    final requested = tracks.toList(growable: false);
    const codec = GhostTrackLinkCodec();
    final generations = _cancellationSnapshot(requested);
    final library = await ref.read(libraryTracksProvider.future);
    final localsByVideoId = <String, LocalTrack>{};
    for (final local in library) {
      final id = codec
          .tryFromTrack(
            TrackInfo(
              id: local.sourceId ?? '',
              title: local.title,
              artist: local.artist,
              url: local.sourceUrl ?? '',
            ),
          )
          ?.videoId;
      if (id != null && id.isNotEmpty) {
        localsByVideoId.putIfAbsent(id, () => local);
      }
    }
    return _queueMissingDownloads([
      for (final track in requested)
        CatalogPlaybackItem(
          entryId: track.id,
          remoteTrack: track,
          localTrack: localsByVideoId[codec.tryFromTrack(track)?.videoId],
        ),
    ], generationsAtRequest: generations);
  }

  Future<int> cancelPlaylistDownloads(Playlist playlist) async {
    _playlistEnqueues.remove(playlist.id)?.cancelled = true;
    ref.read(playlistDownloadPreparationsProvider.notifier).stop(playlist.id);
    final library = await ref.read(libraryTracksProvider.future);
    final catalog = await ref.read(catalogPlaylistProvider(playlist.id).future);
    final ids = playlistDownloadVideoIds(playlist, catalog, library);
    for (final id in ids) {
      _cancelGenerations[id] = (_cancelGenerations[id] ?? 0) + 1;
    }
    final urls = pendingPlaylistDownloadUrls(playlist, catalog, library, state);
    final cancelled = await Future.wait(urls.map(cancelDownload));
    return cancelled.where((value) => value).length;
  }

  Future<int> _queueMissingDownloads(
    List<CatalogPlaybackItem> items, {
    bool Function()? isCancelled,
    Map<String, int>? generationsAtRequest,
  }) async {
    const codec = GhostTrackLinkCodec();
    final generations =
        generationsAtRequest ??
        _cancellationSnapshot(
          items.map((item) => item.remoteTrack).whereType<TrackInfo>(),
        );
    final activeVideoIds = <String>{
      for (final task in state.values)
        if (task.isCancellable)
          ?codec
              .tryFromTrack(
                TrackInfo(id: '', title: '', artist: '', url: task.url),
              )
              ?.videoId,
    };
    final batch = ++_batchCounter;
    final seen = <String>{};
    final availability = <String, Future<bool>>{};
    final probe = ref.read(localAudioUsabilityProbeProvider);
    var queued = 0;
    for (final item in items) {
      if (isCancelled?.call() == true) break;
      final remote = item.remoteTrack;
      if (remote == null) continue;
      final identity = codec.tryFromTrack(remote)?.videoId;
      if (identity == null || !seen.add(identity)) continue;
      if ((_cancelGenerations[identity] ?? 0) != generations[identity]) {
        continue;
      }
      final local = item.localTrack;
      // Ya descargada (FLAC, Hi-Res u Opus): no se vuelve a bajar. Antes, con
      // HiFi activo, las Opus se volvían a descargar cada vez.
      if (local != null &&
          await availability.putIfAbsent(
            local.filePath,
            () => probe(local.filePath),
          )) {
        continue;
      }
      if (isCancelled?.call() == true) break;
      if ((_cancelGenerations[identity] ?? 0) != generations[identity]) {
        continue;
      }
      if (activeVideoIds.contains(identity) ||
          state[remote.url]?.isCancellable == true) {
        continue;
      }
      await downloadAudio(remote, batch: batch);
      activeVideoIds.add(identity);
      queued++;
    }
    return queued;
  }

  Map<String, int> _cancellationSnapshot(Iterable<TrackInfo> tracks) {
    const codec = GhostTrackLinkCodec();
    final generations = <String, int>{};
    for (final track in tracks) {
      final id = codec.tryFromTrack(track)?.videoId;
      if (id != null) generations[id] = _cancelGenerations[id] ?? 0;
    }
    return generations;
  }

  /// Removes a queued task or interrupts only its active transfer.
  Future<bool> cancelDownload(String url) async {
    final task = state[url];
    if (task == null || !task.isCancellable) return false;

    _cleanupTimers.remove(url)?.cancel();
    _retryTimers.remove(url)?.cancel();
    _attempts.remove(url);
    _queue.removeWhere((item) => item.track.url == url);
    state = Map<String, DownloadTaskState>.from(state)..remove(url);

    if (task.status == DownloadProgressStatus.running) {
      final downloader = ref.read(downloaderServiceProvider);
      if (downloader is CancellableDownloaderService) {
        await (downloader as CancellableDownloaderService).cancelDownload(
          task.taskId,
        );
      }
    }
    return true;
  }

  Future<LocalTrack> downloadAudioForLibrary(
    TrackInfo track, {
    void Function()? onDownloadStarted,
  }) async {
    final result = await ref
        .read(localTrackDownloadHelperProvider)
        .resolveForLibrary(track, onDownloadStarted: onDownloadStarted);
    unawaited(_tagAndExport(result.track));
    return result.track;
  }

  /// Portada y letra adentro del archivo (M4A / FLAC, como BitChord) y
  /// después, si está prendido, la copia a Música del teléfono.
  Future<void> _tagAndExport(LocalTrack track) async {
    try {
      if (GhostFileTags.canTag(track.filePath)) {
        LyricsDocument? lyrics;
        try {
          final lookup = LyricsLookup(
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration,
            sourceId: track.sourceId ?? track.id,
          );
          lyrics = await ghostFindLyricsWithOffline(
            lookup,
            () => ref.read(lyricsServiceProvider).findLyrics(lookup),
          ).timeout(const Duration(seconds: 20));
        } on Object {
          lyrics = null;
        }
        await GhostFileTags.tag(track, lyrics: lyrics);
      }
    } on Object {
      // La portada y la letra adentro son un extra.
    }
    await PhoneMusicExporter.instance.exportIfEnabled(
      sourcePath: track.filePath,
      title: track.title,
      artist: track.artist,
    );
  }

  Future<void> _enqueue(
    TrackInfo track,
    DownloadMediaType mediaType, {
    int? batch,
  }) async {
    if (!GhostLicenseService.instance.isUnlocked) {
      state = {
        ...state,
        track.url: DownloadTaskState(
          url: track.url,
          taskId: const Uuid().v4(),
          mediaType: mediaType,
          status: DownloadProgressStatus.failed,
          title: track.title,
          errorMessage:
              'Activa un código GhostMusic Pro en Ajustes para descargar sin internet.',
        ),
      };
      return;
    }
    final existing = state[track.url];
    if (existing != null &&
        existing.status != DownloadProgressStatus.failed &&
        existing.status != DownloadProgressStatus.completed) {
      return;
    }

    _cleanupTimers.remove(track.url)?.cancel();
    state = {
      ...state,
      track.url: DownloadTaskState(
        url: track.url,
        taskId: const Uuid().v4(),
        mediaType: mediaType,
        status: DownloadProgressStatus.queued,
        title: track.title,
      ),
    };
    _queue.add(_QueuedDownload(track, batch ?? ++_batchCounter));
    _processQueue();
  }

  /// Saca la siguiente canción dando la vuelta entre tandas: una del primer
  /// álbum, una del segundo, y así.
  _QueuedDownload? _takeNext() {
    if (_queue.isEmpty) return null;
    final batches = <int>[];
    for (final item in _queue) {
      if (!batches.contains(item.batch)) batches.add(item.batch);
    }
    batches.sort();
    final nextBatch = batches.firstWhere(
      (batch) => batch > _lastBatch,
      orElse: () => batches.first,
    );
    final index = _queue.indexWhere((item) => item.batch == nextBatch);
    _lastBatch = nextBatch;
    return _queue.removeAt(index);
  }

  void _processQueue() {
    while (_active < _maxParallel) {
      final next = _takeNext();
      if (next == null) return;
      if (!state.containsKey(next.track.url)) continue;
      _active++;
      unawaited(
        _download(next.track, next.batch).whenComplete(() {
          _active--;
          if (ref.mounted) _processQueue();
        }),
      );
    }
  }

  Future<void> _download(TrackInfo track, int batch) async {
    final queued = state[track.url];
    if (queued == null) {
      return;
    }
    final taskId = queued.taskId;
    state = {
      ...state,
      track.url: queued.copyWith(
        status: DownloadProgressStatus.running,
        errorMessage: null,
      ),
    };
    _lastActivity[taskId] = DateTime.now();
    _ensureStallWatch();

    final helper = ref.read(localTrackDownloadHelperProvider);
    helper.registerCancellationProbe(
      taskId,
      () =>
          state[track.url]?.taskId != taskId || _stalledTasks.contains(taskId),
    );
    try {
      final outcome = await helper.resolveForLibrary(
        track,
        taskId: taskId,
        onResolved: (resolved) {
          final active = state[track.url];
          if (active?.taskId != taskId) {
            return;
          }
          state = {
            ...state,
            track.url: active!.copyWith(title: resolved.title),
          };
        },
      );
      final active = state[track.url];
      if (active?.taskId != taskId) {
        return;
      }
      state = {
        ...state,
        track.url: active!.copyWith(
          status: DownloadProgressStatus.completed,
          progress: 1,
          result: outcome.downloadResult,
          localTrack: outcome.track,
          errorMessage: null,
          reusedExisting: outcome.reusedExisting,
        ),
      };
      _attempts.remove(track.url);
      ref.read(downloadFailuresProvider.notifier).remove(track.url);
      _scheduleCleanup(track.url, const Duration(seconds: 3));
      // GhostMusic: portada y letra adentro del archivo, y la copia a
      // Música/GhostMusic del teléfono.
      unawaited(_tagAndExport(outcome.track));
    } catch (error, stackTrace) {
      final active = state[track.url];
      if (active?.taskId != taskId) {
        return;
      }
      debugPrint('Audio download failed: $error\n$stackTrace');
      final stalled = _stalledTasks.remove(taskId);
      final message = stalled
          ? 'La descarga se quedó trabada.'
          : _ghostDownloadErrorText(error);
      final attempt = (_attempts[track.url] ?? 0) + 1;
      if (attempt < _maxAttempts && GhostLicenseService.instance.isUnlocked) {
        _attempts[track.url] = attempt;
        _scheduleRetry(track, active!, batch, attempt, message, stalled);
        return;
      }
      _attempts.remove(track.url);
      state = {
        ...state,
        track.url: active!.copyWith(
          status: DownloadProgressStatus.failed,
          errorMessage: message,
        ),
      };
      ref.read(downloadFailuresProvider.notifier).add(track, message);
      _scheduleCleanup(track.url, const Duration(seconds: 10));
    } finally {
      helper.unregisterCancellationProbe(taskId);
      _lastActivity.remove(taskId);
      _stalledTasks.remove(taskId);
    }
  }

  /// La vuelve a poner en la cola después de un ratito. Si el servidor dijo
  /// "demasiadas peticiones" (429), espera bastante más antes de insistir.
  void _scheduleRetry(
    TrackInfo track,
    DownloadTaskState active,
    int batch,
    int attempt,
    String message,
    bool stalled,
  ) {
    final lower = message.toLowerCase();
    final throttled = lower.contains('429') || lower.contains('too many');
    final wait = throttled
        ? Duration(seconds: 20 * attempt)
        : Duration(seconds: stalled ? 1 : 3 * attempt);
    final retryId = const Uuid().v4();
    _cleanupTimers.remove(track.url)?.cancel();
    state = {
      ...state,
      track.url: DownloadTaskState(
        url: track.url,
        taskId: retryId,
        mediaType: active.mediaType,
        status: DownloadProgressStatus.queued,
        title: active.title,
        errorMessage: 'Reintento ${attempt + 1} de $_maxAttempts',
      ),
    };
    _retryTimers.remove(track.url)?.cancel();
    _retryTimers[track.url] = Timer(wait, () {
      _retryTimers.remove(track.url);
      if (!ref.mounted) return;
      // Si la cancelaron mientras esperaba, ya no se reintenta.
      if (state[track.url]?.taskId != retryId) return;
      _queue.add(_QueuedDownload(track, batch));
      _processQueue();
    });
  }

  /// Vuelve a intentar todas las que no bajaron.
  Future<int> retryFailed() async {
    final failures = ref.read(downloadFailuresProvider);
    ref.read(downloadFailuresProvider.notifier).clear();
    final batch = ++_batchCounter;
    var queued = 0;
    for (final failure in failures) {
      _attempts.remove(failure.track.url);
      await downloadAudio(failure.track, batch: batch);
      queued++;
    }
    return queued;
  }

  void _ensureStallWatch() {
    _stallTimer ??= Timer.periodic(
      const Duration(seconds: 15),
      (_) => _checkStalls(),
    );
  }

  /// Descargas trabadas (sin avanzar un buen rato): se cortan y se
  /// reintentan solas.
  void _checkStalls() {
    if (!ref.mounted) return;
    final now = DateTime.now();
    var running = false;
    for (final task in state.values) {
      if (task.status != DownloadProgressStatus.running) continue;
      running = true;
      final last = _lastActivity[task.taskId];
      if (last == null || _stalledTasks.contains(task.taskId)) continue;
      if (now.difference(last) < _stallLimit) continue;
      _stalledTasks.add(task.taskId);
      debugPrint('[GhostDownloads] trabada: ${task.title ?? task.url}');
      final downloader = ref.read(downloaderServiceProvider);
      if (downloader is CancellableDownloaderService) {
        unawaited(
          (downloader as CancellableDownloaderService)
              .cancelDownload(task.taskId)
              .catchError((Object _) {}),
        );
      }
    }
    if (!running && _active == 0) {
      _stallTimer?.cancel();
      _stallTimer = null;
    }
  }

  DownloadProgressStatus _nextStatusForProgress(
    DownloadTaskState existing,
    DownloadProgress progress,
  ) {
    if (progress.status == DownloadProgressStatus.queued &&
        existing.status == DownloadProgressStatus.running) {
      return DownloadProgressStatus.running;
    }

    if (progress.status == DownloadProgressStatus.completed &&
        existing.result == null &&
        existing.localTrack == null) {
      return DownloadProgressStatus.running;
    }

    return progress.status;
  }

  String? _taskKeyForProgress(DownloadProgress progress) {
    if (progress.taskId.isNotEmpty) {
      for (final entry in state.entries) {
        if (entry.value.taskId == progress.taskId) {
          return entry.key;
        }
      }
      return null;
    }
    return state.containsKey(progress.url) ? progress.url : null;
  }

  double? _nextProgress(double? current, double? incoming) {
    if (incoming == null || incoming.isNaN || incoming.isInfinite) {
      return current;
    }
    final normalized = incoming.clamp(0.0, 1.0).toDouble();
    if (current == null) {
      return normalized;
    }
    return math.max(current, normalized);
  }

  void _scheduleCleanup(String url, Duration delay) {
    _cleanupTimers.remove(url)?.cancel();
    _cleanupTimers[url] = Timer(delay, () {
      final next = Map<String, DownloadTaskState>.from(state)..remove(url);
      state = next;
      _cleanupTimers.remove(url);
    });
  }
}

class _PlaylistDownloadBatch {
  bool cancelled = false;
  late final Future<int> operation;
}

List<CatalogPlaybackItem> playlistDownloadItems(
  Playlist playlist,
  CatalogPlaylist? catalog,
  Iterable<LocalTrack> library,
) {
  if (catalog != null) return catalogPlaylistPlaybackItems(catalog, library);
  final localsById = {for (final track in library) track.id: track};
  return [
    for (final id in playlist.trackIds)
      if (localsById[id] case final local?)
        CatalogPlaybackItem(
          entryId: id,
          localTrack: local,
          remoteTrack:
              local.sourceId?.trim().isNotEmpty == true ||
                  local.sourceUrl?.trim().isNotEmpty == true
              ? TrackInfo(
                  id: local.sourceId?.trim().isNotEmpty == true
                      ? local.sourceId!.trim()
                      : local.id,
                  title: local.title,
                  artist: local.artist,
                  artists: local.artists,
                  artistBrowseIds: local.artistBrowseIds,
                  album: local.album,
                  duration: local.duration,
                  thumbnailUrl: local.thumbnailUrl,
                  catalogThumbnailUrl: local.catalogThumbnailUrl,
                  url: local.sourceUrl?.trim().isNotEmpty == true
                      ? local.sourceUrl!.trim()
                      : 'https://www.youtube.com/watch?v=${local.sourceId!.trim()}',
                  metadataSource: local.metadataSource,
                )
              : null,
        ),
  ];
}

Set<String> playlistDownloadVideoIds(
  Playlist playlist,
  CatalogPlaylist? catalog,
  Iterable<LocalTrack> library,
) {
  const codec = GhostTrackLinkCodec();
  return {
    for (final item in playlistDownloadItems(playlist, catalog, library))
      if (item.remoteTrack case final remote?)
        ?codec.tryFromTrack(remote)?.videoId,
  };
}

Set<String> pendingPlaylistDownloadUrls(
  Playlist playlist,
  CatalogPlaylist? catalog,
  Iterable<LocalTrack> library,
  Map<String, DownloadTaskState> tasks,
) {
  const codec = GhostTrackLinkCodec();
  final ids = playlistDownloadVideoIds(playlist, catalog, library);
  return {
    for (final task in tasks.values)
      if (task.isCancellable &&
          ids.contains(
            codec
                .tryFromTrack(
                  TrackInfo(id: '', title: '', artist: '', url: task.url),
                )
                ?.videoId,
          ))
        task.url,
  };
}

/// Texto del error de una descarga con el motivo de adentro (antes solo
/// salía "No se pudo descargar el audio con InnerTube").
String _ghostDownloadErrorText(Object error) {
  final base = error.toString();
  if (error is! AppException) return base;
  final details = error.details;
  if (details == null) return base;
  var reason = details.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (reason.isEmpty || reason == base) return base;
  if (reason.length > 600) reason = '${reason.substring(0, 597)}...';
  return '$base\nMotivo: $reason';
}
