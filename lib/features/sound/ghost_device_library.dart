// Música local (los archivos del teléfono o la PC) en las playlists y en
// "Me gusta". La canción se registra en la biblioteca apuntando a su archivo
// (no se copia) con un id que empieza con "gdev:". Esas canciones:
//   - nunca se borran del disco desde GhostMusic (solo se quitan de la lista),
//   - no se purgan solas si el archivo no aparece un rato,
//   - se vuelven a enlazar si el archivo cambia de ruta (iPhone cambia la
//     ruta de la app en cada actualización).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/image_source.dart';
import '../music/domain/entities/device_audio_track.dart';
import '../music/domain/repositories/library_repository.dart';
import '../music/domain/entities/local_track.dart';
import '../music/domain/entities/playlist.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_online_artwork.dart';

const ghostDeviceTrackPrefix = 'gdev:';

/// ¿Es una canción local enlazada (no una descarga de GhostMusic)?
bool isGhostDeviceLibraryTrack(LocalTrack track) =>
    track.id.startsWith(ghostDeviceTrackPrefix);

/// Id estable de la canción: no cambia aunque el iPhone mueva la carpeta de
/// la app (en iPhone se usa la ruta dentro de Documents).
String ghostDeviceLibraryId(DeviceAudioTrack track) =>
    ghostDeviceLibraryIdForUri(track.uri);

String ghostDeviceLibraryIdForUri(String uri) {
  var key = uri.trim();
  if (!kIsWeb && Platform.isIOS) {
    const marker = '/Documents/';
    final at = key.indexOf(marker);
    if (at >= 0) key = key.substring(at + marker.length);
  } else if (!kIsWeb && Platform.isWindows) {
    key = key.toLowerCase();
  }
  final digest = sha1.convert(utf8.encode(key)).toString().substring(0, 24);
  return '$ghostDeviceTrackPrefix$digest';
}

/// Id que tiene (o tendrá) en la biblioteca la canción local que está
/// sonando. null si no es un archivo local.
String? ghostExternalLibraryId(LocalTrack? track) {
  if (track == null || !track.isExternal) return null;
  final path = track.filePath.trim();
  if (path.isEmpty) return null;
  return ghostDeviceLibraryIdForUri(path);
}

DeviceAudioTrack _deviceTrackFromLocal(LocalTrack track) => DeviceAudioTrack(
  id: track.id,
  uri: track.filePath,
  title: track.title,
  folderId: '',
  folderName: '',
  artist: track.artist,
  album: track.album,
  duration: track.duration,
  artworkSource: track.thumbnailUrl,
);

/// Menú de cualquier canción de la Biblioteca (local o descargada):
/// Me gusta y Agregar a playlist.
Future<void> showGhostLocalTrackMenu(
  BuildContext context,
  WidgetRef ref,
  LocalTrack track,
) => showGhostDeviceTrackMenu(
  context,
  ref,
  _deviceTrackFromLocal(track),
  existingLibraryId: track.isExternal ? null : track.id,
);

/// Id con el que una canción de la Biblioteca/Local queda en Me gusta.
String ghostLikeIdFor(LocalTrack track) =>
    ghostExternalLibraryId(track) ?? track.id;

/// Corazón rápido (sin menú) para una canción de Local o de la Biblioteca.
Future<void> ghostToggleLikeLocalTrack(
  BuildContext context,
  WidgetRef ref,
  LocalTrack track,
) async {
  HapticFeedback.selectionClick();
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final id = track.isExternal
        ? await ghostEnsureDeviceTrackInLibrary(
            ref,
            _deviceTrackFromLocal(track),
          )
        : track.id;
    final nowLiked = await ref
        .read(playlistsControllerProvider.notifier)
        .toggleFavorite(id);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            nowLiked ? 'Agregada a Favoritos' : 'Quitada de Favoritos',
          ),
        ),
      );
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text('No se pudo agregar: $error')),
    );
  }
}

