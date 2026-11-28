import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../services/youtube_music/playback/innertube_stream_models.dart';

/// Descargas en Opus (~160 kbps) para iPhone.
///
/// El reproductor de Apple no abre WebM, pero sí Opus dentro de un archivo
/// CAF. Así que la descarga baja el Opus de YouTube (gratis, sin Premium),
/// le cambia la "caja" de WebM a CAF sin recodificar (misma calidad) y el
/// iPhone revisa que lo puede leer. Si algo falla, se baja en AAC como antes.
abstract final class GhostOpusCaf {
  static const Object zoneKey = #ghostAllowOpus;

  /// Marca que separa las búsquedas de Opus de las normales para que nunca
  /// compartan resultado con la reproducción por internet (que sigue en AAC).
  static const String resolveMarker = '__ghost_opus__';

  static const _channel = MethodChannel('ghost_music/lock_artwork');

  static bool get supported => !kIsWeb && Platform.isIOS;

  static bool isOpusAudioOnly(InnerTubeAudioFormat format) {
    final codec = format.audioCodec?.toLowerCase() ?? '';
    return format.container.toLowerCase() == 'webm' &&
        codec.startsWith('opus') &&
        format.isAudioOnly;
  }

  /// Se usa dentro del filtro de formatos del iPhone: solo deja pasar Opus
  /// cuando la llamada viene de una descarga.
  static bool allowedInCurrentZone(InnerTubeAudioFormat format) =>
      Zone.current[zoneKey] == true && isOpusAudioOnly(format);

  /// Convierte [webmPath] a .caf y lo valida en el iPhone. Devuelve la ruta
  /// nueva (y borra el .webm) o null si no se pudo.
  static Future<String?> convert(String webmPath) async {
    final cafPath = '${webmPath.substring(0, webmPath.length - 5)}.caf';
    try {
      final bytes = await File(webmPath).readAsBytes();
      final caf = remux(bytes);
      if (caf == null) {
        debugPrint('[GhostOpus] el WebM no se pudo leer');
        return null;
      }
      await File(cafPath).writeAsBytes(caf, flush: true);
      final probe = await _channel.invokeMapMethod<String, Object?>(
        'probeAudio',
        {'path': cafPath},
      );
      final ms = (probe?['durationMs'] as num?)?.toInt() ?? 0;
      if (ms <= 0) {
        debugPrint('[GhostOpus] el iPhone no pudo leer el CAF');
        await _delete(cafPath);
        return null;
      }
      await _delete(webmPath);
      debugPrint('[GhostOpus] descarga en Opus lista (${ms ~/ 1000}s)');
      return cafPath;
    } on Object catch (error) {
      debugPrint('[GhostOpus] $error');
      await _delete(cafPath);
      return null;
    }
  }

  static Future<void> _delete(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on Object catch (_) {}
  }

  // ---------------------------------------------------------------------
  // WebM (Matroska) -> CAF, sin recodificar.

  static const _idSegment = 0x18538067;
  static const _idCluster = 0x1F43B675;
  static const _idTracks = 0x1654AE6B;
  static const _idTrackEntry = 0xAE;
  static const _idAudio = 0xE1;
  static const _idBlockGroup = 0xA0;
  static const _idTrackNumber = 0xD7;
  static const _idCodecId = 0x86;
  static const _idCodecPrivate = 0x63A2;
  static const _idCodecDelay = 0x56AA;
  static const _idChannels = 0x9F;
  static const _idSimpleBlock = 0xA3;
  static const _idBlock = 0xA1;

  static const _containers = {
    _idSegment,
    _idCluster,
    _idTracks,
    _idTrackEntry,
    _idAudio,
    _idBlockGroup,
  };

