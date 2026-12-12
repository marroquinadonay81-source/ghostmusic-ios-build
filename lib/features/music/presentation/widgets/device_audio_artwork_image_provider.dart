import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../../../../platform_channels/android_local_media_channel.dart';

/// Loads device-library artwork through the native mobile channel on demand.
///
/// The provider key includes the requested width so a small scrolling-card
/// rendition never becomes the blurry source for the full player. Flutter's
/// image cache shares repeated requests for the same URI and size.
@immutable
class DeviceAudioArtworkImageProvider
    extends ImageProvider<DeviceAudioArtworkImageProvider> {
  const DeviceAudioArtworkImageProvider({
    required this.audioUri,
    required this.targetWidth,
    this.scale = 1,
    this.channel = const AndroidLocalMediaChannel(),
  });

  final String audioUri;
  final int targetWidth;
  final double scale;
  final AndroidLocalMediaChannel channel;

  @override
  Future<DeviceAudioArtworkImageProvider> obtainKey(ImageConfiguration _) =>
      SynchronousFuture<DeviceAudioArtworkImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    DeviceAudioArtworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: key.scale,
      debugLabel: key.audioUri,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('Audio URI', audioUri),
        DiagnosticsProperty<int>('Target width', targetWidth),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    DeviceAudioArtworkImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    // Android la saca de su biblioteca; iPhone, PC y Linux la leen del
    // archivo (portada incrustada o cover.jpg / folder.jpg de la carpeta).
    final bytes = !kIsWeb && Platform.isAndroid
        ? await key.channel.loadArtwork(
            audioUri: key.audioUri,
            targetWidth: key.targetWidth,
          )
        : await ghostReadFileArtwork(key.audioUri);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('The device audio file has no embedded artwork.');
    }
    final width = key.targetWidth;
    return decode(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (int w, int h) => w > width
          ? ui.TargetImageSize(width: width)
          : const ui.TargetImageSize(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeviceAudioArtworkImageProvider &&
          other.audioUri == audioUri &&
          other.targetWidth == targetWidth &&
          other.scale == scale &&
          identical(other.channel, channel);

  @override
  int get hashCode =>
      Object.hash(audioUri, targetWidth, scale, identityHashCode(channel));
}


/// Portada de un archivo de audio (iPhone, PC y Linux). Se lee en otro hilo
/// para no trabar la lista.
Future<Uint8List?> ghostReadFileArtwork(String path) =>
    Isolate.run(() => _readFileArtworkSync(path));

Uint8List? _readFileArtworkSync(String path) {
  try {
    final dynamic metadata = readMetadata(File(path), getImage: true);
    final dynamic pictures = metadata.pictures;
    if (pictures is List) {
      for (final dynamic picture in pictures) {
        final bytes = _pictureBytes(picture);
        if (bytes != null && bytes.isNotEmpty) return bytes;
      }
    }
  } catch (_) {
    // Sin portada incrustada: se busca una imagen en la carpeta.
  }
  try {
    final folder = File(path).parent.path;
    const names = [
      'cover.jpg',
      'cover.png',
      'folder.jpg',
      'folder.png',
      'front.jpg',
      'front.png',
      'album.jpg',
      'Cover.jpg',
      'Folder.jpg',
      'AlbumArt.jpg',
    ];
    for (final name in names) {
      final file = File(p.join(folder, name));
      if (file.existsSync()) return file.readAsBytesSync();
    }
  } catch (_) {}
  return null;
}

Uint8List? _pictureBytes(dynamic picture) {
  Uint8List? asBytes(Object? value) {
    if (value is Uint8List) return value;
    if (value is List<int>) return Uint8List.fromList(value);
    return null;
  }

  try {
    final bytes = asBytes(picture.bytecode as Object?);
    if (bytes != null) return bytes;
  } catch (_) {}
  try {
    return asBytes(picture.bytes as Object?);
  } catch (_) {
    return null;
  }
}
