// Todo lo que hay en el equipo (descargas de GhostMusic + tus archivos), en
// un solo lugar. Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../services/local_media/desktop_device_audio_catalog.dart';
import '../../services/local_media/device_audio_filter.dart';
import '../../services/local_media/local_media_providers.dart';
import '../music/domain/entities/device_audio_track.dart';
import '../music/domain/entities/local_track.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/widgets/ghost_local_folders.dart';
import 'ghost_same_song.dart';

/// Tu música local, solo de las carpetas que elegiste.
final ghostDeviceTracksProvider = Provider<List<DeviceAudioTrack>>((ref) {
  final folders = GhostLocalFolders.instance;
  unawaited(folders.ensureLoaded());
  void refresh() => ref.invalidateSelf();
  folders.addListener(refresh);
  ref.onDispose(() => folders.removeListener(refresh));
  return folders.filterTracks(ref.watch(_allDeviceTracksProvider));
});

/// Toda tu música local, sin importar qué carpetas se muestran.
final _allDeviceTracksProvider = Provider<List<DeviceAudioTrack>>((ref) {
  final settings = ref.watch(
    settingsControllerProvider.select((value) {
      final state = value.value;
      return state == null
          ? null
          : (
              directory: state.downloadDirectory,
              whatsApp: state.localMusicFilters.contains(
                LocalMusicFilter.hideWhatsAppAudio,
              ),
              telegram: state.localMusicFilters.contains(
                LocalMusicFilter.hideTelegramAudio,
              ),
              recordings: state.localMusicFilters.contains(
                LocalMusicFilter.hideAudioRecordings,
              ),
              short: state.localMusicFilters.contains(
                LocalMusicFilter.hideTracksUnder30Seconds,
              ),
            );
    }),
  );
  if (settings == null) return const <DeviceAudioTrack>[];
  final tracks = ref
      .watch(
        deviceAudioCatalogResultProvider(
          DeviceAudioQuery(
            ghostRoot: settings.directory,
            options: DeviceAudioFilterOptions(
              excludeWhatsAppAudio: settings.whatsApp,
              excludeTelegramAudio: settings.telegram,
              excludeAudioRecordings: settings.recordings,
              excludeShortAudio: settings.short,
            ),
          ),
        ),
      )
      .value
      ?.tracks;
  if (tracks == null) return const <DeviceAudioTrack>[];
  for (final track in tracks) {
    if (!track.uri.startsWith('content:')) continue;
    final name = track.displayName ?? track.absolutePath ?? '';
    final mime = track.mimeType?.toLowerCase() ?? '';
    ghostContentQuality[track.uri] = mime.contains('flac') || mime.contains('wav')
        ? 3
        : ghostNameQuality(name);
  }
  return tracks;
});

/// Archivos que están en la carpeta de descargas pero que la app no tiene
/// anotados (los copiaste vos, o se perdió el registro). Se leen sus
/// etiquetas para reconocerlos.
final ghostLooseDownloadsProvider = FutureProvider<List<DeviceAudioTrack>>((
  ref,
) async {
  final registered = await ref.watch(libraryTracksProvider.future);
  final directory = await ref.watch(
    settingsControllerProvider.selectAsync((state) => state.downloadDirectory),
  );
  final audio = Directory(p.join(directory, 'audio'));
  try {
    if (!await audio.exists()) return const <DeviceAudioTrack>[];
    // Por nombre: en el iPhone la carpeta cambia de dirección.
    final known = {for (final track in registered) p.basename(track.filePath)};
    final loose = <String>{};
    await for (final entity in audio.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (_audioFile.hasMatch(name) &&
          !name.startsWith('.') &&
          !known.contains(name)) {
        loose.add(name);
      }
    }
    if (loose.isEmpty) return const <DeviceAudioTrack>[];
    // Leer etiquetas tarda: solo se hace si apareció algo nuevo.
    if (loose.any((name) => !_looseTags.containsKey(name))) {
      final scan = await DesktopDeviceAudioCatalog(() async => [audio]).load(
        options: const DeviceAudioFilterOptions(
          excludeWhatsAppAudio: false,
          excludeTelegramAudio: false,
          excludeAudioRecordings: false,
          excludeShortAudio: false,
        ),
      );
      for (final track in scan.tracks) {
        _looseTags[p.basename(track.uri)] = track;
      }
    }
    return [for (final name in loose) ?_looseTags[name]];
  } on FileSystemException {
    return const <DeviceAudioTrack>[];
  }
});

final RegExp _audioFile = RegExp(
  r'\.(?:flac|wav|aiff?|alac|m4a|mp3|opus|ogg|webm|aac)$',
  caseSensitive: false,
);
final Map<String, DeviceAudioTrack> _looseTags = <String, DeviceAudioTrack>{};

final _iosDocumentsProvider = FutureProvider<String?>((ref) async {
  if (!Platform.isIOS) return null;
  return (await getApplicationDocumentsDirectory()).path;
});

/// La canción con la dirección donde está su archivo ahora, o null si ya no
/// está.
LocalTrack? _whereItIs(LocalTrack track, String? documents) {
  final path = track.filePath.trim();
  if (path.isEmpty) return null;
  if (path.startsWith('content:') || File(path).existsSync()) return track;
  const marker = '/Documents/';
  final at = path.indexOf(marker);
  if (documents == null || at < 0) return null;
  final moved = '$documents/${path.substring(at + marker.length)}';
  return File(moved).existsSync() ? track.copyWith(filePath: moved) : null;
}

/// Para saber si una canción de internet ya la tenés en un archivo.
final ghostLocalSongIndexProvider = Provider<GhostLocalSongIndex>((ref) {
  final downloads =
      ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[];
  final documents = ref.watch(_iosDocumentsProvider).value;
  final device = ref.watch(_allDeviceTracksProvider);
  final loose =
      ref.watch(ghostLooseDownloadsProvider).value ??
      const <DeviceAudioTrack>[];
  final unknownArtist = ref.watch(
    appStringsProvider.select((strings) => strings.unknownArtist),
  );
  final now = DateTime.now();
  final checked = <String, LocalTrack?>{
    for (final track in downloads)
      if (!track.isExternal) track.id: _whereItIs(track, documents),
  };
  return GhostLocalSongIndex([
    ...checked.values.nonNulls,
    for (final track in [...device, ...loose])
      track.toTransientLocalTrack(unknownArtist: unknownArtist, addedAt: now),
  ], checked: checked);
});