  @visibleForTesting
  static Uint8List? remux(Uint8List data) {
    var pos = 0;
    int? opusTrack;
    int? currentTrack;
    String? currentCodec;
    var channels = 2;
    var preSkip = 0;
    var codecDelayNs = 0;
    final packets = <Uint8List>[];

    // Lee un número de tamaño variable de EBML. Con [keepMarker] es un ID.
    (int, int)? readVint({required bool keepMarker}) {
      if (pos >= data.length) return null;
      final first = data[pos];
      var length = 1;
      var mask = 0x80;
      while (length <= 8 && (first & mask) == 0) {
        mask >>= 1;
        length++;
      }
      if (length > 8 || pos + length > data.length) return null;
      var value = keepMarker ? first : (first & (mask - 1));
      var allOnes = (first & (mask - 1)) == mask - 1;
      for (var i = 1; i < length; i++) {
        final b = data[pos + i];
        if (b != 0xFF) allOnes = false;
        value = (value << 8) | b;
      }
      pos += length;
      // Tamaño desconocido (todo en 1): se marca con -1.
      if (!keepMarker && allOnes) return (-1, length);
      return (value, length);
    }

    int readUint(int size) {
      var value = 0;
      for (var i = 0; i < size; i++) {
        value = (value << 8) | data[pos + i];
      }
      return value;
    }

    void finishTrack() {
      if (currentCodec == 'A_OPUS' && opusTrack == null) {
        opusTrack = currentTrack ?? 1;
      }
    }

    while (pos < data.length) {
      final id = readVint(keepMarker: true);
      final size = readVint(keepMarker: false);
      if (id == null || size == null) break;
      final elementId = id.$1;
      final elementSize = size.$1;
      if (_containers.contains(elementId)) {
        if (elementId == _idTrackEntry) {
          finishTrack();
          currentTrack = null;
          currentCodec = null;
        }
        if (elementId == _idCluster) finishTrack();
        continue; // se entra al contenido
      }
      if (elementSize < 0 || pos + elementSize > data.length) break;
      final bodyStart = pos;
      switch (elementId) {
        case _idTrackNumber:
          currentTrack = readUint(elementSize);
        case _idCodecId:
          currentCodec = String.fromCharCodes(
            data.sublist(pos, pos + elementSize),
          ).replaceAll('\u0000', '');
        case _idCodecPrivate:
          // OpusHead: canales en el byte 9, pre-skip en 10-11 (little endian).
          if (elementSize >= 12 &&
              String.fromCharCodes(data.sublist(pos, pos + 8)) == 'OpusHead') {
            channels = data[pos + 9];
            preSkip = data[pos + 10] | (data[pos + 11] << 8);
          }
        case _idCodecDelay:
          codecDelayNs = readUint(elementSize);
        case _idChannels:
          channels = readUint(elementSize);
        case _idSimpleBlock || _idBlock:
          finishTrack();
          final blockEnd = bodyStart + elementSize;
          final track = readVint(keepMarker: false);
          if (track == null || pos + 3 > blockEnd) return null;
          final flags = data[pos + 2];
          pos += 3;
          if ((flags & 0x06) != 0) return null; // con "lacing": no soportado
          if (opusTrack == null || track.$1 == opusTrack) {
            if (blockEnd > pos) {
              packets.add(Uint8List.sublistView(data, pos, blockEnd));
            }
          }
      }
      pos = bodyStart + elementSize;
    }

    if (packets.isEmpty || channels < 1 || channels > 2) return null;
    if (preSkip == 0 && codecDelayNs > 0) {
      preSkip = (codecDelayNs * 48000 / 1000000000).round();
    }

    final frameCounts = <int>[];
    var totalFrames = 0;
    for (final packet in packets) {
      final frames = _opusFrames(packet);
      if (frames <= 0) return null;
      frameCounts.add(frames);
      totalFrames += frames;
    }
    final constant = frameCounts.every((f) => f == frameCounts.first);
    final framesPerPacket = constant ? frameCounts.first : 0;

    final out = BytesBuilder(copy: false);
    void u16(int v) => out.add([(v >> 8) & 0xFF, v & 0xFF]);
    void u32(int v) =>
        out.add([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);
    void i64(int v) {
      u32((v >> 32) & 0xFFFFFFFF);
      u32(v & 0xFFFFFFFF);
    }

    void chunk(String type, int size) {
      out.add(type.codeUnits);
      i64(size);
    }

    void ber(BytesBuilder target, int value) {
      final bytes = <int>[value & 0x7F];
      value >>= 7;
      while (value > 0) {
        bytes.insert(0, 0x80 | (value & 0x7F));
        value >>= 7;
      }
      target.add(bytes);
    }

    // Cabecera.
    out.add('caff'.codeUnits);
    u16(1);
    u16(0);

    // desc
    chunk('desc', 32);
    final rate = ByteData(8)..setFloat64(0, 48000);
    out.add(rate.buffer.asUint8List());
    out.add('opus'.codeUnits);
    u32(0); // flags
    u32(0); // bytes por paquete (variable)
    u32(framesPerPacket);
    u32(channels);
    u32(0); // bits por canal

    // pakt
    final table = BytesBuilder(copy: false);
    for (var i = 0; i < packets.length; i++) {
      ber(table, packets[i].length);
      if (framesPerPacket == 0) ber(table, frameCounts[i]);
    }
    final tableBytes = table.takeBytes();
    final priming = preSkip < 0
        ? 0
        : (preSkip > totalFrames ? totalFrames : preSkip);
    chunk('pakt', 24 + tableBytes.length);
    i64(packets.length);
    i64(totalFrames - priming);
    u32(priming);
    u32(0);
    out.add(tableBytes);

    // data
    var dataSize = 4;
    for (final packet in packets) {
      dataSize += packet.length;
    }
    chunk('data', dataSize);
    u32(0); // edit count
    for (final packet in packets) {
      out.add(packet);
    }
    return out.takeBytes();
  }

  /// Cuántas muestras (a 48 kHz) trae un paquete Opus, según su TOC.
  static int _opusFrames(Uint8List packet) {
    if (packet.isEmpty) return 0;
    final toc = packet[0];
    final config = toc >> 3;
    final int size; // en décimas de milisegundo
    if (config < 12) {
      size = const [100, 200, 400, 600][config & 3];
    } else if (config < 16) {
      size = const [100, 200][config & 1];
    } else {
      size = const [25, 50, 100, 200][config & 3];
    }
    final int count;
    switch (toc & 3) {
      case 0:
        count = 1;
      case 1:
      case 2:
        count = 2;
      default:
        if (packet.length < 2) return 0;
        count = packet[1] & 0x3F;
    }
    return size * count * 48 ~/ 10;
  }
}
