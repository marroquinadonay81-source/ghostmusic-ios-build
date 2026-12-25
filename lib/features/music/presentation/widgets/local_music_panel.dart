import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../services/local_media/device_audio_filter.dart';
import '../../../../services/local_media/local_media_providers.dart';
import '../../../../services/player/player_service.dart';
import '../../../sound/ghost_device_library.dart';
import '../../../sound/ghost_online_artwork.dart';
import '../../../sound/ghost_sound_widgets.dart';
import '../../domain/entities/device_audio_track.dart';
import '../providers/music_providers.dart';
import 'ghost_library_browser.dart';
import 'ghost_local_folders.dart';
import 'scrolled_under_tab_frame.dart';
import 'source_image.dart';

enum _LocalMusicRouteType { root, allSongs, folder }

class _LocalMusicRoute {
  const _LocalMusicRoute.root()
    : type = _LocalMusicRouteType.root,
      folderId = null;

  const _LocalMusicRoute.allSongs()
    : type = _LocalMusicRouteType.allSongs,
      folderId = null;

  const _LocalMusicRoute.folder(this.folderId)
    : type = _LocalMusicRouteType.folder;

  final _LocalMusicRouteType type;
  final String? folderId;
}

/// Lets the app shell consume Back inside Local before changing the root tab.
class LocalMusicNavigationController extends ChangeNotifier {
  _LocalMusicPanelState? _state;
  _LocalMusicRoute _route = const _LocalMusicRoute.root();

  bool get canPop =>
      _state?._canPop ?? _route.type != _LocalMusicRouteType.root;

  bool maybePop() {
    final state = _state;
    if (state != null) {
      return state._popRoute();
    }
    if (_route.type == _LocalMusicRouteType.root) {
      return false;
    }
    _route = const _LocalMusicRoute.root();
    notifyListeners();
    return true;
  }

  void _attach(_LocalMusicPanelState state) => _state = state;

  void _detach(_LocalMusicPanelState state) {
    if (identical(_state, state)) {
      _state = null;
    }
  }
}

/// Browses device audio without adding it to Ghost's Library.
class LocalMusicPanel extends ConsumerStatefulWidget {
  const LocalMusicPanel({
    required this.onOpenPlayer,
    this.navigationController,
    this.bottomContentPadding = 0,
    this.onBack,
    super.key,
  });

  /// Para regresar a la Biblioteca cuando se abrió desde ahí.
  final VoidCallback? onBack;

  final VoidCallback onOpenPlayer;
  final LocalMusicNavigationController? navigationController;
  final double bottomContentPadding;

  @override
  ConsumerState<LocalMusicPanel> createState() => _LocalMusicPanelState();
}

