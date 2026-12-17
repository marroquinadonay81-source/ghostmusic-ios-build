import 'dart:async';
import 'dart:io';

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

  /// La cámara para grabarte (por ahora solo en iPhone).
  static bool get cameraSupported => Platform.isIOS;

  /// El deslizador de voz (iPhone y PC; en Android es prendido/apagado).
  static bool get vocalsSupported => !Platform.isAndroid;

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
