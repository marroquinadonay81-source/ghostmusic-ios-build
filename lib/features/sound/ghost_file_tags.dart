import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/local_track.dart';
import '../music/domain/entities/lyrics.dart';

/// Portada y letra adentro del archivo descargado (como BitChord).
///
/// Así la canción se ve con su portada y su letra en cualquier otro
/// reproductor (Archivos, VLC, Poweramp, la PC...). Solo M4A y FLAC: el Opus
/// (WebM / CAF) no tiene un lugar estándar para eso.
class GhostFileTags {
  GhostFileTags._();

  static const _doneKey = 'ghost_file_tags_v1';
  static Map<String, String>? _done;
  static Future<void> _queue = Future<void>.value();

  static bool canTag(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.m4a') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.flac');
  }

  /// Pone portada y letra si todavía no las tiene. Nunca lanza errores.
  static Future<void> tag(LocalTrack track, {LyricsDocument? lyrics}) {
    final next = _queue.then((_) => _tagNow(track, lyrics));
    _queue = next.catchError((Object _) {});
    return _queue;
  }

  static Future<void> _tagNow(LocalTrack track, LyricsDocument? lyrics) async {
    try {
      if (track.isExternal || !canTag(track.filePath)) return;
      final file = File(track.filePath);
      if (!await file.exists()) return;
      final prefs = await SharedPreferences.getInstance();
      _done ??= () {
        try {
          final raw = prefs.getString(_doneKey);
          if (raw == null) return <String, String>{};
          return Map<String, String>.from(jsonDecode(raw) as Map);
        } on Object {
          return <String, String>{};
        }
      }();
      final done = _done!;

      final had = done[track.filePath] ?? '';
      // Este archivo no se pudo (formato raro) o ya tiene todo.
      if (had.contains('x') || (had.contains('c') && had.contains('l'))) {
        return;
      }
      final text = _lyricsText(lyrics);
      if (had.contains('c') && text == null) return;
      final cover = await _coverBytes(track.thumbnailPath);
      final want = '${cover != null ? 'c' : ''}${text != null ? 'l' : ''}';
      // Ya tiene todo lo que hay (o no hay nada nuevo que poner).
      if (want.isEmpty || want.split('').every(had.contains)) return;

      final tags = _Tags(
        title: track.title,
        artist: track.artist,
        album: track.album,
        lyrics: text,
        cover: cover,
      );
      final bytes = await file.readAsBytes();
      final lower = track.filePath.toLowerCase();
      final Uint8List? output = lower.endsWith('.flac')
          ? _FlacTagger.write(bytes, tags)
          : _Mp4Tagger.write(bytes, tags);
      if (output == null) {
        done[track.filePath] = '${had}x';
        await prefs.setString(_doneKey, jsonEncode(done));
        return;
      }
      // Se escribe aparte y se cambia de un solo (si algo falla, el archivo
      // original queda intacto).
      final temp = File('${track.filePath}.ghosttag');
      await temp.writeAsBytes(output, flush: true);
      try {
        await temp.rename(track.filePath);
      } on Object {
        await temp.delete().catchError((Object _) => temp);
        return;
      }
      final merged = {...had.split(''), ...want.split('')}..remove('x');
      done[track.filePath] = merged.join();
      await prefs.setString(_doneKey, jsonEncode(done));
      debugPrint('[GhostTags] "${track.title}": portada y letra adentro ($want)');
    } on Object catch (error) {
      debugPrint('[GhostTags] ${track.title}: $error');
    }
  }

  static String? _lyricsText(LyricsDocument? doc) {
    if (doc == null || doc.instrumental) return null;
    final synced = doc.syncedLyrics?.trim();
    if (synced != null && synced.isNotEmpty) return synced;
    if (doc.lines.isNotEmpty) {
      String two(int v) => v.toString().padLeft(2, '0');
      return doc.lines
          .map((line) {
            final t = line.timestamp;
            final cs = (t.inMilliseconds % 1000) ~/ 10;
            return '[${two(t.inMinutes)}:${two(t.inSeconds % 60)}.${two(cs)}]'
                '${line.text}';
          })
          .join('\n');
    }
    final plain = doc.plainLyrics?.trim();
    return (plain == null || plain.isEmpty) ? null : plain;
  }

  /// JPEG o PNG (si la portada viene en otro formato, se pasa a PNG).
  static Future<_Cover?> _coverBytes(String? path) async {
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.length < 16 || bytes.length > 8 * 1024 * 1024) return null;
      if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
        return _Cover(bytes, png: false);
      }
      if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E) {
        return _Cover(bytes, png: true);
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      if (data == null) return null;
      return _Cover(data.buffer.asUint8List(), png: true);
    } on Object {
      return null;
    }
  }
}