class _LocalMusicPanelState extends ConsumerState<LocalMusicPanel>
    with WidgetsBindingObserver {
  late _LocalMusicRoute _route;
  bool _catalogActionBusy = false;
  bool _askedFoldersThisSession = false;

  bool get _canPop => _route.type != _LocalMusicRouteType.root;

  @override
  void initState() {
    super.initState();
    _route =
        widget.navigationController?._route ?? const _LocalMusicRoute.root();
    widget.navigationController?._attach(this);
    if (AppPlatform.isIOS) {
      WidgetsBinding.instance.addObserver(this);
    }
    unawaited(GhostLocalFolders.instance.ensureLoaded());
  }

  /// La primera vez que hay música (al dar el permiso), pregunta qué
  /// carpetas mostrar.
  void _maybeAskFolders(List<DeviceAudioFolder> folders) {
    final store = GhostLocalFolders.instance;
    if (_askedFoldersThisSession || store.asked || folders.length < 2) return;
    _askedFoldersThisSession = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await store.ensureLoaded();
      if (!mounted || store.asked) return;
      unawaited(showGhostLocalFolderPicker(context, folders));
    });
  }

  @override
  void didUpdateWidget(covariant LocalMusicPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      oldWidget.navigationController,
      widget.navigationController,
    )) {
      oldWidget.navigationController?._detach(this);
      _route = widget.navigationController?._route ?? _route;
      widget.navigationController?._attach(this);
    }
  }

  @override
  void dispose() {
    if (AppPlatform.isIOS) {
      WidgetsBinding.instance.removeObserver(this);
    }
    widget.navigationController?._detach(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && AppPlatform.isIOS) {
      ref.invalidate(deviceAudioCatalogResultProvider);
    }
  }

  void _openRoute(_LocalMusicRoute route) {
    widget.navigationController?._route = route;
    setState(() => _route = route);
  }

  bool _popRoute() {
    if (!_canPop) return false;
    _openRoute(const _LocalMusicRoute.root());
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final settings = ref.watch(settingsControllerProvider);
    final settingsState = settings.value;
    if (settingsState == null) {
      return _LocalCatalogMessageFrame(
        title: strings.localTab,
        bottomContentPadding: widget.bottomContentPadding,
        loading: settings.isLoading,
        icon: Icons.sd_card_alert_rounded,
        message: strings.localMusicLoadError,
      );
    }

    final filters = settingsState.localMusicFilters;
    final query = DeviceAudioQuery(
      ghostRoot: settingsState.downloadDirectory,
      options: DeviceAudioFilterOptions(
        excludeWhatsAppAudio: filters.contains(
          LocalMusicFilter.hideWhatsAppAudio,
        ),
        excludeTelegramAudio: filters.contains(
          LocalMusicFilter.hideTelegramAudio,
        ),
        excludeAudioRecordings: filters.contains(
          LocalMusicFilter.hideAudioRecordings,
        ),
        excludeShortAudio: filters.contains(
          LocalMusicFilter.hideTracksUnder30Seconds,
        ),
      ),
    );
    final catalog = ref.watch(deviceAudioCatalogResultProvider(query));
    // Si una canción local que está en playlists cambió de ruta, se reenlaza.
    ref.listen(deviceAudioCatalogResultProvider(query), (previous, next) {
      final tracks = next.asData?.value.tracks;
      if (tracks != null && tracks.isNotEmpty) {
        unawaited(ghostRelinkDeviceTracks(ref, tracks));
      }
    });

    return catalog.when(
      loading: () => _LocalCatalogMessageFrame(
        title: strings.localTab,
        bottomContentPadding: widget.bottomContentPadding,
        loading: true,
        icon: Icons.folder_rounded,
        message: strings.localTab,
      ),
      error: (_, _) => _LocalCatalogMessageFrame(
        title: strings.localTab,
        bottomContentPadding: widget.bottomContentPadding,
        icon: Icons.sd_card_alert_rounded,
        message: strings.localMusicLoadError,
        actionLabel: strings.retry,
        onAction: () => ref.invalidate(deviceAudioCatalogResultProvider(query)),
      ),
      data: (result) {
        if (result.permissionRequired) {
          return _LocalPermissionView(
            bottomContentPadding: widget.bottomContentPadding,
            busy: _catalogActionBusy,
            openSettingsInstead: result.permissionRequiresSettings,
            onRequestPermission: () => _requestPermission(query),
          );
        }
        if (!result.isSupported) {
          return _LocalCatalogMessageFrame(
            title: strings.localTab,
            bottomContentPadding: widget.bottomContentPadding,
            icon: Icons.sd_card_alert_rounded,
            message: strings.localMusicEmptyBody,
          );
        }

        final allFolders = result.folders;
        _maybeAskFolders(allFolders);
        return ListenableBuilder(
          listenable: GhostLocalFolders.instance,
          builder: (context, _) {
        // Solo las carpetas que el usuario eligió (o todas).
        final tracks = GhostLocalFolders.instance.filterTracks(result.tracks);
        final folders = GhostLocalFolders.instance.filterFolders(allFolders);
        return switch (_route.type) {
          _LocalMusicRouteType.root => _LocalMusicRootView(
            bottomContentPadding: widget.bottomContentPadding,
            tracks: tracks,
            folders: folders,
            refreshBusy: _catalogActionBusy,
            onPickFolders: allFolders.isEmpty
                ? null
                : () => unawaited(showGhostLocalFolderPicker(context, allFolders)),
            filtering: GhostLocalFolders.instance.isFiltering,
            onBack: widget.onBack,
            onRefresh: () => _refresh(query),
            onOpenAll: tracks.isEmpty
                ? null
                : () => _openRoute(const _LocalMusicRoute.allSongs()),
            onOpenFolder: (folderId) =>
                _openRoute(_LocalMusicRoute.folder(folderId)),
          ),
          _LocalMusicRouteType.allSongs => _LocalTrackDetailView(
            bottomContentPadding: widget.bottomContentPadding,
            title: strings.allLocalSongs,
            tracks: tracks,
            queueSourceId: 'device-local:all',
            onBack: _popRoute,
            onOpenPlayer: widget.onOpenPlayer,
          ),
          _LocalMusicRouteType.folder => _buildFolderDetail(
            folders,
            widget.bottomContentPadding,
          ),
        };
          },
        );
      },
    );
  }

  Widget _buildFolderDetail(
    List<DeviceAudioFolder> folders,
    double bottomContentPadding,
  ) {
    final strings = ref.read(appStringsProvider);
    final folderId = _route.folderId;
    DeviceAudioFolder? folder;
    for (final item in folders) {
      if (item.id == folderId) {
        folder = item;
        break;
      }
    }
    return _LocalTrackDetailView(
      bottomContentPadding: bottomContentPadding,
      title: folder?.name ?? strings.localMusicFolders,
      tracks: folder?.tracks ?? const <DeviceAudioTrack>[],
      queueSourceId: 'device-local:folder:${folderId ?? 'unknown'}',
      onBack: _popRoute,
      onOpenPlayer: widget.onOpenPlayer,
    );
  }

  Future<void> _requestPermission(DeviceAudioQuery query) async {
    if (_catalogActionBusy) return;
    setState(() => _catalogActionBusy = true);
    try {
      await ref
          .read(deviceAudioCatalogProvider)
          .requestPermissionAndLoad(
            options: query.options,
            ghostRoot: query.ghostRoot,
          );
      ref.invalidate(deviceAudioCatalogResultProvider(query));
    } catch (_) {
      if (mounted) _showCatalogError();
    } finally {
      if (mounted) setState(() => _catalogActionBusy = false);
    }
  }

  Future<void> _refresh(DeviceAudioQuery query) async {
    if (_catalogActionBusy) return;
    setState(() => _catalogActionBusy = true);
    try {
      await ref
          .read(deviceAudioCatalogProvider)
          .refresh(options: query.options, ghostRoot: query.ghostRoot);
      ref.invalidate(deviceAudioCatalogResultProvider(query));
    } catch (_) {
      if (mounted) _showCatalogError();
    } finally {
      if (mounted) setState(() => _catalogActionBusy = false);
    }
  }

  void _showCatalogError() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(ref.read(appStringsProvider).localMusicLoadError),
        ),
      );
  }
}