/// Registra en la biblioteca una canción local que llega como LocalTrack
/// (por ejemplo la que está sonando) y devuelve su id. Sin WidgetRef, para
/// poder usarlo desde el reproductor.
Future<String> ghostEnsureLocalFileInLibrary(
  LibraryRepository repository,
  LocalTrack track,
  String unknownArtist,
) async {
  final (id, _) = await _ensureInLibrary(
    repository,
    _deviceTrackFromLocal(track),
    unknownArtist,
  );
  return id;
}

Future<(String, bool)> _ensureInLibrary(
  LibraryRepository repository,
  DeviceAudioTrack track,
  String unknownArtist,
) async {
  final id = ghostDeviceLibraryId(track);
  final existing = (await repository.getLocalTracks())
      .where((t) => t.id == id)
      .firstOrNull;
  if (existing != null && existing.filePath == track.uri) return (id, false);
  final fresh = _libraryTrackFor(track, unknownArtist);
  await repository.saveLocalTrack(
    existing == null
        ? fresh
        : existing.copyWith(
            filePath: track.uri,
            thumbnailUrl: track.artworkSource,
          ),
  );
  return (id, true);
}

LocalTrack _libraryTrackFor(DeviceAudioTrack track, String unknownArtist) {
  final artist = track.artist?.trim();
  final resolvedArtist = artist == null || artist.isEmpty
      ? unknownArtist
      : artist;
  return LocalTrack(
    id: ghostDeviceLibraryId(track),
    title: track.title,
    artist: resolvedArtist,
    // Android: content://… ; iPhone/PC: ruta del archivo.
    filePath: track.uri,
    addedAt: DateTime.now(),
    duration: track.duration,
    album: track.album,
    thumbnailUrl: track.artworkSource,
    // Si no trae portada y ya se encontró una por internet, se guarda
    // para que también salga en las playlists.
    catalogThumbnailUrl: GhostOnlineArtwork.instance.cachedSong(
      track.title,
      track.artist ?? '',
    ),
    artists: artist == null || artist.isEmpty
        ? const <String>[]
        : <String>[artist],
  );
}

/// Registra la canción en la biblioteca (si no estaba) y devuelve su id.
Future<String> ghostEnsureDeviceTrackInLibrary(
  WidgetRef ref,
  DeviceAudioTrack track,
) async {
  final (id, changed) = await _ensureInLibrary(
    ref.read(libraryRepositoryProvider),
    track,
    ref.read(appStringsProvider).unknownArtist,
  );
  if (changed) ref.invalidate(libraryTracksProvider);
  return id;
}

/// Al leer la música local: si una canción enlazada cambió de ruta, se
/// actualiza para que siga sonando en sus playlists.
Future<void> ghostRelinkDeviceTracks(
  WidgetRef ref,
  List<DeviceAudioTrack> catalog,
) async {
  if (catalog.isEmpty) return;
  try {
    final repository = ref.read(libraryRepositoryProvider);
    final linked = (await repository.getLocalTracks())
        .where(isGhostDeviceLibraryTrack)
        .toList(growable: false);
    if (linked.isEmpty) return;
    final byId = <String, DeviceAudioTrack>{
      for (final t in catalog) ghostDeviceLibraryId(t): t,
    };
    var changed = false;
    for (final track in linked) {
      final device = byId[track.id];
      if (device == null) continue;
      if (device.uri == track.filePath &&
          device.artworkSource == track.thumbnailUrl) {
        continue;
      }
      await repository.saveLocalTrack(
        track.copyWith(
          filePath: device.uri,
          thumbnailUrl: device.artworkSource,
        ),
      );
      changed = true;
    }
    if (changed) ref.invalidate(libraryTracksProvider);
  } catch (_) {
    // Si falla, se intenta la próxima vez que se lea la música local.
  }
}

