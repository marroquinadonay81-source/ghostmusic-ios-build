// Compartir la carátula con la canción sonando: el iPhone arma un .mp4 con
// la imagen de la carátula (la misma de "Compartir imagen", con el sello de
// GhostMusic) y 30 segundos de la canción. Sirve para WhatsApp, Instagram,
// etc., sin ningún enlace. En iPhone y Android.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/spotify_canvas/youtube_clip_canvas.dart';
import 'ghost_opus_caf.dart';

/// El pedacito del video musical que va moviéndose detrás de la tarjeta
/// (como el Canvas de Spotify al compartir).
class GhostShareCanvas {
  const GhostShareCanvas({
    required this.uri,
    required this.headers,
    required this.start,
    required this.length,
    this.resolveDownload,
  });

  /// Para verlo en la hoja (en iPhone puede ser HLS).
  final Uri uri;
  final Map<String, String> headers;
  final Duration start;
  final Duration length;

  /// El MP4 que se baja para armar el video (si no, se usa [uri]).
  final Future<(Uri, Map<String, String>)?> Function()? resolveDownload;
}

abstract final class GhostShareVideo {
  // iPhone: el plugin nativo de la pantalla de bloqueo. Android: Media3.
  static MethodChannel get _channel => Platform.isAndroid
      ? const MethodChannel('ghost_music/share_video')
      : const MethodChannel('ghost_music/lock_artwork');
  static const clipLength = Duration(seconds: 30);

  static String get _device => Platform.isAndroid ? 'El celular' : 'El iPhone';

  static bool get supported =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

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
    final audioFile = File(
      '${dir.path}/ghost_share_audio_$stamp${audio.extension ?? _audioExtension(audio.uri)}',
    );
    final safe = title.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final outPath =
        '${dir.path}/GhostMusic_${safe.isEmpty ? 'cancion' : safe}_$stamp.mp4';

    try {
      onStatus?.call('Bajando la canción…');
      await _download(audio.uri, audio.headers, audioFile);
      final audioPath = await _playableAudio(audioFile);

      onStatus?.call('Armando la carátula con sonido…');
      final path = await _channel.invokeMethod<String>('makeShareStill', {
        'image': card.path,
        'audio': audioPath,
        'out': outPath,
        'startMs': audio.start.inMilliseconds,
        'durationMs': clipLength.inMilliseconds,
      });
      if (path == null) {
        throw StateError('$_device no pudo armar el archivo.');
      }
      return File(path);
    } on PlatformException catch (error) {
      throw StateError(error.message ?? '$_device no pudo armar el archivo.');
    } finally {
      try {
        if (await audioFile.exists()) await audioFile.delete();
        await _deleteCaf(audioFile);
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
    final audioFile = File(
      '${dir.path}/ghost_share_audio_$stamp${audio.extension ?? _audioExtension(audio.uri)}',
    );
    final videoFile = File('${dir.path}/ghost_share_clip_$stamp.mp4');
    final safe = title.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final outPath =
        '${dir.path}/GhostMusic_${safe.isEmpty ? 'cancion' : safe}_$stamp.mp4';

    try {
      onStatus?.call('Bajando la canción…');
      await _download(audio.uri, audio.headers, audioFile);
      final audioPath = await _playableAudio(audioFile);

      // El iPhone no puede armar el video leyéndolo directo de YouTube
      // (por eso salía solo la carátula): se baja primero al teléfono. Es el
      // video en calidad baja, así que pesa poco.
      onStatus?.call('Bajando el video…');
      var videoUri = canvas.uri;
      var videoHeaders = canvas.headers;
      final download = await canvas.resolveDownload?.call();
      if (download != null) {
        videoUri = download.$1;
        videoHeaders = download.$2;
      }
      if (videoUri.path.toLowerCase().endsWith('.m3u8') ||
          videoUri.path.contains('/manifest/')) {
        throw StateError('Este video solo viene por partes (HLS).');
      }
      await _download(videoUri, videoHeaders, videoFile);
      if (!await _looksLikeMp4(videoFile)) {
        throw StateError('El video que llegó no es MP4.');
      }

      onStatus?.call('Armando el video con la canción…');
      final path = await _channel.invokeMethod<String>('makeShareCanvas', {
        'overlay': overlay.path,
        'video': videoFile.path,
        'videoHeaders': const <String, String>{},
        'clipStartMs': canvas.start.inMilliseconds,
        'clipLengthMs': canvas.length.inMilliseconds,
        'audio': audioPath,
        'audioStartMs': audio.start.inMilliseconds,
        'durationMs': videoClipLength.inMilliseconds,
        'out': outPath,
      });
      if (path == null) {
        throw StateError('$_device no pudo armar el video.');
      }
      return File(path);
    } on PlatformException catch (error) {
      throw StateError(error.message ?? '$_device no pudo armar el video.');
    } finally {
      await _deleteCaf(audioFile);
      for (final file in [audioFile, videoFile]) {
        try {
          if (await file.exists()) await file.delete();
        } on Object {
          // nada
        }
      }
    }
  }

  /// Un MP4 trae "ftyp" en los primeros bytes.
  static Future<bool> _looksLikeMp4(File file) async {
    try {
      final raf = await file.open();
      try {
        final head = await raf.read(16);
        if (head.length < 12) return false;
        return String.fromCharCodes(head.sublist(4, 8)) == 'ftyp';
      } finally {
        await raf.close();
      }
    } on Object {
      return false;
    }
  }

  /// iPhone: si el audio llegó en Opus (WebM) se pasa a CAF, que el iPhone
  /// sí puede meter en el video. Devuelve la ruta que se usa.
  static Future<String> _playableAudio(File file) async {
    if (!Platform.isIOS || !file.path.toLowerCase().endsWith('.webm')) {
      return file.path;
    }
    final caf = await GhostOpusCaf.convert(file.path);
    if (caf == null) {
      throw StateError('El iPhone no pudo leer el audio de esta canción.');
    }
    return caf;
  }

  static Future<void> _deleteCaf(File audioFile) async {
    final path = audioFile.path;
    if (!path.toLowerCase().endsWith('.webm')) return;
    try {
      final caf = File('${path.substring(0, path.length - 5)}.caf');
      if (await caf.exists()) await caf.delete();
    } on Object {
      // nada
    }
  }

  /// La extensión del audio: los archivos del teléfono conservan la suya
  /// (mp3, flac…) para que el iPhone sepa leerlos; lo de internet es m4a.
  static String _audioExtension(Uri uri) {
    if (uri.scheme != 'file') return '.m4a';
    final path = uri.path;
    final slash = path.lastIndexOf('/');
    final dot = path.lastIndexOf('.');
    if (dot <= slash || path.length - dot > 6) return '.m4a';
    return path.substring(dot).toLowerCase();
  }

  /// Baja el archivo por pedazos (YouTube corta las descargas grandes de
  /// una sola vez). Si es un archivo del teléfono (la canción que estás
  /// escuchando), solo se copia.
  static Future<void> _download(
    Uri url,
    Map<String, String> headers,
    File target,
  ) async {
    if (url.scheme == 'file') {
      final source = File.fromUri(url);
      if (!await source.exists()) {
        throw const FileSystemException('No se encontró la canción en el teléfono.');
      }
      await source.copy(target.path);
      return;
    }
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
