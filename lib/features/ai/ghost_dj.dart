import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_ai_service.dart';
import 'ghost_voice.dart';

/// Modo locutor: cuando el usuario empezó a escuchar con Ghost AI, Ghost
/// presenta cada canción nueva como un DJ de radio, según su estilo.
final ghostDjProvider = Provider<GhostDj>((ref) {
  final dj = GhostDj(ref);
  ref.listen<AsyncValue<PlayerSnapshot>>(
    playerControllerProvider,
    (previous, next) => dj._onSnapshot(next.value),
  );
  ref.onDispose(dj._dispose);
  return dj;
});

class GhostDj {
  GhostDj(this._ref);

  final Ref _ref;

  /// El usuario puede apagar el locutor desde la pantalla de Ghost AI.
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  /// Si hay una sesión iniciada desde Ghost AI.
  final ValueNotifier<bool> sessionActive = ValueNotifier<bool>(false);

  /// Última frase del locutor (se muestra en la pantalla de Ghost AI).
  final ValueNotifier<String?> lastLine = ValueNotifier<String?>(null);

  /// Mientras Ghost está presentando una canción.
  final ValueNotifier<bool> announcing = ValueNotifier<bool>(false);

  String? _currentId;
  String? _currentTitle;
  String? _currentArtist;
  bool _skipNext = false;
  bool _busy = false;
  final math.Random _random = math.Random();

  /// Llamar cuando Ghost AI pone una canción pedida por el usuario.
  void startSession(TrackInfo track) {
    sessionActive.value = true;
    _skipNext = true;
    _currentTitle = track.title;
    _currentArtist = track.artist;
  }

  void stopSession() {
    sessionActive.value = false;
    _skipNext = false;
  }

  void _dispose() {
    enabled.dispose();
    sessionActive.dispose();
    lastLine.dispose();
    announcing.dispose();
  }

  void _onSnapshot(PlayerSnapshot? snapshot) {
    if (snapshot == null || !sessionActive.value) return;
    if (snapshot.status != PlayerStatus.playing) return;
    final id = snapshot.trackId ?? snapshot.sourceUrl ?? snapshot.title;
    if (id == null || id == _currentId) return;

    final previousTitle = _currentTitle;
    final previousArtist = _currentArtist;
    _currentId = id;
    _currentTitle = snapshot.title;
    _currentArtist = snapshot.artist;

    if (_skipNext) {
      // Es la canción que el usuario pidió: Ghost ya habló al ponerla.
      _skipNext = false;
      return;
    }
    if (!enabled.value) return;
    final title = snapshot.title;
    if (title == null || title.trim().isEmpty) return;
    unawaited(
      _announce(
        title: title,
        artist: snapshot.artist ?? 'un artista',
        previousTitle: previousTitle,
        previousArtist: previousArtist,
        volume: snapshot.volume,
      ),
    );
  }

  Future<void> _announce({
    required String title,
    required String artist,
    String? previousTitle,
    String? previousArtist,
    required double volume,
  }) async {
    if (_busy) return;
    _busy = true;
    announcing.value = true;
    final player = _ref.read(playerControllerProvider.notifier);
    var ducked = false;
    final restoreVolume = volume <= 0 ? 1.0 : volume;
    try {
      final line =
          await GhostAiService.instance.announce(
            title: title,
            artist: artist,
            previousTitle: previousTitle,
            previousArtist: previousArtist,
          ) ??
          _fallbackLine(title, artist);
      lastLine.value = line;
      await player.setVolume(restoreVolume * 0.22);
      ducked = true;
      await GhostVoice.instance.speak(line);
    } on Object catch (error) {
      debugPrint('GhostDj: $error');
    } finally {
      if (ducked) {
        try {
          await player.setVolume(restoreVolume);
        } on Object {
          // ignorar
        }
      }
      announcing.value = false;
      _busy = false;
    }
  }

  String _fallbackLine(String title, String artist) {
    final lines = <String>[
      'Seguimos con la buena música: suena $title de $artist.',
      'Y ahora, directo a tus oídos, $title de $artist.',
      'Esto no para: te dejo con $title de $artist.',
      'Siguiente parada musical: $title, de $artist.',
    ];
    return lines[_random.nextInt(lines.length)];
  }
}