class _Cover {
  const _Cover(this.bytes, {required this.png});
  final Uint8List bytes;
  final bool png;
}

class _Tags {
  const _Tags({
    required this.title,
    required this.artist,
    this.album,
    this.lyrics,
    this.cover,
  });

  final String title;
  final String artist;
  final String? album;
  final String? lyrics;
  final _Cover? cover;
}

// ---------------------------------------------------------------------------
// FLAC: bloques VORBIS_COMMENT (texto) y PICTURE (portada).
// ---------------------------------------------------------------------------

class _FlacTagger {
  static Uint8List? write(Uint8List data, _Tags tags) {
    if (data.length < 42 ||
        data[0] != 0x66 ||
        data[1] != 0x4C ||
        data[2] != 0x61 ||
        data[3] != 0x43) {
      return null;
    }
    var pos = 4;
    final kept = <(int, Uint8List)>[];
    Uint8List? streamInfo;
    var vendor = 'GhostMusic';
    final comments = <String>[];
    var last = false;
    while (!last) {
      if (pos + 4 > data.length) return null;
      last = (data[pos] & 0x80) != 0;
      final type = data[pos] & 0x7F;
      final length =
          (data[pos + 1] << 16) | (data[pos + 2] << 8) | data[pos + 3];
      pos += 4;
      if (pos + length > data.length) return null;
      final block = Uint8List.sublistView(data, pos, pos + length);
      pos += length;
      if (type == 0) {
        streamInfo = block;
      } else if (type == 1) {
        // Relleno: se pone uno nuevo al final.
      } else if (type == 4) {
        final parsed = _readComments(block);
        if (parsed != null) {
          vendor = parsed.$1;
          comments.addAll(parsed.$2);
        }
      } else if (type == 6 && tags.cover != null) {
        // Portada vieja: se cambia por la nueva.
      } else {
        kept.add((type, block));
      }
    }
    if (streamInfo == null) return null;
    final audioStart = pos;

    const replaced = {'TITLE', 'ARTIST', 'ALBUM', 'LYRICS', 'UNSYNCEDLYRICS'};
    comments.removeWhere((entry) {
      final eq = entry.indexOf('=');
      final key = (eq < 0 ? entry : entry.substring(0, eq)).toUpperCase();
      return replaced.contains(key);
    });
    comments
      ..add('TITLE=${tags.title}')
      ..add('ARTIST=${tags.artist}');
    final album = tags.album?.trim();
    if (album != null && album.isNotEmpty) comments.add('ALBUM=$album');
    if (tags.lyrics != null) comments.add('LYRICS=${tags.lyrics}');

    final blocks = <(int, Uint8List)>[
      (0, streamInfo),
      ...kept,
      (4, _commentBlock(vendor, comments)),
      if (tags.cover != null) (6, _pictureBlock(tags.cover!)),
      (1, Uint8List(1024)),
    ];
    final out = BytesBuilder(copy: false)..add(const [0x66, 0x4C, 0x61, 0x43]);
    for (var i = 0; i < blocks.length; i++) {
      final (type, body) = blocks[i];
      if (body.length >= 1 << 24) return null;
      final isLast = i == blocks.length - 1;
      out
        ..addByte((isLast ? 0x80 : 0) | type)
        ..addByte((body.length >> 16) & 0xFF)
        ..addByte((body.length >> 8) & 0xFF)
        ..addByte(body.length & 0xFF)
        ..add(body);
    }
    out.add(Uint8List.sublistView(data, audioStart));
    return out.takeBytes();
  }

  static (String, List<String>)? _readComments(Uint8List block) {
    try {
      final view = ByteData.sublistView(block);
      var pos = 0;
      final vendorLength = view.getUint32(pos, Endian.little);
      pos += 4;
      final vendor = utf8.decode(
        block.sublist(pos, pos + vendorLength),
        allowMalformed: true,
      );
      pos += vendorLength;
      final count = view.getUint32(pos, Endian.little);
      pos += 4;
      final list = <String>[];
      for (var i = 0; i < count; i++) {
        final length = view.getUint32(pos, Endian.little);
        pos += 4;
        list.add(
          utf8.decode(block.sublist(pos, pos + length), allowMalformed: true),
        );
        pos += length;
      }
      return (vendor, list);
    } on Object {
      return null;
    }
  }

