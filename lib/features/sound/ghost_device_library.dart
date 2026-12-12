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

/// Lo mismo, desde una canción local que ya se está mostrando como
/// LocalTrack (biblioteca de Música local).
Future<void> showGhostLocalTrackMenu(
  BuildContext context,
  WidgetRef ref,
  LocalTrack track,
) => showGhostDeviceTrackMenu(
  context,
  ref,
  DeviceAudioTrack(
    id: track.id,
    uri: track.filePath,
    title: track.title,
    folderId: '',
    folderName: '',
    artist: track.artist,
    album: track.album,
    duration: track.duration,
    artworkSource: track.thumbnailUrl,
  ),
);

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
  final repository = ref.read(libraryRepositoryProvider);
  final id = ghostDeviceLibraryId(track);
  final existing = (await repository.getLocalTracks())
      .where((t) => t.id == id)
      .firstOrNull;
  if (existing == null || existing.filePath != track.uri) {
    final fresh = _libraryTrackFor(
      track,
      ref.read(appStringsProvider).unknownArtist,
    );
    await repository.saveLocalTrack(
      existing == null
          ? fresh
          : existing.copyWith(
              filePath: track.uri,
              thumbnailUrl: track.artworkSource,
            ),
    );
    ref.invalidate(libraryTracksProvider);
  }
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
/// canciones enlazadas que ya no están en su ruta vieja se buscan en la
/// carpeta Documents nueva. Devuelve true si cambió alguna.
Future<bool> ghostRebaseIosDeviceTracks(LibraryRepository repository) async {
  if (kIsWeb || !Platform.isIOS) return false;
  try {
    final docs = (await getApplicationDocumentsDirectory()).path;
    final linked = (await repository.getLocalTracks())
        .where(isGhostDeviceLibraryTrack)
        .toList(growable: false);
    var changed = false;
    for (final track in linked) {
      if (await File(track.filePath).exists()) continue;
      const marker = '/Documents/';
      final at = track.filePath.indexOf(marker);
      if (at < 0) continue;
      final candidate =
          '$docs/${track.filePath.substring(at + marker.length)}';
      if (!await File(candidate).exists()) continue;
      final art = track.thumbnailUrl;
      await repository.saveLocalTrack(
        track.copyWith(
          filePath: candidate,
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
  DeviceAudioTrack track,
) async {
  HapticFeedback.selectionClick();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final id = ghostDeviceLibraryId(track);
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
            title: Text(liked ? 'Quitar de Me gusta' : 'Agregar a Me gusta'),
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
    final libraryId = await ghostEnsureDeviceTrackInLibrary(ref, track);
    final playlists = ref.read(playlistsControllerProvider.notifier);
    if (choice == 'like') {
      final nowLiked = await playlists.toggleFavorite(libraryId);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            nowLiked ? 'Agregada a Me gusta' : 'Quitada de Me gusta',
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
