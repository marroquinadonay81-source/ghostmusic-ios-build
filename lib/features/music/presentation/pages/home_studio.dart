part of 'home_page.dart';

// PC, apariencia "GhostMusic": menú a la izquierda (inicio, biblioteca y tus
// playlists), el reproductor arriba y el contenido en el resto. Diseño y
// código propios de GhostMusic.

enum _StudioItem {
  explore,
  radio,
  recent,
  artists,
  albums,
  songs,
}

Color _studioSidebarColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF232325)
    : const Color(0xFFF6F6F7);

Color _studioContentColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF1B1B1D)
    : const Color(0xFFFFFFFF);

Color _studioLine(BuildContext context) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.1);

/// Página de la Biblioteca que se abre desde el menú.
class _StudioLibraryPage extends ConsumerWidget {
  const _StudioLibraryPage(this.item);

  final _StudioItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final downloads =
        ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[];
    final savedState = ref.watch(ghostSavedCatalogProvider);
    final directory = ref.watch(
      settingsControllerProvider.select((s) => s.value?.downloadDirectory),
    );
    final device = directory == null
        ? const <DeviceAudioTrack>[]
        : (ref
                  .watch(
                    deviceAudioCatalogResultProvider(
                      DeviceAudioQuery(ghostRoot: directory),
                    ),
                  )
                  .value
                  ?.tracks ??
              const <DeviceAudioTrack>[]);
    final library = GhostLibrary.build(
      GhostLocalFolders.instance.filterTracks(device),
      downloads,
      strings.unknownArtist,
      saved: savedState.value ?? const <LocalTrack>[],
    );
    final (title, count) = switch (item) {
      _StudioItem.artists => ('Artistas', library.artists.length),
      _StudioItem.albums => ('Álbumes', library.albums.length),
      _StudioItem.recent => ('Agregadas hace poco', library.recent.length),
      _ => ('Canciones', library.songs.length),
    };
    if (count == 0) {
      return _StudioEmptyLibrary(
        title: title,
        loading: savedState.isLoading,
        message: item == _StudioItem.albums && library.songs.isNotEmpty
            ? 'Tus canciones guardadas no dicen de qué álbum son. '
                  'Aquí salen las que sí lo traen.'
            : 'Dale Me gusta a una canción o metela en una playlist y te '
                  'sale aquí.',
      );
    }
    // Si guardás o quitás algo, la página se arma otra vez.
    final key = ValueKey('${item.name}:$count');
    return switch (item) {
      _StudioItem.artists => GhostLibArtistsPage(key: key, library: library),
      _StudioItem.albums => GhostLibAlbumsPage(key: key, library: library),
      _StudioItem.recent => GhostLibTrackListPage(
        key: key,
        title: 'Agregadas hace poco',
        tracks: library.recent.take(200).toList(),
        sourceId: 'ghost-lib:recent',
      ),
      _ => GhostLibSongsPage(key: key, library: library),
    };
  }
}

class _StudioEmptyLibrary extends StatelessWidget {
  const _StudioEmptyLibrary({
    required this.title,
    required this.message,
    required this.loading,
  });

