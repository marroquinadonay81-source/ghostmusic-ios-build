import 'dart:convert';
import 'dart:io';

import '../../services/player/player_service.dart';
import '../music/domain/entities/track_info.dart';

/// Marcas para reconocer la radio en vivo y los episodios de podcast dentro
/// del reproductor (no son canciones de YouTube).
const String kGhostRadioPrefix = 'ghostradio:';
const String kGhostPodcastPrefix = 'ghostpod:';
const String kGhostDirectExtractor = 'ghost-direct';
const String kGhostRadioAlbum = 'Radio en vivo';

bool _hasPrefix(String? value, String prefix) =>
    value != null && value.trim().startsWith(prefix);

/// ¿Lo que suena es una emisora de radio en vivo?
bool ghostIsLiveRadio(PlayerSnapshot? snapshot) {
  if (snapshot == null) return false;
  return _hasPrefix(snapshot.trackId, kGhostRadioPrefix) ||
      _hasPrefix(snapshot.sourceUrl, kGhostRadioPrefix);
}

/// ¿Lo que suena es un episodio de podcast?
bool ghostIsPodcastEpisode(PlayerSnapshot? snapshot) {
  if (snapshot == null) return false;
  return _hasPrefix(snapshot.trackId, kGhostPodcastPrefix) ||
      _hasPrefix(snapshot.sourceUrl, kGhostPodcastPrefix);
}

/// Radio o podcast: no se buscan videos, letras ni carátulas de YouTube.
bool ghostIsDirectAudio(PlayerSnapshot? snapshot) =>
    ghostIsLiveRadio(snapshot) || ghostIsPodcastEpisode(snapshot);

/// Para las estadísticas y "Tu Resumen": la radio y los podcasts no cuentan
/// como canciones.
bool ghostIsDirectAudioKey(String? key) =>
    key != null &&
    (key.contains(kGhostRadioPrefix) || key.contains(kGhostPodcastPrefix));

/// Una pista que el reproductor toca tal cual, sin buscarla en YouTube.
bool ghostIsDirectTrack(TrackInfo track) =>
    track.extractor == kGhostDirectExtractor &&
    (track.streamUrl?.trim().isNotEmpty ?? false);

/// Lectura simple de JSON por internet (sin paquetes extra).
Future<Object?> ghostGetJson(
  Uri uri, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final text = await ghostGetText(uri, timeout: timeout);
  return jsonDecode(text);
}

Future<String> ghostGetText(
  Uri uri, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.userAgentHeader, 'GhostMusic/1.6');
    request.headers.set(HttpHeaders.acceptHeader, '*/*');
    final response = await request.close().timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    final bytes = await response
        .fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk))
        .timeout(timeout * 2);
    return utf8.decode(bytes, allowMalformed: true);
  } finally {
    client.close(force: true);
  }
}