/// iPhone: cada actualización cambia la carpeta de la app. Al abrir, las
/// canciones (enlazadas y descargadas) que ya no están en su ruta vieja se
/// buscan en la carpeta Documents nueva. Si no, la limpieza de descargas creía
/// que se habían borrado. Devuelve true si cambió alguna.
Future<bool> ghostRebaseIosDeviceTracks(LibraryRepository repository) async {
  if (kIsWeb || !Platform.isIOS) return false;
  try {
    final docs = (await getApplicationDocumentsDirectory()).path;
    final linked = await repository.getLocalTracks();
    var changed = false;
    for (final track in linked) {
      if (track.filePath.trim().isEmpty ||
          await File(track.filePath).exists()) {
        continue;
      }
      const marker = '/Documents/';
      final at = track.filePath.indexOf(marker);
      if (at < 0) continue;
      var candidate = '$docs/${track.filePath.substring(at + marker.length)}';
      if (!await File(candidate).exists()) {
        // Si la canción se movió a la carpeta de descargas (todo en un solo
        // lugar), se busca ahí por su nombre.
        final name = track.filePath.split('/').last;
        final moved = '$docs/GhostMusic-Music/audio/$name';
        if (!await File(moved).exists()) continue;
        candidate = moved;
      }
      final art = track.thumbnailUrl;
      final thumb = track.thumbnailPath;
      final thumbAt = thumb?.indexOf(marker) ?? -1;
      final movedThumb = thumb == null || thumbAt < 0
          ? null
          : '$docs/${thumb.substring(thumbAt + marker.length)}';
      await repository.saveLocalTrack(
        track.copyWith(
          filePath: candidate,
          thumbnailPath: movedThumb != null && await File(movedThumb).exists()
              ? movedThumb
              : null,
          thumbnailUrl: art != null && isDeviceAudioArtworkSource(art)
              ? deviceAudioArtworkSourceForUri(candidate)
              : art,
        ),
      );
      changed = true;
    }
    return changed;
  } catch (_) {
    return false;
  }
}

/// Menú de una canción local: Me gusta y Agregar a playlist.
Future<void> showGhostDeviceTrackMenu(
  BuildContext context,
  WidgetRef ref,
  DeviceAudioTrack track, {
  String? existingLibraryId,
}) async {
  HapticFeedback.selectionClick();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final id = existingLibraryId ?? ghostDeviceLibraryId(track);
  final liked = ref.read(favoriteTrackIdsProvider).contains(id);
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              track.artist ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: liked ? Colors.pinkAccent : null,
            ),
            title: Text(liked ? 'Quitar de Favoritos' : 'Agregar a Favoritos'),
            onTap: () => Navigator.of(sheetContext).pop('like'),
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: const Text('Agregar a una playlist'),
            onTap: () => Navigator.of(sheetContext).pop('playlist'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  try {
    final libraryId =
        existingLibraryId ?? await ghostEnsureDeviceTrackInLibrary(ref, track);
    final playlists = ref.read(playlistsControllerProvider.notifier);
    if (choice == 'like') {
      final nowLiked = await playlists.toggleFavorite(libraryId);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            nowLiked ? 'Agregada a Favoritos' : 'Quitada de Favoritos',
          ),
        ),
      );
      return;
    }
    if (!context.mounted) return;
    final playlistId = await _pickPlaylist(context, ref);
    if (playlistId == null) return;
    final added = await playlists.addTracksToPlaylist(playlistId, [libraryId]);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          added > 0
              ? 'Agregada a la playlist'
              : 'Esa canción ya estaba en la playlist',
        ),
      ),
    );
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text('No se pudo agregar: $error')),
    );
  }
}

Future<String?> _pickPlaylist(BuildContext context, WidgetRef ref) async {
  final all = await ref.read(playlistsControllerProvider.future);
  final playlists = all
      .where((p) => !p.isFavorites && p.deletedAt == null)
      .toList(growable: false);
  if (!context.mounted) return null;
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text(
                'Nueva playlist',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              onTap: () => Navigator.of(sheetContext).pop('__new__'),
            ),
            for (final Playlist p in playlists)
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(p.name),
                onTap: () => Navigator.of(sheetContext).pop(p.id),
              ),
          ],
        ),
      ),
    ),
  );
  if (picked != '__new__') return picked;
  if (!context.mounted) return null;
  final controller = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Nueva playlist'),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Nombre'),
        onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(controller.text),
          child: const Text('Crear'),
        ),
      ],
    ),
  );
  controller.dispose();
  final trimmed = name?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  final created = await ref
      .read(playlistsControllerProvider.notifier)
      .create(trimmed);
  return created?.id;
}
