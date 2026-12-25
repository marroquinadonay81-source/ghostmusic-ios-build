import '../../../../sound/ghost_same_song.dart';
import '../../../domain/entities/catalog_playlist.dart';
import '../../../domain/entities/catalog_track.dart';
import '../../../domain/entities/local_track.dart';
import '../../../domain/entities/track_info.dart';
import 'catalog_playback_item.dart';

/// Entradas de Me gusta que son la misma canción que otra de más arriba (por
/// ejemplo, le diste Me gusta por internet y también al archivo). Se muestran
/// una sola vez. En las demás playlists se respeta lo que pusiste.
Set<String> ghostRepeatedFavorites(CatalogPlaylist playlist) {
  if (!playlist.playlist.isFavorites) return const <String>{};
  final entries = playlist.entries.where((entry) => !entry.isDeleted).toList()
    ..sort((left, right) {
      final byPosition = left.position.compareTo(right.position);
      return byPosition != 0 ? byPosition : left.id.compareTo(right.id);
    });
  final songs = GhostSongGroups<String>();
  return <String>{
    for (final entry in entries)
      if (!songs.add(
        entry.id,
        title: entry.track.title,
        artists: entry.track.artists,
        duration: entry.track.duration,
      ))
        entry.id,
  };
}

/// Con [files] cada canción usa el mejor archivo que tengás en el equipo,
/// aunque la hayas guardado desde internet.
List<CatalogPlaybackItem> catalogPlaylistPlaybackItems(
  CatalogPlaylist playlist,
  Iterable<LocalTrack> libraryTracks, {
  GhostLocalSongIndex? files,
}) {
  final localsById = <String, LocalTrack>{};
  final localsByVideoId = <String, LocalTrack>{};
  for (final track in libraryTracks) {
    localsById[track.id] = track;
    final videoId = track.sourceId?.trim();
    if (videoId != null && videoId.isNotEmpty) {
      localsByVideoId.putIfAbsent(videoId, () => track);
    }
  }

  final entries = playlist.entries.where((entry) => !entry.isDeleted).toList()
    ..sort((left, right) {
      final byPosition = left.position.compareTo(right.position);
      return byPosition != 0 ? byPosition : left.id.compareTo(right.id);
    });
  final repeated = files == null
      ? const <String>{}
      : ghostRepeatedFavorites(playlist);
  final result = <CatalogPlaybackItem>[];
  for (final entry in entries) {
    if (repeated.contains(entry.id)) continue;
    final catalog = entry.track;
    final rawVideoId = entry.videoId?.trim();
    final videoId = rawVideoId == null || rawVideoId.isEmpty
        ? catalog.youtubeVideoId
        : rawVideoId;
    final localId = entry.localTrackId?.trim();
    final registered = localId != null && localId.isNotEmpty
        ? localsById[localId]
        : videoId == null
        ? null
        : localsByVideoId[videoId];
    // En el iPhone la dirección guardada cambia con cada actualización.
    final saved = registered == null || files == null
        ? registered
        : files.current(registered);
    final local =
        files?.betterThan(
          saved,
          catalog.title,
          catalog.artists,
          catalog.duration,
        ) ??
        saved ??
        (videoId == null ? registered : null);
    final remote = videoId == null
        ? null
        : trackInfoFromCatalogTrack(catalog, videoId: videoId);
    if (local == null && remote == null) {
      continue;
    }
    result.add(
      CatalogPlaybackItem(
        entryId: entry.id,
        localTrack: local,
        remoteTrack: remote,
      ),
    );
  }
  return List<CatalogPlaybackItem>.unmodifiable(result);
}

TrackInfo trackInfoFromCatalogTrack(CatalogTrack track, {String? videoId}) {
  videoId ??= track.youtubeVideoId;
  if (videoId == null || videoId.isEmpty) {
    throw ArgumentError.value(
      track.key,
      'track',
      'A remote playback item requires a YouTube video id.',
    );
  }
  final sourceUrl = track.sourceUrl?.trim();
  final artists = track.artists
      .map((artist) => artist.trim())
      .where((artist) => artist.isNotEmpty)
      .toList(growable: false);
  return TrackInfo(
    id: videoId,
    title: track.title,
    artist: artists.isEmpty ? '' : artists.join(', '),
    artists: artists,
    artistBrowseIds: track.artistBrowseIds,
    album: track.album,
    duration: track.duration,
    thumbnailUrl: track.thumbnailUrl,
    catalogThumbnailUrl: track.thumbnailUrl,
    url: sourceUrl == null || sourceUrl.isEmpty
        ? 'https://www.youtube.com/watch?v=$videoId'
        : sourceUrl,
    metadataSource: TrackMetadataSource.youtubeMusic,
  );
}
