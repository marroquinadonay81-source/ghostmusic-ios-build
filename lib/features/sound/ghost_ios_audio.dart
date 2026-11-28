import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';

/// En el iPhone la isla dinámica y la pantalla de bloqueo solo muestran el
/// reproductor si la app declara su audio como "música" (sin mezclarse con
/// otras apps). Los videos de fondo (Canvas) podían cambiar eso, así que se
/// vuelve a afirmar al arrancar y cada vez que se abre un video.
class GhostIosAudio {
  GhostIosAudio._();

  static Future<void> ensureMusicSession() async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } on Object catch (error) {
      debugPrint('[GhostIosAudio] sesión de audio: $error');
    }
  }
}