  static Uint8List _commentBlock(String vendor, List<String> comments) {
    final out = BytesBuilder();
    void u32le(int v) => out.add([
      v & 0xFF,
      (v >> 8) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 24) & 0xFF,
    ]);
    final vendorBytes = utf8.encode(vendor);
    u32le(vendorBytes.length);
    out.add(vendorBytes);
    u32le(comments.length);
    for (final entry in comments) {
      final bytes = utf8.encode(entry);
      u32le(bytes.length);
      out.add(bytes);
    }
    return out.takeBytes();
  }

  static Uint8List _pictureBlock(_Cover cover) {
    final out = BytesBuilder();
    void u32(int v) => out.add([
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);
    final mime = ascii.encode(cover.png ? 'image/png' : 'image/jpeg');
    u32(3); // portada de enfrente
    u32(mime.length);
    out.add(mime);
    u32(0); // sin descripción
    u32(0); // ancho, alto, profundidad y colores: 0 = desconocido
    u32(0);
    u32(0);
    u32(0);
    u32(cover.bytes.length);
    out.add(cover.bytes);
    return out.takeBytes();
  }
}

// ---------------------------------------------------------------------------
// M4A: moov › udta › meta › ilst (como iTunes). Si moov va antes del audio,
// se corren los punteros (stco / co64 / tfhd) lo que creció.
// ---------------------------------------------------------------------------

class _Box {
  _Box(this.type, this.start, this.size, this.header);
  final String type;
  final int start;
  final int size;
  final int header;
  int get end => start + size;
  int get bodyStart => start + header;
}

class _Mp4Tagger {
  static List<_Box>? _children(Uint8List data, int from, int to) {
    final view = ByteData.sublistView(data);
    final list = <_Box>[];
    var pos = from;
    while (pos + 8 <= to) {
      var size = view.getUint32(pos);
      final type = latin1.decode(data.sublist(pos + 4, pos + 8));
      var header = 8;
      if (size == 1) {
        if (pos + 16 > to) return null;
        size = view.getUint64(pos + 8);
        header = 16;
      } else if (size == 0) {
        size = to - pos;
      }
      if (size < header || pos + size > to) return null;
      list.add(_Box(type, pos, size, header));
      pos += size;
    }
    if (pos != to) return null;
    return list;
  }

  static Uint8List _box(String type, List<int> body) {
    final out = BytesBuilder(copy: false);
    final size = body.length + 8;
    out
      ..add([
        (size >> 24) & 0xFF,
        (size >> 16) & 0xFF,
        (size >> 8) & 0xFF,
        size & 0xFF,
      ])
      ..add(latin1.encode(type))
      ..add(body);
    return out.takeBytes();
  }

  static Uint8List _dataItem(String type, int kind, List<int> payload) {
    final data = _box('data', [
      0, 0, 0, kind & 0xFF, // tipo (1 = texto, 13 = JPEG, 14 = PNG)
      0, 0, 0, 0, // idioma
      ...payload,
    ]);
    return _box(type, data);
  }

  static Uint8List _meta(_Tags tags) {
    final items = BytesBuilder(copy: false)
      ..add(_dataItem('\u00A9nam', 1, utf8.encode(tags.title)))
      ..add(_dataItem('\u00A9ART', 1, utf8.encode(tags.artist)));
    final album = tags.album?.trim();
    if (album != null && album.isNotEmpty) {
      items.add(_dataItem('\u00A9alb', 1, utf8.encode(album)));
    }
    if (tags.lyrics != null) {
      items.add(_dataItem('\u00A9lyr', 1, utf8.encode(tags.lyrics!)));
    }
    if (tags.cover != null) {
      items.add(_dataItem('covr', tags.cover!.png ? 14 : 13, tags.cover!.bytes));
    }
    final hdlr = _box('hdlr', [
      0, 0, 0, 0, // versión y flags
      0, 0, 0, 0, // pre_defined
      ...latin1.encode('mdir'),
      ...latin1.encode('appl'),
      0, 0, 0, 0, 0, 0, 0, 0, // reservado
      0, // nombre vacío
    ]);
    final ilst = _box('ilst', items.takeBytes());
    return _box('meta', [0, 0, 0, 0, ...hdlr, ...ilst]);
  }

