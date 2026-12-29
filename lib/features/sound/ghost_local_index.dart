// Todo lo que hay en el equipo (descargas de GhostMusic + tus archivos), en
// un solo lugar. Código propio de GhostMusic.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  return folders.filterTracks(tracks);
});

/// Para saber si una canción de internet ya la tenés en un archivo.
final ghostLocalSongIndexProvider = Provider<GhostLocalSongIndex>((ref) {
  final downloads =
      ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[];
  final device = ref.watch(ghostDeviceTracksProvider);
  final unknownArtist = ref.watch(
    appStringsProvider.select((strings) => strings.unknownArtist),
  );
  final now = DateTime.now();
  return GhostLocalSongIndex([
    ...downloads.where((track) => !track.isExternal),
    for (final track in device)
      track.toTransientLocalTrack(unknownArtist: unknownArtist, addedAt: now),
  ]);
});
