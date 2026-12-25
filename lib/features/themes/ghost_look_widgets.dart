// Piezas de la apariencia GhostMusic para iPhone, Android y Linux.
// Código propio de GhostMusic.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/widgets/ghost_library_browser.dart';
import '../music/presentation/widgets/playlist_artwork.dart';
import '../music/presentation/widgets/playlist_artwork_mosaic.dart';
import '../music/presentation/widgets/source_image.dart';
import '../music/domain/entities/local_track.dart';
import '../personalize/ghost_personalize_page.dart';
import '../personalize/ghost_profile.dart';
import '../sound/ghost_online_artwork.dart';

/// Título grande de cada pestaña, con lo que haga falta y tu foto a la
/// derecha.
class GhostLookTitle extends StatelessWidget {
  const GhostLookTitle(this.title, {this.actions = const [], super.key});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              fontSize: 34,
              height: 1.15,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
        ),
        ...actions,
        const SizedBox(width: 6),
        GhostAvatar(
          size: 38,
          onTap: () => unawaited(openGhostPersonalizePage(context)),
        ),
      ],
    );
  }
}

/// Botones de un álbum o playlist: aleatorio, reproducir en grande y
/// descargar.
class GhostLookActions extends StatelessWidget {
  const GhostLookActions({
    required this.playLabel,
    required this.onPlay,
    required this.onShuffle,
    this.trailingIcon,
    this.trailingTooltip,
    this.trailingBusy = false,
    this.onTrailing,
    super.key,
  });

  final String playLabel;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;
  final IconData? trailingIcon;
  final String? trailingTooltip;
  final bool trailingBusy;
  final VoidCallback? onTrailing;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final surface = Theme.of(context).colorScheme.surface;
    Widget circle({
      required IconData icon,
      required String tooltip,
      required VoidCallback? onTap,
      bool busy = false,
    }) => IconButton(
      tooltip: tooltip,
      onPressed: busy ? null : onTap,
      style: IconButton.styleFrom(
        backgroundColor: onSurface.withValues(alpha: 0.1),
        disabledBackgroundColor: onSurface.withValues(alpha: 0.06),
        foregroundColor: onSurface,
        fixedSize: const Size.square(50),
        shape: const CircleBorder(),
      ),
      icon: busy
          ? SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: onSurface,
              ),
            )
          : Icon(icon, size: 24),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        circle(
          icon: Icons.shuffle_rounded,
          tooltip: 'Aleatorio',
          onTap: onShuffle,
        ),
        const SizedBox(width: 14),
        FilledButton.icon(
          onPressed: onPlay,
          style: FilledButton.styleFrom(
            backgroundColor: onSurface,
            foregroundColor: surface,
            minimumSize: const Size(164, 50),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 26),
          label: Text(playLabel),
        ),
        if (trailingIcon != null) ...[
          const SizedBox(width: 14),
          circle(
            icon: trailingIcon!,
            tooltip: trailingTooltip ?? '',
            onTap: onTrailing,
            busy: trailingBusy,
          ),
        ],
      ],
    );
  }
}

/// Algo de la cuadrícula de arriba de la Biblioteca.
class GhostLookPin {
  const GhostLookPin({
    required this.title,
    required this.onTap,
    this.sources = const [],
    this.image,
    this.icon = Icons.queue_music_rounded,
    this.circular = false,
    this.onLongPress,
  });

  final String title;
  final List<PlaylistArtworkSource> sources;
  final String? image;
  final IconData icon;
  final bool circular;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
}

class GhostLookPinGrid extends StatelessWidget {
  const GhostLookPinGrid({required this.pins, super.key});

  final List<GhostLookPin> pins;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 14.0;
        final columns = box.maxWidth < 560 ? 3 : 6;
        final size = ((box.maxWidth - gap * (columns - 1)) / columns)
            .floorToDouble();
        return Wrap(
          spacing: gap,
          runSpacing: 16,
          children: [for (final pin in pins) _tile(context, pin, size)],
        );
      },
    );
  }

  Widget _tile(BuildContext context, GhostLookPin pin, double size) {
    final scheme = Theme.of(context).colorScheme;
    final fallback = ColoredBox(
      color: scheme.primary.withValues(alpha: 0.14),
      child: Icon(pin.icon, color: scheme.primary, size: size * 0.36),
    );
    final Widget art = pin.sources.isNotEmpty
        ? PlaylistArtworkMosaic(sources: pin.sources, size: size, borderRadius: 0)
        : pin.image != null
        ? SourceImage(source: pin.image, cacheWidth: 360, fallback: fallback)
        : fallback;
    return SizedBox(
      width: size,
      child: Semantics(
        button: true,
        label: pin.title,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: pin.onTap,
          onLongPress: pin.onLongPress,
          child: Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(
                  pin.circular ? size / 2 : 10,
                ),
                child: SizedBox.square(dimension: size, child: art),
              ),
              const SizedBox(height: 7),
              Text(
                pin.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fila de la Biblioteca: ícono de color, nombre, flechita y rayita abajo.
class GhostLookRow extends StatelessWidget {
  const GhostLookRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.detail,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final soft = scheme.onSurface.withValues(alpha: 0.45);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(left: 20),
          child: Row(
            children: [
              SizedBox(
                width: 46,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(icon, size: 27, color: scheme.primary),
                ),
              ),
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 54),
                  padding: const EdgeInsets.only(right: 16),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: 0.6,
                        color: scheme.onSurface.withValues(alpha: 0.16),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      if (detail != null)
                        Text(
                          detail!,
                          style: TextStyle(fontSize: 14.5, color: soft),
                        ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded, size: 24, color: soft),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Agregadas hace poco": portadas grandes de dos en dos.
class GhostLookRecentGrid extends ConsumerWidget {
  const GhostLookRecentGrid({required this.tracks, super.key});

  final List<LocalTrack> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 230,
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
          childAspectRatio: 0.77,
        ),
        itemCount: tracks.length,
        itemBuilder: (context, index) {
          final track = tracks[index];
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(
              ghostPlayFromLibrary(
                context,
                ref,
                tracks,
                track,
                'ghost-lib:recent',
              ),
            ),
            onLongPress: () =>
                unawaited(ghostLibrarySongMenu(context, ref, track)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SourceImage(
                      source: ghostLibArt(track),
                      cacheWidth: 480,
                      fallback: GhostOnlineArtFallback(
                        title: track.title,
                        artist: track.artist,
                        cacheWidth: 480,
                        child: ColoredBox(
                          color: scheme.primary.withValues(alpha: 0.14),
                          child: Icon(
                            Icons.music_note_rounded,
                            color: scheme.primary,
                            size: 48,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, color: scheme.onSurface),
                ),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
