// Biblioteca ordenada de GhostMusic: Canciones (A-Z con barra de letras),
// Álbumes (en el orden real de pistas), Artistas, Géneros y Recientes. Junta la música del teléfono / PC con tus
// descargas, como en Mochy pero con diseño propio.
// También: botón para agregar canciones desde Archivos en el iPhone.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/utils/duration_formatter.dart';
import '../../../../services/local_media/local_media_providers.dart';
import '../../../../services/player/player_service.dart';
import '../../../sound/ghost_device_library.dart';
import '../../../sound/ghost_local_index.dart';
import '../../../sound/ghost_online_artwork.dart';
import '../../../sound/ghost_same_song.dart';
import '../../../sound/ghost_sound_widgets.dart';
import '../../domain/entities/device_audio_track.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/track_info.dart';
import '../providers/music_providers.dart';
import 'ghost_local_folders.dart';
import 'playlist_actions.dart';
import 'source_image.dart';

// ---------------------------------------------------------------- datos ----

class GhostLibAlbum {
  GhostLibAlbum(this.title, this.artist, this.tracks);

  final String title;
  final String artist;
  final List<LocalTrack> tracks;

  /// Año del álbum y número de pista de cada canción (si el archivo lo trae).
  int? year;
  final Map<String, int> trackNumbers = <String, int>{};

  String? get art => tracks.map(ghostLibArt).whereType<String>().firstOrNull;

  Duration get duration => tracks.fold(
    Duration.zero,
    (sum, t) => sum + (t.duration ?? Duration.zero),
  );
}

class GhostLibArtist {
  GhostLibArtist(this.name, this.tracks, this.albums);

  final String name;
  final List<LocalTrack> tracks;
  final List<GhostLibAlbum> albums;

  String? get art => tracks.map(ghostLibArt).whereType<String>().firstOrNull;
}

class GhostLibGenre {
  GhostLibGenre(this.name, this.tracks);

  final String name;
  final List<LocalTrack> tracks;

  String? get art => tracks.map(ghostLibArt).whereType<String>().firstOrNull;
}

/// Una canción guardada (Me gusta o una playlist) que no está descargada:
/// suena por internet, así que no tiene archivo.
bool ghostIsStreamedTrack(LocalTrack track) => track.filePath.isEmpty;

TrackInfo _streamedInfo(LocalTrack track) => TrackInfo(
  id: track.sourceId ?? track.id,
  title: track.title,
  artist: track.artist,
  artists: track.artists,
  artistBrowseIds: track.artistBrowseIds,
  album: track.album,
  duration: track.duration,
  thumbnailUrl: track.thumbnailUrl,
  catalogThumbnailUrl: track.catalogThumbnailUrl,
  url:
      track.sourceUrl ??
      'https://www.youtube.com/watch?v=${track.sourceId ?? track.id}',
  metadataSource: track.metadataSource,
);

/// Lo que guardaste en Me gusta y en tus playlists, esté descargado o no.
final ghostSavedCatalogProvider = FutureProvider<List<LocalTrack>>((ref) async {
  final playlists = await ref.watch(playlistsControllerProvider.future);
  final catalogs = await Future.wait([
    for (final playlist in playlists)
      if (playlist.deletedAt == null)
        ref.watch(catalogPlaylistProvider(playlist.id).future),
  ]);
  final byVideo = <String, LocalTrack>{};
  for (final catalog in catalogs) {
    if (catalog == null) continue;
    for (final entry in catalog.entries) {
      if (entry.isDeleted) continue;
      final videoId = entry.videoId?.trim() ?? '';
      if (videoId.isEmpty) continue;
      final known = byVideo[videoId];
      // Si está en varias listas, cuenta la primera vez que la guardaste.
      if (known != null && !entry.createdAt.isBefore(known.addedAt)) continue;
      final info = trackInfoFromCatalogTrack(entry.track, videoId: videoId);
      byVideo[videoId] = LocalTrack(
        id: videoId,
        title: info.title,
        artist: info.artist,
        artists: info.artists,
        artistBrowseIds: info.artistBrowseIds,
        album: info.album,
        duration: info.duration,
        thumbnailUrl: info.thumbnailUrl,
        catalogThumbnailUrl: info.catalogThumbnailUrl,
        sourceUrl: info.url,
        sourceId: videoId,
        metadataSource: info.metadataSource,
        filePath: '',
        addedAt: entry.createdAt,
      );
    }
  }
  return byVideo.values.toList(growable: false);
});

/// Toda la biblioteca ya ordenada.
class GhostLibrary {
  GhostLibrary(this.songs, this.recent, this.albums, this.artists, this.genres);

  final List<LocalTrack> songs;
  final List<LocalTrack> recent;
  final List<GhostLibAlbum> albums;
  final List<GhostLibArtist> artists;
  final List<GhostLibGenre> genres;