  static Uint8List? write(Uint8List data, _Tags tags) {
    final top = _children(data, 0, data.length);
    if (top == null) return null;
    final moovIndex = top.indexWhere((box) => box.type == 'moov');
    if (moovIndex < 0 || top.where((b) => b.type == 'moov').length != 1) {
      return null;
    }
    final moov = top[moovIndex];
    if (moov.header != 8) return null;
    if (top.any((box) => box.type == 'mfra')) return null;
    final mdats = top.where((box) => box.type == 'mdat' || box.type == 'moof');
    final mediaAfter = mdats.any((box) => box.start > moov.start);
    final mediaBefore = mdats.any((box) => box.start < moov.start);
    if (mediaAfter && mediaBefore) return null;

    // moov nuevo: los mismos hijos, con udta › meta cambiado.
    final moovKids = _children(data, moov.bodyStart, moov.end);
    if (moovKids == null) return null;
    final newMeta = _meta(tags);
    final moovBody = BytesBuilder(copy: false);
    var hasUdta = false;
    for (final kid in moovKids) {
      if (kid.type != 'udta') {
        moovBody.add(Uint8List.sublistView(data, kid.start, kid.end));
        continue;
      }
      hasUdta = true;
      if (kid.header != 8) return null;
      final udtaKids = _children(data, kid.bodyStart, kid.end);
      if (udtaKids == null) return null;
      final udtaBody = BytesBuilder(copy: false);
      for (final item in udtaKids) {
        if (item.type == 'meta') continue;
        udtaBody.add(Uint8List.sublistView(data, item.start, item.end));
      }
      udtaBody.add(newMeta);
      moovBody.add(_box('udta', udtaBody.takeBytes()));
    }
    if (!hasUdta) moovBody.add(_box('udta', newMeta));
    final newMoov = _box('moov', moovBody.takeBytes());
    final delta = newMoov.length - moov.size;

    final out = BytesBuilder(copy: false)
      ..add(Uint8List.sublistView(data, 0, moov.start))
      ..add(newMoov)
      ..add(Uint8List.sublistView(data, moov.end));
    final result = out.takeBytes();

    if (mediaAfter && delta != 0) {
      final view = ByteData.sublistView(result);
      // Punteros dentro del moov nuevo.
      if (!_shiftOffsets(result, view, moov.start, moov.start + newMoov.length, delta)) {
        return null;
      }
      // Fragmentos (moof) con posición absoluta.
      final newTop = _children(result, 0, result.length);
      if (newTop == null) return null;
      for (final box in newTop) {
        if (box.type != 'moof' || box.start < moov.start) continue;
        if (!_shiftOffsets(result, view, box.start, box.end, delta)) return null;
      }
    }
    // Revisión final: que el archivo siga bien armado.
    final check = _children(result, 0, result.length);
    if (check == null || !check.any((box) => box.type == 'moov')) return null;
    return result;
  }

  static const _containers = {
    'moov', 'trak', 'mdia', 'minf', 'stbl', 'moof', 'traf', 'edts', 'mvex',
  };

  /// Corre los punteros absolutos dentro de [from, to). false = algo raro.
  static bool _shiftOffsets(
    Uint8List data,
    ByteData view,
    int from,
    int to,
    int delta,
  ) {
    final boxes = _children(data, from, to);
    if (boxes == null) return false;
    for (final box in boxes) {
      if (_containers.contains(box.type) && box.type != 'moov' && box.type != 'moof') {
        if (!_shiftOffsets(data, view, box.bodyStart, box.end, delta)) return false;
      } else if (box.type == 'moov' || box.type == 'moof') {
        if (!_shiftOffsets(data, view, box.bodyStart, box.end, delta)) return false;
      } else if (box.type == 'stco') {
        final count = view.getUint32(box.bodyStart + 4);
        var pos = box.bodyStart + 8;
        if (pos + count * 4 > box.end) return false;
        for (var i = 0; i < count; i++, pos += 4) {
          view.setUint32(pos, view.getUint32(pos) + delta);
        }
      } else if (box.type == 'co64') {
        final count = view.getUint32(box.bodyStart + 4);
        var pos = box.bodyStart + 8;
        if (pos + count * 8 > box.end) return false;
        for (var i = 0; i < count; i++, pos += 8) {
          view.setUint64(pos, view.getUint64(pos) + delta);
        }
      } else if (box.type == 'tfhd') {
        final flags = view.getUint32(box.bodyStart) & 0xFFFFFF;
        if ((flags & 0x000001) != 0) {
          final pos = box.bodyStart + 8; // versión/flags + track_ID
          if (pos + 8 > box.end) return false;
          view.setUint64(pos, view.getUint64(pos) + delta);
        }
      }
    }
    return true;
  }
}