class _LocalMusicRootView extends ConsumerWidget {
  const _LocalMusicRootView({
    required this.bottomContentPadding,
    required this.tracks,
    required this.folders,
    required this.refreshBusy,
    required this.onRefresh,
    required this.onOpenAll,
    required this.onOpenFolder,
    this.onPickFolders,
    this.filtering = false,
    this.onBack,
  });

  final VoidCallback? onBack;

  final double bottomContentPadding;
  final List<DeviceAudioTrack> tracks;
  final List<DeviceAudioFolder> folders;
  final VoidCallback? onPickFolders;
  final bool filtering;
  final bool refreshBusy;
  final VoidCallback onRefresh;
  final VoidCallback? onOpenAll;
  final ValueChanged<String> onOpenFolder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    return ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('local-tab-header-surface'),
      header: Row(
        children: [
          if (onBack != null)
            IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22),
            ),
          Expanded(
            child: Text(
              key: const ValueKey('local-tab-title'),
              strings.localTab,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: appTabTitleStyle(context),
            ),
          ),
          if (onPickFolders != null)
            IconButton(
              key: const ValueKey('local-pick-folders'),
              tooltip: 'Elegir carpetas',
              onPressed: onPickFolders,
              icon: Badge(
                isLabelVisible: filtering,
                smallSize: 8,
                child: const Icon(Icons.folder_special_rounded),
              ),
            ),
          IconButton(
            key: const ValueKey('local-refresh'),
            tooltip: strings.refresh,
            onPressed: refreshBusy ? null : onRefresh,
            icon: refreshBusy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
          ),
        ],
      ),
      scrollKey: const ValueKey('local-root-scroll'),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              6,
              appTabFirstSectionTopGap,
              6,
              0,
            ),
            child: _GhostLocalHero(
              key: const ValueKey('local-all-songs-entry'),
              title: strings.allLocalSongs,
              subtitle: strings.songCountWithDuration(
                tracks.length,
                sumKnownDurations(tracks.map((track) => track.duration)),
              ),
              onTap: onOpenAll,
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
        // Biblioteca ordenada: Canciones A-Z, Álbumes, Artistas y Recientes.
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: appTabTitleHorizontalPadding,
            ),
            child: AppSectionTitle('Tu biblioteca'),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 10)),
        SliverToBoxAdapter(
          child: GhostLibraryHub(deviceTracks: tracks, onImported: onRefresh),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: appTabTitleHorizontalPadding,
            ),
            child: AppSectionTitle(strings.localMusicFolders),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 10)),
        if (folders.isEmpty)
          SliverToBoxAdapter(
            child: _LocalEmptyState(
              title: strings.localMusicEmptyTitle,
              message: strings.localMusicEmptyBody,
            ),
          )
        else
          SliverList.separated(
            itemCount: folders.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final folder = folders[index];
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: _GhostLocalEntry(
                  key: ValueKey('local-folder-${folder.id}'),
                  index: index,
                  title: folder.name,
                  subtitle: strings.songCountWithDuration(
                    folder.tracks.length,
                    sumKnownDurations(
                      folder.tracks.map((track) => track.duration),
                    ),
                  ),
                  onTap: () => onOpenFolder(folder.id),
                ),
              );
            },
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomContentPadding + 24)),
      ],
    );
  }
}

