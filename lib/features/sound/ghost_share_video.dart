// Compartir una canción como video vertical, estilo Spotify: atrás el clip
// del video musical (con la canción sonando) y adelante la portada con el
// nombre y el artista. Se manda como archivo .mp4 (WhatsApp, Instagram...),
// sin ningún enlace. Por ahora solo en iPhone (lo arma el propio iPhone).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/spotify_canvas/youtube_clip_canvas.dart';

abstract final class GhostShareVideo {
  static const _channel = MethodChannel('ghost_music/lock_artwork');
  static const clipLength = Duration(seconds: 15);

  static bool get supported => !kIsWeb && Platform.isIOS;

  /// Arma el video. [clip] es el fragmento del video musical que usa el
  /// Canvas. Devuelve el archivo listo o lanza un error con el motivo.
  static Future<File> make({
    required GhostShareStreams streams,
    required String title,
    required String artist,
    required ImageProvider? cover,
    required Color accent,
    void Function(String status)? onStatus,
  }) async {
    final start = streams.start;
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final videoFile = File('${dir.path}/ghost_share_src_$stamp.mp4');
    final audioFile = File('${dir.path}/ghost_share_audio_$stamp.m4a');
    final overlayFile = File('${dir.path}/ghost_share_overlay_$stamp.png');
    final safe = title.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final outPath =
        '${dir.path}/GhostMusic_${safe.isEmpty ? 'cancion' : safe}_$stamp.mp4';

    try {
      onStatus?.call('Bajando el video…');
      await _download(streams.video, streams.videoHeaders, videoFile);
      var hasAudioFile = false;
      final audio = streams.audio;
      if (audio != null) {
        onStatus?.call('Bajando la canción…');
        try {
          await _download(audio, streams.audioHeaders, audioFile);
          hasAudioFile = true;
        } on Object {
          // Sin audio aparte: el video sale con lo que traiga.
        }
      }

      onStatus?.call('Poniendo la portada…');
      final overlay = await _renderOverlay(
        title: title,
        artist: artist,
        cover: cover,
        accent: accent,
      );
      await overlayFile.writeAsBytes(overlay, flush: true);

      onStatus?.call('Creando el video…');
      final path = await _channel.invokeMethod<String>('makeShareVideo', {
        'video': videoFile.path,
        'overlay': overlayFile.path,
        'audio': hasAudioFile ? audioFile.path : null,
        'out': outPath,
        'startMs': start.inMilliseconds,
        'durationMs': clipLength.inMilliseconds,
      });
      if (path == null) {
        throw StateError('El iPhone no pudo armar el video.');
      }
      return File(path);
    } finally {
      for (final file in [videoFile, audioFile, overlayFile]) {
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
    const maxBytes = 120 * 1024 * 1024;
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
          throw HttpException('El video respondió ${response.statusCode}');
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
          throw const HttpException('El video es demasiado grande.');
        }
      }
      if (offset == 0) throw const HttpException('El video llegó vacío.');
    } finally {
      await sink.close();
      client.close(force: true);
    }
  }

  static Future<ui.Image?> _resolveImage(ImageProvider? provider) async {
    if (provider == null) return null;
    final completer = Completer<ui.Image?>();
    final stream = provider.resolve(
      const ImageConfiguration(size: Size(720, 720)),
    );
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info.image);
        stream.removeListener(listener);
      },
      onError: (_, _) {
        if (!completer.isCompleted) completer.complete(null);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => null,
    );
  }

  /// Imagen 1080x1920 transparente con la portada, el nombre y el artista.
  static Future<Uint8List> _renderOverlay({
    required String title,
    required String artist,
    required ImageProvider? cover,
    required Color accent,
  }) async {
    const width = 1080.0;
    const height = 1920.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, width, height));

    // Sombra arriba y abajo para que se lea encima del video.
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, width, height),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(0, height),
          const [
            Color(0x66000000),
            Color(0x00000000),
            Color(0x22000000),
            Color(0xCC000000),
          ],
          const [0, 0.22, 0.5, 1],
        ),
    );

    // Portada al frente.
    const side = 640.0;
    final coverRect = Rect.fromLTWH((width - side) / 2, 430, side, side);
    final rrect = RRect.fromRectAndRadius(coverRect, const Radius.circular(30));
    canvas.drawRRect(
      rrect.shift(const Offset(0, 22)),
      Paint()
        ..color = const Color(0x99000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 40),
    );
    final image = await _resolveImage(cover);
    canvas.save();
    canvas.clipRRect(rrect);
    if (image != null) {
      final srcSide = math.min(image.width, image.height).toDouble();
      final src = Rect.fromLTWH(
        (image.width - srcSide) / 2,
        (image.height - srcSide) / 2,
        srcSide,
        srcSide,
      );
      canvas.drawImageRect(
        image,
        src,
        coverRect,
        Paint()..filterQuality = FilterQuality.high,
      );
    } else {
      canvas.drawRect(coverRect, Paint()..color = accent);
    }
    canvas.restore();

    void text(
      String value, {
      required double top,
      required double size,
      required FontWeight weight,
      required Color color,
      int maxLines = 2,
    }) {
      final painter = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(
            color: color,
            fontSize: size,
            fontWeight: weight,
            height: 1.15,
            shadows: const [Shadow(color: Color(0x88000000), blurRadius: 18)],
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: maxLines,
        ellipsis: '…',
      )..layout(maxWidth: width - 160);
      painter.paint(canvas, Offset((width - painter.width) / 2, top));
    }

    text(
      title,
      top: coverRect.bottom + 60,
      size: 66,
      weight: FontWeight.w800,
      color: Colors.white,
    );
    text(
      artist,
      top: coverRect.bottom + 230,
      size: 44,
      weight: FontWeight.w600,
      color: const Color(0xE6FFFFFF),
      maxLines: 1,
    );

    // Sello de GhostMusic abajo.
    const pillWidth = 440.0;
    final pill = RRect.fromRectAndRadius(
      const Rect.fromLTWH((width - pillWidth) / 2, height - 220, pillWidth, 84),
      const Radius.circular(42),
    );
    canvas.drawRRect(pill, Paint()..color = const Color(0x40FFFFFF));
    text(
      '♪  Escuchando en GhostMusic',
      top: height - 198,
      size: 34,
      weight: FontWeight.w700,
      color: Colors.white,
      maxLines: 1,
    );

    final picture = recorder.endRecording();
    final rendered = await picture.toImage(width.toInt(), height.toInt());
    final bytes = await rendered.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  }
}
