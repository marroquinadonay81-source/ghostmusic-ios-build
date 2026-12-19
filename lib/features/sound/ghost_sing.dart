import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/domain/entities/lyrics.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_sound.dart';

/// "Cantar" como en Apple Music.
///
/// En la letra hay un botón de micrófono que baja la voz de la canción (con
/// un deslizador para dejar un poquito). En iPhone, además, se abre la cámara
/// frontal para grabarte cantando con la letra encima (como Selfie Sing).
class GhostSing {
  GhostSing._();

  static const _channel = MethodChannel('ghost_music/sing');

  /// La cámara para grabarte (iPhone y Android).
  static bool get cameraSupported => Platform.isIOS || Platform.isAndroid;

  /// El deslizador de voz (en todos lados).
  static bool get vocalsSupported => true;

  static WidgetRef? _ref;
  static ProviderSubscription<Object?>? _playbackSub;
  static ProviderSubscription<Object?>? _lyricsSub;
  static bool _open = false;
  static bool _handlerReady = false;
  static String? _identity;

  static void _ensureHandler() {
    if (_handlerReady) return;
    _handlerReady = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'singClosed':
          _stopListening();
        case 'singVocals':
          final value = (call.arguments as num?)?.toDouble();
          if (value != null) {
            GhostSoundSettings.instance.setKaraokeVocals(value);
          }
        case 'singPlay':
          final ref = _ref;
          if (ref != null) {
            await ref.read(playerControllerProvider.notifier).resume();
          }
        case 'singRestart':
          // Android: al grabar, la canción vuelve al inicio y suena.
          final ref = _ref;
          if (ref != null) {
            final player = ref.read(playerControllerProvider.notifier);
            await player.ghostRestartCurrent();
          }
      }
      return null;
    });
  }

  static String? _identityOf(PlayerSnapshot? snapshot) {
    if (snapshot == null) return null;
    return snapshot.queueEntryId ??
        snapshot.trackId ??
        snapshot.sourceUrl ??
        '${snapshot.title}\u0000${snapshot.artist}';
  }

  /// Abre la cámara para cantar. [ref] es el de la pantalla de letra.
  static Future<void> openCamera(WidgetRef ref) async {
    if (!cameraSupported) return;
    _ensureHandler();
    final settings = GhostSoundSettings.instance;
    if (!settings.karaoke) settings.setKaraoke(true);
    _ref = ref;
    _open = true;
    await _sendSong(ref);
    _playbackSub?.close();
    _playbackSub =
        ref.listenManual<({Duration position, PlayerStatus status, String? id})?>(
          playerControllerProvider.select((player) {
            final snapshot = player.value;
            if (snapshot == null) return null;
            return (
              position: snapshot.position,
              status: snapshot.status,
              id: _identityOf(snapshot),
            );
          }),
          (_, sample) {
            if (sample == null || !_open) return;
            if (sample.id != _identity) {
              unawaited(_sendSong(ref));
              return;
            }
            unawaited(
              _channel
                  .invokeMethod<void>('singSync', {
                    'position': sample.position.inMicroseconds / 1e6,
                    'playing': sample.status == PlayerStatus.playing,
                  })
                  .catchError((Object _) {}),
            );
          },
        );
    _lyricsSub?.close();
    _lyricsSub = ref.listenManual<LyricsDocument?>(
      currentLyricsDocumentProvider,
      (_, _) {
        if (_open) unawaited(_sendSong(ref));
      },
    );
  }

  static Future<void> _sendSong(WidgetRef ref) async {
    final snapshot = ref.read(playerControllerProvider).value;
    final document = ref.read(currentLyricsDocumentProvider);
    final offset = ref.read(lyricsOffsetControllerProvider);
    _identity = _identityOf(snapshot);
    // La letra se muestra cuando posición + ajuste llega a la línea.
    final lines = <List<Object>>[
      for (final line in document?.lines ?? const <LyricLine>[])
        [(line.timestamp - offset).inMicroseconds / 1e6, line.text],
    ];
    try {
      await _channel.invokeMethod<void>('singOpen', {
        'title': snapshot?.title ?? '',
        'artist': snapshot?.artist ?? '',
        'lines': lines,
        'position': (snapshot?.position ?? Duration.zero).inMicroseconds / 1e6,
        'playing': snapshot?.status == PlayerStatus.playing,
        'vocals': GhostSoundSettings.instance.karaokeVocals,
      });
    } on Object {
      _stopListening();
    }
  }

  static void _stopListening() {
    _open = false;
    _playbackSub?.close();
    _playbackSub = null;
    _lyricsSub?.close();
    _lyricsSub = null;
  }

  /// Se cerró la letra: se cierra la cámara y se deja de cantar (como Apple).
  static void lyricsClosed() {
    if (_open) {
      unawaited(
        _channel.invokeMethod<void>('singDismiss').catchError((Object _) {}),
      );
    }
    _stopListening();
    _ref = null;
    // Después de cerrar la pantalla (no mientras se desarma).
    scheduleMicrotask(() {
      final settings = GhostSoundSettings.instance;
      if (settings.karaoke) settings.setKaraoke(false);
    });
  }
}

/// Botones de "Cantar" para los reproductores que dibujan su propia letra
/// (van junto al botón de Traducir). Al cerrarse la letra se deja de cantar.
class GhostSingFab extends ConsumerStatefulWidget {
  const GhostSingFab({super.key});

  @override
  ConsumerState<GhostSingFab> createState() => _GhostSingFabState();
}

class _GhostSingFabState extends ConsumerState<GhostSingFab> {
  @override
  void dispose() {
    GhostSing.lyricsClosed();
    super.dispose();
  }

  Widget _circle({
    required IconData icon,
    required bool on,
    required String tip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tip,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? Colors.white : Colors.white.withValues(alpha: 0.14),
            border: Border.all(
              color: Colors.white.withValues(alpha: on ? 0 : 0.2),
            ),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            color: on ? Colors.black87 : Colors.white,
            size: 22,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: GhostSoundSettings.instance,
      builder: (context, _) {
        final settings = GhostSoundSettings.instance;
        final singing = settings.karaoke;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (singing && GhostSing.vocalsSupported) ...[
              Container(
                height: 48,
                width: 132,
                padding: const EdgeInsets.only(left: 12, right: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.2),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.record_voice_over_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          activeTrackColor: Colors.white,
                          inactiveTrackColor: Colors.white24,
                          thumbColor: Colors.white,
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14,
                          ),
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 7,
                          ),
                        ),
                        child: Slider(
                          value: settings.karaokeVocals
                              .clamp(0.0, 0.9)
                              .toDouble(),
                          max: 0.9,
                          onChanged: (value) =>
                              settings.setKaraokeVocals(value, commit: false),
                          onChangeEnd: settings.setKaraokeVocals,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
            if (singing && GhostSing.cameraSupported) ...[
              _circle(
                icon: Icons.videocam_rounded,
                on: false,
                tip: 'Grabarte cantando',
                onTap: () => unawaited(GhostSing.openCamera(ref)),
              ),
              const SizedBox(width: 8),
            ],
            _circle(
              icon: singing ? Icons.mic_rounded : Icons.mic_none_rounded,
              on: singing,
              tip: singing ? 'Dejar de cantar' : 'Cantar (bajar la voz)',
              onTap: () => settings.setKaraoke(!singing),
            ),
          ],
        );
      },
    );
  }
}
