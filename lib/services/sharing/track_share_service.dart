import 'dart:ui';

import 'package:share_plus/share_plus.dart';

import '../../features/music/domain/entities/track_info.dart';
import 'ghost_track_link.dart';

abstract interface class TrackShareService {
  bool canShare(TrackInfo track);

  Future<void> shareTrack(
    TrackInfo track, {
    required String message,
    required String title,
    String? subject,
    Rect? sharePositionOrigin,
  });
}

abstract interface class TrackShareGateway {
  Future<void> share({
    required String text,
    required String title,
    String? subject,
    Rect? sharePositionOrigin,
  });
}

class SharePlusTrackShareGateway implements TrackShareGateway {
  const SharePlusTrackShareGateway();

  @override
  Future<void> share({
    required String text,
    required String title,
    String? subject,
    Rect? sharePositionOrigin,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        title: title,
        subject: subject,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }
}

class SharePlusTrackShareService implements TrackShareService {
  const SharePlusTrackShareService({
    this.codec = const GhostTrackLinkCodec(),
    this.gateway = const SharePlusTrackShareGateway(),
  });

  final GhostTrackLinkCodec codec;
  final TrackShareGateway gateway;

  @override
  // Toda canción con nombre se puede compartir (si no tiene enlace de
  // YouTube se manda una búsqueda con el título y el artista).
  bool canShare(TrackInfo track) =>
      codec.tryFromTrack(track) != null || track.title.trim().isNotEmpty;

  @override
  Future<void> shareTrack(
    TrackInfo track, {
    required String message,
    required String title,
    String? subject,
    Rect? sharePositionOrigin,
  }) {
    final shareUri = codec.shareUriOrSearch(track);
    final normalizedMessage = message.trim();
    final text = <String>[
      if (normalizedMessage.isNotEmpty) normalizedMessage,
      shareUri.toString(),
    ].join('\n\n');
    return gateway.share(
      text: text,
      title: title,
      subject: subject,
      sharePositionOrigin: sharePositionOrigin,
    );
  }
}