class _LocalTrackDetailView extends ConsumerWidget {
  const _LocalTrackDetailView({
    required this.bottomContentPadding,
    required this.title,
    required this.tracks,
    required this.queueSourceId,
    required this.onBack,
    required this.onOpenPlayer,
  });

  final double bottomContentPadding;
  final String title;
  final List<DeviceAudioTrack> tracks;
  final String queueSourceId;
  final VoidCallback onBack;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final playback = ref.watch(
      playerControllerProvider.select(
        (value) => (
          trackId: value.value?.trackId,
          status: value.value?.status ?? PlayerStatus.idle,
        ),
      ),
    );
    final favoriteIds = ref.watch(favoriteTrackIdsProvider);
    return ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('local-detail-header-surface'),
      header: Row(
        children: [
          IconButton(
            key: const ValueKey('local-detail-back'),
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              key: const ValueKey('local-detail-title'),
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: appTabTitleStyle(context),
            ),
          ),
          IconButton.filled(
            key: const ValueKey('local-play-all'),
            tooltip: strings.playAll,
            onPressed: tracks.isEmpty
                ? null
                : () => _playTrack(context, ref, tracks.first),
            icon: const Icon(Icons.play_arrow_rounded),
          ),
        ],
      ),
      scrollKey: ValueKey('local-detail-scroll-$queueSourceId'),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              appTabTitleHorizontalPadding,
              appTabFirstSectionTopGap,
              appTabTitleHorizontalPadding,
              10,
            ),
            child: Text(
              strings.songCountWithDuration(
                tracks.length,
                sumKnownDurations(tracks.map((track) => track.duration)),
              ),
              style: appListCardSubtitleStyle(context),
            ),
          ),
        ),
        if (tracks.isEmpty)
          SliverToBoxAdapter(
            child: _LocalEmptyState(
              title: strings.localMusicEmptyTitle,
              message: strings.localMusicEmptyBody,
            ),
          )
        else
          SliverList.separated(
            itemCount: tracks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 7),
            itemBuilder: (context, index) {
              final track = tracks[index];
              final isCurrent = playback.trackId == track.id;
              final isPlaying =
                  isCurrent && playback.status == PlayerStatus.playing;
              final likeId = ghostDeviceLibraryId(track);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: _DeviceAudioTrackCard(
                  track: track,
                  isCurrent: isCurrent,
                  isPlaying: isPlaying,
                  playTooltip: strings.play,
                  pauseTooltip: strings.pause,
                  onTap: () => _openOrPlay(context, ref, track),
                  onPlayPause: () =>
                      _toggleOrPlay(context, ref, track, isCurrent, isPlaying),
                  // Favoritos / Agregar a playlist.
                  onMore: () =>
                      unawaited(showGhostDeviceTrackMenu(context, ref, track)),
                  liked: favoriteIds.contains(likeId),
                  onLike: () => unawaited(
                    ghostToggleLikeLocalTrack(
                      context,
                      ref,
                      track.toTransientLocalTrack(
                        unknownArtist: strings.unknownArtist,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomContentPadding + 24)),
      ],
    );
  }

  Future<void> _openOrPlay(
    BuildContext context,
    WidgetRef ref,
    DeviceAudioTrack track,
  ) async {
    final snapshot = ref.read(playerControllerProvider).value;
    if (snapshot?.trackId == track.id &&
        (snapshot?.status == PlayerStatus.loading ||
            snapshot?.status == PlayerStatus.playing ||
            snapshot?.status == PlayerStatus.paused)) {
      onOpenPlayer();
      return;
    }
    await _playTrack(context, ref, track);
  }

  Future<void> _toggleOrPlay(
    BuildContext context,
    WidgetRef ref,
    DeviceAudioTrack track,
    bool isCurrent,
    bool isPlaying,
  ) async {
    final player = ref.read(playerControllerProvider.notifier);
    if (isCurrent) {
      if (isPlaying) {
        await player.pause();
      } else {
        await player.resume();
      }
      return;
    }
    await _playTrack(context, ref, track);
  }

  Future<void> _playTrack(
    BuildContext context,
    WidgetRef ref,
    DeviceAudioTrack selected,
  ) async {
    final strings = ref.read(appStringsProvider);
    final addedAt = DateTime.now();
    final queue = tracks
        .map(
          (track) => track.toTransientLocalTrack(
            unknownArtist: strings.unknownArtist,
            addedAt: addedAt,
          ),
        )
        .toList(growable: false);
    final selectedTrack = queue.firstWhere((track) => track.id == selected.id);
    final playback = ref
        .read(playerControllerProvider.notifier)
        .playLocal(
          selectedTrack,
          queue: queue,
          // Avoid handing thousands of content URIs to the native backend.
          useNativeQueue: false,
          queueSourceId: queueSourceId,
        );
    onOpenPlayer();
    try {
      await playback;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(strings.error)));
      }
    }
  }
}