  final String title;
  final String message;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Center(
        child: loading
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.library_music_outlined,
                      size: 54,
                      color: scheme.onSurface.withValues(alpha: 0.35),
                    ),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: Text(
                        message,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 15,
                          color: scheme.onSurface.withValues(alpha: 0.65),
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

class _StudioSidebar extends ConsumerStatefulWidget {
  const _StudioSidebar({
    required this.selectedIndex,
    required this.section,
    required this.homeIndex,
    required this.searchIndex,
    required this.localIndex,
    required this.libraryIndex,
    required this.settingsIndex,
    required this.onDestination,
    required this.onItem,
    required this.onPlaylist,
    required this.onSearch,
  });

  final int selectedIndex;

  /// Lo que está abierto desde el menú (null = una de las pestañas).
  final String? section;
  final int homeIndex;
  final int searchIndex;
  final int localIndex;
  final int libraryIndex;
  final int settingsIndex;
  final ValueChanged<int> onDestination;
  final ValueChanged<_StudioItem> onItem;
  final ValueChanged<String> onPlaylist;
  final ValueChanged<String> onSearch;

  @override
  ConsumerState<_StudioSidebar> createState() => _StudioSidebarState();
}

class _StudioSidebarState extends ConsumerState<_StudioSidebar> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final scheme = Theme.of(context).colorScheme;
    final playlists =
        ref.watch(playlistsControllerProvider).value ?? const <Playlist>[];
    final pinned = ref.watch(pinnedPlaylistsProvider);
    final visible = playlists.where((p) => p.deletedAt == null).toList();
    int rank(Playlist playlist) {
      if (playlist.isFavorites) return -1;
      final index = pinned.indexOf(playlist.id);
      return index < 0 ? pinned.length : index;
    }

    // Me gusta, las fijadas y luego las demás, en su orden.
    final ordered = visible.indexed.toList()
      ..sort((a, b) {
        final byRank = rank(a.$2).compareTo(rank(b.$2));
        return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
      });

    bool tab(int index) =>
        widget.section == null && widget.selectedIndex == index;
    Widget item(_StudioItem value, IconData icon, String label) => _StudioRow(
      icon: icon,
      label: label,
      selected: widget.section == value.name,
      onTap: () => widget.onItem(value),
    );

    return Container(
      width: 232,
      decoration: BoxDecoration(
        color: _studioSidebarColor(context),
        border: Border(right: BorderSide(color: _studioLine(context))),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 16, 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => openGhostPersonalizePage(context),
                child: Row(
                  children: [
                    const GhostAppLogo(size: 28),
                    const SizedBox(width: 8),
                    Text(
                      AppConstants.appName,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Material(
                type: MaterialType.transparency,
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  textAlignVertical: TextAlignVertical.center,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    color: scheme.onSurface,
                  ),
                  onSubmitted: (value) {
                    final query = value.trim();
                    if (query.isNotEmpty) widget.onSearch(query);
                  },
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: _studioContentColor(context),
                    // El alto lo da este relleno: queda de unos 44.
                    contentPadding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                    hintText: strings.search,
                    hintStyle: TextStyle(
                      fontSize: 15,
                      height: 1.3,
                      color: scheme.onSurface.withValues(alpha: 0.45),
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 22,
                      color: scheme.primary,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 42,
                      minHeight: 44,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: _studioLine(context)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: scheme.primary, width: 1.5),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                children: [
                  _StudioRow(
                    icon: Icons.home_outlined,
                    label: strings.home,
                    selected: tab(widget.homeIndex),
                    onTap: () => widget.onDestination(widget.homeIndex),
                  ),
                  item(_StudioItem.explore, Icons.grid_view_rounded, 'Novedades'),
                  item(_StudioItem.radio, Icons.sensors_rounded, 'Radio'),
                  _StudioLabel(strings.library),
                  item(
                    _StudioItem.recent,
                    Icons.schedule_rounded,
                    'Agregadas hace poco',
                  ),
                  item(_StudioItem.artists, Icons.mic_none_rounded, 'Artistas'),
                  item(_StudioItem.albums, Icons.album_outlined, 'Álbumes'),
                  item(_StudioItem.songs, Icons.music_note_rounded, 'Canciones'),
                  _StudioRow(
                    icon: Icons.download_for_offline_outlined,
                    label: strings.localTab,
                    selected: tab(widget.localIndex),
                    onTap: () => widget.onDestination(widget.localIndex),
                  ),
                  const _StudioLabel('Playlists'),
                  _StudioRow(
                    icon: Icons.apps_rounded,
                    label: 'Todas las playlists',
                    selected: tab(widget.libraryIndex),
                    onTap: () => widget.onDestination(widget.libraryIndex),
                  ),
                  for (final (_, playlist) in ordered)
                    _StudioRow(
                      icon: playlist.isFavorites
                          ? Icons.star_outline_rounded
                          : pinned.contains(playlist.id)
                          ? Icons.push_pin_outlined
                          : Icons.queue_music_rounded,
                      label: playlist.isFavorites
                          ? 'Me gusta'
                          : playlist.name,
                      selected: widget.section == 'playlist:${playlist.id}',
                      onTap: () => widget.onPlaylist(playlist.id),
                    ),
                ],
              ),
            ),
            Container(height: 1, color: _studioLine(context)),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: _StudioRow(
                icon: Icons.settings_outlined,
                label: strings.settings,
                selected: tab(widget.settingsIndex),
                onTap: () => widget.onDestination(widget.settingsIndex),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudioLabel extends StatelessWidget {
  const _StudioLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(9, 16, 8, 5),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
      ),
    ),
  );
}

class _StudioRow extends StatelessWidget {
  const _StudioRow({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Material(
        color: selected
            ? scheme.onSurface.withValues(alpha: 0.09)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: scheme.onSurface.withValues(alpha: 0.05),
          child: Container(
            height: 31,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(
              children: [
                Icon(icon, size: 18, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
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

/// El reproductor de arriba.
class _StudioPlayerBar extends ConsumerWidget {
  const _StudioPlayerBar({
    required this.queueOpen,
    required this.onToggleQueue,
    required this.onOpenPlayer,
    required this.onOpenLyrics,
  });

  final bool queueOpen;
  final VoidCallback onToggleQueue;
  final VoidCallback onOpenPlayer;
  final VoidCallback onOpenLyrics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          playing: snapshot?.status == PlayerStatus.playing,
          loading: snapshot?.status == PlayerStatus.loading,
          shuffle: snapshot?.shuffleEnabled ?? false,
          repeat: snapshot?.repeatMode ?? PlaybackRepeatMode.off,
          hasSong: (snapshot?.title ?? '').isNotEmpty,
        );
      }),
    );
    final controller = ref.read(playerControllerProvider.notifier);
    final soft = scheme.onSurface.withValues(alpha: 0.6);
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: _studioContentColor(context),
        border: Border(bottom: BorderSide(color: _studioLine(context))),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            _StudioIcon(
              tooltip: 'Aleatorio',
              icon: Icons.shuffle_rounded,
              size: 18,
              color: state.shuffle ? scheme.primary : soft,
              onTap: controller.toggleShuffle,
            ),
            _StudioIcon(
              tooltip: 'Anterior',
              icon: Icons.fast_rewind_rounded,
              size: 25,
              color: soft,
              onTap: () => unawaited(controller.playPrevious()),
            ),
            _StudioIcon(
              tooltip: state.playing ? 'Pausar' : 'Reproducir',
              icon: state.playing || state.loading
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              size: 31,
              color: scheme.onSurface.withValues(alpha: 0.75),
              onTap: () => unawaited(controller.togglePlayPause()),
            ),
            _StudioIcon(
              tooltip: 'Siguiente',
              icon: Icons.fast_forward_rounded,
              size: 25,
              color: soft,
              onTap: () => unawaited(controller.playNext()),
            ),
            _StudioIcon(
              tooltip: 'Repetir',
              icon: state.repeat == PlaybackRepeatMode.one
                  ? Icons.repeat_one_rounded
                  : Icons.repeat_rounded,
              size: 18,
              color: state.repeat == PlaybackRepeatMode.off
                  ? soft
                  : scheme.primary,
              onTap: controller.cycleRepeatMode,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: _StudioNowPlaying(onOpenPlayer: onOpenPlayer),
                ),
              ),
            ),
            const SizedBox(width: 12),
            const _StudioVolume(),
            const SizedBox(width: 6),
            _StudioIcon(
              tooltip: strings.lyrics,
              icon: Icons.lyrics_outlined,
              size: 19,
              color: soft,
              onTap: state.hasSong ? onOpenLyrics : null,
            ),
            _StudioIcon(
              tooltip: 'Cola',
              icon: Icons.format_list_bulleted_rounded,
              size: 20,
              color: queueOpen ? scheme.primary : soft,
              onTap: onToggleQueue,
            ),
            if (GhostMiniWindow.supported)
              _StudioIcon(
                tooltip: 'Mini reproductor',
                icon: Icons.picture_in_picture_alt_rounded,
                size: 18,
                color: soft,
                onTap: () => unawaited(GhostMiniWindow.open()),
              ),
            const YouTubeMusicAccountButton(),
          ],
        ),
      ),
    );
  }
}

