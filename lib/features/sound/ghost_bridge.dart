// Puente sin cuenta (ntfy.sh) para pasar datos entre teléfonos: los QR de
// playlists y el Blend. Igual que las playlists compartidas, los mensajes
// se guardan unas horas en el puente.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../music/domain/entities/track_info.dart';

class GhostBridge {
  GhostBridge._();

  static const _server = 'https://ntfy.sh';
  static const _prefix = 'GMB1:';

  /// Código corto y fácil de dictar (sin 0/O ni 1/I).
  static String newCode([int length = 8]) {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = math.Random.secure();
    return List.generate(
      length,
      (_) => chars[random.nextInt(chars.length)],
    ).join();
  }

  static String normalizeCode(String raw) =>
      raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static Uri _topic(String topic) => Uri.parse('$_server/$topic');

  static Future<void> publish(String topic, Map<String, Object?> data) async {
    final body =
        '$_prefix${base64Encode(gzip.encode(utf8.encode(jsonEncode(data))))}';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(_topic(topic));
      request.headers.contentType = ContentType(
        'text',
        'plain',
        charset: 'utf-8',
      );
      // Si pasa de 4 KB el puente lo guarda como archivo adjunto.
      if (body.length > 3900) request.headers.set('Filename', 'ghost.txt');
      request.write(body);
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      await response.drain<void>();
      if (response.statusCode >= 400) {
        throw HttpException('ntfy ${response.statusCode}');
      }
    } finally {
      client.close(force: true);
    }
  }

  /// Todos los mensajes guardados del tema, del más viejo al más nuevo.
  static Future<List<Map<String, dynamic>>> fetchAll(String topic) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final result = <Map<String, dynamic>>[];
    try {
      final request = await client.getUrl(
        Uri.parse('$_server/$topic/json?poll=1&since=all'),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final text = await response.transform(utf8.decoder).join();
      for (final line in const LineSplitter().convert(text)) {
        if (line.trim().isEmpty) continue;
        Map<String, dynamic> event;
        try {
          event = jsonDecode(line) as Map<String, dynamic>;
        } on Object {
          continue;
        }
        if (event['event'] != 'message') continue;
        var payload = event['message'] as String? ?? '';
        final attachment = event['attachment'];
        if (!payload.startsWith(_prefix) && attachment is Map) {
          final url = attachment['url'] as String?;
          if (url != null) {
            try {
              final fileRequest = await client.getUrl(Uri.parse(url));
              final fileResponse = await fileRequest.close().timeout(
                const Duration(seconds: 15),
              );
              payload = await fileResponse.transform(utf8.decoder).join();
            } on Object {
              continue;
            }
          }
        }
        if (!payload.startsWith(_prefix)) continue;
        try {
          final bytes = gzip.decode(
            base64Decode(payload.substring(_prefix.length).trim()),
          );
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is Map<String, dynamic>) result.add(decoded);
        } on Object {
          // mensaje roto
        }
      }
    } on Object catch (error) {
      debugPrint('[GhostBridge] $topic: $error');
    } finally {
      client.close(force: true);
    }
    return result;
  }
}

/// Canción en formato corto para mandar por el puente o en un QR.
Map<String, Object?> ghostTrackToMap(TrackInfo track) => <String, Object?>{
  'i': track.id,
  't': track.title,
  'a': track.artist,
  if (track.url.isNotEmpty &&
      !track.url.contains('watch?v=${track.id}'))
    'u': track.url,
  if (track.thumbnailUrl != null) 'th': track.thumbnailUrl,
  if (track.duration != null) 's': track.duration!.inSeconds,
};

TrackInfo? ghostTrackFromMap(Object? raw) {
  if (raw is! Map) return null;
  final id = (raw['i'] as String?)?.trim() ?? '';
  final url = (raw['u'] as String?)?.trim();
  if (id.isEmpty && (url == null || url.isEmpty)) return null;
  final artist = (raw['a'] as String?) ?? '';
  final seconds = (raw['s'] as num?)?.toInt();
  return TrackInfo(
    id: id.isEmpty ? url! : id,
    title: (raw['t'] as String?) ?? '',
    artist: artist,
    url: url == null || url.isEmpty
        ? 'https://music.youtube.com/watch?v=$id'
        : url,
    thumbnailUrl:
        (raw['th'] as String?) ??
        (id.isEmpty ? null : 'https://i.ytimg.com/vi/$id/hqdefault.jpg'),
    duration: seconds == null ? null : Duration(seconds: seconds),
    artists: artist.isEmpty ? const <String>[] : artist.split(', '),
    metadataSource: TrackMetadataSource.youtubeMusic,
  );
}
