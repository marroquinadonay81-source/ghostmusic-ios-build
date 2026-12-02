// Compartir la carátula con la canción sonando: el iPhone arma un .mp4 con
// la imagen de la carátula (la misma de "Compartir imagen", con el sello de
// GhostMusic) y 30 segundos de la canción. Sirve para WhatsApp, Instagram,
// etc., sin ningún enlace. Por ahora solo en iPhone.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/spotify_canvas/youtube_clip_canvas.dart';

/// El pedacito del video musical que va moviéndose detrás de la tarjeta
/// (como el Canvas de Spotify al compartir).
class GhostShareCanvas {
  const GhostShareCanvas({
    required this.uri,
    required this.headers,
    required this.start,
    required this.length,
  });

  final Uri uri;
  final Map<String, String> headers;
  final Duration start;
  final Duration length;
}

abstract final class GhostShareVideo {
  static const _channel = MethodChannel('ghost_music/lock_artwork');
  static const clipLength = Duration(seconds: 30);

  static bool get supported => !kIsWeb && Platform.isIOS;

  /// [card] es la imagen PNG de la carátula. Devuelve el .mp4 listo o lanza
  /// un error con el motivo.
  static Future<File> make({
    required File card,
    required GhostShareAudio audio,
    required String title,
    void Function(String status)? onStatus,
  }) async {
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final audioFile = File('${dir.path}/ghost_share_audio_$stamp.m4a');
    final safe = title.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final outPath =
        '${dir.path}/GhostMusic_${safe.isEmpty ? 'cancion' : safe}_$stamp.mp4';

    try {
      onStatus?.call('Bajando la canción…');
      await _download(audio.uri, audio.headers, audioFile);

      onStatus?.call('Armando la carátula con sonido…');
      final path = await _channel.invokeMethod<String>('makeShareStill', {
        'image': card.path,
        'audio': audioFile.path,
        'out': outPath,
        'startMs': audio.start.inMilliseconds,
        'durationMs': clipLength.inMilliseconds,
      });
      if (path == null) {
        throw StateError('El iPhone no pudo armar el archivo.');
      }
      return File(path);
    } finally {
      try {
        if (await audioFile.exists()) await audioFile.delete();
      } on Object {
        // nada
      }
    }
  }

  /// Como Spotify: el video musical moviéndose detrás de la tarjeta
  /// ([overlay] es la tarjeta en PNG con el fondo transparente) y la canción
  /// sonando. Dura [videoClipLength].
  static const videoClipLength = Duration(seconds: 15);

  static Future<File> makeWithCanvas({
    required File overlay,
    required GhostShareCanvas canvas,
    required GhostShareAudio audio,
    required String title,
    void Function(String status)? onStatus,
  }) async {
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final audioFile = File('${dir.path}/ghost_share_audio_$stamp.m4a');
    final videoFile = File('${dir.path}/ghost_share_clip_$stamp.mp4');
    final safe = title.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final outPath =
        '${dir.path}/GhostMusic_${safe.isEmpty ? 'cancion' : safe}_$stamp.mp4';

    try {
      onStatus?.call('Bajando la canción…');
      await _download(audio.uri, audio.headers, audioFile);

      // El iPhone no puede armar el video leyéndolo directo de YouTube
      // (por eso salía solo la carátula): se baja primero al teléfono. Es el
      // video en calidad baja, así que pesa poco.
      onStatus?.call('Bajando el video…');
      await _download(canvas.uri, canvas.headers, videoFile);

      onStatus?.call('Armando el video con la canción…');
      final path = await _channel.invokeMethod<String>('makeShareCanvas', {
        'overlay': overlay.path,
        'video': videoFile.path,
        'videoHeaders': const <String, String>{},
        'clipStartMs': canvas.start.inMilliseconds,
        'clipLengthMs': canvas.length.inMilliseconds,
        'audio': audioFile.path,
        'audioStartMs': audio.start.inMilliseconds,
        'durationMs': videoClipLength.inMilliseconds,
        'out': outPath,
      });
      if (path == null) {
        throw StateError('El iPhone no pudo armar el video.');
      }
      return File(path);
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'El iPhone no pudo armar el video.');
    } finally {
      for (final file in [audioFile, videoFile]) {
        try {
          if (await file.exists()) await file.delete();
        } on Object {
          // nada
        }
      }
    }
  }

  /// Baja el archivo por pedazos (YouTube corta las descargas grandes de
  /// una sola vez).
  static Future<void> _download(
    Uri url,
    Map<String, String> headers,
    File target,
  ) async {
    const chunk = 3 * 1024 * 1024;
    const maxBytes = 60 * 1024 * 1024;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final sink = target.openWrite();
    try {
      var offset = 0;
      int? total = int.tryParse(url.queryParameters['clen'] ?? '');
      while (total == null || offset < total) {
        final request = await client.getUrl(url);
        headers.forEach(request.headers.set);
        request.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=$offset-${offset + chunk - 1}',
        );
        final response = await request.close().timeout(
          const Duration(seconds: 25),
        );
        if (response.statusCode >= 400) {
          await response.drain<void>();
          if (offset > 0 && response.statusCode == 416) break;
          throw HttpException('La canción respondió ${response.statusCode}');
        }
        final range = response.headers.value(HttpHeaders.contentRangeHeader);
        final size = int.tryParse(range?.split('/').last ?? '');
        if (size != null) total = size;
        var received = 0;
        await for (final data in response.timeout(
          const Duration(seconds: 30),
        )) {
          sink.add(data);
          received += data.length;
        }
        offset += received;
        // El servidor mandó todo de una (sin pedazos) o ya no hay más.
        if (response.statusCode == 200 || received == 0) break;
        if (offset > maxBytes) {
          throw const HttpException('La canción es demasiado grande.');
        }
      }
      if (offset == 0) throw const HttpException('La canción llegó vacía.');
    } finally {
      await sink.close();
      client.close(force: true);
    }
  }
}