  static GhostLibrary build(
    List<DeviceAudioTrack> device,
    List<LocalTrack> downloads,
    String unknownArtist, {
    List<LocalTrack> saved = const <LocalTrack>[],
  }) {
    final now = DateTime.now();
    // De lo guardado, solo lo que no está ya descargado.
    final downloadedIds = <String>{
      for (final t in downloads) ...[t.id, t.sourceId?.trim() ?? ''],
    };
    final streamed = saved
        .where((t) => !downloadedIds.contains(t.id))
        .toList(growable: false);
    // Etiquetas del archivo (género, pista, disco, año) por canción.
    final meta = <String, DeviceAudioTrack>{for (final d in device) d.id: d};
    final seen = <String>{};
    // La misma canción en Me gusta, en tus descargas y en tu carpeta sale una
    // sola vez, con el archivo de mejor calidad.
    final songs = ghostWithoutRepeats([
      ...downloads.where((t) => !t.isExternal),
      for (final d in device)
        d.toTransientLocalTrack(unknownArtist: unknownArtist, addedAt: now),
      ...streamed,
    ].where((t) => seen.add(t.id)))
      ..sort((a, b) => _sortKey(a.title).compareTo(_sortKey(b.title)));

    final added = [...downloads.where((t) => !t.isExternal), ...streamed]
      ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    final files = GhostLocalSongIndex(songs);
    final recent = [
      for (final t in ghostWithoutRepeats(added))
        files.betterThan(t, t.title, ghostTrackArtists(t), t.duration) ?? t,
    ];

    final albumMap = <String, GhostLibAlbum>{};
    for (final t in songs) {
      final album = t.album?.trim() ?? '';
      if (album.isEmpty) continue;
      final tag = meta[t.id];
      final albumArtist = tag?.albumArtist?.trim() ?? '';
      final artist = albumArtist.isNotEmpty
          ? albumArtist
          : ghostLibArtist(t, unknownArtist);
      final key = '${_sortKey(album)}|${_sortKey(artist)}';
      final entry = albumMap.putIfAbsent(
        key,
        () => GhostLibAlbum(album, artist, []),
      );
      entry.tracks.add(t);
      entry.year ??= tag?.year;
      final number = tag?.trackNumber;
      if (number != null) entry.trackNumbers[t.id] = number;
    }
    final albums = albumMap.values.toList()
      ..sort((a, b) => _sortKey(a.title).compareTo(_sortKey(b.title)));
    // Dentro del álbum: disco, luego número de pista, luego título.
    for (final album in albums) {
      album.tracks.sort((a, b) {
        final discA = meta[a.id]?.discNumber ?? 1;
        final discB = meta[b.id]?.discNumber ?? 1;
        if (discA != discB) return discA.compareTo(discB);
        final trackA = album.trackNumbers[a.id] ?? 9999;
        final trackB = album.trackNumbers[b.id] ?? 9999;
        if (trackA != trackB) return trackA.compareTo(trackB);
        return _sortKey(a.title).compareTo(_sortKey(b.title));
      });
    }

    final genreTracks = <String, List<LocalTrack>>{};
    final genreNames = <String, String>{};
    for (final t in songs) {
      final raw = meta[t.id]?.genre;
      if (raw == null) continue;
      for (final name in _splitGenres(raw)) {
        final key = _sortKey(name);
        genreNames.putIfAbsent(key, () => name);
        final list = genreTracks.putIfAbsent(key, () => []);
        if (!list.contains(t)) list.add(t);
      }
    }
    final genres = [
      for (final entry in genreTracks.entries)
        GhostLibGenre(genreNames[entry.key]!, entry.value),
    ]..sort((a, b) => b.tracks.length.compareTo(a.tracks.length));

    final artistTracks = <String, List<LocalTrack>>{};
    final artistNames = <String, String>{};
    for (final t in songs) {
      final name = ghostLibArtist(t, unknownArtist);
      final key = _sortKey(name);
      artistNames.putIfAbsent(key, () => name);
      artistTracks.putIfAbsent(key, () => []).add(t);
    }
    final artists = [
      for (final entry in artistTracks.entries)
        GhostLibArtist(
          artistNames[entry.key]!,
          entry.value,
          albums
              .where((a) => _sortKey(a.artist) == entry.key)
              .toList(growable: false),
        ),
    ]..sort((a, b) => _sortKey(a.name).compareTo(_sortKey(b.name)));

    return GhostLibrary(songs, recent, albums, artists, genres);
  }
}

/// La biblioteca completa: descargas, tus archivos, Me gusta y playlists. Se
/// arma una vez y solo cambia cuando cambia tu música.
final ghostLibraryProvider = Provider.autoDispose<GhostLibrary>((ref) {
  return GhostLibrary.build(
    [
      ...ref.watch(ghostDeviceTracksProvider),
      ...?ref.watch(ghostLooseDownloadsProvider).value,
    ],
    ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[],
    ref.watch(appStringsProvider.select((s) => s.unknownArtist)),
    saved: ref.watch(ghostSavedCatalogProvider).value ?? const <LocalTrack>[],
  );
});

String? ghostLibArt(LocalTrack t) {
  for (final s in [t.thumbnailPath, t.catalogThumbnailUrl, t.thumbnailUrl]) {
    final v = s?.trim();
    if (v != null && v.isNotEmpty) return v;
  }
  return null;
}

final _artistSplit = RegExp(
  r'\s*(?:,|&|;|\sfeat\.?\s|\sft\.?\s|\sx\s|\scon\s)\s*',
  caseSensitive: false,
);

/// "Rock; Pop/Latino (17)" → ["Rock", "Pop", "Latino"].
List<String> _splitGenres(String raw) {
  final out = <String>[];
  for (var part in raw.split(RegExp(r'\s*[;,/|]\s*'))) {
    part = part.replaceAll(RegExp(r'\(\d+\)'), '').trim();
    if (part.isEmpty || RegExp(r'^\d+$').hasMatch(part)) continue;
    final nice = part[0].toUpperCase() + part.substring(1);
    if (!out.any((g) => _sortKey(g) == _sortKey(nice))) out.add(nice);
  }
  return out;
}

String ghostLibArtist(LocalTrack t, String unknown) {
  if (t.artists.isNotEmpty && t.artists.first.trim().isNotEmpty) {
    return t.artists.first.trim();
  }
  final raw = t.artist.trim();
  if (raw.isEmpty) return unknown;
  final first = raw.split(_artistSplit).first.trim();
  return first.isEmpty ? raw : first;
}

const _accents = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
  'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
  'ñ': 'n', 'ç': 'c',
};

String _sortKey(String value) {
  final lower = value.trim().toLowerCase();
  final buffer = StringBuffer();
  for (final rune in lower.runes) {
    final ch = String.fromCharCode(rune);
    buffer.write(_accents[ch] ?? ch);
  }
  return buffer.toString();
}

String _letterOf(String title) {
  final key = _sortKey(title);
  if (key.isEmpty) return '#';
  final c = key[0].toUpperCase();
  return RegExp(r'[A-Z]').hasMatch(c) ? c : '#';
}

String _countText(int n) => n == 1 ? '1 canción' : '$n canciones';

// --------------------------------------------------------- reproducción ----