class _StudioIcon extends StatelessWidget {
  const _StudioIcon({
    required this.tooltip,
    required this.icon,
    required this.size,
    required this.color,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final double size;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkResponse(
      onTap: onTap,
      radius: 19,
      child: SizedBox(
        width: 34,
        height: 38,
        child: Icon(icon, size: size, color: color),
      ),
    ),
  );
}

/// Carátula, canción, artista y la barrita de avance, todo en un cuadro.
class _StudioNowPlaying extends ConsumerStatefulWidget {
  const _StudioNowPlaying({required this.onOpenPlayer});

  final VoidCallback onOpenPlayer;

  @override
  ConsumerState<_StudioNowPlaying> createState() => _StudioNowPlayingState();
}

class _StudioNowPlayingState extends ConsumerState<_StudioNowPlaying> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final song = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          title: snapshot?.title ?? '',
          artist: snapshot?.artist ?? '',
          trackId: snapshot?.trackId,
          sourceUrl: snapshot?.sourceUrl,
          thumbnail: snapshot?.thumbnailUrl,
        );
      }),
    );
    LocalTrack? local;
    for (final track
        in ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[]) {
      if (track.id == song.trackId ||
          (song.sourceUrl != null && track.sourceUrl == song.sourceUrl)) {
        local = track;
        break;
      }
    }
    final favorites = ref.watch(favoriteTrackIdsProvider);
    final favorite =
        favorites.contains(song.trackId) ||
        (local != null && favorites.contains(local.id));
    final localArt = local == null
        ? null
        : preferredLocalTrackArtworkSource(local);
    final empty = song.title.isEmpty;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: _studioSidebarColor(context),
          border: Border.all(color: _studioLine(context)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: empty
            ? const Center(child: GhostAppLogo(size: 28))
            : Row(
                children: [
                  Tooltip(
                    message: 'Abrir el reproductor',
                    child: InkWell(
                      onTap: widget.onOpenPlayer,
                      child: SizedBox.square(
                        dimension: 44,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            SourceImage(
                              source: localArt?.source ?? song.thumbnail,
                              fallbackSource:
                                  localArt?.fallbackSource ?? song.thumbnail,
                              cacheWidth: 160,
                              fallback: const _HomeImageFallback(
                                icon: Icons.music_note_rounded,
                              ),
                            ),
                            if (_hover)
                              const ColoredBox(
                                color: Color(0x73000000),
                                child: Icon(
                                  Icons.open_in_full_rounded,
                                  size: 17,
                                  color: Colors.white,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InkWell(
                            onTap: widget.onOpenPlayer,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(36, 4, 36, 0),
                              child: Column(
                                children: [
                                  Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: scheme.onSurface,
                                      fontSize: 12.5,
                                      height: 1.25,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: scheme.primary,
                                      fontSize: 11.5,
                                      height: 1.25,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          right: 0,
                          child: Tooltip(
                            message: 'Me gusta',
                            child: InkResponse(
                              radius: 15,
                              onTap: () =>
                                  unawaited(ref
                                      .read(playerControllerProvider.notifier)
                                      .toggleCurrentFavorite()),
                              child: SizedBox.square(
                                dimension: 30,
                                child: Icon(
                                  favorite
                                      ? Icons.star_rounded
                                      : Icons.star_outline_rounded,
                                  size: 17,
                                  color: favorite
                                      ? scheme.primary
                                      : scheme.onSurface.withValues(alpha: 0.5),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _StudioTimeline(expanded: _hover),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _StudioTimeline extends ConsumerStatefulWidget {
  const _StudioTimeline({required this.expanded});

  final bool expanded;

  @override
  ConsumerState<_StudioTimeline> createState() => _StudioTimelineState();
}

class _StudioTimelineState extends ConsumerState<_StudioTimeline> {
  double? _scrub;

  static String _clock(int milliseconds) {
    final total = milliseconds < 0 ? 0 : milliseconds ~/ 1000;
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }

  void _seek(int total) {
    final fraction = _scrub;
    if (fraction == null || total <= 0) return;
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .seek(Duration(milliseconds: (fraction * total).round()))
          .whenComplete(() {
            if (mounted) setState(() => _scrub = null);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final time = ref.watch(
      playerControllerProvider.select(
        (player) => (
          position: player.value?.position.inMilliseconds ?? 0,
          duration: player.value?.duration?.inMilliseconds ?? 0,
        ),
      ),
    );
    final total = time.duration;
    final fraction =
        _scrub ??
        (total <= 0 ? 0.0 : (time.position / total).clamp(0.0, 1.0).toDouble());
    final showTimes = widget.expanded || _scrub != null;
    final now = (fraction * total).round();
    final style = TextStyle(
      fontSize: 9.5,
      color: scheme.onSurface.withValues(alpha: 0.55),
    );
    return LayoutBuilder(
      builder: (context, box) {
        double at(double x) => (x / box.maxWidth).clamp(0.0, 1.0).toDouble();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => setState(() => _scrub = at(d.localPosition.dx)),
          onTapUp: (_) => _seek(total),
          onTapCancel: () => setState(() => _scrub = null),
          onHorizontalDragStart: (d) =>
              setState(() => _scrub = at(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) =>
              setState(() => _scrub = at(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => _seek(total),
          onHorizontalDragCancel: () => setState(() => _scrub = null),
          child: SizedBox(
            height: 14,
            child: Stack(
              alignment: Alignment.bottomLeft,
              children: [
                if (showTimes) ...[
                  Positioned(
                    left: 5,
                    top: 0,
                    child: Text(_clock(now), style: style),
                  ),
                  Positioned(
                    right: 5,
                    top: 0,
                    child: Text('-${_clock(total - now)}', style: style),
                  ),
                ],
                Container(
                  height: showTimes ? 3 : 2,
                  color: scheme.onSurface.withValues(alpha: 0.14),
                ),
                Container(
                  height: showTimes ? 3 : 2,
                  width: box.maxWidth * fraction,
                  color: showTimes
                      ? scheme.primary
                      : scheme.onSurface.withValues(alpha: 0.5),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StudioVolume extends ConsumerWidget {
  const _StudioVolume();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final songVolume = ref.watch(
      playerControllerProvider.select((player) => player.value?.volume ?? 1.0),
    );
    void change(double value) => unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .setVolume(value.clamp(0.0, 1.0).toDouble()),
    );
    return ValueListenableBuilder<double?>(
      valueListenable: GhostVideoAudio.volume,
      builder: (context, videoVolume, _) {
        final value = (videoVolume ?? songVolume).clamp(0.0, 1.0).toDouble();
        return Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              change(value + (event.scrollDelta.dy > 0 ? -0.05 : 0.05));
            }
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                value <= 0.001
                    ? Icons.volume_off_rounded
                    : Icons.volume_down_rounded,
                size: 17,
                color: scheme.onSurface.withValues(alpha: 0.5),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 84,
                height: 24,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: scheme.onSurface.withValues(alpha: 0.45),
                    inactiveTrackColor: scheme.onSurface.withValues(
                      alpha: 0.14,
                    ),
                    thumbColor: Colors.white,
                    overlayShape: SliderComponentShape.noOverlay,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6.5,
                      elevation: 2,
                    ),
                  ),
                  child: Slider(value: value, onChanged: change),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Título del Inicio.
class _StudioHomeHeader extends StatelessWidget {
  const _StudioHomeHeader({
    required this.title,
    required this.refreshing,
    required this.onRefresh,
    required this.onShuffle,
  });

  final String title;
  final bool refreshing;
  final VoidCallback onRefresh;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final soft = scheme.onSurface.withValues(alpha: 0.6);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_bitGutter, 24, 16, 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 32,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
              ),
            ),
          ),
          _StudioIcon(
            tooltip: 'Música al azar',
            icon: Icons.casino_outlined,
            size: 20,
            color: soft,
            onTap: onShuffle,
          ),
          _StudioIcon(
            tooltip: 'Recap ${DateTime.now().year}',
            icon: Icons.replay_rounded,
            size: 20,
            color: soft,
            onTap: () => openGhostStats(context),
          ),
          _StudioIcon(
            tooltip: 'Refrescar',
            icon: Icons.refresh_rounded,
            size: 20,
            color: refreshing ? soft.withValues(alpha: 0.25) : soft,
            onTap: refreshing ? null : onRefresh,
          ),
        ],
      ),
    );
  }
}

/// "Lo mejor para vos": tarjetas altas con el motivo arriba y una franja
/// abajo con los colores de la portada.
class _StudioTopPicks extends ConsumerWidget {
  const _StudioTopPicks({
    required this.sections,
    required this.libraryTracks,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final List<HomeRecommendationSection> sections;
  final List<LocalTrack> libraryTracks;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picks = _BitTopPicks(
      sections: sections,
      libraryTracks: libraryTracks,
      onOpenPlayer: onOpenPlayer,
      onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
    )._picks(context, ref);
    if (picks.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 30),
      child: LayoutBuilder(
        builder: (context, box) {
          // En el celular se ve una tarjeta grande y se asoma la siguiente.
          final width = box.maxWidth < 600
              ? (box.maxWidth * 0.64).clamp(200.0, 280.0).toDouble()
              : ((box.maxWidth - _bitGutter * 2 - 14 * 3) / 4)
                    .clamp(168.0, 250.0)
                    .toDouble();
          final height = width * 1.31;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _BitSectionHeader('Lo mejor para vos'),
              SizedBox(
                height: height + 24,
                child: HorizontalShelfScroll(
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(
                      horizontal: _bitGutter,
                    ),
                    scrollDirection: Axis.horizontal,
                    itemCount: picks.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) => _StudioPickCard(
                      pick: picks[index],
                      width: width,
                      height: height,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StudioPickCard extends StatelessWidget {
  const _StudioPickCard({
    required this.pick,
    required this.width,
    required this.height,
  });

  final _BitPick pick;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final footer = height - width;
    Widget art({int cacheWidth = 512}) => SourceImage(
      source: pick.artwork,
      cacheWidth: cacheWidth,
      fallback: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [scheme.primary, scheme.tertiary],
          ),
        ),
        child: const Center(
          child: Icon(Icons.music_note_rounded, color: Colors.white54, size: 44),
        ),
      ),
    );
    final subtitle = pick.subtitle ?? '';
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 24,
            child: Text(
              pick.eyebrow,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          SizedBox(
            width: width,
            height: height,
            child: RepaintBoundary(
              child: Material(
                color: Colors.black,
                elevation: 2,
                shadowColor: Colors.black45,
                borderRadius: BorderRadius.circular(9),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: footer,
                      child: ClipRect(
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(
                            sigmaX: 26,
                            sigmaY: 26,
                            tileMode: TileMode.clamp,
                          ),
                          child: art(cacheWidth: 96),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: width,
                      child: art(),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: footer,
                      child: Container(
                        color: const Color(0x66000000),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text.rich(
                          TextSpan(
                            text: pick.title,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                            children: [
                              if (subtitle.isNotEmpty)
                                TextSpan(
                                  text: '\n$subtitle',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ),
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: pick.onTap,
                        hoverColor: const Color(0x1F000000),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Escuchado recientemente" en portadas cuadradas.
class _StudioRecentShelf extends StatelessWidget {
  const _StudioRecentShelf({
    required this.tracks,
    required this.onTrackSelected,
  });

  final List<LocalTrack> tracks;
  final void Function(LocalTrack track, List<LocalTrack> queue) onTrackSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = ((box.maxWidth - _bitGutter * 2 - 14 * 4) / 5)
              .clamp(128.0, 190.0)
              .toDouble();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _BitSectionHeader('Escuchado recientemente'),
              SizedBox(
                height: _homeShelfHeight(
                  context,
                  cardWidth: width,
                  minimumHeight: width + 58,
                ),
                child: HorizontalShelfScroll(
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(
                      horizontal: _bitGutter,
                    ),
                    scrollDirection: Axis.horizontal,
                    itemCount: tracks.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final track = tracks[index];
                      final art = preferredLocalTrackArtworkSource(track);
                      return SizedBox(
                        width: width,
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => onTrackSelected(track, tracks),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox.square(
                                    dimension: width,
                                    child: SourceImage(
                                      source: art?.source,
                                      fallbackSource: art?.fallbackSource,
                                      cacheWidth: 384,
                                      fallback: const _HomeImageFallback(
                                        icon: Icons.music_note_rounded,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Barra de arriba, contenido y (si está abierta) la cola a la derecha. Sin
/// barra ni cola el contenido ocupa todo, como siempre.
class _StudioContentColumn extends StatelessWidget {
  const _StudioContentColumn({
    required this.bar,
    required this.queue,
    required this.child,
  });

  final Widget? bar;
  final Widget? queue;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bar ?? const SizedBox.shrink(),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: child),
              if (queue != null)
                Container(
                  width: 330,
                  decoration: BoxDecoration(
                    color: _studioSidebarColor(context),
                    border: Border(
                      left: BorderSide(color: _studioLine(context)),
                    ),
                  ),
                  child: queue,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
