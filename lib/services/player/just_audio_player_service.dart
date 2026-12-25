import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';

import '../../features/sound/ghost_audio_lab.dart';
import '../../features/sound/ghost_beat_match.dart';

import '../../core/errors/app_exception.dart' as app_errors;
import '../../core/utils/image_source.dart';
import '../../features/music/domain/entities/local_track.dart';
import '../../features/music/domain/entities/track_info.dart';
import 'crossfade_transition.dart';
import 'ghost_loudness.dart';
import 'notification_artwork_service.dart';
import 'player_service.dart';

typedef JustAudioOperationDeadline = Future<void> Function(Duration duration);
typedef JustAudioPlayerFactory = AudioPlayer Function();
typedef JustAudioRemoteDiagnosticProbe =
    Future<String?> Function(TrackInfo track);

enum _SkipSilenceWriteResult { applied, failed, timedOut }

class JustAudioPlayerService
    with WidgetsBindingObserver
    implements
        PlayerService,
        NativeRemoteQueuePlayer,
        CrossfadeCapablePlayer,
        SkipSilenceCapablePlayer,
        StartPositionCapablePlayer,
        GhostMutablePlayer {
  static const _crossfadeShutdownGrace = Duration(seconds: 2);
  static const _crossfadeRetirementGrace = Duration(milliseconds: 250);
  static const _backgroundPositionSnapshotInterval = Duration(seconds: 1);
  static const _androidAudioLoadConfiguration = AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      // Keep enough encoded audio ahead for the native PCM detector to scan a
      // long silent section without immediately catching up with a slow CDN.
      // This is independent from InnerTube's 3 MiB URL-validity probe.
      minBufferDuration: Duration(seconds: 6),
      maxBufferDuration: Duration(seconds: 24),
      // The RMS processor needs 4.5 seconds of causal lookahead to preserve a
      // musical pause bit-for-bit while still removing an actually long gap
      // down to its 150/250 ms margins. Starting with less can starve
      // AudioTrack when a CDN delivers close to real time.
      bufferForPlaybackDuration: Duration(seconds: 5),
      bufferForPlaybackAfterRebufferDuration: Duration(seconds: 5),
      prioritizeTimeOverSizeThresholds: true,
      backBufferDuration: Duration(seconds: 1),
    ),
  );

  JustAudioPlayerService({
    NotificationArtworkService? notificationArtworkService,
    AudioPlayer? audioPlayer,
    AudioPlayer? crossfadeAudioPlayer,
    JustAudioPlayerFactory? crossfadePlayerFactory,
    bool? supportsSkipSilence,
    Duration skipSilenceWriteTimeout = const Duration(seconds: 2),
    Duration operationTimeout = const Duration(seconds: 45),
    JustAudioOperationDeadline? operationDeadline,
    JustAudioRemoteDiagnosticProbe? remoteDiagnosticProbe,
  }) : _notificationArtworkService =
           notificationArtworkService ?? NotificationArtworkService.instance,
       _player = audioPlayer ?? _createAudioPlayer(),
       _injectedCrossfadePlayer = crossfadeAudioPlayer,
       _crossfadePlayerFactory =
           crossfadePlayerFactory ?? _createCrossfadeAudioPlayer,
       _supportsSkipSilence = supportsSkipSilence ?? Platform.isAndroid,
       _skipSilenceWriteTimeout = skipSilenceWriteTimeout,
       _operationTimeout = operationTimeout,
       // Public injection names are intentional; stored hooks stay private.
       // ignore: prefer_initializing_formals
       _remoteDiagnosticProbe = remoteDiagnosticProbe,
       // ignore: prefer_initializing_formals
       _operationDeadline = operationDeadline,
       assert(operationTimeout > Duration.zero),
       assert(skipSilenceWriteTimeout > Duration.zero) {
    // main() starts this before the mobile UI is shown. Keep this best-effort
    // warmup for tests and alternate entry points that construct the service
    // directly; image generation itself is deferred to the system request.
    unawaited(_initializeNotificationArtworkSafely());
    WidgetsBinding.instance.addObserver(this);
    _attachPrimaryPlayer(_player);
    // GhostMusic (iPhone): velocidad de la música. Se revisa seguido porque
    // el crossfade cambia de reproductor entre canciones.
    // Modo DJ (beat-matching): en iPhone y Android se puede cambiar la
    // velocidad de la canción que se va durante la mezcla.
    _ghostInstances.add(this);
    if (Platform.isIOS) {
      _ghostSpeedTimer = Timer.periodic(
        const Duration(milliseconds: 1500),
        (_) => _ghostEnforceSpeed(),
      );
    }
  }

  static double ghostSpeed = 1.0;
  static final Set<JustAudioPlayerService> _ghostInstances =
      <JustAudioPlayerService>{};
  Timer? _ghostSpeedTimer;

  /// Cambia la velocidad (0.5x – 2x) en todos los reproductores del iPhone.
  static void applyGhostSpeed(double rate) {
    ghostSpeed = rate.clamp(0.5, 2.0).toDouble();
    for (final instance in _ghostInstances.toList()) {
      instance._ghostEnforceSpeed();
    }
  }

  /// Modo DJ (beat-matching): velocidad extra de la canción que se va
  /// mientras se mezcla (1 = normal). La que entra no se toca.
  static double djOutgoingTempo = 1.0;

  /// Volumen parejo: multiplicador de la canción que tiene cargada [player]
  /// (1 si está apagado o YouTube no dijo qué tan fuerte viene).
  static double _loudnessGainOf(AudioPlayer player) {
    if (!GhostLoudness.enabled) return 1;
    try {
      final tag = player.sequenceState.currentSource?.tag;
      if (tag is MediaItem) return GhostLoudness.gainFor(tag.id);
    } catch (_) {}
    return 1;
  }

  /// Volumen final para un reproductor: el que toca × el del volumen parejo.
  double _deckVolume(AudioPlayer player, double volume) => _ghostMuted
      ? 0
      : (volume * _loudnessGainOf(player)).clamp(0.0, 1.0).toDouble();

  /// En modo Video suena el video: la canción sigue por detrás en silencio.
  bool _ghostMuted = false;

  static const MethodChannel _iosAudio = MethodChannel(
    'ghost_music/lock_artwork',
  );

  /// iPhone: con el volumen en 0 la canción se seguía oyendo debajo del video.
  /// Aquí se calla en el propio sonido que sale del reproductor.
  static Future<void> _muteSongOnIos(bool muted) async {
    if (!Platform.isIOS) return;
    try {
      await _iosAudio
          .invokeMethod<void>('setSongMuted', {'muted': muted})
          .timeout(const Duration(seconds: 1));
    } on Object {
      // Queda el volumen en 0.
    }
  }

  @override
  Future<void> setGhostMuted(bool muted) async {
    _ghostMuted = muted;
    await _muteSongOnIos(muted);
    if (_disposed || _ghostMuted != muted) return;
    if (muted) {
      // Todos los reproductores: también el que prepara la siguiente y el que
      // se está terminando de apagar.
      await Future.wait<void>([
        for (final player in <AudioPlayer?>[
          _player,
          _crossfadePlayer,
          _tailPlayer,
        ])
          if (player != null) player.setVolume(0).catchError((Object _) {}),
      ]);
      return;
    }
    // En plena mezcla el volumen lo sube la propia mezcla.
    if (_crossfadeRamp != null || _tailRamp != null || _swapSilentNow) return;
    await _player.setVolume(_deckVolume(_player, _masterVolume));
  }

  /// Se prendió o apagó el volumen parejo: se aplica a lo que suena ya.
  static void reapplyLoudness() {
    for (final instance in _ghostInstances.toList()) {
      if (instance._disposed || instance._crossfadeRamp != null) continue;
      if (instance._tailRamp != null || instance._ghostSwapSilent) continue;
      unawaited(
        instance._player
            .setVolume(instance._deckVolume(instance._player, instance._masterVolume))
            .catchError((Object _) {}),
      );
    }
  }

  /// Cambio de calidad a media canción (Opus ↔ FLAC, como Mochy): la que
  /// suena baja suave, se carga la otra en silencio en el mismo punto y sube
  /// suave. Sin el corte seco de antes.
  bool _ghostSwapSilent = false;

  /// Canción a la que ya se le puso el volumen parejo.
  String? _loudnessAppliedFor;

  static Future<void> ghostSwapFadeOut() async {
    for (final instance in _ghostInstances.toList()) {
      await instance._ghostSwapFade(out: true);
    }
  }

  static Future<void> ghostSwapFadeIn() async {
    for (final instance in _ghostInstances.toList()) {
      await instance._ghostSwapFade(out: false);
    }
  }

  Future<void> _ghostSwapFade({required bool out}) async {
    if (_disposed) return;
    if (!out && !_ghostSwapSilent) return;
    // En plena mezcla no se toca: el volumen lo lleva la mezcla.
    if (_crossfadeRamp != null || _tailRamp != null) {
      _ghostSwapSilent = false;
      return;
    }
    _ghostSwapSilent = out;
    if (out) _ghostSwapSilentSince = DateTime.now();
    final player = _player;
    final target = _deckVolume(player, _masterVolume);
    const steps = 12;
    final total = out ? 360 : 700;
    var superseded = false;
    try {
      for (var i = 1; i <= steps; i++) {
        if (_disposed || !identical(player, _player)) break;
        // Si en medio del cambio se volvió a pedir lo contrario, se para aquí.
        if (_ghostSwapSilent != out) {
          superseded = true;
          return;
        }
        final t = i / steps;
        // Curva suave (seno): sin escalones que se oigan.
        final eased = 0.5 - 0.5 * math.cos(math.pi * t);
        final volume = _ghostMuted
            ? 0.0
            : out
            ? target * (1 - eased)
            : target * eased;
        try {
          await player.setVolume(volume);
        } catch (_) {
          break;
        }
        await Future<void>.delayed(Duration(milliseconds: total ~/ steps));
      }
    } finally {
      if (!out && !_disposed && !superseded) {
        // Siempre se termina con volumen, aunque el reproductor haya
        // cambiado a media subida (antes se podía quedar todo en silencio y
        // ninguna canción volvía a sonar).
        _ghostSwapSilent = false;
        try {
          await _player.setVolume(_deckVolume(_player, _masterVolume));
        } catch (_) {}
      }
    }
  }

  /// Desde cuándo está en silencio por un cambio de calidad.
  DateTime _ghostSwapSilentSince = DateTime.fromMillisecondsSinceEpoch(0);

  /// En silencio por un cambio de calidad, pero nunca más de 15 s (por si el
  /// fundido de subida no llegó a correr).
  bool get _swapSilentNow {
    if (!_ghostSwapSilent) return false;
    if (DateTime.now().difference(_ghostSwapSilentSince) >
        const Duration(seconds: 15)) {
      _ghostSwapSilent = false;
      return false;
    }
    return true;
  }

  static void applyDjOutgoingTempo(double factor) {
    djOutgoingTempo = factor.clamp(0.85, 1.15).toDouble();
    for (final instance in _ghostInstances.toList()) {
      instance._ghostApplyDjTempo();
    }
  }

  void _ghostApplyDjTempo() {
    if (_disposed) return;
    final standby = _crossfadePlayer;
    // La velocidad normal es la que eligió el usuario (1x casi siempre),
    // nunca la de un reproductor que quedó estirado por una mezcla.
    final base = ghostSpeed;
    // La que se va: la principal mientras se mezcla, o la cola si la nueva ya
    // pasó a ser la principal.
    final leaving = _crossfadeRamp != null && standby != null
        ? _player
        : _tailPlayer;
    try {
      if (leaving != null && djOutgoingTempo != 1.0) {
        // Mezclando: la que se va sigue el ritmo de la que entra.
        final target = base * djOutgoingTempo;
        for (final deck in <AudioPlayer?>[_player, standby]) {
          if (deck == null) continue;
          final want = identical(deck, leaving) ? target : base;
          if ((deck.speed - want).abs() > 0.001) {
            unawaited(deck.setSpeed(want).catchError((Object _) {}));
          }
        }
      } else {
        // Sin ajuste (o la mezcla terminó): las dos a su velocidad normal.
        // Si una quedaba estirada, la letra se desfasaba.
        for (final deck in <AudioPlayer?>[_player, standby]) {
          if (deck != null && (deck.speed - base).abs() > 0.001) {
            unawaited(deck.setSpeed(base).catchError((Object _) {}));
          }
        }
      }
    } catch (_) {}
  }

  void _ghostEnforceSpeed() {
    if (_disposed) return;
    final target = ghostSpeed;
    for (final deck in <AudioPlayer?>[_player, _crossfadePlayer]) {
      if (deck == null) continue;
      // Mezclando con beat-matching: la que se va lleva su ajuste de ritmo.
      final leaving = _crossfadeRamp != null ? _player : _tailPlayer;
      final deckTarget = identical(deck, leaving) ? target * djOutgoingTempo : target;
      try {
        if ((deck.speed - deckTarget).abs() > 0.001) {
          unawaited(deck.setSpeed(deckTarget).catchError((Object _) {}));
        }
      } catch (_) {}
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android keeps the audio engine running while the display is off. Keep
    // the UI/notification timeline fresh, but avoid waking Riverpod and its
    // listeners for every fine-grained position sample in the background.
    final background =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    final wasBackground = _appInBackground;
    _appInBackground = background;
    if (wasBackground && !background && !_disposed) {
      _emit(_snapshot.copyWith(position: _player.position));
    }
  }

  void _attachPrimaryPlayer(AudioPlayer player) {
    _lastPrimaryPlaying = player.playing;
    // The stock position stream can publish five timeline snapshots per
    // second. These listeners follow the authoritative deck when crossfade
    // promotion swaps its role with the prepared deck.
    _primarySubscriptions.addAll([
      player
          .createPositionStream(
            minPeriod: const Duration(milliseconds: 250),
            maxPeriod: const Duration(milliseconds: 500),
          )
          .listen((position) {
            if (!identical(player, _player)) {
              return;
            }
            if (_crossfadeRamp != null) {
              // iPhone: en el crossfade la canción que se va a veces "se
              // regresa" unos segundos al final (vuelve a cargar el último
              // pedazo) y se oye repetida. Si su posición retrocede, se corta
              // ya y queda solo la canción nueva.
              final last = _crossfadeOutgoingLastPosition;
              if (last != null &&
                  position + const Duration(milliseconds: 900) < last) {
                _crossfadeOutgoingLastPosition = null;
                unawaited(_promotePreparedCrossfadeImmediately());
                return;
              }
              if (last == null || position > last) {
                _crossfadeOutgoingLastPosition = position;
              }
            } else {
              _crossfadeOutgoingLastPosition = null;
            }
            if (_crossfadeRamp != null && !_primaryStillRepresentsSnapshot) {
              return;
            }
            if (_shouldPublishPositionSnapshot(position)) {
              _emit(_snapshot.copyWith(position: position));
            }
            // The crossfade must still use every 250-500 ms source-clock
            // sample, including while the screen is off or silence is skipped.
            _maybeStartCrossfade(positionOverride: position);
          }),
      player.durationStream.listen((duration) {
        if (!identical(player, _player)) {
          return;
        }
        if (_crossfadeRamp != null && !_primaryStillRepresentsSnapshot) {
          return;
        }
        final watch = _remoteStartupWatch;
        if (watch != null && duration != null && !_loggedRemoteDuration) {
          _loggedRemoteDuration = true;
          developer.log(
            'duration available after ${watch.elapsedMilliseconds}ms: $duration',
            name: 'GhostPlayback',
          );
        }
        if (_usableDuration(duration) == null &&
            _usableDuration(_snapshot.duration) != null) {
          return;
        }
        _emit(_snapshot.copyWith(duration: _usableDuration(duration)));
        _maybeStartCrossfade();
      }),
      player.volumeStream.listen((volume) {
        if (!identical(player, _player) || _crossfadeRamp != null) {
          return;
        }
        final physical = volume.clamp(0, 1).toDouble();
        if ((physical - _masterVolume).abs() <= 0.001) {
          _emit(_snapshot.copyWith(volume: _masterVolume));
        }
      }),
      player.playerStateStream.listen((state) {
        if (!identical(player, _player)) {
          return;
        }
        final wasPlaying = _lastPrimaryPlaying;
        _lastPrimaryPlaying = state.playing;
        if (_snapshot.status == PlayerStatus.failed) {
          // Failure recovery owns the next intent decision. In particular, a
          // technical stop used to interrupt a timed-out native load is not a
          // user/system pause and must not cancel the controller's retry.
          return;
        }
        if (state.playing && !_playbackExplicitlySuppressed) {
          if (!_playWhenReady) _playIntentRevision++;
          _playWhenReady = true;
        } else if (!state.playing &&
            state.processingState != ProcessingState.completed &&
            (wasPlaying || !_sourceLoadPending)) {
          // A native interruption is a real pause. An initially non-playing
          // loading event, however, is not evidence that the user paused.
          if (_playWhenReady) _playIntentRevision++;
          _playWhenReady = false;
        }
        final watch = _remoteStartupWatch;
        if (watch != null) {
          developer.log(
            'state ${state.processingState.name}, playing=${state.playing}, elapsed=${watch.elapsedMilliseconds}ms',
            name: 'GhostPlayback',
          );
          if (state.processingState == ProcessingState.ready && state.playing) {
            _remoteStartupWatch = null;
          }
        }
        final status = switch (state.processingState) {
          ProcessingState.loading || ProcessingState.buffering =>
            state.playing
                ? PlayerStatus.playing
                : (_playWhenReady ? PlayerStatus.loading : PlayerStatus.paused),
          ProcessingState.completed => PlayerStatus.completed,
          _ => state.playing ? PlayerStatus.playing : PlayerStatus.paused,
        };
        if (_crossfadeRamp != null &&
            state.processingState == ProcessingState.completed) {
          // Silence skipping can consume a long tail faster than the planned
          // gain ramp. Once the outgoing deck has no audio left, promote the
          // already-playing incoming deck instead of stretching a fade-in
          // across several seconds of silence.
          unawaited(_promotePreparedCrossfadeImmediately());
          return;
        }
        if (_crossfadeStartGeneration != null &&
            state.processingState == ProcessingState.completed) {
          return;
        }
        if (state.processingState == ProcessingState.completed) {
          final duration = _usableDuration(_snapshot.duration);
          final position = duration != null && player.position < duration
              ? duration
              : player.position;
          _maybeStartCrossfade(positionOverride: position);
          if (_crossfadeRamp != null || _crossfadeStartGeneration != null) {
            return;
          }
        }
        _emit(_snapshot.copyWith(status: status));
        _maybeStartCrossfade();
      }),
      player.errorStream.listen((error) {
        if (!identical(player, _player)) {
          return;
        }
        final sequenceTags = player.sequence
            .map((source) => source.tag)
            .toList(growable: false);
        final belongsToCurrentItem = justAudioErrorBelongsToSnapshot(
          error,
          sequenceTags: sequenceTags,
          currentIndex: player.currentIndex,
          snapshot: _snapshot,
        );
        final failedTrack =
            _remoteTrackForError(error, sequenceTags) ?? _activeRemoteTrack;
        final failedPlaybackGeneration = _playbackGeneration;
        if (_crossfadeRamp != null) {
          unawaited(
            _promotePreparedCrossfadeImmediately(
              onPromotionFailure: belongsToCurrentItem
                  ? () => _reportPlaybackFailure(
                      error,
                      failedPlaybackGeneration,
                      failedTrack,
                    )
                  : null,
            ),
          );
          return;
        }
        if (!belongsToCurrentItem) {
          developer.log(
            'ignored stale playback error for source index ${error.index}',
            name: 'GhostPlayback',
            error: error,
          );
          return;
        }
        unawaited(
          _reportPlaybackFailure(error, failedPlaybackGeneration, failedTrack),
        );
      }),
      player.sequenceStateStream.listen((state) {
        if (identical(player, _player)) {
          _handlePrimarySequenceState(state);
          // Volumen parejo: si la siguiente de la cola entró sola en este
          // mismo reproductor, se le pone su volumen.
          final id = (state.currentSource?.tag as Object?) is MediaItem
              ? (state.currentSource!.tag as MediaItem).id
              : null;
          if (GhostLoudness.enabled && id != _loudnessAppliedFor) {
            _loudnessAppliedFor = id;
            if (_crossfadeRamp == null && _tailRamp == null && !_ghostSwapSilent) {
              unawaited(
                player
                    .setVolume(_deckVolume(player, _masterVolume))
                    .catchError((Object _) {}),
              );
            }
          }
        }
      }),
    ]);
  }

  Future<void> _detachPrimaryPlayer() async {
    final subscriptions = List<StreamSubscription<dynamic>>.of(
      _primarySubscriptions,
    );
    _primarySubscriptions.clear();
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  }

  void _handlePrimarySequenceState(SequenceState state, {bool force = false}) {
    final tag = state.currentSource?.tag;
    if (tag is! MediaItem) {
      return;
    }
    final queueEntryId = tag.extras?['queueEntryId']?.toString();
    final isRemote = tag.extras?['isRemote'] == true;
    final sameLogicalItem = _isSameLogicalMediaItem(
      snapshot: _snapshot,
      tag: tag,
      queueEntryId: queueEntryId,
    );
    if (!force && _crossfadeStartGeneration != null && !sameLogicalItem) {
      // The native primary queue won the race while crossfade startup was
      // waiting for a serialized AudioSink option write. Cancel the unopened
      // attempt and accept the primary's authoritative transition; starting
      // the standby now would replay the successor from zero on a second deck.
      _crossfadeGeneration++;
      _crossfadeStartGeneration = null;
      unawaited(_resetCrossfadeState(restorePrimaryVolume: true));
    } else if (!force && _crossfadeRamp != null && !sameLogicalItem) {
      // The primary playlist may reach its boundary a few milliseconds before
      // the volume ramp. Its native queue is now decoding the successor that
      // the standby deck already plays, so finish the role swap immediately
      // to prevent an audible duplicate/echo while keeping metadata atomic.
      unawaited(_promotePreparedCrossfadeImmediately());
      return;
    }
    if (isRemote && queueEntryId != null) {
      for (final source in _remoteQueueSources) {
        if (source.queueEntryId == queueEntryId) {
          _activeRemoteTrack = source.track;
          break;
        }
      }
      if (_snapshot.queueEntryId != queueEntryId) {
        _reportedFailureGeneration = null;
        _reportedFailureToken = null;
        _diagnosticGeneration = null;
        _diagnosticFuture = null;
      }
    }
    _emit(
      _snapshot.copyWith(
        title: tag.title,
        artist: tag.artist,
        album: tag.album,
        trackId: tag.id,
        queueEntryId: queueEntryId,
        sourceUrl: tag.extras?['sourceUrl']?.toString(),
        thumbnailUrl: displayArtworkSourceForMediaItem(tag),
        duration:
            _usableDuration(tag.duration) ??
            (sameLogicalItem ? _usableDuration(_snapshot.duration) : null),
        isRemote: isRemote,
        isExternal: tag.extras?['isExternal'] == true,
      ),
    );
  }

  void _reconcilePrimaryAfterCrossfadeAbort(
    AudioPlayer expectedPrimary, {
    int? expectedIndex,
    int? expectedPlaybackGeneration,
  }) {
    if (_disposed || !identical(expectedPrimary, _player)) {
      return;
    }
    if (expectedPlaybackGeneration != null &&
        (expectedPlaybackGeneration != _playbackGeneration ||
            expectedPrimary.currentIndex != expectedIndex)) {
      // An explicit load or a native playlist advance already established a
      // newer authoritative item; never overwrite it with the old terminal
      // event that was deferred during crossfade startup.
      return;
    }
    _handlePrimarySequenceState(expectedPrimary.sequenceState, force: true);
    final processingState = expectedPrimary.processingState;
    final status = switch (processingState) {
      ProcessingState.loading || ProcessingState.buffering =>
        expectedPrimary.playing
            ? PlayerStatus.playing
            : (_playWhenReady ? PlayerStatus.loading : PlayerStatus.paused),
      ProcessingState.completed => PlayerStatus.completed,
      _ => expectedPrimary.playing ? PlayerStatus.playing : PlayerStatus.paused,
    };
    final duration = _usableDuration(_snapshot.duration);
    final reportedPosition =
        processingState == ProcessingState.completed &&
            duration != null &&
            expectedPrimary.position < duration
        ? duration
        : expectedPrimary.position;
    _emit(_snapshot.copyWith(position: reportedPosition, status: status));
  }

  bool get _primaryStillRepresentsSnapshot {
    final tag = _player.sequenceState.currentSource?.tag;
    if (tag is! MediaItem) {
      return true;
    }
    return _isSameLogicalMediaItem(
      snapshot: _snapshot,
      tag: tag,
      queueEntryId: tag.extras?['queueEntryId']?.toString(),
    );
  }

  static AudioPlayer _createAudioPlayer() {
    final player = AudioPlayer(
      // Preserve the resolver's per-stream User-Agent. A player-wide value
      // overrides that header in just_audio and can invalidate signed YouTube
      // media URLs on Android.
      useProxyForRequestHeaders: false,
      audioLoadConfiguration: _androidAudioLoadConfiguration,
    );
    // Audio Lab de GhostMusic (Android): ecualizador, bajos, 3D, volumen...
    GhostAudioLab.instance.trackPlayer(player);
    return player;
  }

  static AudioPlayer _createCrossfadeAudioPlayer() {
    final player = AudioPlayer(
      // Either deck can become authoritative after a crossfade. Keep audio
      // session activation and interruption handling enabled on both roles.
      useProxyForRequestHeaders: false,
      audioLoadConfiguration: _androidAudioLoadConfiguration,
    );
    GhostAudioLab.instance.trackPlayer(player);
    return player;
  }

  late AudioPlayer _player;
  final AudioPlayer? _injectedCrossfadePlayer;
  final JustAudioPlayerFactory _crossfadePlayerFactory;
  final bool _supportsSkipSilence;
  final Duration _skipSilenceWriteTimeout;
  AudioPlayer? _crossfadePlayer;
  bool _injectedCrossfadePlayerUsed = false;
  final NotificationArtworkService _notificationArtworkService;
  final Duration _operationTimeout;
  final JustAudioOperationDeadline? _operationDeadline;
  final JustAudioRemoteDiagnosticProbe? _remoteDiagnosticProbe;
  final _snapshotController = StreamController<PlayerSnapshot>.broadcast();

  final List<StreamSubscription<dynamic>> _primarySubscriptions = [];

  PlayerSnapshot _snapshot = const PlayerSnapshot(status: PlayerStatus.idle);
  double _masterVolume = 1;
  int _playbackGeneration = 0;
  bool _playWhenReady = false;
  bool _playbackExplicitlySuppressed = false;
  bool _lastPrimaryPlaying = false;
  int _playIntentRevision = 0;
  int? _sourceLoadGeneration;

  bool get _sourceLoadPending => _sourceLoadGeneration == _playbackGeneration;

  void _beginPlaybackIntent(int generation) {
    _playIntentRevision++;
    _playWhenReady = true;
    _playbackExplicitlySuppressed = false;
    _sourceLoadGeneration = generation;
  }

  void _finishSourceLoad(int generation) {
    if (_sourceLoadGeneration == generation) {
      _sourceLoadGeneration = null;
    }
  }

  Future<bool> _prepareForSourceLoad(int generation) async {
    try {
      await _invalidateCrossfadeForExplicitAction();
    } catch (_) {
      _finishSourceLoad(generation);
      rethrow;
    }
    if (generation != _playbackGeneration || _disposed) {
      _finishSourceLoad(generation);
      return false;
    }
    return true;
  }

  int? _reportedFailureGeneration;
  Object? _reportedFailureToken;
  int? _diagnosticGeneration;
  Future<String>? _diagnosticFuture;
  TrackInfo? _activeRemoteTrack;
  bool _shuffleEnabled = false;
  PlaybackRepeatMode _repeatMode = PlaybackRepeatMode.off;
  List<String> _localQueueIds = const [];
  List<LocalTrack> _localQueueTracks = const [];
  bool _nativeLocalQueueLoaded = false;

  /// GhostMusic: segundo donde arranca la próxima carga (una sola vez).
  Duration? _nextLoadStartPosition;

  @override
  void setNextLoadStartPosition(Duration? position) {
    _nextLoadStartPosition =
        position != null && position > Duration.zero ? position : null;
  }

  Duration _takeNextLoadStartPosition() {
    final position = _nextLoadStartPosition;
    _nextLoadStartPosition = null;
    return position ?? Duration.zero;
  }
  List<RemotePlaybackSource> _remoteQueueSources = const [];
  bool _remoteHasSingleLogicalItem = false;
  Future<void> _remoteQueueMutationTail = Future<void>.value();
  _JustAudioOperationLease? _activeQueueOperation;
  int _remoteQueueRevision = 0;
  Stopwatch? _remoteStartupWatch;
  bool _loggedRemoteDuration = false;
  bool _crossfadeEnabled = false;
  Duration _crossfadeDuration = const Duration(seconds: 5);
  int _crossfadeGeneration = 0;
  CrossfadePlaybackSource? _preparedCrossfadeSource;
  _JustAudioCrossfadeLoadPlan? _preparedCrossfadePlan;
  Future<void>? _crossfadePreparation;
  CrossfadeRamp? _crossfadeRamp;
  bool _crossfadePromotionInProgress = false;
  Completer<void>? _crossfadePromotionCompletion;
  bool _disableCrossfadeAfterHandoff = false;
  bool _crossfadePaused = false;

  /// Mezcla tipo Apple Music: cuando la que entra ya se oye más que la que se
  /// va, pasa a ser la principal (pantalla, letra y controles cambian a la
  /// nueva) y la que se va termina de apagarse por detrás ("cola").
  CrossfadeRamp? _tailRamp;
  AudioPlayer? _tailPlayer;

  /// Corta la cola de la mezcla al instante (pausa, salto, otra canción...).
  void _killCrossfadeTail() {
    final ramp = _tailRamp;
    final player = _tailPlayer;
    _tailRamp = null;
    _tailPlayer = null;
    ramp?.cancel();
    if (player != null) {
      unawaited(player.setVolume(0).catchError((Object _) {}));
      unawaited(player.pause().catchError((Object _) {}));
      // La nueva quedó a medio subir: a su volumen normal.
      unawaited(
        _player
            .setVolume(_deckVolume(_player, _masterVolume))
            .catchError((Object _) {}),
      );
      djOutgoingTempo = 1.0;
      _ghostApplyDjTempo();
    }
  }

  /// Cuándo terminó la última mezcla (la que entra pasó a ser la principal).
  /// La siguiente mezcla se prepara unos segundos después: cargarla justo en
  /// el cambio hacía que la canción que entra se pausara un momento y siguiera
  /// desde donde iba (sobre todo en iPhone).
  DateTime _lastCrossfadePromotionAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const _crossfadeSettleAfterPromotion = Duration(seconds: 4);
  int? _crossfadeStartGeneration;
  bool _skipSilenceEnabled = false;
  bool _appliedSkipSilenceEnabled = false;
  bool _skipSilenceConfigurationPending = false;
  bool _skipSilenceDeckMismatch = false;
  final Set<AudioPlayer> _uncertainSkipSilencePlayers = <AudioPlayer>{};
  final Map<AudioPlayer, Object> _timedOutSkipSilenceWriteTokens =
      <AudioPlayer, Object>{};
  int _skipSilenceRevision = 0;
  Future<void> _skipSilenceWriteTail = Future<void>.value();
  final Map<AudioPlayer, int> _crossfadePlayLeases = <AudioPlayer, int>{};
  int _nextCrossfadePlayLease = 0;
  double _crossfadePrimaryGain = 1;

  /// Última posición de la canción que se va durante el crossfade (para
  /// notar si retrocede).
  Duration? _crossfadeOutgoingLastPosition;
  double _crossfadeIncomingGain = 0;
  Future<void> _crossfadeVolumeWriteTail = Future<void>.value();
  final Set<Future<void>> _crossfadeRetirements = <Future<void>>{};
  int _standbyRetirementGeneration = 0;
  Future<void> _seekTail = Future<void>.value();
  int _seekRevision = 0;
  StreamSubscription<PlayerException>? _crossfadeErrorSubscription;
  bool _disposed = false;
  bool _appInBackground = false;

  bool _shouldPublishPositionSnapshot(Duration position) {
    if (!_appInBackground) {
      return true;
    }
    final delta = position - _snapshot.position;
    // A seek, a new item or an accelerated silence jump is reported at once.
    return delta < Duration.zero ||
        delta >= _backgroundPositionSnapshotInterval;
  }

  Future<void> _initializeNotificationArtworkSafely() async {
    try {
      await _notificationArtworkService.initialize();
    } catch (error, stackTrace) {
      developer.log(
        'Optional notification artwork initialization failed',
        name: 'GhostPlayback',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Stream<PlayerSnapshot> get snapshotStream => _snapshotController.stream;

  @override
  PlayerSnapshot get currentSnapshot => _snapshot;

  @override
  bool get supportsLocalQueueReplacement => true;

  @override
  bool get crossfadeEnabled => _crossfadeEnabled;

  @override
  bool get supportsSkipSilence => _supportsSkipSilence;

  @override
  bool get skipSilenceEnabled => _skipSilenceEnabled;

  @override
  Future<void> configureSkipSilence({required bool enabled}) async {
    _skipSilenceEnabled = enabled;
    final revision = ++_skipSilenceRevision;
    if (_disposed || !_supportsSkipSilence) {
      return;
    }
    if (_crossfadeRamp != null ||
        _crossfadeStartGeneration != null ||
        _crossfadePromotionInProgress) {
      // Reconfiguring ExoPlayer's AudioSink while both decks are audible can
      // produce a discontinuity. Keep this transition untouched and apply the
      // newest value immediately after its atomic promotion or reset.
      _skipSilenceConfigurationPending = true;
      return;
    }
    _skipSilenceConfigurationPending = false;
    final synchronized = await _scheduleSkipSilenceApply(revision);
    if (!synchronized && revision == _skipSilenceRevision) {
      final hadMismatchedStandby = _skipSilenceDeckMismatch;
      await _discardUnsynchronizedCrossfadeDeck();
      if (!hadMismatchedStandby && revision == _skipSilenceRevision) {
        // With only the active deck there is nothing to quarantine. Perform
        // one forced, bounded resynchronization now instead of leaving the
        // preference pending until a future standby happens to be prepared.
        await _flushPendingSkipSilenceConfiguration();
      }
    } else if (synchronized &&
        revision == _skipSilenceRevision &&
        !_skipSilenceConfigurationPending) {
      // This write may have superseded a flush that an already-due crossfade
      // was waiting on. Wake that handoff even when the outgoing deck has
      // completed and can no longer publish another position event.
      _maybeStartCrossfade();
    }
  }

  Future<bool> _scheduleSkipSilenceApply(int revision) {
    final previous = _skipSilenceWriteTail;
    final write = previous.catchError((_) {}).then<bool>((_) async {
      if (_disposed ||
          !_supportsSkipSilence ||
          revision != _skipSilenceRevision) {
        return true;
      }
      if (_crossfadeRamp != null ||
          _crossfadeStartGeneration != null ||
          _crossfadePromotionInProgress) {
        _skipSilenceConfigurationPending = true;
        return true;
      }
      final enabled = _skipSilenceEnabled;
      final players = <AudioPlayer>{_player, ?_crossfadePlayer}.toList();
      final results = await Future.wait<_SkipSilenceWriteResult>([
        for (final player in players)
          _applySkipSilenceToPlayer(player, enabled, logFailure: false),
      ]);
      if (_disposed || revision != _skipSilenceRevision) {
        // A newer serialized write will converge every surviving deck. Never
        // let this obsolete result discard a standby prepared for that value.
        return true;
      }
      if (results.contains(_SkipSilenceWriteResult.timedOut)) {
        // The call may have reached ExoPlayer even though its channel response
        // was lost. Do not retry the same value (just_audio may short-circuit
        // it locally) and never let an uncertain standby become audible.
        if (players.length > 1) {
          _skipSilenceDeckMismatch = true;
        }
        _skipSilenceConfigurationPending = true;
        return false;
      }
      final failedPlayers = <AudioPlayer>[
        for (var index = 0; index < players.length; index++)
          if (results[index] == _SkipSilenceWriteResult.failed) players[index],
      ];
      if (failedPlayers.isNotEmpty) {
        // Player activation can briefly race the first platform-channel call.
        // Retry only the failed decks once; successful decks are left alone.
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (_disposed || revision != _skipSilenceRevision) {
          return true;
        }
        final retryResults = await Future.wait<_SkipSilenceWriteResult>([
          for (final player in failedPlayers)
            _applySkipSilenceToPlayer(player, enabled),
        ]);
        if (_disposed || revision != _skipSilenceRevision) {
          return true;
        }
        if (retryResults.any(
          (result) => result != _SkipSilenceWriteResult.applied,
        )) {
          if (players.length > 1) {
            // Never allow a mismatched standby to become audible.
            _skipSilenceDeckMismatch = true;
          }
          if (revision == _skipSilenceRevision) {
            _skipSilenceConfigurationPending = true;
          }
          return false;
        }
      }
      _appliedSkipSilenceEnabled = enabled;
      _skipSilenceDeckMismatch = false;
      if (revision == _skipSilenceRevision) {
        _skipSilenceConfigurationPending = false;
      }
      return true;
    });
    _skipSilenceWriteTail = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<_SkipSilenceWriteResult> _applySkipSilenceToPlayer(
    AudioPlayer player,
    bool enabled, {
    bool logFailure = true,
  }) async {
    if (_timedOutSkipSilenceWriteTokens.containsKey(player)) {
      // The original method-channel call is still alive. A second write could
      // appear to succeed and then be rolled back when that older Future
      // finally fails inside just_audio, so wait for its settlement callback.
      _uncertainSkipSilencePlayers.add(player);
      return _SkipSilenceWriteResult.timedOut;
    }
    final requiresForcedResynchronization = _uncertainSkipSilencePlayers
        .contains(player);

    Future<_SkipSilenceWriteResult> writeValue(bool value) async {
      final nativeWrite = player.setSkipSilenceEnabled(value);
      try {
        await nativeWrite.timeout(_skipSilenceWriteTimeout);
        return _SkipSilenceWriteResult.applied;
      } on TimeoutException catch (error, stackTrace) {
        _uncertainSkipSilencePlayers.add(player);
        _trackTimedOutSkipSilenceWrite(player, nativeWrite);
        developer.log(
          'skip silence configuration timed out',
          name: 'GhostPlayback',
          error: error,
          stackTrace: stackTrace,
        );
        return _SkipSilenceWriteResult.timedOut;
      } catch (error, stackTrace) {
        if (requiresForcedResynchronization) {
          _uncertainSkipSilencePlayers.add(player);
        }
        // This is an auxiliary audio processor. Its failure must never stop,
        // seek, reload or dismantle either crossfade deck.
        if (logFailure) {
          developer.log(
            'skip silence configuration failed after retry',
            name: 'GhostPlayback',
            error: error,
            stackTrace: stackTrace,
          );
        }
        return _SkipSilenceWriteResult.failed;
      }
    }

    // just_audio updates its local value before awaiting the Android method
    // channel. Once an ambiguous call has actually settled, toggle through the
    // opposite value so the desired write cannot be satisfied by that cache.
    if (requiresForcedResynchronization) {
      final reset = await writeValue(!enabled);
      if (reset != _SkipSilenceWriteResult.applied) {
        return reset;
      }
    }
    final result = await writeValue(enabled);
    if (result == _SkipSilenceWriteResult.applied) {
      _uncertainSkipSilencePlayers.remove(player);
    }
    return result;
  }

  void _trackTimedOutSkipSilenceWrite(
    AudioPlayer player,
    Future<void> nativeWrite,
  ) {
    final token = Object();
    _timedOutSkipSilenceWriteTokens[player] = token;
    unawaited(
      nativeWrite.then<void>(
        (_) => _handleTimedOutSkipSilenceWriteSettlement(player, token),
        onError: (Object _, StackTrace _) =>
            _handleTimedOutSkipSilenceWriteSettlement(player, token),
      ),
    );
  }

  void _handleTimedOutSkipSilenceWriteSettlement(
    AudioPlayer player,
    Object token,
  ) {
    if (!identical(_timedOutSkipSilenceWriteTokens[player], token)) {
      return;
    }
    _timedOutSkipSilenceWriteTokens.remove(player);
    if (_disposed ||
        (!identical(player, _player) && !identical(player, _crossfadePlayer))) {
      _uncertainSkipSilencePlayers.remove(player);
      return;
    }
    // Whether the old call eventually succeeded or rolled its optimistic
    // cache back, its ordering is now known and a forced latest-value write is
    // safe. Recover asynchronously without blocking stop/seek/UI operations.
    _skipSilenceConfigurationPending = true;
    unawaited(_recoverSkipSilenceAfterTimedOutWrite());
  }

  Future<void> _recoverSkipSilenceAfterTimedOutWrite() async {
    try {
      await _flushPendingSkipSilenceConfiguration();
    } catch (error, stackTrace) {
      if (!_disposed) {
        developer.log(
          'skip silence timeout recovery failed',
          name: 'GhostPlayback',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  bool get _hasUncertainSkipSilenceDecks {
    bool isUncertain(AudioPlayer player) =>
        _uncertainSkipSilencePlayers.contains(player) ||
        _timedOutSkipSilenceWriteTokens.containsKey(player);
    final standby = _crossfadePlayer;
    return isUncertain(_player) || (standby != null && isUncertain(standby));
  }

  Future<void> _discardUnsynchronizedCrossfadeDeck() async {
    if (_disposed || !_skipSilenceDeckMismatch || _crossfadePlayer == null) {
      return;
    }
    _crossfadeGeneration++;
    await _resetCrossfadeState(restorePrimaryVolume: true);
  }

  Future<void> _flushPendingSkipSilenceConfiguration() async {
    if (!_skipSilenceConfigurationPending ||
        _disposed ||
        _crossfadeRamp != null ||
        _crossfadeStartGeneration != null ||
        _crossfadePromotionInProgress) {
      return;
    }
    _skipSilenceConfigurationPending = false;
    final revision = _skipSilenceRevision;
    final synchronized = await _scheduleSkipSilenceApply(revision);
    if (!synchronized && revision == _skipSilenceRevision) {
      await _discardUnsynchronizedCrossfadeDeck();
      return;
    }
    if (synchronized &&
        revision == _skipSilenceRevision &&
        !_skipSilenceConfigurationPending) {
      // A crossfade startup may have yielded specifically for this write.
      // Re-evaluate immediately; a completed outgoing deck will not emit
      // another position tick to wake the handoff up.
      _maybeStartCrossfade();
    }
  }

  @override
  Future<void> configureCrossfade({
    required bool enabled,
    required Duration duration,
  }) async {
    if (duration <= Duration.zero) {
      throw ArgumentError.value(duration, 'duration', 'Must be positive.');
    }
    _crossfadeDuration = duration;
    final decision = crossfadeConfigurationDecision(
      currentEnabled: _crossfadeEnabled,
      overlapActive: _crossfadeRamp != null,
      requestedEnabled: enabled,
    );
    _crossfadeEnabled = decision.enabled;
    _disableCrossfadeAfterHandoff = decision.disableAfterHandoff;
    switch (decision.action) {
      case CrossfadeConfigurationAction.checkStart:
        _maybeStartCrossfade();
      case CrossfadeConfigurationAction.reset:
        _crossfadeGeneration++;
        await _resetCrossfadeState(restorePrimaryVolume: true);
      case CrossfadeConfigurationAction.none:
      case CrossfadeConfigurationAction.deferDisable:
        return;
    }
  }

  @override
  Future<void> prepareCrossfade(CrossfadePlaybackSource? source) async {
    if (_disposed) {
      return;
    }
    if (!_crossfadeEnabled || source == null) {
      _crossfadeGeneration++;
      await _resetCrossfadeState(restorePrimaryVolume: true);
      return;
    }
    if (_crossfadeRamp != null) {
      return;
    }
    // No cargar la siguiente en el reproductor que todavía se está apagando.
    for (var i = 0; i < 60 && _tailPlayer != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (_disposed || !_crossfadeEnabled) return;
    }
    final sincePromotion = DateTime.now().difference(_lastCrossfadePromotionAt);
    if (sincePromotion >= Duration.zero &&
        sincePromotion < _crossfadeSettleAfterPromotion) {
      await Future<void>.delayed(
        _crossfadeSettleAfterPromotion - sincePromotion,
      );
      if (_disposed || !_crossfadeEnabled || _crossfadeRamp != null) {
        return;
      }
    }

    final effectiveSource = _effectiveCrossfadeSource(source);
    // Capture the physical successor before the first await. This preserves a
    // duplicate occurrence selected by just_audio's native shuffle order.
    final loadPlan = _crossfadeLoadPlan(effectiveSource);
    final existing = _preparedCrossfadeSource;
    final preparation = _crossfadePreparation;
    if (existing?.logicalKey == effectiveSource.logicalKey &&
        _preparedCrossfadePlan?.initialIndex == loadPlan.initialIndex) {
      if (preparation != null) {
        await preparation;
      }
      return;
    }
    final generation = ++_crossfadeGeneration;
    // Promotion schedules a delayed stop for the outgoing deck. Cancel that
    // retirement synchronously, before any awaited volume/reset work, when the
    // same deck is about to be reused for the next preparation.
    _standbyRetirementGeneration++;
    await _resetCrossfadeState(
      restorePrimaryVolume: true,
      preserveStandby: preparation == null,
    );
    if (!_isCrossfadeCurrent(generation)) {
      return;
    }
    final future = _prepareCrossfadeSource(
      effectiveSource,
      loadPlan,
      generation,
    );
    _crossfadePreparation = future;
    try {
      await future;
    } finally {
      if (identical(_crossfadePreparation, future)) {
        _crossfadePreparation = null;
      }
    }
  }

  CrossfadePlaybackSource _effectiveCrossfadeSource(
    CrossfadePlaybackSource requested,
  ) {
    if (_nativeLocalQueueLoaded && requested is LocalCrossfadePlaybackSource) {
      final nextIndex = _player.nextIndex;
      if (nextIndex != null &&
          nextIndex >= 0 &&
          nextIndex < _localQueueTracks.length) {
        // just_audio owns the effective shuffled order for a native local
        // playlist. Use that exact successor instead of a second random plan.
        return LocalCrossfadePlaybackSource(_localQueueTracks[nextIndex]);
      }
    }
    return requested;
  }

  Future<void> _prepareCrossfadeSource(
    CrossfadePlaybackSource source,
    _JustAudioCrossfadeLoadPlan plan,
    int generation,
  ) async {
    _standbyRetirementGeneration++;
    final incoming = _crossfadePlayer ??= _newCrossfadePlayer();
    _crossfadeErrorSubscription = incoming.errorStream.listen((error) {
      if (_isCrossfadeCurrent(generation) &&
          identical(incoming, _crossfadePlayer)) {
        developer.log(
          'just_audio standby error',
          name: 'GhostPlayback',
          error: error,
        );
        unawaited(_abortCrossfadeGeneration(generation));
      }
    });
    try {
      // A promoted outgoing deck can still be advancing silently during the
      // short retirement grace. Pause it before replacing its source so a
      // reused standby never auto-starts the next song at volume zero.
      await incoming.pause();
      await incoming.setVolume(0);
      if (_supportsSkipSilence) {
        final synchronized = await _scheduleSkipSilenceApply(
          _skipSilenceRevision,
        );
        if (!synchronized) {
          throw StateError('Crossfade decks could not synchronize silence.');
        }
      }
      if (!_isCrossfadeCurrent(generation) ||
          !identical(incoming, _crossfadePlayer)) {
        return;
      }
      await incoming
          .setAudioSources(
            plan.audioSources,
            initialIndex: plan.initialIndex,
            initialPosition: Duration.zero,
            preload: true,
            shuffleOrder: plan.shuffleOrder,
          )
          .timeout(_operationTimeout);
      if (!_isCrossfadeCurrent(generation) ||
          !identical(incoming, _crossfadePlayer)) {
        return;
      }
      // Publish the physical plan before the option writes. A concurrent
      // shuffle/repeat setter can then target both decks even while this
      // preparation is between its two native option calls.
      _preparedCrossfadePlan = plan;
      await _applyPlaybackOptionsTo(
        incoming,
        hasRemoteQueue: plan.remoteSources.isNotEmpty,
        remoteHasSingleLogicalItem: plan.remoteHasSingleLogicalItem,
      );
      if (!_isCrossfadeCurrent(generation) ||
          !identical(incoming, _crossfadePlayer)) {
        return;
      }
      _preparedCrossfadeSource = source;
      _maybeStartCrossfade();
    } catch (error, stackTrace) {
      if (_isCrossfadeCurrent(generation)) {
        developer.log(
          'just_audio crossfade preload failed',
          name: 'GhostPlayback',
          error: error,
          stackTrace: stackTrace,
        );
        _crossfadeGeneration++;
        await _resetCrossfadeState(restorePrimaryVolume: true);
      }
    }
  }

  AudioPlayer _newCrossfadePlayer() {
    final injected = _injectedCrossfadePlayer;
    if (injected != null && !_injectedCrossfadePlayerUsed) {
      _injectedCrossfadePlayerUsed = true;
      return injected;
    }
    return _crossfadePlayerFactory();
  }

  _JustAudioCrossfadeLoadPlan _crossfadeLoadPlan(
    CrossfadePlaybackSource source,
  ) {
    switch (source) {
      case LocalCrossfadePlaybackSource(:final track):
        final tracks = _nativeLocalQueueLoaded
            ? List<LocalTrack>.of(_localQueueTracks)
            : <LocalTrack>[];
        final nativeNextIndex = _nativeLocalQueueLoaded
            ? _player.nextIndex
            : null;
        var targetIndex =
            nativeNextIndex != null &&
                nativeNextIndex >= 0 &&
                nativeNextIndex < tracks.length &&
                tracks[nativeNextIndex].id == track.id &&
                tracks[nativeNextIndex].filePath == track.filePath
            ? nativeNextIndex
            : tracks.indexWhere(
                (candidate) =>
                    candidate.id == track.id &&
                    candidate.filePath == track.filePath,
              );
        if (targetIndex < 0) {
          tracks.add(track);
          targetIndex = tracks.length - 1;
        }
        final activeShuffleIndices = _nativeLocalQueueLoaded
            ? List<int>.of(_player.shuffleIndices)
            : const <int>[];
        final hasCompleteShuffleOrder =
            activeShuffleIndices.length == tracks.length &&
            activeShuffleIndices.toSet().length == tracks.length &&
            activeShuffleIndices.every(
              (index) => index >= 0 && index < tracks.length,
            );
        return _JustAudioCrossfadeLoadPlan(
          audioSources: tracks.map(_localAudioSource).toList(growable: false),
          initialIndex: targetIndex,
          localTracks: tracks,
          remoteSources: const [],
          remoteHasSingleLogicalItem: false,
          nativeLocalQueueLoaded: _nativeLocalQueueLoaded,
          shuffleOrder: hasCompleteShuffleOrder
              ? _FixedShuffleOrder(activeShuffleIndices)
              : null,
        );
      case RemoteCrossfadePlaybackSource(:final source):
        final sources = List<RemotePlaybackSource>.of(_remoteQueueSources);
        var targetIndex = sources.indexWhere(
          (candidate) => candidate.sourceKey == source.sourceKey,
        );
        if (targetIndex < 0) {
          sources.add(source);
          targetIndex = sources.length - 1;
        }
        return _JustAudioCrossfadeLoadPlan(
          audioSources: sources.map(_remoteAudioSource).toList(growable: false),
          initialIndex: targetIndex,
          localTracks: const [],
          remoteSources: sources,
          remoteHasSingleLogicalItem: source.isOnlyLogicalQueueItem,
          nativeLocalQueueLoaded: false,
          shuffleOrder: null,
        );
    }
  }

  bool _isCrossfadeCurrent(int generation) =>
      !_disposed && _crossfadeEnabled && generation == _crossfadeGeneration;

  Future<void> _abortCrossfadeGeneration(int generation) async {
    if (!_isCrossfadeCurrent(generation)) {
      return;
    }
    _crossfadeGeneration++;
    await _resetCrossfadeState(restorePrimaryVolume: true);
  }

  Future<void> _resetCrossfadeState({
    required bool restorePrimaryVolume,
    bool preserveStandby = false,
  }) async {
    _killCrossfadeTail();
    _crossfadeRamp?.cancel();
    _crossfadeRamp = null;
    _crossfadeStartGeneration = null;
    _crossfadePrimaryGain = 1;
    _crossfadeIncomingGain = 0;
    if (_disableCrossfadeAfterHandoff) {
      // The user may disable crossfade after both decks became audible and
      // the incoming deck may then fail before promotion. Consume the pending
      // setting synchronously so a late reset cannot leave the service enabled
      // while Settings already says it is off.
      _disableCrossfadeAfterHandoff = false;
      _crossfadeEnabled = false;
    }
    _crossfadePaused = false;
    _preparedCrossfadeSource = null;
    _preparedCrossfadePlan = null;
    _crossfadePreparation = null;
    final incoming = _crossfadePlayer;
    if (!preserveStandby) {
      _standbyRetirementGeneration++;
      // Detach synchronously before the first await. Any setting change that
      // arrives while reset is cancelling subscriptions will then target only
      // the surviving primary deck, never a player about to be disposed.
      _crossfadePlayer = null;
      _skipSilenceDeckMismatch = false;
    }
    await _crossfadeErrorSubscription?.cancel();
    _crossfadeErrorSubscription = null;
    if (incoming != null && !preserveStandby) {
      // A setter already in flight may still reference the detached deck.
      // Let that in-flight native write finish before teardown.
      await _skipSilenceWriteTail;
      _uncertainSkipSilencePlayers.remove(incoming);
      _timedOutSkipSilenceWriteTokens.remove(incoming);
      _crossfadePlayLeases.remove(incoming);
      try {
        await incoming.stop().timeout(const Duration(seconds: 2));
      } catch (_) {
        // A stale standby must never block the logical player.
      }
      try {
        await incoming.dispose().timeout(const Duration(seconds: 2));
      } catch (_) {
        // Native teardown is best effort after an interrupted preload.
      }
    }
    if (restorePrimaryVolume && !_disposed) {
      try {
        // A ramp tick may already be queued when cancellation wins. Restore
        // through the same lane so this write is guaranteed to be last.
        await _writePrimaryCrossfadeVolume(_masterVolume);
      } catch (_) {
        // The next explicit load restores the logical master volume.
      }
    }
    await _flushPendingSkipSilenceConfiguration();
  }

  Future<void> _invalidateCrossfadeForExplicitAction() async {
    _crossfadeGeneration++;
    final promotion = _crossfadePromotionCompletion;
    if (promotion != null) {
      await promotion.future;
    }
    await _resetCrossfadeState(restorePrimaryVolume: true);
  }

  Future<void> _awaitCrossfadeShutdownBarrier() async {
    final promotion = _crossfadePromotionCompletion;
    final timeout = _operationTimeout < _crossfadeShutdownGrace
        ? _operationTimeout
        : _crossfadeShutdownGrace;
    try {
      await Future.wait<void>([
        if (promotion != null) promotion.future,
        _crossfadeVolumeWriteTail,
        _skipSilenceWriteTail,
      ]).timeout(timeout);
    } catch (_) {
      // AudioPlayer.dispose is the bounded fallback for an unresponsive native
      // command. Reaching it only after this grace period keeps the normal path
      // serialized without letting a wedged load block application shutdown.
    }
  }

  void _maybeStartCrossfade({Duration? positionOverride}) {
    if (_skipSilenceDeckMismatch ||
        _skipSilenceConfigurationPending ||
        _hasUncertainSkipSilenceDecks) {
      return;
    }
    final outgoingCompleted =
        _player.processingState == ProcessingState.completed;
    // Wait until the outgoing deck is actually ready (or completed) and prefer
    // the real native decoder duration over catalog metadata so streams that
    // are longer than their catalog entry never start crossfading ~10-15s early.
    if (!outgoingCompleted && _player.processingState != ProcessingState.ready) {
      return;
    }
    final trackDuration =
        _usableDuration(_player.duration) ?? _usableDuration(_snapshot.duration);
    final currentPosition =
        positionOverride ??
        (outgoingCompleted && trackDuration != null
            ? trackDuration
            : _player.position);
    if (!outgoingCompleted && currentPosition <= Duration.zero) {
      return;
    }
    final effectiveDuration = crossfadeStartDuration(
      enabled: _crossfadeEnabled,
      disposed: _disposed,
      overlapActive:
          _crossfadeRamp != null || _crossfadeStartGeneration != null,
      promotionInProgress: _crossfadePromotionInProgress,
      sourcePrepared: _preparedCrossfadeSource != null,
      standbyReady: _crossfadePlayer != null,
      playing: _snapshot.status == PlayerStatus.playing || outgoingCompleted,
      trackDuration: trackDuration,
      position: currentPosition,
      configuredDuration: _crossfadeDuration,
      allowLateStart:
          outgoingCompleted ||
          (_supportsSkipSilence && _appliedSkipSilenceEnabled),
    );
    if (effectiveDuration == null) return;
    final generation = _crossfadeGeneration;
    _crossfadeStartGeneration = generation;
    unawaited(_runCrossfade(generation, effectiveDuration));
  }

  Future<void> _runCrossfade(int generation, Duration duration) async {
    final startupPrimary = _player;
    final startupPrimaryIndex = startupPrimary.currentIndex;
    final startupPlaybackGeneration = _playbackGeneration;
    try {
      // A native AudioSink option write and the first volume ramp must never
      // start concurrently. Once this lane drains, the pending marker keeps
      // newer skip-silence writes deferred until promotion.
      await _skipSilenceWriteTail;
      final outgoing = _player;
      final incoming = _crossfadePlayer;
      final source = _preparedCrossfadeSource;
      if (incoming == null ||
          source == null ||
          !_isCrossfadeCurrent(generation) ||
          _crossfadeRamp != null ||
          _skipSilenceDeckMismatch ||
          _skipSilenceConfigurationPending ||
          _hasUncertainSkipSilenceDecks ||
          _crossfadeStartGeneration != generation) {
        return;
      }
      final outgoingCompleted =
          outgoing.processingState == ProcessingState.completed;
      if (!outgoingCompleted &&
          outgoing.processingState != ProcessingState.ready) {
        return;
      }
      final trackDuration =
          _usableDuration(outgoing.duration) ??
          _usableDuration(_snapshot.duration);
      final currentPosition = outgoingCompleted && trackDuration != null
          ? trackDuration
          : outgoing.position;
      if (!outgoingCompleted && currentPosition <= Duration.zero) {
        return;
      }
      final currentRampDuration = crossfadeStartDuration(
        enabled: _crossfadeEnabled,
        disposed: _disposed,
        overlapActive: false,
        promotionInProgress: _crossfadePromotionInProgress,
        sourcePrepared: true,
        standbyReady: true,
        playing: _snapshot.status == PlayerStatus.playing || outgoingCompleted,
        trackDuration: trackDuration,
        position: currentPosition,
        configuredDuration: duration,
        allowLateStart:
            outgoingCompleted ||
            (_supportsSkipSilence && _appliedSkipSilenceEnabled),
      );
      if (currentRampDuration == null) {
        return;
      }
      late final CrossfadeRamp ramp;
      var earlyPromotionStarted = false;
      ramp = CrossfadeRamp(
        duration: currentRampDuration,
        applyGains: (gains) async {
          // Después del cambio, la que se va sigue apagándose como "cola".
          final inTail =
              identical(_tailRamp, ramp) &&
              identical(_tailPlayer, outgoing) &&
              identical(_player, incoming);
          if (inTail) {
            final master = _masterVolume;
            await _writeCrossfadeVolumes(
              outgoing: outgoing,
              incoming: incoming,
              outgoingVolume: gains.outgoing * master,
              incomingVolume: gains.incoming * master,
            );
            return;
          }
          if (!_isCrossfadeCurrent(generation) ||
              !identical(_crossfadeRamp, ramp) ||
              !identical(_player, outgoing) ||
              !identical(_crossfadePlayer, incoming)) {
            return;
          }
          // Como Apple Music: cuando la que se va ya casi no se oye (la nueva
          // suena el triple), la pantalla y la letra pasan a la nueva.
          if (!earlyPromotionStarted &&
              gains.incoming > 0 &&
              gains.outgoing * 3 <= gains.incoming &&
              !_crossfadePaused &&
              !_crossfadePromotionInProgress) {
            earlyPromotionStarted = true;
            unawaited(
              _promoteCrossfadePlayer(
                generation: generation,
                outgoing: outgoing,
                incoming: incoming,
                source: source,
                tailRamp: ramp,
              ).catchError((Object _) {}),
            );
          }
          _crossfadePrimaryGain = gains.outgoing;
          _crossfadeIncomingGain = gains.incoming;
          final master = _masterVolume;
          await _writeCrossfadeVolumes(
            outgoing: outgoing,
            incoming: incoming,
            outgoingVolume: gains.outgoing * master,
            incomingVolume: gains.incoming * master,
          );
        },
      );
      _crossfadeRamp = ramp;
      _crossfadeStartGeneration = null;
      // Asegurar volumen en 0 antes de arrancar el segundo AVPlayer para evitar
      // el golpe/corte inicial cuando entra la siguiente canción en iOS.
      await _writeCrossfadeVolumes(
        outgoing: outgoing,
        incoming: incoming,
        outgoingVolume: _masterVolume,
        incomingVolume: 0,
      );
      unawaited(_playCrossfadeIncoming(incoming, generation, source));
      if (Platform.isIOS) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      final completion = ramp.start();
      if (_crossfadePaused ||
          (_snapshot.status != PlayerStatus.playing && !outgoingCompleted)) {
        ramp.pause();
        await incoming.pause();
      }
      final completed = await completion;
      // La mezcla ya había pasado a la nueva: terminar la cola.
      if (identical(_tailRamp, ramp)) {
        final tail = _tailPlayer;
        _tailRamp = null;
        _tailPlayer = null;
        if (tail != null) {
          await tail.setVolume(0).catchError((Object _) {});
          if (identical(tail, _crossfadePlayer)) {
            _scheduleCrossfadeRetirement(tail);
          } else {
            await tail.pause().catchError((Object _) {});
          }
        }
        djOutgoingTempo = 1.0;
        _ghostApplyDjTempo();
        return;
      }
      if (!completed ||
          !_isCrossfadeCurrent(generation) ||
          !identical(_crossfadeRamp, ramp) ||
          !identical(_crossfadePlayer, incoming)) {
        return;
      }
      await _promoteCrossfadePlayer(
        generation: generation,
        outgoing: outgoing,
        incoming: incoming,
        source: source,
      );
    } catch (error, stackTrace) {
      if (_isCrossfadeCurrent(generation)) {
        developer.log(
          'just_audio crossfade failed',
          name: 'GhostPlayback',
          error: error,
          stackTrace: stackTrace,
        );
        _crossfadeGeneration++;
        await _resetCrossfadeState(restorePrimaryVolume: true);
        if (!_disposed) {
          // Promotion may already have moved the primary playlist before a
          // later native option/volume write failed. Reflect its authoritative
          // item so metadata can never remain on the outgoing song.
          _reconcilePrimaryAfterCrossfadeAbort(_player);
        }
      }
    } finally {
      final ownedPendingStart = _crossfadeStartGeneration == generation;
      if (ownedPendingStart) {
        _crossfadeStartGeneration = null;
      }
      if (ownedPendingStart) {
        await _flushPendingSkipSilenceConfiguration();
      }
      if (_crossfadeRamp == null &&
          _crossfadeStartGeneration == null &&
          !_crossfadePromotionInProgress &&
          startupPrimary.processingState == ProcessingState.completed) {
        _reconcilePrimaryAfterCrossfadeAbort(
          startupPrimary,
          expectedIndex: startupPrimaryIndex,
          expectedPlaybackGeneration: startupPlaybackGeneration,
        );
      }
    }
  }

  Future<void> _playCrossfadeIncoming(
    AudioPlayer incoming,
    int generation,
    CrossfadePlaybackSource source,
  ) async {
    final lease = ++_nextCrossfadePlayLease;
    _crossfadePlayLeases[incoming] = lease;
    final playbackGeneration = _playbackGeneration;
    final expectedSourceTag = incoming.sequenceState.currentSource?.tag;
    bool ownsSource() =>
        _crossfadePlayLeases[incoming] == lease &&
        expectedSourceTag != null &&
        identical(incoming.sequenceState.currentSource?.tag, expectedSourceTag);
    try {
      await incoming.play();
    } catch (error, stackTrace) {
      try {
        if (ownsSource() &&
            _isCrossfadeCurrent(generation) &&
            identical(incoming, _crossfadePlayer)) {
          developer.log(
            'just_audio standby play failed',
            name: 'GhostPlayback',
            error: error,
            stackTrace: stackTrace,
          );
          await _abortCrossfadeGeneration(generation);
        } else if (ownsSource() &&
            !_disposed &&
            playbackGeneration == _playbackGeneration &&
            identical(incoming, _player)) {
          // play() may fail after this physical deck has already been promoted.
          // Follow the deck across the role swap instead of dropping that late
          // failure merely because it is no longer named `_crossfadePlayer`.
          developer.log(
            'promoted crossfade deck failed to start',
            name: 'GhostPlayback',
            error: error,
            stackTrace: stackTrace,
          );
          await _reportPlaybackFailure(
            error,
            playbackGeneration,
            switch (source) {
              RemoteCrossfadePlaybackSource(:final source) => source.track,
              _ => null,
            },
            isStillCurrent: () =>
                ownsSource() &&
                playbackGeneration == _playbackGeneration &&
                identical(incoming, _player),
          );
        }
      } catch (recoveryError, recoveryStackTrace) {
        if (!_disposed) {
          developer.log(
            'crossfade play failure recovery failed',
            name: 'GhostPlayback',
            error: recoveryError,
            stackTrace: recoveryStackTrace,
          );
        }
      }
    } finally {
      if (_crossfadePlayLeases[incoming] == lease) {
        _crossfadePlayLeases.remove(incoming);
      }
    }
  }

  Future<void> _promotePreparedCrossfadeImmediately({
    Future<void> Function()? onPromotionFailure,
  }) async {
    final outgoing = _player;
    final incoming = _crossfadePlayer;
    final source = _preparedCrossfadeSource;
    final ramp = _crossfadeRamp;
    final generation = _crossfadeGeneration;
    if (incoming == null ||
        source == null ||
        ramp == null ||
        _crossfadePromotionInProgress) {
      return;
    }
    try {
      if (!_isCrossfadeCurrent(generation) ||
          !identical(outgoing, _player) ||
          !identical(incoming, _crossfadePlayer) ||
          !identical(ramp, _crossfadeRamp) ||
          _crossfadePromotionInProgress) {
        return;
      }
      ramp.cancel();
      await _promoteCrossfadePlayer(
        generation: generation,
        outgoing: outgoing,
        incoming: incoming,
        source: source,
      );
      if (!identical(incoming, _player) &&
          !_crossfadePromotionInProgress &&
          _isCrossfadeCurrent(generation) &&
          identical(outgoing, _player) &&
          identical(ramp, _crossfadeRamp)) {
        throw StateError('Immediate crossfade promotion did not complete.');
      }
    } catch (error, stackTrace) {
      if (!_disposed) {
        developer.log(
          'immediate crossfade promotion failed',
          name: 'GhostPlayback',
          error: error,
          stackTrace: stackTrace,
        );
      }
      try {
        if (_isCrossfadeCurrent(generation) &&
            identical(outgoing, _player) &&
            identical(incoming, _crossfadePlayer)) {
          _crossfadeGeneration++;
          await _resetCrossfadeState(restorePrimaryVolume: true);
          _reconcilePrimaryAfterCrossfadeAbort(outgoing);
          if (onPromotionFailure != null) {
            await onPromotionFailure();
          }
        }
      } catch (recoveryError, recoveryStackTrace) {
        if (!_disposed) {
          developer.log(
            'immediate crossfade recovery failed',
            name: 'GhostPlayback',
            error: recoveryError,
            stackTrace: recoveryStackTrace,
          );
        }
      }
    }
  }

  Future<void> _promoteCrossfadePlayer({
    required int generation,
    required AudioPlayer outgoing,
    required AudioPlayer incoming,
    required CrossfadePlaybackSource source,
    // Si viene, la nueva pasa a ser la principal a media mezcla y la que se
    // va sigue apagándose con esta rampa.
    CrossfadeRamp? tailRamp,
  }) async {
    if (_crossfadePromotionInProgress ||
        !_isCrossfadeCurrent(generation) ||
        !identical(outgoing, _player) ||
        !identical(incoming, _crossfadePlayer)) {
      return;
    }
    _crossfadePromotionInProgress = true;
    final promotionCompletion = Completer<void>();
    _crossfadePromotionCompletion = promotionCompletion;
    try {
      await _enqueueQueueMutation(() async {
        final plan = _preparedCrossfadePlan;
        if (!_isCrossfadeCurrent(generation) ||
            !identical(outgoing, _player) ||
            plan == null ||
            !identical(incoming, _crossfadePlayer)) {
          return;
        }
        // The prepared deck is already rendering the next source and owns its
        // exact decoder clock. Reassert terminal gains, then commit a pure role
        // swap: no seek, reload, or same-track settle is allowed at this seam.
        if (tailRamp == null) {
          _crossfadePrimaryGain = 0;
          _crossfadeIncomingGain = 1;
          await _writeCrossfadeVolumes(
            outgoing: outgoing,
            incoming: incoming,
            outgoingVolume: 0,
            incomingVolume: _masterVolume,
          );
        }
        if (!_isCrossfadeCurrent(generation) ||
            !identical(outgoing, _player) ||
            !identical(incoming, _crossfadePlayer)) {
          return;
        }
        var nextSnapshot = _crossfadeSnapshot(
          source,
          position: incoming.position,
          detectedDuration: incoming.duration,
        );
        if (_crossfadePaused || _snapshot.status == PlayerStatus.paused) {
          nextSnapshot = nextSnapshot.copyWith(status: PlayerStatus.paused);
        }

        await _detachPrimaryPlayer();
        await _crossfadeErrorSubscription?.cancel();
        _crossfadeErrorSubscription = null;
        if (!_isCrossfadeCurrent(generation) ||
            !identical(outgoing, _player) ||
            !identical(incoming, _crossfadePlayer)) {
          if (!_disposed && identical(outgoing, _player)) {
            _attachPrimaryPlayer(outgoing);
          }
          return;
        }

        _player = incoming;
        _crossfadePlayer = outgoing;
        _adoptCrossfadeLoadPlan(plan, source);
        _crossfadeRamp = null;
        _preparedCrossfadeSource = null;
        _preparedCrossfadePlan = null;
        _crossfadePreparation = null;
        _crossfadePrimaryGain = 1;
        _crossfadeIncomingGain = 0;
        _snapshot = nextSnapshot;
        _attachPrimaryPlayer(incoming);
        _lastCrossfadePromotionAt = DateTime.now();
        if (tailRamp != null && !tailRamp.isFinished) {
          // La que se va sigue sonando bajito hasta terminar la rampa.
          _tailRamp = tailRamp;
          _tailPlayer = outgoing;
          GhostBeatMatch.instance.freeze();
          _ghostApplyDjTempo();
        } else {
          // La que entra queda sola: nada de velocidad estirada del DJ.
          djOutgoingTempo = 1.0;
          _ghostApplyDjTempo();
        }
        _emit(nextSnapshot);
        if (_disableCrossfadeAfterHandoff) {
          _disableCrossfadeAfterHandoff = false;
          _crossfadeEnabled = false;
        }
        if (tailRamp == null || tailRamp.isFinished) {
          _scheduleCrossfadeRetirement(outgoing);
        }
      }, label: 'crossfadePromotion');
    } finally {
      if (!promotionCompletion.isCompleted) {
        promotionCompletion.complete();
      }
      if (identical(_crossfadePromotionCompletion, promotionCompletion)) {
        _crossfadePromotionCompletion = null;
      }
      _crossfadePromotionInProgress = false;
      await _flushPendingSkipSilenceConfiguration();
    }
  }

  void _adoptCrossfadeLoadPlan(
    _JustAudioCrossfadeLoadPlan plan,
    CrossfadePlaybackSource source,
  ) {
    if (plan.remoteSources.isNotEmpty) {
      _localQueueIds = const [];
      _localQueueTracks = const [];
      _nativeLocalQueueLoaded = false;
      _remoteQueueSources = List<RemotePlaybackSource>.of(plan.remoteSources);
      _remoteHasSingleLogicalItem = plan.remoteHasSingleLogicalItem;
      _activeRemoteTrack = switch (source) {
        RemoteCrossfadePlaybackSource(:final source) => source.track,
        _ => null,
      };
      return;
    }
    _activeRemoteTrack = null;
    _remoteQueueSources = const [];
    _remoteHasSingleLogicalItem = false;
    _localQueueTracks = List<LocalTrack>.unmodifiable(plan.localTracks);
    _localQueueIds = plan.localTracks
        .map((track) => track.id)
        .toList(growable: false);
    _nativeLocalQueueLoaded = plan.nativeLocalQueueLoaded;
  }

  PlayerSnapshot _crossfadeSnapshot(
    CrossfadePlaybackSource source, {
    required Duration position,
    required Duration? detectedDuration,
  }) {
    return switch (source) {
      LocalCrossfadePlaybackSource(:final track) => PlayerSnapshot(
        status: PlayerStatus.playing,
        title: track.title,
        artist: track.artist,
        album: track.album,
        trackId: track.id,
        sourceUrl: track.sourceUrl,
        thumbnailUrl: track.thumbnailPath ?? track.thumbnailUrl,
        position: position,
        duration: _usableDuration(detectedDuration) ?? track.duration,
        volume: _masterVolume,
        isRemote: false,
        isExternal: track.isExternal,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
      ),
      RemoteCrossfadePlaybackSource(:final source) => PlayerSnapshot(
        status: PlayerStatus.playing,
        title: source.track.title,
        artist: source.track.artist,
        album: source.track.album,
        trackId: source.track.id.isEmpty ? source.track.url : source.track.id,
        queueEntryId: source.queueEntryId,
        sourceUrl: source.track.url,
        thumbnailUrl: source.track.thumbnailUrl,
        position: position,
        duration: _usableDuration(detectedDuration) ?? source.track.duration,
        volume: _masterVolume,
        isRemote: true,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
      ),
    };
  }

  Future<void> _writeCrossfadeVolumes({
    required AudioPlayer outgoing,
    required AudioPlayer incoming,
    required double outgoingVolume,
    required double incomingVolume,
  }) {
    final write = _crossfadeVolumeWriteTail.then((_) async {
      if (_disposed) {
        return;
      }
      await Future.wait<void>([
        outgoing.setVolume(_deckVolume(outgoing, outgoingVolume)),
        incoming.setVolume(_deckVolume(incoming, incomingVolume)),
      ]);
    });
    _crossfadeVolumeWriteTail = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<void> _writePrimaryCrossfadeVolume(double volume) {
    final primary = _player;
    final write = _crossfadeVolumeWriteTail.then((_) async {
      if (_disposed) {
        return;
      }
      if (identical(primary, _player)) {
        await primary.setVolume(_deckVolume(primary, volume));
      }
    });
    _crossfadeVolumeWriteTail = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<void> _retireCrossfadePlayer(
    AudioPlayer player,
    int retirementGeneration,
  ) async {
    bool canRetire() =>
        !_disposed &&
        retirementGeneration == _standbyRetirementGeneration &&
        identical(player, _crossfadePlayer) &&
        _preparedCrossfadeSource == null &&
        _crossfadePreparation == null;

    await Future<void>.delayed(_crossfadeRetirementGrace);
    if (!canRetire()) {
      return;
    }
    // Stop/reuse and AudioSink configuration share one lane. Otherwise a
    // preference change arriving exactly at the 250 ms retirement boundary
    // could address a deck while it is being stopped.
    final previous = _skipSilenceWriteTail;
    final retirement = previous.catchError((_) {}).then<void>((_) async {
      if (!canRetire()) {
        return;
      }
      try {
        if (Platform.isIOS) {
          // On iOS, calling stop() on a retired AVPlayer deck can briefly
          // disturb the shared AVAudioSession right after crossfade promotion,
          // causing the incoming track to pause and resume. Pausing + muting
          // halts the outgoing deck cleanly without touching the audio session.
          await player.pause().timeout(const Duration(seconds: 2));
        } else {
          await player.stop().timeout(const Duration(seconds: 2));
        }
      } catch (_) {
        // Promotion is already complete; retirement cannot affect playback.
      }
      try {
        await player.setVolume(0).timeout(const Duration(seconds: 2));
      } catch (_) {
        // The next preparation will assert the muted standby gain again.
      }
    });
    _skipSilenceWriteTail = retirement.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await retirement;
  }

  void _scheduleCrossfadeRetirement(AudioPlayer player) {
    final retirementGeneration = ++_standbyRetirementGeneration;
    late final Future<void> retirement;
    retirement = _retireCrossfadePlayer(
      player,
      retirementGeneration,
    ).whenComplete(() => _crossfadeRetirements.remove(retirement));
    _crossfadeRetirements.add(retirement);
    unawaited(retirement);
  }

  @override
  Future<void> playRemote(TrackInfo track) async {
    final source = track.streamUrl;
    if (source == null || source.isEmpty) {
      throw const app_errors.PlayerException(
        'No hay una URL reproducible. Obtén la información del track primero.',
        code: 'missing_stream_url',
      );
    }
    final uri = Uri.tryParse(source);
    if (uri == null || !uri.hasScheme) {
      throw const app_errors.PlayerException(
        'La URL reproducible no es válida.',
        code: 'invalid_stream_url',
      );
    }
    await playRemoteSource(
      RemotePlaybackSource(
        track: track,
        uri: uri,
        queueEntryId: 'standalone:${track.id.isEmpty ? track.url : track.id}',
        httpHeaders: track.httpHeaders,
        isOnlyLogicalQueueItem: true,
      ),
    );
  }

  @override
  Future<void> playRemoteSource(RemotePlaybackSource source) async {
    final startPosition = _takeNextLoadStartPosition();
    final generation = ++_playbackGeneration;
    _beginPlaybackIntent(generation);
    _remoteQueueRevision++;
    _cancelActiveSourceLoad();
    if (!await _prepareForSourceLoad(generation)) {
      return;
    }
    final track = source.track;

    _activeRemoteTrack = track;
    _localQueueIds = const [];
    _localQueueTracks = const [];
    _nativeLocalQueueLoaded = false;
    _reportedFailureGeneration = null;
    _reportedFailureToken = null;
    _diagnosticGeneration = null;
    _diagnosticFuture = null;
    _emit(
      PlayerSnapshot(
        status: PlayerStatus.loading,
        title: track.title,
        artist: track.artist,
        album: track.album,
        trackId: track.id.isEmpty ? track.url : track.id,
        queueEntryId: source.queueEntryId,
        sourceUrl: track.url,
        thumbnailUrl: track.thumbnailUrl,
        duration: track.duration,
        volume: _masterVolume,
        isRemote: true,
      ),
    );
    _remoteStartupWatch = Stopwatch()..start();
    _loggedRemoteDuration = track.duration != null;
    developer.log(
      'playRemote start, hasDuration=${track.duration != null}, '
      'hasHeaders=${track.httpHeaders?.isNotEmpty == true}, '
      'format=${track.streamExtension ?? 'unknown'}',
      name: 'GhostPlayback',
    );
    await _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration) {
          return;
        }
        _localQueueIds = const [];
        _remoteQueueSources = [source];
        _remoteHasSingleLogicalItem = source.isOnlyLogicalQueueItem;
        try {
          final loadedDuration = await _player
              .setAudioSources(
                [_remoteAudioSource(source)],
                initialIndex: 0,
                initialPosition: startPosition,
                // Validate the signed URL before reporting that playback has
                // started. This turns HTTP/format failures into a catchable error
                // instead of a later, easily lost background event.
                preload: true,
              )
              .timeout(const Duration(seconds: 12));
          if (generation == _playbackGeneration &&
              _usableDuration(loadedDuration) != null) {
            _emit(_snapshot.copyWith(duration: loadedDuration));
          }
        } catch (error) {
          if (generation == _playbackGeneration) {
            final baseMessage = _playerErrorMessage(error);
            final message = await _diagnosticMessage(error, generation, track);
            if (message != baseMessage) {
              throw app_errors.PlayerException(
                message,
                code: 'playback_source_error',
                details: error,
              );
            }
          }
          rethrow;
        }
        if (generation != _playbackGeneration) {
          return;
        }
        developer.log(
          'setAudioSources returned after ${_remoteStartupWatch?.elapsedMilliseconds ?? 0}ms',
          name: 'GhostPlayback',
        );
        await _applyPlaybackOptions();
        // Volumen de la canción nueva (con el volumen parejo, si está
        // prendido). En Android antes se quedaba el de la canción anterior.
        try {
          await _player.setVolume(
            _swapSilentNow ? 0 : _deckVolume(_player, _masterVolume),
          );
        } catch (_) {}
        if (generation != _playbackGeneration) {
          return;
        }
        _startPlayback(generation);
        developer.log(
          'play requested after ${_remoteStartupWatch?.elapsedMilliseconds ?? 0}ms',
          name: 'GhostPlayback',
        );
      },
      isSourceLoad: true,
      label: 'setAudioSources',
      onTimeout: () {
        _handleSourceLoadTimeout(generation);
      },
    ).whenComplete(() => _finishSourceLoad(generation));
  }

  @override
  Future<void> updateRemoteQueue(
    List<RemotePlaybackSource> upcoming, {
    bool finalize = true,
  }) {
    final generation = _playbackGeneration;
    final revision = ++_remoteQueueRevision;
    final desired = List<RemotePlaybackSource>.unmodifiable(upcoming);
    return _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration ||
            revision != _remoteQueueRevision ||
            _remoteQueueSources.isEmpty) {
          return;
        }
        await _reconcileRemoteQueue(
          desired,
          generation,
          revision,
          finalize: finalize,
        );
      },
      label: 'updateRemoteQueue',
      onTimeout: () {
        if (generation == _playbackGeneration &&
            revision == _remoteQueueRevision) {
          _remoteQueueRevision++;
        }
      },
    );
  }

  Future<void> _reconcileRemoteQueue(
    List<RemotePlaybackSource> upcoming,
    int generation,
    int revision, {
    required bool finalize,
  }) async {
    var currentIndex = _player.currentIndex;
    if (currentIndex == null ||
        currentIndex < 0 ||
        currentIndex >= _remoteQueueSources.length) {
      return;
    }
    final currentEntryId = _remoteQueueSources[currentIndex].queueEntryId;

    bool isCurrent() {
      if (_disposed ||
          generation != _playbackGeneration ||
          revision != _remoteQueueRevision) {
        return false;
      }
      final index = _player.currentIndex;
      return index != null &&
          index >= 0 &&
          index < _remoteQueueSources.length &&
          _remoteQueueSources[index].queueEntryId == currentEntryId;
    }

    if (currentIndex > 1) {
      final removeCount = currentIndex - 1;
      await _player.removeAudioSourceRange(0, removeCount);
      if (!isCurrent()) {
        return;
      }
      _remoteQueueSources.removeRange(0, removeCount);
      currentIndex = 1;
    }

    for (var offset = 0; offset < upcoming.length; offset++) {
      if (!isCurrent()) {
        return;
      }
      final desired = upcoming[offset];
      final targetIndex = currentIndex + 1 + offset;
      if (targetIndex < _remoteQueueSources.length &&
          _remoteQueueSources[targetIndex].sourceKey == desired.sourceKey) {
        continue;
      }

      var existingIndex = -1;
      for (
        var index = targetIndex + 1;
        index < _remoteQueueSources.length;
        index++
      ) {
        if (_remoteQueueSources[index].sourceKey == desired.sourceKey) {
          existingIndex = index;
          break;
        }
      }
      if (existingIndex >= 0) {
        await _player.moveAudioSource(existingIndex, targetIndex);
        if (!isCurrent()) {
          return;
        }
        final moved = _remoteQueueSources.removeAt(existingIndex);
        _remoteQueueSources.insert(targetIndex, moved);
      } else {
        await _player.insertAudioSource(
          targetIndex,
          _remoteAudioSource(desired),
        );
        if (!isCurrent()) {
          return;
        }
        _remoteQueueSources.insert(targetIndex, desired);
      }
    }

    final desiredLength = currentIndex + 1 + upcoming.length;
    while (finalize && _remoteQueueSources.length > desiredLength) {
      if (!isCurrent()) {
        return;
      }
      final removeIndex = _remoteQueueSources.length - 1;
      await _player.removeAudioSourceAt(removeIndex);
      if (!isCurrent()) {
        return;
      }
      _remoteQueueSources.removeAt(removeIndex);
    }
  }

  Future<void> _enqueueQueueMutation(
    Future<void> Function() mutation, {
    bool isSourceLoad = false,
    required String label,
    void Function()? onTimeout,
  }) {
    final operation = _remoteQueueMutationTail.then((_) async {
      if (_disposed) {
        return;
      }
      final lease = _JustAudioOperationLease(isSourceLoad: isSourceLoad);
      _activeQueueOperation = lease;
      try {
        await _runWithDeadline(
          mutation,
          lease,
          label: label,
          onTimeout: onTimeout,
        );
      } finally {
        if (identical(_activeQueueOperation, lease)) {
          _activeQueueOperation = null;
        }
      }
    });
    _remoteQueueMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _runWithDeadline(
    Future<void> Function() operation,
    _JustAudioOperationLease lease, {
    required String label,
    void Function()? onTimeout,
  }) {
    final result = Completer<void>();
    Future<void>.sync(operation).then(
      (_) {
        if (!result.isCompleted) {
          result.complete();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!result.isCompleted) {
          result.completeError(error, stackTrace);
        }
      },
    );
    lease.cancelled.then((_) {
      if (!result.isCompleted) {
        result.complete();
      }
    });
    void completeTimeout() {
      if (result.isCompleted || lease.isCancelled) {
        return;
      }
      try {
        onTimeout?.call();
        result.completeError(
          TimeoutException(
            'just_audio $label exceeded $_operationTimeout',
            _operationTimeout,
          ),
        );
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    }

    Timer? timer;
    final injectedDeadline = _operationDeadline;
    if (injectedDeadline == null) {
      timer = Timer(_operationTimeout, completeTimeout);
    } else {
      injectedDeadline(_operationTimeout).then(
        (_) => completeTimeout(),
        onError: (Object error, StackTrace stackTrace) {
          if (!result.isCompleted) {
            result.completeError(error, stackTrace);
          }
        },
      );
    }
    return result.future.whenComplete(() => timer?.cancel());
  }

  Future<void> _runStandaloneWithDeadline(
    Future<void> Function() operation, {
    required String label,
  }) {
    return _runWithDeadline(
      operation,
      _JustAudioOperationLease(isSourceLoad: false),
      label: label,
    );
  }

  void _cancelActiveSourceLoad() {
    final operation = _activeQueueOperation;
    if (operation?.isSourceLoad == true) {
      operation!.cancel();
    }
  }

  void _cancelActiveQueueOperation() {
    _activeQueueOperation?.cancel();
  }

  void _handleSourceLoadTimeout(int generation) {
    if (_disposed || generation != _playbackGeneration) {
      return;
    }
    _playbackGeneration++;
    _remoteQueueRevision++;
    _crossfadeGeneration++;
    _standbyRetirementGeneration++;
    unawaited(_resetCrossfadeState(restorePrimaryVolume: true));
    // Establish failure ownership before stop's synchronous playing=false
    // notification. The controller may recover this source; treating this
    // teardown event as a user pause would cancel that bounded recovery.
    _emit(
      _snapshot.copyWith(
        status: PlayerStatus.failed,
        errorMessage: 'El reproductor tardó demasiado en abrir el audio.',
      ),
    );
    // stop() switches just_audio's platform activation synchronously. That
    // interrupts the still-alive native load before its Future can complete
    // and publish a source after this timeout.
    unawaited(
      _player.stop().catchError((Object error, StackTrace stackTrace) {
        developer.log(
          'failed to interrupt timed-out source load',
          name: 'GhostPlayback',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  @override
  Future<void> playLocal(LocalTrack track) async {
    final startPosition = _takeNextLoadStartPosition();
    final generation = ++_playbackGeneration;
    _beginPlaybackIntent(generation);
    _activeRemoteTrack = null;
    _remoteQueueRevision++;
    _cancelActiveSourceLoad();
    if (!await _prepareForSourceLoad(generation)) {
      return;
    }
    _localQueueIds = const [];
    _localQueueTracks = const [];
    _nativeLocalQueueLoaded = false;
    _emit(
      PlayerSnapshot(
        status: PlayerStatus.loading,
        title: track.title,
        artist: track.artist,
        album: track.album,
        trackId: track.id,
        sourceUrl: track.sourceUrl,
        thumbnailUrl: track.thumbnailPath ?? track.thumbnailUrl,
        duration: track.duration,
        volume: _masterVolume,
        isRemote: false,
        isExternal: track.isExternal,
      ),
    );
    await _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration) {
          return;
        }
        _remoteQueueSources = const [];
        _remoteHasSingleLogicalItem = false;
        await _player.setAudioSource(
          _localAudioSource(track),
          initialPosition: startPosition,
        );
        if (generation != _playbackGeneration) {
          return;
        }
        await _applyPlaybackOptions();
        if (generation != _playbackGeneration) {
          return;
        }
        _localQueueIds = [track.id];
        _localQueueTracks = [track];
        _nativeLocalQueueLoaded = false;
        _startPlayback(generation);
      },
      isSourceLoad: true,
      label: 'setAudioSource',
      onTimeout: () {
        _handleSourceLoadTimeout(generation);
      },
    ).whenComplete(() => _finishSourceLoad(generation));
  }

  @override
  Future<void> playLocalQueue(List<LocalTrack> tracks, int initialIndex) async {
    if (tracks.isEmpty) {
      return;
    }
    final startPosition = _takeNextLoadStartPosition();
    final generation = ++_playbackGeneration;
    _beginPlaybackIntent(generation);
    _activeRemoteTrack = null;
    _remoteQueueRevision++;
    _cancelActiveSourceLoad();
    if (!await _prepareForSourceLoad(generation)) {
      return;
    }
    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    final current = tracks[safeIndex];
    _emit(
      PlayerSnapshot(
        status: PlayerStatus.loading,
        title: current.title,
        artist: current.artist,
        album: current.album,
        trackId: current.id,
        sourceUrl: current.sourceUrl,
        thumbnailUrl: current.thumbnailPath ?? current.thumbnailUrl,
        duration: current.duration,
        volume: _masterVolume,
        isRemote: false,
        isExternal: current.isExternal,
      ),
    );
    final queueIds = tracks.map((track) => track.id).toList(growable: false);
    await _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration) {
          return;
        }
        _remoteQueueSources = const [];
        _remoteHasSingleLogicalItem = false;
        if (_sameQueue(queueIds, _localQueueIds) &&
            _player.sequence.length == tracks.length) {
          await _player.seek(startPosition, index: safeIndex);
        } else {
          await _player.setAudioSources(
            tracks.map(_localAudioSource).toList(growable: false),
            initialIndex: safeIndex,
            initialPosition: startPosition,
          );
          _localQueueIds = queueIds;
        }
        _localQueueTracks = List<LocalTrack>.unmodifiable(tracks);
        _nativeLocalQueueLoaded = true;
        if (generation != _playbackGeneration) {
          return;
        }
        await _applyPlaybackOptions();
        // Volumen de la canción nueva (con el volumen parejo, si está
        // prendido). En Android antes se quedaba el de la canción anterior.
        try {
          await _player.setVolume(
            _swapSilentNow ? 0 : _deckVolume(_player, _masterVolume),
          );
        } catch (_) {}
        if (generation != _playbackGeneration) {
          return;
        }
        _startPlayback(generation);
      },
      isSourceLoad: true,
      label: 'setAudioSources',
      onTimeout: () {
        _handleSourceLoadTimeout(generation);
      },
    ).whenComplete(() => _finishSourceLoad(generation));
  }

  @override
  Future<void> replaceLocalQueue(
    List<LocalTrack> tracks,
    int preferredIndex,
  ) async {
    await _invalidateCrossfadeForExplicitAction();
    final generation = _playbackGeneration;
    final revision = ++_remoteQueueRevision;
    final desired = List<LocalTrack>.unmodifiable(tracks);
    bool isCurrent() =>
        !_disposed &&
        generation == _playbackGeneration &&
        revision == _remoteQueueRevision &&
        _activeRemoteTrack == null;
    await _enqueueQueueMutation(
      () async {
        // Queue replacement shares the same native mutation lane as remote
        // playback and stop. A request that was superseded before it reached the
        // lane must never overwrite the newer source.
        if (!isCurrent()) {
          return;
        }

        if (desired.isEmpty) {
          await _player.stop();
          if (!isCurrent()) {
            return;
          }
          await _player.clearAudioSources();
          if (!isCurrent()) {
            return;
          }
          _localQueueIds = const [];
          _localQueueTracks = const [];
          _nativeLocalQueueLoaded = false;
          _emit(
            PlayerSnapshot(
              status: PlayerStatus.stopped,
              volume: _masterVolume,
              shuffleEnabled: _shuffleEnabled,
              repeatMode: _repeatMode,
            ),
          );
          return;
        }

        final nextIds = desired
            .map((track) => track.id)
            .toList(growable: false);
        if (_sameQueue(nextIds, _localQueueIds) &&
            _player.sequence.length == desired.length) {
          _localQueueTracks = desired;
          _nativeLocalQueueLoaded = true;
          return;
        }

        final currentTrackId = _snapshot.trackId;
        final currentPosition = _player.position;
        final canUpdateIncrementally =
            _localQueueIds.isNotEmpty &&
            _player.sequence.length == _localQueueIds.length;

        if (canUpdateIncrementally) {
          final workingIds = List<String>.of(_localQueueIds);
          for (var index = 0; index < nextIds.length; index++) {
            final desiredId = nextIds[index];
            if (index < workingIds.length && workingIds[index] == desiredId) {
              continue;
            }

            final existingIndex = workingIds.indexOf(desiredId, index + 1);
            if (existingIndex >= 0) {
              await _player.moveAudioSource(existingIndex, index);
              if (!isCurrent()) {
                return;
              }
              final moved = workingIds.removeAt(existingIndex);
              workingIds.insert(index, moved);
            } else {
              await _player.insertAudioSource(
                index,
                _localAudioSource(desired[index]),
              );
              if (!isCurrent()) {
                return;
              }
              workingIds.insert(index, desiredId);
            }
          }
          while (workingIds.length > nextIds.length) {
            await _player.removeAudioSourceAt(workingIds.length - 1);
            if (!isCurrent()) {
              return;
            }
            workingIds.removeLast();
          }
        } else {
          final retainedIndex = currentTrackId == null
              ? -1
              : nextIds.indexOf(currentTrackId);
          final safeIndex = retainedIndex >= 0
              ? retainedIndex
              : preferredIndex.clamp(0, desired.length - 1).toInt();
          await _player.setAudioSources(
            desired.map(_localAudioSource).toList(growable: false),
            initialIndex: safeIndex,
            initialPosition: retainedIndex >= 0
                ? currentPosition
                : Duration.zero,
          );
          if (!isCurrent()) {
            return;
          }
        }

        if (!isCurrent()) {
          return;
        }
        _localQueueIds = nextIds;
        _localQueueTracks = desired;
        _nativeLocalQueueLoaded = true;

        final retainedIndex = currentTrackId == null
            ? -1
            : nextIds.indexOf(currentTrackId);
        if (retainedIndex >= 0) {
          // just_audio preserves the current item and decoder clock while a
          // playlist is edited incrementally, and setAudioSources above
          // already receives the retained position. A second indexed seek
          // here would restart/rebuffer the song immediately after handoff.
          final activeIndex = _logicalPrimaryIndexForSnapshot(_snapshot);
          if (activeIndex != retainedIndex) {
            await _player.seek(currentPosition, index: retainedIndex);
          }
        } else {
          final safeIndex = preferredIndex.clamp(0, desired.length - 1).toInt();
          await _player.seek(Duration.zero, index: safeIndex);
        }
        if (!isCurrent()) {
          return;
        }
        await _applyPlaybackOptions();
        if (!isCurrent()) {
          return;
        }
        if (_playWhenReady && !_player.playing) {
          _startPlayback(generation);
        } else if (!_playWhenReady && _player.playing) {
          await _player.pause();
        }
      },
      label: 'replaceLocalQueue',
      onTimeout: () {
        if (isCurrent()) {
          _remoteQueueRevision++;
        }
      },
    );
  }

  @override
  Future<void> pause() async {
    final intentRevision = ++_playIntentRevision;
    final generation = _playbackGeneration;
    _playWhenReady = false;
    _playbackExplicitlySuppressed = true;
    _crossfadePaused = true;
    _crossfadeRamp?.pause();
    _killCrossfadeTail();
    final incoming = _crossfadePlayer;
    await Future.wait<void>([
      _player.pause(),
      if (_crossfadeRamp != null && incoming != null) incoming.pause(),
    ]);
    if (intentRevision == _playIntentRevision &&
        generation == _playbackGeneration) {
      _emit(_snapshot.copyWith(status: PlayerStatus.paused));
    }
  }

  @override
  Future<void> resume() async {
    _playIntentRevision++;
    _playWhenReady = true;
    _playbackExplicitlySuppressed = false;
    if (!_sourceLoadPending) {
      _startPlayback(_playbackGeneration);
    }
    final incoming = _crossfadePlayer;
    final source = _preparedCrossfadeSource;
    _crossfadePaused = false;
    if (_crossfadeRamp != null && incoming != null && source != null) {
      unawaited(_playCrossfadeIncoming(incoming, _crossfadeGeneration, source));
      _crossfadeRamp?.resume();
    }
    _emit(
      _snapshot.copyWith(
        status: _sourceLoadPending
            ? PlayerStatus.loading
            : PlayerStatus.playing,
      ),
    );
  }

  @override
  Future<void> togglePlayPause() {
    return _playWhenReady ? pause() : resume();
  }

  @override
  Future<void> stop() async {
    _playIntentRevision++;
    _playWhenReady = false;
    _playbackExplicitlySuppressed = true;
    _sourceLoadGeneration = null;
    final generation = ++_playbackGeneration;
    _activeRemoteTrack = null;
    _remoteQueueRevision++;
    _cancelActiveQueueOperation();
    await _invalidateCrossfadeForExplicitAction();
    await _enqueueQueueMutation(() async {
      if (generation != _playbackGeneration) {
        return;
      }
      _remoteQueueSources = const [];
      _remoteHasSingleLogicalItem = false;
      _localQueueTracks = const [];
      _nativeLocalQueueLoaded = false;
      await _player.stop();
      if (generation == _playbackGeneration) {
        // An already-dispatched incremental playlist command may finish after
        // stop on some backends. Forget the optimistic queue identity so the
        // next local request performs a full, authoritative replacement.
        _localQueueIds = const [];
        _emit(_snapshot.copyWith(status: PlayerStatus.stopped));
      }
    }, label: 'stop');
  }

  @override
  Future<void> seek(Duration position) {
    final generation = _playbackGeneration;
    final revision = ++_seekRevision;
    final target = position < Duration.zero ? Duration.zero : position;
    final logicalIndex = _logicalPrimaryIndexForSnapshot(_snapshot);
    final operation = _seekTail.then(
      (_) => _performSeek(
        target,
        generation: generation,
        revision: revision,
        logicalIndex: logicalIndex,
      ),
    );
    _seekTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _performSeek(
    Duration target, {
    required int generation,
    required int revision,
    required int? logicalIndex,
  }) async {
    if (_disposed ||
        generation != _playbackGeneration ||
        revision != _seekRevision) {
      return;
    }
    await _invalidateCrossfadeForExplicitAction();
    if (_disposed ||
        generation != _playbackGeneration ||
        revision != _seekRevision) {
      return;
    }
    final index = logicalIndex != null && logicalIndex < _player.sequence.length
        ? logicalIndex
        : null;
    if (index == null) {
      await _player.seek(target);
    } else {
      await _player.seek(target, index: index);
    }
    if (!_disposed &&
        generation == _playbackGeneration &&
        revision == _seekRevision) {
      // Publish the committed target before the controller stages a new
      // standby. Otherwise a stale near-end snapshot can immediately restart
      // the crossfade that this seek just cancelled.
      _emit(_snapshot.copyWith(position: target));
    }
  }

  int? _logicalPrimaryIndexForSnapshot(PlayerSnapshot snapshot) {
    final sequence = _player.sequence;
    for (var index = 0; index < sequence.length; index++) {
      final tag = sequence[index].tag;
      if (tag is MediaItem &&
          _isSameLogicalMediaItem(
            snapshot: snapshot,
            tag: tag,
            queueEntryId: tag.extras?['queueEntryId']?.toString(),
          )) {
        return index;
      }
    }
    return null;
  }

  @override
  Future<void> setVolume(double volume) async {
    final normalized = volume.clamp(0, 1).toDouble();
    _masterVolume = normalized;
    _emit(_snapshot.copyWith(volume: normalized));
    final outgoing = _player;
    final ramp = _crossfadeRamp;
    final incoming = _crossfadePlayer;
    if (ramp != null && incoming != null) {
      await _writeCrossfadeVolumes(
        outgoing: outgoing,
        incoming: incoming,
        outgoingVolume: _crossfadePrimaryGain * normalized,
        incomingVolume: _crossfadeIncomingGain * normalized,
      );
      return;
    }
    await _player.setVolume(_deckVolume(_player, normalized));
  }

  @override
  Future<void> setShuffleEnabled(bool enabled) async {
    _shuffleEnabled = enabled;
    _emit(_snapshot.copyWith(shuffleEnabled: enabled));
    await _applyPlaybackOptionsAcrossDecks();
  }

  @override
  Future<void> setRepeatMode(PlaybackRepeatMode mode) async {
    _repeatMode = mode;
    _emit(_snapshot.copyWith(repeatMode: mode));
    await _applyPlaybackOptionsAcrossDecks();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _ghostSpeedTimer?.cancel();
    _ghostInstances.remove(this);
    _playIntentRevision++;
    _playWhenReady = false;
    _playbackExplicitlySuppressed = true;
    _sourceLoadGeneration = null;
    WidgetsBinding.instance.removeObserver(this);
    _playbackGeneration++;
    _remoteQueueRevision++;
    _crossfadeGeneration++;
    _standbyRetirementGeneration++;
    _crossfadeRamp?.cancel();
    _crossfadeRamp = null;
    await _awaitCrossfadeShutdownBarrier();
    _cancelActiveQueueOperation();
    final incoming = _crossfadePlayer;
    _crossfadePlayer = null;
    _uncertainSkipSilencePlayers.clear();
    _timedOutSkipSilenceWriteTokens.clear();
    _crossfadePlayLeases.clear();
    await _crossfadeErrorSubscription?.cancel();
    _crossfadeErrorSubscription = null;
    await _detachPrimaryPlayer();
    final retirements = List<Future<void>>.of(_crossfadeRetirements);
    try {
      await Future.wait<void>([
        _runStandaloneWithDeadline(_player.dispose, label: 'dispose'),
        if (incoming != null && !identical(incoming, _player))
          _runStandaloneWithDeadline(incoming.dispose, label: 'disposeStandby'),
        ...retirements,
      ]);
    } on TimeoutException {
      // A native load can wedge during teardown on a broken media stack. The
      // Dart service still has to release its streams and let shutdown finish.
    } finally {
      await _snapshotController.close();
    }
  }

  AudioSource _localAudioSource(LocalTrack track) {
    final source = Uri.tryParse(track.filePath.trim());
    if (source != null &&
        (source.scheme == 'content' ||
            source.scheme == 'file' ||
            source.scheme == 'ipod-library')) {
      return AudioSource.uri(source, tag: _localMediaItem(track));
    }
    return AudioSource.file(track.filePath, tag: _localMediaItem(track));
  }

  AudioSource _remoteAudioSource(RemotePlaybackSource source) {
    return AudioSource.uri(
      _remoteSourceUri(source),
      headers: source.httpHeaders,
      tag: _remoteMediaItem(source),
    );
  }

  Uri _remoteSourceUri(RemotePlaybackSource playbackSource) {
    final source = playbackSource.uri;
    final track = playbackSource.track;
    if (source.scheme == 'file' || source.scheme == 'content') {
      return source;
    }
    if (source.fragment.isNotEmpty || _hasKnownAudioExtension(source.path)) {
      return source;
    }

    final extension = _remoteExtension(track);
    return extension == null ? source : source.replace(fragment: '.$extension');
  }

  String? _remoteExtension(TrackInfo track) {
    final direct = track.streamExtension?.trim().toLowerCase();
    if (direct != null && direct.isNotEmpty) {
      return direct.replaceFirst('.', '');
    }

    final mime = track.streamMimeType?.split(';').first.trim().toLowerCase();
    return switch (mime) {
      'audio/mp4' => 'm4a',
      'audio/aac' => 'aac',
      'audio/mpeg' => 'mp3',
      'audio/webm' => 'webm',
      'audio/ogg' => 'ogg',
      'audio/opus' => 'opus',
      'audio/flac' || 'audio/x-flac' => 'flac',
      'audio/3gpp' || 'video/3gpp' => '3gp',
      'application/vnd.apple.mpegurl' ||
      'application/x-mpegurl' ||
      'audio/mpegurl' => 'm3u8',
      'audio/wav' || 'audio/x-wav' => 'wav',
      _ => null,
    };
  }

  bool _hasKnownAudioExtension(String path) {
    return RegExp(
      r'\.(?:m4a|mp4|aac|mp3|webm|weba|ogg|oga|opus|wav|flac|mka|3gp|m3u8)$',
      caseSensitive: false,
    ).hasMatch(path);
  }

  MediaItem _remoteMediaItem(RemotePlaybackSource source) {
    final track = source.track;
    final artworkSource = track.thumbnailUrl?.trim();
    return MediaItem(
      id: track.id.isEmpty ? track.url : track.id,
      album: track.album ?? 'GhostMusic',
      title: track.title,
      artist: track.artist,
      artUri: _notificationArtUri(artworkSource),
      duration: track.duration,
      extras: {
        'sourceUrl': track.url,
        'isRemote': true,
        'queueEntryId': source.queueEntryId,
        if (artworkSource != null && artworkSource.isNotEmpty)
          'displayArtwork': artworkSource,
      },
    );
  }

  MediaItem _localMediaItem(LocalTrack track) {
    final artworkSource = (track.thumbnailPath ?? track.thumbnailUrl)?.trim();
    return MediaItem(
      id: track.id,
      album: track.album ?? 'GhostMusic',
      title: track.title,
      artist: track.artist,
      artUri: _notificationArtUri(artworkSource),
      duration: track.duration,
      extras: {
        'sourceUrl': track.sourceUrl,
        'isRemote': false,
        'isExternal': track.isExternal,
        if (artworkSource != null && artworkSource.isNotEmpty)
          'displayArtwork': artworkSource,
      },
    );
  }

  Uri? _notificationArtUri(String? source) {
    return _notificationArtworkService.uriFor(source) ?? _artUri(source);
  }

  Uri? _artUri(String? source) {
    final normalized = source?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    final canonical = canonicalYouTubeThumbnailSource(normalized) ?? normalized;
    // If the loopback artwork transformer is still starting (or is
    // unavailable on a restricted device), hand the native session the same
    // sharp Google CDN rendition used by the player instead of a card-sized
    // thumbnail.
    final stable = highResolutionGoogleArtworkSource(canonical) ?? canonical;
    if (stable.startsWith('http://') || stable.startsWith('https://')) {
      return Uri.tryParse(stable);
    }
    if (stable.startsWith('file://')) {
      return Uri.tryParse(stable);
    }
    final file = File(stable);
    return file.existsSync() ? file.uri : null;
  }

  Future<void> _applyPlaybackOptions() async {
    await _applyPlaybackOptionsTo(
      _player,
      hasRemoteQueue: _remoteQueueSources.isNotEmpty,
      remoteHasSingleLogicalItem: _remoteHasSingleLogicalItem,
    );
  }

  Future<void> _applyPlaybackOptionsAcrossDecks() async {
    final active = _player;
    final standby = _crossfadePlayer;
    final plan = _preparedCrossfadePlan;
    await Future.wait<void>([
      _applyPlaybackOptionsTo(
        active,
        hasRemoteQueue: _remoteQueueSources.isNotEmpty,
        remoteHasSingleLogicalItem: _remoteHasSingleLogicalItem,
      ),
      if (standby != null && plan != null)
        _applyPlaybackOptionsTo(
          standby,
          hasRemoteQueue: plan.remoteSources.isNotEmpty,
          remoteHasSingleLogicalItem: plan.remoteHasSingleLogicalItem,
        ),
    ]);
    // A promotion cannot escape both synchronously captured deck references.
    // This fallback also covers an explicit load that replaced them while the
    // native option writes were in flight.
    final current = _player;
    if (!identical(current, active) && !identical(current, standby)) {
      await _applyPlaybackOptions();
    }
  }

  Future<void> _applyPlaybackOptionsTo(
    AudioPlayer player, {
    required bool hasRemoteQueue,
    required bool remoteHasSingleLogicalItem,
  }) async {
    await player.setShuffleModeEnabled(
      hasRemoteQueue ? false : _shuffleEnabled,
    );
    await player.setLoopMode(
      hasRemoteQueue
          ? (_repeatMode == PlaybackRepeatMode.one ||
                    (_repeatMode == PlaybackRepeatMode.all &&
                        remoteHasSingleLogicalItem)
                ? LoopMode.one
                : LoopMode.off)
          : _loopMode,
    );
  }

  void _startPlayback(int generation) {
    if (_disposed || generation != _playbackGeneration || !_playWhenReady) {
      return;
    }
    // just_audio's play Future completes when playback is paused, stopped, or
    // reaches the end. Awaiting it would keep playRemote/playLocal pending for
    // the entire song and could overwrite a later completed state. Playback
    // state and failures remain authoritative through the subscriptions above.
    unawaited(_playAndReportFailure(generation, _playIntentRevision));
  }

  Future<void> _playAndReportFailure(int generation, int intentRevision) async {
    try {
      await _player.play();
    } catch (error, stackTrace) {
      await _reportPlaybackFailure(
        error,
        generation,
        _activeRemoteTrack,
        isStillCurrent: () =>
            intentRevision == _playIntentRevision && _playWhenReady,
      );
      developer.log(
        'play request failed',
        name: 'GhostPlayback',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _reportPlaybackFailure(
    Object error,
    int generation,
    TrackInfo? track, {
    bool Function()? isStillCurrent,
  }) async {
    bool stillOwnsReport() {
      try {
        return isStillCurrent?.call() ?? true;
      } catch (_) {
        return false;
      }
    }

    if (generation != _playbackGeneration ||
        _reportedFailureGeneration == generation ||
        !stillOwnsReport()) {
      return;
    }
    final token = Object();
    _reportedFailureGeneration = generation;
    _reportedFailureToken = token;

    final message = await _diagnosticMessage(error, generation, track);
    if (generation != _playbackGeneration ||
        !stillOwnsReport() ||
        !identical(_reportedFailureToken, token)) {
      if (identical(_reportedFailureToken, token)) {
        _reportedFailureGeneration = null;
        _reportedFailureToken = null;
      }
      return;
    }
    developer.log(
      'playback failed: $message',
      name: 'GhostPlayback',
      error: error,
    );
    _emit(
      _snapshot.copyWith(status: PlayerStatus.failed, errorMessage: message),
    );
  }

  TrackInfo? _remoteTrackForError(
    PlayerException error,
    List<Object?> sequenceTags,
  ) {
    final index = error.index;
    if (index == null || index < 0 || index >= sequenceTags.length) {
      return null;
    }
    final tag = sequenceTags[index];
    if (tag is! MediaItem || tag.extras?['isRemote'] != true) {
      return null;
    }
    final queueEntryId = tag.extras?['queueEntryId']?.toString();
    final sourceUrl = tag.extras?['sourceUrl']?.toString();
    for (final source in _remoteQueueSources) {
      if ((queueEntryId != null && source.queueEntryId == queueEntryId) ||
          (sourceUrl != null && source.track.url == sourceUrl)) {
        return source.track;
      }
    }
    return null;
  }

  Future<String> _diagnosticMessage(
    Object error,
    int generation,
    TrackInfo? track,
  ) {
    final cachedGeneration = _diagnosticGeneration;
    final cachedFuture = _diagnosticFuture;
    if (cachedGeneration == generation && cachedFuture != null) {
      return cachedFuture;
    }

    final baseMessage = _playerErrorMessage(error);
    final future = _buildDiagnosticMessage(baseMessage, track);
    _diagnosticGeneration = generation;
    _diagnosticFuture = future;
    return future;
  }

  Future<String> _buildDiagnosticMessage(
    String baseMessage,
    TrackInfo? track,
  ) async {
    if (!_needsHttpDiagnostic(baseMessage) || track == null) {
      return baseMessage;
    }

    final injectedProbe = _remoteDiagnosticProbe;
    final detail = await (injectedProbe == null
        ? _probeRemoteSource(track)
        : injectedProbe(track));
    return detail == null ? baseMessage : '$baseMessage: $detail';
  }

  bool _needsHttpDiagnostic(String message) {
    final normalized = message.trim().toLowerCase();
    return normalized.isEmpty || normalized.contains('source error');
  }

  Future<String?> _probeRemoteSource(TrackInfo track) async {
    final source = track.streamUrl?.trim();
    final uri = source == null ? null : Uri.tryParse(source);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 4);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      request.followRedirects = true;
      request.maxRedirects = 3;
      track.httpHeaders?.forEach((key, value) {
        final normalized = key.toLowerCase();
        if (normalized == 'host' ||
            normalized == 'content-length' ||
            normalized == 'range') {
          return;
        }
        request.headers.set(key, value);
      });
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      final status = response.statusCode;
      final reason = response.reasonPhrase.trim();
      final statusText = reason.isEmpty
          ? 'HTTP $status'
          : 'HTTP $status ($reason)';

      // Read only the first response chunk. This is enough to recognize the
      // container while never downloading or retaining the audio stream.
      final firstChunk = await response.first;
      final signature = _mediaSignature(firstChunk);
      final signatureText = signature == null ? '' : '; detected $signature';

      if (status >= 400) {
        return statusText;
      }

      final contentType = response.headers.contentType?.mimeType;
      final typeText = contentType == null ? '' : '; content-type $contentType';
      final decoderName = Platform.isIOS ? 'AVPlayer' : 'ExoPlayer';
      return '$statusText$typeText$signatureText; '
          '$decoderName no pudo decodificar la respuesta';
    } on TimeoutException {
      return 'HTTP timeout';
    } on SocketException {
      return 'error de red';
    } on HttpException {
      return 'error HTTP';
    } catch (_) {
      return 'falló al verificar la URL';
    } finally {
      client.close(force: true);
    }
  }

  String? _mediaSignature(List<int> bytes) {
    if (bytes.length >= 8 &&
        String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp') {
      return 'MP4';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x1a &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xdf &&
        bytes[3] == 0xa3) {
      return 'WebM';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      return 'MP3';
    }
    if (bytes.isNotEmpty && bytes.first == 0x3c) {
      return 'HTML';
    }
    return null;
  }

  String _playerErrorMessage(Object error) {
    if (error is PlayerException) {
      final message = error.message?.trim();
      if (message != null && message.isNotEmpty) {
        return message;
      }
      final playerName = Platform.isIOS ? 'AVPlayer' : 'ExoPlayer';
      return '$playerName error code ${error.code}';
    }
    final message = error.toString().trim();
    return message.isEmpty ? 'Error desconocido de reproducción.' : message;
  }

  LoopMode get _loopMode {
    return switch (_repeatMode) {
      PlaybackRepeatMode.one => LoopMode.one,
      PlaybackRepeatMode.all => LoopMode.all,
      PlaybackRepeatMode.off => LoopMode.off,
    };
  }

  void _emit(PlayerSnapshot snapshot) {
    if (_disposed) {
      return;
    }
    snapshot = snapshot.copyWith(playWhenReady: _playWhenReady);
    _snapshot = snapshot;
    if (!_snapshotController.isClosed) {
      _snapshotController.add(snapshot);
    }
  }

  bool _sameQueue(List<String> left, List<String> right) {
    if (left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) {
        return false;
      }
    }
    return true;
  }
}

Duration? _usableDuration(Duration? duration) {
  return duration != null && duration > Duration.zero ? duration : null;
}

bool _isSameLogicalMediaItem({
  required PlayerSnapshot snapshot,
  required MediaItem tag,
  required String? queueEntryId,
}) {
  final snapshotQueueEntryId = snapshot.queueEntryId?.trim();
  final normalizedQueueEntryId = queueEntryId?.trim();
  if (snapshotQueueEntryId != null && snapshotQueueEntryId.isNotEmpty) {
    return normalizedQueueEntryId != null &&
        normalizedQueueEntryId.isNotEmpty &&
        snapshotQueueEntryId == normalizedQueueEntryId;
  }

  final snapshotSourceUrl = snapshot.sourceUrl?.trim();
  final sourceUrl = tag.extras?['sourceUrl']?.toString().trim();
  if (snapshotSourceUrl != null && snapshotSourceUrl.isNotEmpty) {
    return sourceUrl != null &&
        sourceUrl.isNotEmpty &&
        snapshotSourceUrl == sourceUrl;
  }

  final snapshotTrackId = snapshot.trackId?.trim();
  final sourceTrackId = tag.id.trim();
  return snapshotTrackId != null &&
      snapshotTrackId.isNotEmpty &&
      sourceTrackId.isNotEmpty &&
      snapshotTrackId == sourceTrackId;
}

/// Returns whether a just_audio failure still belongs to the source represented
/// by [snapshot]. Errors for a removed or preloaded queue item must not fail the
/// current song.
bool justAudioErrorBelongsToSnapshot(
  PlayerException error, {
  required List<Object?> sequenceTags,
  required int? currentIndex,
  required PlayerSnapshot snapshot,
}) {
  final errorIndex = error.index;
  if (errorIndex == null) {
    // There is no source identity to distinguish a current failure from a
    // delayed event emitted by a replaced native source. Never relabel it as
    // the current song. Current load and play failures remain observable from
    // their generation-bound setAudioSources/play Futures.
    return false;
  }
  if (errorIndex < 0 || errorIndex >= sequenceTags.length) {
    return false;
  }

  final tag = sequenceTags[errorIndex];
  if (tag is! MediaItem) {
    return currentIndex == errorIndex;
  }

  final snapshotQueueEntryId = snapshot.queueEntryId?.trim();
  final sourceQueueEntryId = tag.extras?['queueEntryId']?.toString().trim();
  if (snapshotQueueEntryId != null &&
      snapshotQueueEntryId.isNotEmpty &&
      sourceQueueEntryId != null &&
      sourceQueueEntryId.isNotEmpty) {
    return snapshotQueueEntryId == sourceQueueEntryId;
  }

  final snapshotSourceUrl = snapshot.sourceUrl?.trim();
  final sourceUrl = tag.extras?['sourceUrl']?.toString().trim();
  if (snapshotSourceUrl != null &&
      snapshotSourceUrl.isNotEmpty &&
      sourceUrl != null &&
      sourceUrl.isNotEmpty) {
    return snapshotSourceUrl == sourceUrl;
  }

  final snapshotTrackId = snapshot.trackId?.trim();
  final sourceTrackId = tag.id.trim();
  if (snapshotTrackId != null &&
      snapshotTrackId.isNotEmpty &&
      sourceTrackId.isNotEmpty) {
    return snapshotTrackId == sourceTrackId;
  }
  return currentIndex == errorIndex;
}

class _JustAudioCrossfadeLoadPlan {
  const _JustAudioCrossfadeLoadPlan({
    required this.audioSources,
    required this.initialIndex,
    required this.localTracks,
    required this.remoteSources,
    required this.remoteHasSingleLogicalItem,
    required this.nativeLocalQueueLoaded,
    required this.shuffleOrder,
  });

  final List<AudioSource> audioSources;
  final int initialIndex;
  final List<LocalTrack> localTracks;
  final List<RemotePlaybackSource> remoteSources;
  final bool remoteHasSingleLogicalItem;
  final bool nativeLocalQueueLoaded;
  final ShuffleOrder? shuffleOrder;
}

class _FixedShuffleOrder extends ShuffleOrder {
  _FixedShuffleOrder(List<int> indices) : _template = List<int>.of(indices);

  final List<int> _template;

  @override
  final List<int> indices = [];

  @override
  void shuffle({int? initialIndex}) {
    // The active deck already chose this order. Keeping it byte-for-byte
    // stable ensures promotion continues after the prepared successor instead
    // of generating a second random plan or returning to an earlier item.
  }

  @override
  void insert(int index, int count) {
    if (indices.isEmpty && index == 0 && count == _template.length) {
      indices.addAll(_template);
      return;
    }
    for (var position = 0; position < indices.length; position++) {
      if (indices[position] >= index) {
        indices[position] += count;
      }
    }
    indices.addAll(List<int>.generate(count, (offset) => index + offset));
  }

  @override
  void removeRange(int start, int end) {
    final count = end - start;
    indices.removeWhere((index) => index >= start && index < end);
    for (var position = 0; position < indices.length; position++) {
      if (indices[position] >= end) {
        indices[position] -= count;
      }
    }
  }

  @override
  void clear() => indices.clear();
}

class _JustAudioOperationLease {
  _JustAudioOperationLease({required this.isSourceLoad});

  final bool isSourceLoad;
  final Completer<void> _cancellation = Completer<void>();
  bool _isCancelled = false;

  Future<void> get cancelled => _cancellation.future;
  bool get isCancelled => _isCancelled;

  void cancel() {
    if (!_cancellation.isCompleted) {
      _isCancelled = true;
      _cancellation.complete();
    }
  }
}

/// Keeps Flutter player surfaces on the original artwork while mobile system
/// controls use a square derivative in [MediaItem.artUri]. Old queue items
/// without the extra retain the legacy fallback.
String? displayArtworkSourceForMediaItem(MediaItem item) {
  final displaySource = item.extras?['displayArtwork']?.toString().trim();
  if (displaySource != null && displaySource.isNotEmpty) {
    return displaySource;
  }
  return item.artUri?.toString();
}
