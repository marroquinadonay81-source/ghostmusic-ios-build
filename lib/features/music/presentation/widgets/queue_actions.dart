import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_dialog.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/track_info.dart';
import '../providers/music_providers.dart';
import 'playlist_picker_dialog.dart';

/// "Reproducir a continuación" / "Agregar a la cola" (como en Spotify).
/// Avisa con un mensajito abajo.
Future<void> ghostEnqueue(
  BuildContext context,
  WidgetRef ref, {
  List<TrackInfo> remote = const <TrackInfo>[],
  List<LocalTrack> local = const <LocalTrack>[],
  required bool playNext,
}) async {
  final strings = ref.read(appStringsProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final count = remote.length + local.length;
  if (count == 0) return;
  unawaited(HapticFeedback.lightImpact());
  String text;
  try {
    final queued = await ref
        .read(playerControllerProvider.notifier)
        .enqueueTracks(remote: remote, local: local, playNext: playNext);
    if (!queued) {
      text = strings.choose('Reproduciendo', 'Playing');
    } else if (playNext) {
      text = count == 1
          ? strings.choose('Sonará a continuación', 'Playing next')
          : strings.choose(
              '$count canciones sonarán a continuación',
              '$count songs playing next',
            );
    } else {
      text = count == 1
          ? strings.choose('Agregada a la cola', 'Added to queue')
          : strings.choose(
              '$count canciones agregadas a la cola',
              '$count songs added to queue',
            );
    }
  } catch (_) {
    text = strings.choose(
      'No se pudo agregar a la cola',
      'Could not add to queue',
    );
  }
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
}

/// Textos e íconos de las dos opciones de cola en los menús ⋯.
String ghostPlayNextLabel(AppStrings strings) =>
    strings.choose('Reproducir a continuación', 'Play next');
String ghostAddToQueueLabel(AppStrings strings) =>
    strings.choose('Agregar a la cola', 'Add to queue');
const IconData ghostPlayNextIcon = Icons.playlist_play_rounded;
const IconData ghostAddToQueueIcon = Icons.queue_music_rounded;

/// Deslizar una canción: hacia la derecha la agrega a la cola, hacia la
/// izquierda la pone a continuación. La fila regresa a su lugar.
class GhostQueueSwipe extends StatelessWidget {
  const GhostQueueSwipe({
    required this.swipeKey,
    required this.onAddToQueue,
    required this.onPlayNext,
    required this.child,
    this.enabled = true,
    super.key,
  });

  final Key swipeKey;
  final VoidCallback onAddToQueue;
  final VoidCallback onPlayNext;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Consumer(
      builder: (context, ref, child) {
        final strings = ref.watch(appStringsProvider);
        return Dismissible(
          key: swipeKey,
          dismissThresholds: const <DismissDirection, double>{
            DismissDirection.startToEnd: 0.28,
            DismissDirection.endToStart: 0.28,
          },
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              onAddToQueue();
            } else {
              onPlayNext();
            }
            // La canción no se quita de la lista.
            return false;
          },
          background: _SwipeHint(
            alignment: Alignment.centerLeft,
            icon: ghostAddToQueueIcon,
            label: ghostAddToQueueLabel(strings),
          ),
          secondaryBackground: _SwipeHint(
            alignment: Alignment.centerRight,
            icon: ghostPlayNextIcon,
            label: ghostPlayNextLabel(strings),
          ),
          child: child!,
        );
      },
      child: child,
    );
  }
}

class _SwipeHint extends StatelessWidget {
  const _SwipeHint({
    required this.alignment,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final left = alignment == Alignment.centerLeft;
    final content = <Widget>[
      Icon(icon, color: Colors.white),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ];
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: alignment,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: left ? content : content.reversed.toList(),
      ),
    );
  }
}

/// Botón "+" / "Añadir a playlist": elegir una o varias playlists (o crear
/// una nueva ahí mismo) y agregar la canción a todas.
/// [remote] para canciones de internet, [localTrackId] para descargadas.
Future<void> ghostAddToPlaylists(
  BuildContext context,
  WidgetRef ref, {
  TrackInfo? remote,
  String? localTrackId,
}) async {
  final strings = ref.read(appStringsProvider);
  final playlists = (await ref.read(playlistsControllerProvider.future))
      .where((playlist) => !playlist.isFavorites)
      .toList(growable: false);
  final localTracks = await ref.read(libraryRepositoryProvider).getLocalTracks();
  final catalogPlaylists = await ref.read(catalogPlaylistsProvider.future);
  if (!context.mounted) return;

  Future<Playlist?> createPlaylist() async {
    final name = await showAppDialog<String>(
      context: context,
      builder: (context) => CreatePlaylistDialog(strings: strings),
    );
    if (name == null || name.trim().isEmpty) return null;
    return ref.read(playlistsControllerProvider.notifier).create(name.trim());
  }

  final ids = await showAppDialog<List<String>>(
    context: context,
    builder: (context) => MultiPlaylistPickerDialog(
      title: strings.choosePlaylist,
      playlists: playlists,
      tracks: localTracks,
      catalogPlaylists: catalogPlaylists,
      strings: strings,
      onCreatePlaylist: createPlaylist,
    ),
  );
  if (ids == null || ids.isEmpty || !context.mounted) return;

  final messenger = ScaffoldMessenger.maybeOf(context);
  final controller = ref.read(playlistsControllerProvider.notifier);
  var added = 0;
  Object? failure;
  for (final id in ids) {
    try {
      if (remote != null) {
        final entry = await controller.addRemoteTrackToPlaylist(id, remote);
        if (entry != null) added++;
      } else if (localTrackId != null) {
        await controller.addTrackToPlaylist(id, localTrackId);
        added++;
      }
    } catch (error) {
      failure = error;
    }
  }
  final text = added == 0
      ? (failure?.toString() ?? strings.homeCollectionLoadError)
      : added == 1
      ? strings.songAddedToPlaylist
      : strings.choose(
          'Agregada a $added playlists',
          'Added to $added playlists',
        );
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
