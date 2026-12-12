// Convierte la portada de una canción en algo que se pueda usar fuera de las
// listas de la app (pantalla de bloqueo, compartir): un archivo en el
// teléfono o una dirección de internet.
//  - Música local: saca la portada que trae el archivo y la guarda como .jpg.
//  - Si no trae, usa la que se encontró por internet (GhostOnlineArtwork).
//  - Rutas viejas del iPhone (cambian en cada actualización) se arreglan.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/image_source.dart';
import '../music/presentation/widgets/device_audio_artwork_image_provider.dart';
import 'ghost_online_artwork.dart';

/// Bytes de la portada que trae un archivo de música del teléfono / PC.
Future<Uint8List?> ghostDeviceArtworkBytes(
  String audioUri, {
  int targetWidth = 1200,
}) async {
  if (kIsWeb) return null;
  try {
    if (Platform.isAndroid) {
      return await const MethodChannel('ghost_music/local_audio')
          .invokeMethod<Uint8List>('loadArtwork', <String, Object>{
            'audioUri': audioUri,
            'targetWidth': targetWidth.clamp(32, 1280),
          });
    }
    return await ghostReadFileArtwork(audioUri);
  } on Object {
    return null;
  }
}

final Map<String, Future<String?>> _embeddedInFlight = {};

/// Guarda la portada incrustada de un archivo como .jpg y devuelve la ruta
/// (o null si el archivo no trae portada).
Future<String?> ghostEmbeddedArtworkFile(String audioUri) {
  return _embeddedInFlight[audioUri] ??= () async {
    try {
      final dir = Directory(
        '${(await getApplicationCacheDirectory()).path}/ghost_local_covers',
      );
      final name = sha1.convert(utf8.encode(audioUri)).toString();
      final file = File('${dir.path}/$name.jpg');
      if (await file.exists() && await file.length() > 0) return file.path;
      final bytes = await ghostDeviceArtworkBytes(audioUri);
      if (bytes == null || bytes.isEmpty) return null;
      await dir.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } on Object {
      return null;
    } finally {
      unawaited(
        Future<void>.delayed(const Duration(seconds: 30), () {
          _embeddedInFlight.remove(audioUri);
        }),
      );
    }
  }();
}

/// La primera portada que sirva de [candidates], como ruta de archivo o
/// dirección http(s). Si ninguna sirve, la busca por internet con
/// [title] y [artist].
Future<String?> ghostUsableArtwork(
  Iterable<String?> candidates, {
  String? title,
  String? artist,
}) async {
  for (final raw in candidates) {
    final source = raw?.trim();
    if (source == null || source.isEmpty) continue;
    final deviceUri = deviceAudioUriFromArtworkSource(source);
    if (deviceUri != null) {
      final file = await ghostEmbeddedArtworkFile(deviceUri);
      if (file != null) return file;
      continue;
    }
    if (isNetworkImageSource(source)) return source;
    final file = imageFileFromSource(source);
    if (file != null && await file.exists()) return file.path;
  }
  final t = title?.trim() ?? '';
  if (t.isEmpty) return null;
  return GhostOnlineArtwork.instance.song(t, artist?.trim() ?? '');
}