Future<void> _play(
  BuildContext context,
  WidgetRef ref,
  List<LocalTrack> queue,
  LocalTrack selected,
  String sourceId, {
  bool? shuffle,
}) async {
  if (queue.isEmpty) return;
  final player = ref.read(playerControllerProvider.notifier);
  if (shuffle != null) player.setShuffleEnabled(shuffle);
  try {
    if (queue.any(ghostIsStreamedTrack)) {
      // Mezcla de descargadas y de internet: cada una suena de donde esté.
      RecommendationPlaybackItem item(LocalTrack t) =>
          RecommendationPlaybackItem(
            track: _streamedInfo(t),
            localTrack: ghostIsStreamedTrack(t) ? null : t,
          );
      await player.playRecommendation(
        item(selected),
        queue: queue.map(item).toList(growable: false),
        queueSourceId: sourceId,
      );
      return;
    }
    await player.playLocal(
      selected,
      queue: queue,
      // Igual que en Música local: no le pasamos miles de rutas al nativo.
      useNativeQueue: false,
      queueSourceId: sourceId,
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('No se pudo reproducir esa canción')),
        );
    }
  }
}

Future<void> _playAll(
  BuildContext context,
  WidgetRef ref,
  List<LocalTrack> queue,
  String sourceId, {
  required bool shuffle,
}) {
  if (queue.isEmpty) return Future<void>.value();
  final first = shuffle ? queue[Random().nextInt(queue.length)] : queue.first;
  return _play(context, ref, queue, first, sourceId, shuffle: shuffle);
}

// ----------------------------------------------------------- iPhone ----

/// Carpeta de GhostMusic que se ve en Archivos → En mi iPhone → GhostMusic.
Future<Directory> ghostIosMusicFolder() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(docs.path, ghostIosMusicFolderName));
  await dir.create(recursive: true);
  return dir;
}

/// Copia canciones elegidas en Archivos a la carpeta de GhostMusic.
/// Devuelve cuántas se agregaron.
Future<int> ghostImportAudioFiles() async {
  final files = await FilePicker.pickFiles(type: FileType.audio);
  if (files.isEmpty) return 0;
  final target = await ghostIosMusicFolder();
  var added = 0;
  for (final file in files) {
    final source = file.path;
    if (source == null || source.isEmpty) continue;
    var name = p.basename(source);
    var destination = p.join(target.path, name);
    var n = 2;
    while (File(destination).existsSync()) {
      name = '${p.basenameWithoutExtension(source)} ($n)${p.extension(source)}';
      destination = p.join(target.path, name);
      n++;
    }
    try {
      await File(source).copy(destination);
      added++;
    } catch (_) {}
  }
  return added;
}

// ------------------------------------------------------------- tarjetas ----

/// Las 4 tarjetas grandes: Canciones, Álbumes, Artistas y Recientes.
class GhostLibraryHub extends ConsumerWidget {
  const GhostLibraryHub({
    required this.deviceTracks,
    this.onImported,
    super.key,
  });

  final List<DeviceAudioTrack> deviceTracks;
  final VoidCallback? onImported;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final downloads = ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[];
    final lib = GhostLibrary.build(deviceTracks, downloads, strings.unknownArtist);

    void open(Widget page) => Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );

    final cards = <Widget>[
      _HubCard(
        title: 'Canciones',
        subtitle: _countText(lib.songs.length),
        icon: Icons.music_note_rounded,
        colors: const (Color(0xFF8E2DE2), Color(0xFF4A00E0)),
        arts: lib.songs.map(ghostLibArt).whereType<String>().take(3).toList(),
        onTap: lib.songs.isEmpty ? null : () => open(GhostLibSongsPage(library: lib)),
      ),
      _HubCard(
        title: 'Álbumes',
        subtitle: lib.albums.length == 1 ? '1 álbum' : '${lib.albums.length} álbumes',
        icon: Icons.album_rounded,
        colors: const (Color(0xFFFF512F), Color(0xFFDD2476)),
        arts: lib.albums.map((a) => a.art).whereType<String>().take(3).toList(),
        onTap: lib.albums.isEmpty ? null : () => open(GhostLibAlbumsPage(library: lib)),
      ),
      _HubCard(
        title: 'Artistas',
        subtitle: lib.artists.length == 1 ? '1 artista' : '${lib.artists.length} artistas',
        icon: Icons.person_rounded,
        colors: const (Color(0xFF11998E), Color(0xFF38EF7D)),
        arts: lib.artists.map((a) => a.art).whereType<String>().take(3).toList(),
        onTap: lib.artists.isEmpty ? null : () => open(GhostLibArtistsPage(library: lib)),
      ),
      _HubCard(
        title: 'Géneros',
        subtitle: lib.genres.isEmpty
            ? 'Según tus archivos'
            : lib.genres.length == 1
            ? '1 género'
            : '${lib.genres.length} géneros',
        icon: Icons.local_offer_rounded,
        colors: const (Color(0xFFF7971E), Color(0xFFFFD200)),
        arts: lib.genres.map((g) => g.art).whereType<String>().take(3).toList(),
        onTap: lib.genres.isEmpty ? null : () => open(GhostLibGenresPage(library: lib)),
      ),
      _HubCard(
        title: 'Recientes',
        subtitle: lib.recent.isEmpty ? 'Tus descargas nuevas' : _countText(lib.recent.length),
        icon: Icons.schedule_rounded,
        colors: const (Color(0xFF00C9FF), Color(0xFF0072FF)),
        arts: lib.recent.map(ghostLibArt).whereType<String>().take(3).toList(),
        onTap: lib.recent.isEmpty
            ? null
            : () => open(
                GhostLibTrackListPage(
                  title: 'Agregadas recientemente',
                  tracks: lib.recent.take(200).toList(),
                  sourceId: 'ghost-lib:recent',
                ),
              ),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // GhostMusic: buscar en toda tu biblioteca (canciones, álbumes y
          // artistas), con los resultados en lista.
          if (lib.songs.isNotEmpty) ...[
            _LibSearchButton(onTap: () => open(GhostLibSearchPage(library: lib))),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Expanded(child: cards[0]),
              const SizedBox(width: 10),
              Expanded(child: cards[1]),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: cards[2]),
              const SizedBox(width: 10),
              Expanded(child: cards[3]),
            ],
          ),
          const SizedBox(height: 10),
          cards[4],
          if (Platform.isIOS) ...[
            const SizedBox(height: 12),
            _IosAddCard(onImported: onImported),
          ],
        ],
      ),
    );
  }
}