class _DeviceAudioTrackCard extends StatelessWidget {
  const _DeviceAudioTrackCard({
    required this.track,
    required this.isCurrent,
    required this.isPlaying,
    required this.playTooltip,
    required this.pauseTooltip,
    required this.onTap,
    required this.onPlayPause,
    this.onMore,
    this.liked = false,
    this.onLike,
  });

  final VoidCallback? onMore;
  final bool liked;
  final VoidCallback? onLike;
  final DeviceAudioTrack track;
  final bool isCurrent;
  final bool isPlaying;
  final String playTooltip;
  final String pauseTooltip;
  final VoidCallback onTap;
  final VoidCallback onPlayPause;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final artist = track.artist?.trim();
    final album = track.album?.trim();
    final metadata = <String>[
      if (artist != null && artist.isNotEmpty) artist,
      if (album != null && album.isNotEmpty) album,
      formatDuration(track.duration),
    ].join(' · ');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: BorderSide(
        color: isCurrent ? colors.primary : Colors.transparent,
        width: 1.5,
      ),
    );
    return SizedBox(
      child: Material(
        key: ValueKey('local-track-${track.id}'),
        color: dark ? const Color(0xFF1C1C1E) : colors.surfaceContainerHigh,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          minTileHeight: 72,
          minVerticalPadding: 7,
          contentPadding: const EdgeInsets.only(left: 12, right: 4),
          horizontalTitleGap: 10,
          onTap: onTap,
          onLongPress: onMore,
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox.square(
              dimension: 52,
              child: SourceImage(
                source: track.artworkSource,
                cacheWidth: 192,
                // Sin portada propia → se busca por internet.
                fallback: GhostOnlineArtFallback(
                  title: track.title,
                  artist: track.artist ?? '',
                  cacheWidth: 192,
                  child: Container(
                    color: colors.primary.withValues(alpha: 0.14),
                    child: Icon(
                      isCurrent
                          ? Icons.graphic_eq_rounded
                          : Icons.music_note_rounded,
                      color: colors.primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: appListCardTitleStyle(context).copyWith(
              fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w700,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                metadata,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: appListCardSubtitleStyle(context),
              ),
              const SizedBox(height: 4),
              GhostTrackQualityBadge.fromTitleArtist(
                trackId: track.id,
                title: track.title,
                artist: track.artist,
                compact: true,
              ),
            ],
          ),
          trailing: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onLike != null)
                  IconButton(
                    tooltip: liked
                        ? 'Quitar de Favoritos'
                        : 'Agregar a Favoritos',
                    visualDensity: VisualDensity.compact,
                    onPressed: onLike,
                    icon: Icon(
                      liked
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: liked ? colors.primary : null,
                    ),
                  ),
                if (onMore != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Más opciones',
                    onPressed: onMore,
                    icon: const Icon(Icons.more_vert_rounded),
                  ),
                IconButton.filled(
              key: ValueKey('local-track-play-${track.id}'),
              tooltip: isPlaying ? pauseTooltip : playTooltip,
              onPressed: onPlayPause,
              style: IconButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.onPrimary,
              ),
              icon: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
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

class _LocalPermissionView extends ConsumerWidget {
  const _LocalPermissionView({
    required this.bottomContentPadding,
    required this.busy,
    required this.openSettingsInstead,
    required this.onRequestPermission,
  });

  final double bottomContentPadding;
  final bool busy;
  final bool openSettingsInstead;
  final VoidCallback onRequestPermission;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    return ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('local-tab-header-surface'),
      header: Text(
        key: const ValueKey('local-tab-title'),
        strings.localTab,
        style: appTabTitleStyle(context),
      ),
      scrollKey: const ValueKey('local-permission-scroll'),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 24, 24, bottomContentPadding + 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.multitrack_audio_rounded,
                      size: 58,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 18),
                    Text(
                      strings.localMusicPermissionTitle,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      strings.localMusicPermissionBody,
                      textAlign: TextAlign.center,
                      style: appListCardSubtitleStyle(context),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      key: const ValueKey('local-request-permission'),
                      onPressed: busy ? null : onRequestPermission,
                      icon: busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.drive_folder_upload_rounded),
                      label: Text(
                        openSettingsInstead
                            ? strings.openSettings
                            : strings.allowMusicAccess,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LocalCatalogMessageFrame extends StatelessWidget {
  const _LocalCatalogMessageFrame({
    required this.title,
    required this.bottomContentPadding,
    required this.icon,
    required this.message,
    this.loading = false,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final double bottomContentPadding;
  final IconData icon;
  final String message;
  final bool loading;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('local-tab-header-surface'),
      header: Text(
        key: const ValueKey('local-tab-title'),
        title,
        style: appTabTitleStyle(context),
      ),
      scrollKey: const ValueKey('local-message-scroll'),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomContentPadding),
            child: Center(
              child: loading
                  ? const CircularProgressIndicator()
                  : _LocalEmptyState(
                      title: message,
                      message: '',
                      icon: icon,
                      actionLabel: actionLabel,
                      onAction: onAction,
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LocalEmptyState extends StatelessWidget {
  const _LocalEmptyState({
    required this.title,
    required this.message,
    this.icon = Icons.multitrack_audio_rounded,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 48,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: appListCardSubtitleStyle(context),
                ),
              ],
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Tarjeta grande "Todas las canciones" (diseño GhostMusic).
class _GhostLocalHero extends StatelessWidget {
  const _GhostLocalHero({
    required this.title,
    required this.subtitle,
    required this.onTap,
    super.key,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [accent, Color.lerp(accent, Colors.black, 0.55)!],
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.2),
                  ),
                  child: const Icon(
                    Icons.phone_iphone_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                  child: Icon(Icons.play_arrow_rounded, color: accent),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Carpeta de música (burbuja con círculo de color).
class _GhostLocalEntry extends StatelessWidget {
  const _GhostLocalEntry({
    required this.index,
    required this.title,
    required this.subtitle,
    required this.onTap,
    super.key,
  });

  final int index;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  static const _palette = <(Color, Color)>[
    (Color(0xFFFFB74D), Color(0xFFE65100)),
    (Color(0xFF64B5F6), Color(0xFF1565C0)),
    (Color(0xFF81C784), Color(0xFF2E7D32)),
    (Color(0xFFBA68C8), Color(0xFF6A1B9A)),
    (Color(0xFF4DD0E1), Color(0xFF00838F)),
    (Color(0xFFF06292), Color(0xFFAD1457)),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final (a, b) = _palette[index % _palette.length];
    return Material(
      color: dark ? const Color(0xFF1C1C1E) : theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [a, b]),
                ),
                child: const Icon(
                  Icons.folder_special_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: onSurface,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: onSurface.withValues(alpha: 0.55),
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: onSurface.withValues(alpha: 0.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

