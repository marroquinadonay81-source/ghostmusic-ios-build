import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/cast_aware_player_service.dart';
import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';

/// En modo Video el sonido sale del propio video (como en Spotify). Mientras
/// eso pasa la canción sigue por detrás sin volumen; al volver a Música sigue
/// en el segundo donde iba el video. Solo un video a la vez tiene el sonido.
class GhostVideoAudio {
  GhostVideoAudio._();

  static Object? _owner;

  /// La canción está sin volumen porque suena el video.
  static bool _songMuted = false;

  /// Volumen que eligió el usuario mientras suena el video (null = no suena
  /// ningún video y manda el volumen normal del reproductor).
  static final ValueNotifier<double?> volume = ValueNotifier<double?>(null);

  static bool isOwner(Object owner) => identical(_owner, owner);

  static bool _casting(PlayerService service) =>
      service is CastAwarePlayerService && service.isCasting;

  /// El video toma el sonido. Devuelve false si no se puede (por ejemplo, si
  /// la música está sonando en la tele).
  static Future<bool> claim(Object owner, ProviderContainer container) async {
    try {
      final service = container.read(playerServiceProvider);
      if (_casting(service)) return false;
      if (!_songMuted) {
        volume.value = service.currentSnapshot.volume.clamp(0.0, 1.0).toDouble();
        _songMuted = true;
      }
      _owner = owner;
      await _mute(service);
      return identical(_owner, owner);
    } on Object {
      return false;
    }
  }

  static Future<void> _mute(PlayerService service) =>
      service is GhostMutablePlayer
      ? (service as GhostMutablePlayer).setGhostMuted(true)
      : service.setVolume(0);

  /// Se asegura de que la canción siga callada mientras suena el video.
  static Future<void> keepMuted(
    Object owner,
    ProviderContainer container,
  ) async {
    if (!identical(_owner, owner)) return;
    final service = container.read(playerServiceProvider);
    if (service is GhostMutablePlayer) await _mute(service);
  }

  /// La canción vuelve a sonar. Con [songPosition] salta a ese segundo.
  static Future<void> release(
    Object owner,
    ProviderContainer container, {
    Duration? songPosition,
  }) async {
    if (!identical(_owner, owner)) return;
    _owner = null;
    if (songPosition != null) {
      try {
        final duration = container
            .read(playerServiceProvider)
            .currentSnapshot
            .duration;
        var target = songPosition < Duration.zero
            ? Duration.zero
            : songPosition;
        if (duration != null && duration > const Duration(seconds: 2)) {
          final last = duration - const Duration(seconds: 1);
          if (target > last) target = last;
        }
        await container
            .read(playerControllerProvider.notifier)
            .seek(target)
            .timeout(const Duration(seconds: 3));
      } on Object {
        // Sigue donde iba la canción.
      }
    }
    await _restore(container);
  }

  static Future<void> _restore(ProviderContainer container) async {
    // Otro video ya tomó el sonido (al girar el teléfono, por ejemplo).
    if (_owner != null || !_songMuted) return;
    try {
      final service = container.read(playerServiceProvider);
      if (_casting(service)) {
        // El volumen de ahora es el de la tele: se devuelve al terminar.
        Timer(const Duration(seconds: 2), () => unawaited(_restore(container)));
        return;
      }
      final saved = volume.value ?? 1;
      _songMuted = false;
      volume.value = null;
      if (service is GhostMutablePlayer) {
        await (service as GhostMutablePlayer).setGhostMuted(false);
      }
      await service.setVolume(saved);
    } on Object {
      // La app se está cerrando.
    }
  }

  /// La barra de volumen mueve el sonido del video mientras suena el video.
  static bool takeVolume(double value) {
    if (!_songMuted) return false;
    volume.value = value.clamp(0.0, 1.0).toDouble();
    return true;
  }
}