class _HubCard extends StatelessWidget {
  const _HubCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.colors,
    required this.arts,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final (Color, Color) colors;
  final List<String> arts;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Opacity(
      opacity: onTap == null ? 0.6 : 1,
      child: Material(
        color: dark ? const Color(0xFF17171D) : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 136,
            child: Stack(
              children: [
                // Un brillo suave del color de la tarjeta.
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          colors.$1.withValues(alpha: dark ? 0.30 : 0.18),
                          colors.$2.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
                // Portaditas en abanico arriba a la derecha.
                for (var i = 0; i < arts.length; i++)
                  Positioned(
                    right: 12.0 + (arts.length - 1 - i) * 20,
                    top: 14.0 + (arts.length - 1 - i) * 3,
                    child: Transform.rotate(
                      angle: (i - (arts.length - 1) / 2) * 0.16,
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: const [
                            BoxShadow(color: Colors.black45, blurRadius: 10),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: SourceImage(
                          source: arts[i],
                          cacheWidth: 156,
                          fallback: const ColoredBox(color: Colors.black26),
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [colors.$1, colors.$2],
                          ),
                        ),
                        child: Icon(icon, color: Colors.white, size: 20),
                      ),
                      const Spacer(),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.3,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface.withValues(alpha: 0.6),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tarjeta ancha (Me gusta, Agregadas recientemente).
class _WideCard extends StatelessWidget {
  const _WideCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.colors,
    required this.onTap,
    this.art,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final (Color, Color) colors;
  final VoidCallback? onTap;
  final String? art;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Opacity(
      opacity: onTap == null ? 0.6 : 1,
      child: Material(
        color: dark ? const Color(0xFF17171D) : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [colors.$1, colors.$2],
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: art == null
                      ? Icon(icon, color: Colors.white, size: 28)
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            SourceImage(
                              source: art,
                              cacheWidth: 174,
                              fallback: Icon(icon, color: Colors.white, size: 28),
                            ),
                            ColoredBox(color: colors.$1.withValues(alpha: 0.35)),
                            Icon(icon, color: Colors.white, size: 26),
                          ],
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface.withValues(alpha: 0.6),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: scheme.onSurface.withValues(alpha: 0.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Biblioteca con el diseño nuevo: Canciones, Playlists, Álbumes y Artistas
/// en tarjetas, Me gusta, Agregadas recientemente y tus géneros.
class GhostLibraryShowcase extends ConsumerWidget {
  const GhostLibraryShowcase({
    required this.playlistCount,
    required this.playlistArts,
    required this.likedCount,
    required this.onOpenPlaylists,
    required this.onOpenLiked,
    super.key,
  });

  final int playlistCount;
  final List<String> playlistArts;
  final int likedCount;
  final VoidCallback onOpenPlaylists;
  final VoidCallback onOpenLiked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final downloads =
        ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[];
    final downloadDirectory = ref.watch(
      settingsControllerProvider.select((s) => s.value?.downloadDirectory),
    );
    final device = downloadDirectory == null
        ? const <DeviceAudioTrack>[]
        : (ref
                  .watch(
                    deviceAudioCatalogResultProvider(
                      DeviceAudioQuery(ghostRoot: downloadDirectory),
                    ),
                  )
                  .value
                  ?.tracks ??
              const <DeviceAudioTrack>[]);
    // Solo las carpetas que el usuario eligió en Local.
    final lib = GhostLibrary.build(
      GhostLocalFolders.instance.filterTracks(device),
      downloads,
      strings.unknownArtist,
    );

    void open(Widget page) => Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _HubCard(
                  title: 'Canciones',
                  subtitle: _countText(lib.songs.length),
                  icon: Icons.music_note_rounded,
                  colors: const (Color(0xFF8E2DE2), Color(0xFF4A00E0)),
                  arts: lib.songs.map(ghostLibArt).whereType<String>().take(3).toList(),
                  onTap: lib.songs.isEmpty ? null : () => open(GhostLibSongsPage(library: lib)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HubCard(
                  title: 'Playlists',
                  subtitle: playlistCount == 1 ? '1 playlist' : '$playlistCount playlists',
                  icon: Icons.queue_music_rounded,
                  colors: const (Color(0xFF1ED760), Color(0xFF0B8F3E)),
                  arts: playlistArts.take(3).toList(),
                  onTap: onOpenPlaylists,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _HubCard(
                  title: 'Álbumes',
                  subtitle: lib.albums.length == 1 ? '1 álbum' : '${lib.albums.length} álbumes',
                  icon: Icons.album_rounded,
                  colors: const (Color(0xFFFF512F), Color(0xFFDD2476)),
                  arts: lib.albums.map((a) => a.art).whereType<String>().take(3).toList(),
                  onTap: lib.albums.isEmpty ? null : () => open(GhostLibAlbumsPage(library: lib)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HubCard(
                  title: 'Artistas',
                  subtitle: lib.artists.length == 1 ? '1 artista' : '${lib.artists.length} artistas',
                  icon: Icons.person_rounded,
                  colors: const (Color(0xFF11998E), Color(0xFF38EF7D)),
                  arts: lib.artists.map((a) => a.art).whereType<String>().take(3).toList(),
                  onTap: lib.artists.isEmpty ? null : () => open(GhostLibArtistsPage(library: lib)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _WideCard(
            title: 'Me gusta',
            subtitle: _countText(likedCount),
            icon: Icons.favorite_rounded,
            colors: const (Color(0xFFFC466B), Color(0xFF3F5EFB)),
            onTap: onOpenLiked,
          ),
          const SizedBox(height: 10),
          _WideCard(
            title: 'Agregadas recientemente',
            subtitle: lib.recent.isEmpty ? 'Tus descargas nuevas salen aquí' : _countText(lib.recent.length),
            icon: Icons.schedule_rounded,
            colors: const (Color(0xFF00C9FF), Color(0xFF0072FF)),
            art: lib.recent.map(ghostLibArt).whereType<String>().firstOrNull,
            onTap: lib.recent.isEmpty
                ? null
                : () => open(
                    GhostLibTrackListPage(
                      title: 'Agregadas recientemente',
                      tracks: lib.recent.take(200).toList(),
                      sourceId: 'ghost-lib:recent',
                    ),
                  ),
          ),
          if (lib.genres.isNotEmpty) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Tus géneros',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                  ),
                ),
                TextButton(
                  onPressed: () => open(GhostLibGenresPage(library: lib)),
                  child: const Text('Ver todos'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 42,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: min(lib.genres.length, 12),
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final genre = lib.genres[index];
                  final c = _genreColors[_sortKey(genre.name).hashCode.abs() % _genreColors.length];
                  return Material(
                    borderRadius: BorderRadius.circular(21),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => open(
                        GhostLibTrackListPage(
                          title: genre.name,
                          tracks: genre.tracks,
                          sourceId: 'ghost-lib:genre:${genre.name}',
                        ),
                      ),
                      child: Ink(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [c.$1, c.$2]),
                        ),
                        child: Center(
                          child: Text(
                            '${genre.name} · ${genre.tracks.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _IosAddCard extends StatefulWidget {
  const _IosAddCard({this.onImported});

  final VoidCallback? onImported;

  @override
  State<_IosAddCard> createState() => _IosAddCardState();
}

class _IosAddCardState extends State<_IosAddCard> {
  bool _busy = false;

  Future<void> _add() async {
    setState(() => _busy = true);
    try {
      final added = await ghostImportAudioFiles();
      if (!mounted) return;
      if (added > 0) widget.onImported?.call();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              added == 0
                  ? 'No se agregó ninguna canción'
                  : added == 1
                  ? 'Se agregó 1 canción'
                  : 'Se agregaron $added canciones',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(Icons.folder_open_rounded, color: scheme.primary),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Tus canciones del iPhone van en Archivos → En mi iPhone → '
              'GhostMusic. También podés traerlas desde aquí.',
              style: TextStyle(fontSize: 12.5, height: 1.3),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _add,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_rounded),
            label: const Text('Agregar'),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------- base de página ----

class _LibScaffold extends StatelessWidget {
  const _LibScaffold({required this.title, required this.body, this.actions});

  final String title;
  final Widget body;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: actions,
      ),
      body: Column(
        children: [
          Expanded(child: body),
          const _NowPlayingStrip(),
        ],
      ),
    );
  }
}

/// PC con el reproductor arriba: estas barritas sobran y no se muestran.
bool ghostHideNowPlayingStrips = false;

/// Barrita de lo que suena, para no perderlo mientras navegás.
class _NowPlayingStrip extends ConsumerWidget {
  const _NowPlayingStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = ref.watch(playerControllerProvider).value;
    final title = snap?.title?.trim() ?? '';
    if (title.isEmpty || ghostHideNowPlayingStrips) {
      return const SizedBox.shrink();
    }
    final player = ref.read(playerControllerProvider.notifier);
    final playing =
        snap?.status == PlayerStatus.playing || snap?.status == PlayerStatus.loading;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox.square(
                dimension: 42,
                child: SourceImage(
                  source: snap?.thumbnailUrl,
                  cacheWidth: 120,
                  fallback: ColoredBox(
                    color: scheme.primary.withValues(alpha: 0.15),
                    child: Icon(Icons.music_note_rounded, color: scheme.primary),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    snap?.artist ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => unawaited(player.togglePlayPause()),
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
            IconButton(
              onPressed: () => unawaited(player.playNext()),
              icon: const Icon(Icons.skip_next_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayShuffleRow extends ConsumerWidget {
  const _PlayShuffleRow({required this.tracks, required this.sourceId});

  final List<LocalTrack> tracks;
  final String sourceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: tracks.isEmpty
                ? null
                : () => unawaited(
                    _playAll(context, ref, tracks, sourceId, shuffle: false),
                  ),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Reproducir'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: tracks.isEmpty
                ? null
                : () => unawaited(
                    _playAll(context, ref, tracks, sourceId, shuffle: true),
                  ),
            icon: const Icon(Icons.shuffle_rounded),
            label: const Text('Aleatorio'),
          ),
        ),
      ],
    );
  }
}

/// Lo mismo, para las otras páginas de la biblioteca.
Future<void> ghostPlayFromLibrary(
  BuildContext context,
  WidgetRef ref,
  List<LocalTrack> queue,
  LocalTrack selected,
  String sourceId,
) => _play(context, ref, queue, selected, sourceId);

Future<void> ghostLibrarySongMenu(
  BuildContext context,
  WidgetRef ref,
  LocalTrack track,
) => _songMenu(context, ref, track);

Future<void> _songMenu(BuildContext context, WidgetRef ref, LocalTrack track) =>
    ghostIsStreamedTrack(track)
    ? addCollectionToPlaylist(context, ref, [_streamedInfo(track)])
    : showGhostLocalTrackMenu(context, ref, track);

Future<void> _songLike(
  BuildContext context,
  WidgetRef ref,
  LocalTrack track,
) async {
  if (!ghostIsStreamedTrack(track)) {
    return ghostToggleLikeLocalTrack(context, ref, track);
  }
  try {
    await ref
        .read(playlistsControllerProvider.notifier)
        .toggleFavoriteRemote(_streamedInfo(track));
  } on Object {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No se pudo cambiar el Me gusta')),
    );
  }
}

class _SongRow extends ConsumerWidget {
  const _SongRow({
    required this.track,
    required this.queue,
    required this.sourceId,
    this.showArt = true,
    this.number,
  });

  final LocalTrack track;
  final List<LocalTrack> queue;
  final String sourceId;
  final bool showArt;
  final int? number;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(
      playerControllerProvider.select((v) => v.value?.trackId == track.id),
    );
    final scheme = Theme.of(context).colorScheme;
    final likeId = ghostLikeIdFor(track);
    final liked = ref.watch(
      favoriteTrackIdsProvider.select((ids) => ids.contains(likeId)),
    );
    final sub = [
      if (track.artist.trim().isNotEmpty) track.artist.trim(),
      if (track.duration != null) formatDuration(track.duration),
    ].join(' · ');
    return InkWell(
      onTap: () => unawaited(_play(context, ref, queue, track, sourceId)),
      // Mantener presionado → Favoritos / Agregar a playlist.
      onLongPress: () => unawaited(_songMenu(context, ref, track)),
      child: SizedBox(
        height: 64,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              if (showArt)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox.square(
                    dimension: 46,
                    child: SourceImage(
                      source: ghostLibArt(track),
                      cacheWidth: 140,
                      // Sin portada propia → se busca por internet.
                      fallback: GhostOnlineArtFallback(
                        title: track.title,
                        artist: track.artist,
                        cacheWidth: 140,
                        child: ColoredBox(
                          color: scheme.primary.withValues(alpha: 0.14),
                          child: Icon(Icons.music_note_rounded, color: scheme.primary),
                        ),
                      ),
                    ),
                  ),
                )
              else
                SizedBox(
                  width: 30,
                  child: Text(
                    '${number ?? ''}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: scheme.onSurface.withValues(alpha: 0.5),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: current ? scheme.primary : null,
                      ),
                    ),
                    if (sub.isNotEmpty)
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    // Calidad de la canción (descargada o no).
                    GhostTrackQualityBadge.fromTitleArtist(
                      trackId: track.sourceId ?? track.id,
                      title: track.title,
                      artist: track.artist,
                      filePath: track.filePath,
                      compact: true,
                    ),
                  ],
                ),
              ),
              if (current)
                Icon(Icons.graphic_eq_rounded, color: scheme.primary, size: 20),
              // Favoritos con un toque.
              IconButton(
                tooltip: liked ? 'Quitar de Favoritos' : 'Agregar a Favoritos',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(_songLike(context, ref, track)),
                icon: Icon(
                  liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  size: 22,
                  color: liked
                      ? scheme.primary
                      : scheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
              IconButton(
                tooltip: ghostIsStreamedTrack(track)
                    ? 'Agregar a una playlist'
                    : 'Más opciones',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(_songMenu(context, ref, track)),
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 22,
                  color: scheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ Canciones ----

class GhostLibSongsPage extends StatefulWidget {
  const GhostLibSongsPage({required this.library, super.key});

  final GhostLibrary library;

  @override
  State<GhostLibSongsPage> createState() => _GhostLibSongsPageState();
}

class _GhostLibSongsPageState extends State<GhostLibSongsPage> {
  static const _rowHeight = 64.0;
  static const _headerHeight = 34.0;
  static const _topHeight = 64.0;

  final _scroll = ScrollController();
  final _search = TextEditingController();
  String _query = '';
  String? _activeLetter;

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  List<LocalTrack> get _filtered {
    final q = _sortKey(_query);
    if (q.isEmpty) return widget.library.songs;
    return widget.library.songs
        .where((t) => _sortKey(t.title).contains(q) || _sortKey(t.artist).contains(q))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _filtered;
    // Filas: encabezado de letra + canciones. Guardamos dónde empieza cada letra.
    final rows = <Object>[];
    final letterOffsets = <String, double>{};
    var offset = _topHeight;
    String? last;
    for (final t in tracks) {
      final letter = _letterOf(t.title);
      if (letter != last) {
        letterOffsets[letter] = offset;
        rows.add(letter);
        offset += _headerHeight;
        last = letter;
      }
      rows.add(t);
      offset += _rowHeight;
    }
    final showRail = _query.isEmpty && letterOffsets.length > 1;
    final scheme = Theme.of(context).colorScheme;

    return _LibScaffold(
      title: 'Canciones',
      body: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(
                  height: _topHeight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 40, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _search,
                            onChanged: (v) => setState(() => _query = v),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Buscar canción o artista',
                              prefixIcon: const Icon(Icons.search_rounded),
                              filled: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Consumer(
                          builder: (context, ref, _) => IconButton.filledTonal(
                            tooltip: 'Aleatorio',
                            onPressed: tracks.isEmpty
                                ? null
                                : () => unawaited(
                                    _playAll(context, ref, tracks, 'ghost-lib:songs', shuffle: true),
                                  ),
                            icon: const Icon(Icons.shuffle_rounded),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  if (row is String) {
                    return Container(
                      height: _headerHeight,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.only(left: 16),
                      child: Text(
                        row,
                        style: TextStyle(
                          color: scheme.primary,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    );
                  }
                  return Padding(
                    padding: EdgeInsets.only(right: showRail ? 26 : 0),
                    child: _SongRow(
                      track: row as LocalTrack,
                      queue: tracks,
                      sourceId: 'ghost-lib:songs',
                    ),
                  );
                },
              ),
            ],
          ),
          if (showRail)
            Positioned(
              right: 2,
              top: _topHeight,
              bottom: 8,
              child: _LetterRail(
                letters: letterOffsets.keys.toList(),
                active: _activeLetter,
                onLetter: (letter) {
                  final target = letterOffsets[letter];
                  if (target == null || !_scroll.hasClients) return;
                  setState(() => _activeLetter = letter);
                  final maxExtent = _scroll.position.maxScrollExtent;
                  final to = min(target, maxExtent);
                  final distance = (to - _scroll.offset).abs();
                  if (distance > 4000) {
                    // Lejos: saltamos cerca y llegamos deslizando.
                    _scroll.jumpTo(
                      (to > _scroll.offset ? to - 300 : to + 300)
                          .clamp(0.0, maxExtent),
                    );
                  }
                  unawaited(
                    _scroll.animateTo(
                      to,
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                    ),
                  );
                },
                onEnd: () => setState(() => _activeLetter = null),
              ),
            ),
          if (_activeLetter != null)
            Center(
              child: Container(
                width: 84,
                height: 84,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Text(
                  _activeLetter!,
                  style: TextStyle(
                    color: scheme.onPrimary,
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Barra de letras al costado: tocá o arrastrá para saltar.
class _LetterRail extends StatelessWidget {
  const _LetterRail({
    required this.letters,
    required this.active,
    required this.onLetter,
    required this.onEnd,
  });

  final List<String> letters;
  final String? active;
  final ValueChanged<String> onLetter;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        void pick(double dy) {
          if (letters.isEmpty || height <= 0) return;
          final i = (dy / height * letters.length).floor().clamp(0, letters.length - 1);
          if (letters[i] != active) onLetter(letters[i]);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => pick(d.localPosition.dy),
          onTapUp: (_) => onEnd(),
          onVerticalDragStart: (d) => pick(d.localPosition.dy),
          onVerticalDragUpdate: (d) => pick(d.localPosition.dy),
          onVerticalDragEnd: (_) => onEnd(),
          child: Container(
            width: 24,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final letter in letters)
                  Flexible(
                    child: FittedBox(
                      child: Text(
                        letter,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: letter == active
                              ? scheme.primary
                              : scheme.onSurface.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------- Álbumes ----

class GhostLibAlbumsPage extends StatelessWidget {
  const GhostLibAlbumsPage({required this.library, super.key});

  final GhostLibrary library;

  @override
  Widget build(BuildContext context) {
    return _LibScaffold(
      title: 'Álbumes',
      body: GridView.builder(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          childAspectRatio: 0.78,
        ),
        itemCount: library.albums.length,
        itemBuilder: (context, index) {
          final album = library.albums[index];
          return _AlbumTile(album: album);
        },
      ),
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({required this.album, this.width});

  final GhostLibAlbum album;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => GhostLibAlbumPage(album: album)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SourceImage(
                  source: album.art,
                  cacheWidth: 420,
                  fallback: GhostOnlineArtFallback(
                    title: album.title,
                    artist: album.artist,
                    isAlbum: true,
                    cacheWidth: 420,
                    child: ColoredBox(
                      color: scheme.primary.withValues(alpha: 0.15),
                      child: Icon(Icons.album_rounded, color: scheme.primary, size: 48),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              album.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            Text(
              album.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: scheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GhostLibAlbumPage extends StatelessWidget {
  const GhostLibAlbumPage({required this.album, super.key});

  final GhostLibAlbum album;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sourceId = 'ghost-lib:album:${album.title}|${album.artist}';
    return _LibScaffold(
      title: '',
      body: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Center(
            child: Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.35),
                    blurRadius: 40,
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: SourceImage(
                source: album.art,
                cacheWidth: 640,
                fallback: GhostOnlineArtFallback(
                  title: album.title,
                  artist: album.artist,
                  isAlbum: true,
                  cacheWidth: 640,
                  child: ColoredBox(
                    color: scheme.primary.withValues(alpha: 0.15),
                    child: Icon(Icons.album_rounded, color: scheme.primary, size: 80),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                Text(
                  album.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Text(
                  album.artist,
                  style: TextStyle(
                    fontSize: 15,
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (album.year != null) '${album.year}',
                    _countText(album.tracks.length),
                    formatDuration(album.duration),
                  ].join(' · '),
                  style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.6)),
                ),
                const SizedBox(height: 14),
                _PlayShuffleRow(tracks: album.tracks, sourceId: sourceId),
              ],
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < album.tracks.length; i++)
            _SongRow(
              track: album.tracks[i],
              queue: album.tracks,
              sourceId: sourceId,
              showArt: false,
              number: album.trackNumbers[album.tracks[i].id] ?? i + 1,
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ Artistas ----

class GhostLibArtistsPage extends StatelessWidget {
  const GhostLibArtistsPage({required this.library, super.key});

  final GhostLibrary library;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _LibScaffold(
      title: 'Artistas',
      body: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: library.artists.length,
        itemBuilder: (context, index) {
          final artist = library.artists[index];
          return ListTile(
            leading: CircleAvatar(
              radius: 26,
              backgroundColor: scheme.primary.withValues(alpha: 0.15),
              child: ClipOval(
                child: SizedBox.square(
                  dimension: 52,
                  child: SourceImage(
                    source: artist.art,
                    cacheWidth: 160,
                    fallback: Center(
                      child: Text(
                        artist.name.isEmpty ? '?' : artist.name[0].toUpperCase(),
                        style: TextStyle(
                          color: scheme.primary,
                          fontWeight: FontWeight.w900,
                          fontSize: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            title: Text(
              artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              [
                _countText(artist.tracks.length),
                if (artist.albums.isNotEmpty)
                  artist.albums.length == 1
                      ? '1 álbum'
                      : '${artist.albums.length} álbumes',
              ].join(' · '),
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => GhostLibArtistPage(artist: artist),
              ),
            ),
          );
        },
      ),
    );
  }
}

class GhostLibArtistPage extends StatelessWidget {
  const GhostLibArtistPage({required this.artist, super.key});

  final GhostLibArtist artist;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sourceId = 'ghost-lib:artist:${artist.name}';
    return _LibScaffold(
      title: '',
      body: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Center(
            child: Container(
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.35),
                    blurRadius: 36,
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: SourceImage(
                source: artist.art,
                cacheWidth: 420,
                fallback: ColoredBox(
                  color: scheme.primary.withValues(alpha: 0.15),
                  child: Icon(Icons.person_rounded, color: scheme.primary, size: 70),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                Text(
                  artist.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Text(
                  _countText(artist.tracks.length),
                  style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.6)),
                ),
                const SizedBox(height: 14),
                _PlayShuffleRow(tracks: artist.tracks, sourceId: sourceId),
              ],
            ),
          ),
          if (artist.albums.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 22, 16, 10),
              child: Text(
                'Álbumes',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
            ),
            SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: artist.albums.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, index) =>
                    _AlbumTile(album: artist.albums[index], width: 140),
              ),
            ),
          ],
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 18, 16, 6),
            child: Text(
              'Canciones',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
          ),
          for (final track in artist.tracks)
            _SongRow(track: track, queue: artist.tracks, sourceId: sourceId),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------- Géneros ----

const _genreColors = <(Color, Color)>[
  (Color(0xFF8E2DE2), Color(0xFF4A00E0)),
  (Color(0xFFFF512F), Color(0xFFDD2476)),
  (Color(0xFF11998E), Color(0xFF38EF7D)),
  (Color(0xFF00C9FF), Color(0xFF0072FF)),
  (Color(0xFFF7971E), Color(0xFFFFD200)),
  (Color(0xFFFC466B), Color(0xFF3F5EFB)),
  (Color(0xFF834D9B), Color(0xFFD04ED6)),
  (Color(0xFF1D976C), Color(0xFF93F9B9)),
];

class GhostLibGenresPage extends StatelessWidget {
  const GhostLibGenresPage({required this.library, super.key});

  final GhostLibrary library;

  @override
  Widget build(BuildContext context) {
    return _LibScaffold(
      title: 'Géneros',
      body: GridView.builder(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 240,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.6,
        ),
        itemCount: library.genres.length,
        itemBuilder: (context, index) {
          final genre = library.genres[index];
          final colors =
              _genreColors[_sortKey(genre.name).hashCode.abs() % _genreColors.length];
          return Material(
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => GhostLibTrackListPage(
                    title: genre.name,
                    tracks: genre.tracks,
                    sourceId: 'ghost-lib:genre:${genre.name}',
                  ),
                ),
              ),
              child: Ink(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [colors.$1, colors.$2],
                  ),
                ),
                child: Stack(
                  children: [
                    if (genre.art != null)
                      Positioned(
                        right: -10,
                        bottom: -6,
                        child: Transform.rotate(
                          angle: 0.35,
                          child: Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              boxShadow: const [
                                BoxShadow(color: Colors.black38, blurRadius: 8),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: SourceImage(
                              source: genre.art,
                              cacheWidth: 180,
                              fallback: const ColoredBox(color: Colors.black26),
                            ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            genre.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            _countText(genre.tracks.length),
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// -------------------------------------------------- lista simple (Recientes) ----

class GhostLibTrackListPage extends StatelessWidget {
  const GhostLibTrackListPage({
    required this.title,
    required this.tracks,
    required this.sourceId,
    super.key,
  });

  final String title;
  final List<LocalTrack> tracks;
  final String sourceId;

  @override
  Widget build(BuildContext context) {
    return _LibScaffold(
      title: title,
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: tracks.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: _PlayShuffleRow(tracks: tracks, sourceId: sourceId),
            );
          }
          return _SongRow(
            track: tracks[index - 1],
            queue: tracks,
            sourceId: sourceId,
          );
        },
      ),
    );
  }
}


// ------------------------------------------------------ buscar en biblioteca

class _LibSearchButton extends StatelessWidget {
  const _LibSearchButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = dark ? const Color(0x24FFFFFF) : const Color(0xFFE9E9EE);
    final muted = dark ? const Color(0xB3FFFFFF) : const Color(0xFF6E6E73);
    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              const SizedBox(width: 10),
              Icon(Icons.search_rounded, size: 21, color: muted),
              const SizedBox(width: 6),
              Text(
                'Buscar en tu biblioteca',
                style: TextStyle(color: muted, fontSize: 17),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Busca en tus canciones, álbumes y artistas a la vez y lo muestra en lista.
class GhostLibSearchPage extends StatefulWidget {
  const GhostLibSearchPage({required this.library, super.key});

  final GhostLibrary library;

  @override
  State<GhostLibSearchPage> createState() => _GhostLibSearchPageState();
}

class _GhostLibSearchPageState extends State<GhostLibSearchPage> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(String value, String q) => _sortKey(value).contains(q);

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final q = _sortKey(_query);
    final songs = q.isEmpty
        ? const <LocalTrack>[]
        : lib.songs
              .where(
                (t) =>
                    _matches(t.title, q) ||
                    _matches(t.artist, q) ||
                    _matches(t.album ?? '', q),
              )
              .take(200)
              .toList(growable: false);
    final albums = q.isEmpty
        ? const <GhostLibAlbum>[]
        : lib.albums
              .where((a) => _matches(a.title, q) || _matches(a.artist, q))
              .take(30)
              .toList(growable: false);
    final artists = q.isEmpty
        ? const <GhostLibArtist>[]
        : lib.artists
              .where((a) => _matches(a.name, q))
              .take(30)
              .toList(growable: false);
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = dark ? const Color(0x24FFFFFF) : const Color(0xFFE9E9EE);
    final muted = dark ? const Color(0xB3FFFFFF) : const Color(0xFF6E6E73);

    void open(Widget page) => Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );

    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w800,
        ),
      ),
    );

    Widget thumb(String? art, {bool round = false}) => ClipRRect(
      borderRadius: BorderRadius.circular(round ? 23 : 10),
      child: SizedBox.square(
        dimension: 46,
        child: SourceImage(
          source: art,
          cacheWidth: 140,
          fallback: ColoredBox(
            color: scheme.primary.withValues(alpha: 0.14),
            child: Icon(
              round ? Icons.person_rounded : Icons.album_rounded,
              color: scheme.primary,
            ),
          ),
        ),
      ),
    );

    final nothing =
        q.isNotEmpty && songs.isEmpty && albums.isEmpty && artists.isEmpty;

    return _LibScaffold(
      title: 'Buscar',
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 10),
                    Icon(Icons.search_rounded, size: 21, color: muted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: _search,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onChanged: (v) => setState(() => _query = v),
                        style: const TextStyle(fontSize: 17),
                        decoration: InputDecoration(
                          hintText: 'Canciones, álbumes y artistas',
                          hintStyle: TextStyle(color: muted, fontSize: 17),
                          isDense: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    if (_query.isNotEmpty)
                      IconButton(
                        tooltip: 'Borrar',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.cancel_rounded, size: 19, color: muted),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (nothing)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'No encontré nada con "${_query.trim()}" en tu biblioteca.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              ),
            ),
          if (artists.isNotEmpty) ...[
            SliverToBoxAdapter(child: header('Artistas')),
            SliverList.builder(
              itemCount: artists.length,
              itemBuilder: (context, i) {
                final a = artists[i];
                return ListTile(
                  leading: thumb(a.art, round: true),
                  title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_countText(a.tracks.length)),
                  onTap: () => open(GhostLibArtistPage(artist: a)),
                );
              },
            ),
          ],
          if (albums.isNotEmpty) ...[
            SliverToBoxAdapter(child: header('Álbumes')),
            SliverList.builder(
              itemCount: albums.length,
              itemBuilder: (context, i) {
                final a = albums[i];
                return ListTile(
                  leading: thumb(a.art),
                  title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    'Álbum · ${a.artist}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => open(GhostLibAlbumPage(album: a)),
                );
              },
            ),
          ],
          if (songs.isNotEmpty) ...[
            SliverToBoxAdapter(child: header('Canciones')),
            SliverList.builder(
              itemCount: songs.length,
              itemBuilder: (context, i) => _SongRow(
                track: songs[i],
                queue: songs,
                sourceId: 'ghost-lib:search',
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}
