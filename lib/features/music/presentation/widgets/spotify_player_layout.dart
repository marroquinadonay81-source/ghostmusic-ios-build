part of 'player_panel.dart';

// GhostMusic: reproductor con estilo Spotify para celular.
// Carátula, controles y, al deslizar hacia abajo, la letra (ampliable) y la
// información del artista cuando YouTube Music la tiene.

const _spotifyBase = Color(0xFF121212);

class _SpotifyPlayerLayout extends ConsumerStatefulWidget {
  const _SpotifyPlayerLayout({
    this.drawBackground = true,
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.hasTrack,
    required this.isFavorite,
    required this.savedTrackId,
    required this.hasError,
    required this.errorText,
    required this.onCollapse,
    required this.onToggleQueue,
    required this.onOpenLyrics,
    required this.onOpenArtist,
    required this.strings,
  });

  /// false: deja ver el tema o el Canvas a pantalla completa detrás.
  final bool drawBackground;
  final PlayerSnapshot snapshot;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final bool hasTrack;
  final bool isFavorite;
  final String? savedTrackId;
  final bool hasError;
  final String? errorText;
  final VoidCallback? onCollapse;
  final VoidCallback onToggleQueue;
  final VoidCallback onOpenLyrics;
  final VoidCallback? onOpenArtist;
  final AppStrings strings;

  @override
  ConsumerState<_SpotifyPlayerLayout> createState() =>
      _SpotifyPlayerLayoutState();
}

class _SpotifyPlayerLayoutState extends ConsumerState<_SpotifyPlayerLayout> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double _offset() => _scroll.hasClients ? _scroll.offset : 0.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final topInset = media.padding.top;
    final bottomInset = math.max(media.viewPadding.bottom, media.padding.bottom);
    final snapshot = widget.snapshot;

    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        // PC / pantallas anchas: el contenido va en una columna centrada.
        final fullWidth = constraints.maxWidth;
        final width = math.min(fullWidth, 640.0);
        final side = (fullWidth - width) / 2;
        final controlsHeight =
            262.0 +
            (GhostBarPetScope.of(context) == GhostBarPet.none
                ? 0
                : ghostBarPetRoom);
        const headerHeight = 56.0;
        final artworkTop = topInset + headerHeight + 8;
        final artworkSide = math.max(
          120.0,
          math.min(
            width - 40,
            height - controlsHeight - bottomInset - artworkTop - 24,
          ),
        );
        final heroSpace = math.max(
          artworkTop + artworkSide + 20,
          height - controlsHeight - bottomInset,
        );

        return Stack(
          children: [
            if (widget.drawBackground) ...[
              const Positioned.fill(child: ColoredBox(color: _spotifyBase)),
              _BlurredPlayerBackground(
                url: widget.artworkSource,
                fallbackUrl: widget.artworkFallbackSource,
              ),
            ],
            const Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x8C000000),
                        Color(0x40000000),
                        Color(0xB3000000),
                        Color(0xF2000000),
                      ],
                      stops: [0, 0.3, 0.7, 1],
                    ),
                  ),
                ),
              ),
            ),
            // Se oscurece al bajar para que la letra y el artista se lean bien.
            Positioned.fill(
              child: IgnorePointer(
                child: ListenableBuilder(
                  listenable: _scroll,
                  builder: (context, _) {
                    final t = (_offset() / (heroSpace * 0.7)).clamp(0.0, 1.0);
                    return ColoredBox(
                      color: _spotifyBase.withValues(alpha: t * 0.9),
                    );
                  },
                ),
              ),
            ),
            CustomScrollView(
              controller: _scroll,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                for (final sliver in <Widget>[
                SliverToBoxAdapter(
                  // Toda la zona de la portada (también con el Canvas de
                  // fondo) se puede deslizar para cambiar de canción.
                  child: GhostSwipeToSkip(
                    enabled: widget.hasTrack,
                    child: SizedBox(
                    height: heroSpace,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: EdgeInsets.only(top: artworkTop),
                        child: GhostArtworkFrame(
                          child: _SpotifyArtwork(
                            source: widget.artworkSource,
                            fallbackSource: widget.artworkFallbackSource,
                            side: artworkSide,
                          ),
                        ),
                      ),
                    ),
                  ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: _SpotifyControls(
                      snapshot: snapshot,
                      artworkSource: widget.artworkSource,
                      hasTrack: widget.hasTrack,
                      isFavorite: widget.isFavorite,
                      savedTrackId: widget.savedTrackId,
                      hasError: widget.hasError,
                      errorText: widget.errorText,
                      onToggleQueue: widget.onToggleQueue,
                      onOpenArtist: widget.onOpenArtist,
                      strings: widget.strings,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                    child: _SpotifyLyricsCard(onOpenLyrics: widget.onOpenLyrics),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: _SpotifyArtistCard(
                      snapshot: snapshot,
                      savedTrackId: widget.savedTrackId,
                      strings: widget.strings,
                      onOpenArtist: widget.onOpenArtist,
                    ),
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: 36 + bottomInset)),
                ])
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    sliver: sliver,
                  ),
              ],
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ListenableBuilder(
                listenable: _scroll,
                builder: (context, _) {
                  final t = ((_offset() - heroSpace * 0.55) / 90).clamp(
                    0.0,
                    1.0,
                  );
                  return _SpotifyHeader(
                    topInset: topInset,
                    height: headerHeight,
                    progress: t,
                    title: snapshot.title,
                    artist: snapshot.artist,
                    onCollapse: widget.onCollapse,
                    onToggleQueue: widget.onToggleQueue,
                    onBackToTop: () => _scroll.animateTo(
                      0,
                      duration: const Duration(milliseconds: 380),
                      curve: Curves.easeOutCubic,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SpotifyHeader extends StatelessWidget {
  const _SpotifyHeader({
    required this.topInset,
    required this.height,
    required this.progress,
    required this.title,
    required this.artist,
    required this.onCollapse,
    required this.onToggleQueue,
    required this.onBackToTop,
  });

  final double topInset;
  final double height;
  final double progress;
  final String? title;
  final String? artist;
  final VoidCallback? onCollapse;
  final VoidCallback onToggleQueue;
  final VoidCallback onBackToTop;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.downloadAccentFor(context);
    return ColoredBox(
      color: const Color(0xFF16161A).withValues(alpha: progress * 0.96),
      child: Padding(
        padding: EdgeInsets.only(top: topInset),
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              const SizedBox(width: 8),
              if (onCollapse != null)
                _GhostGlassCircleButton(
                  tooltip: 'Cerrar',
                  onPressed: onCollapse,
                  icon: Icons.keyboard_arrow_down_rounded,
                  iconSize: 28,
                )
              else
                const SizedBox(width: 48),
              // iPhone: la velocidad va a la par del botón de cerrar.
              if (ghostIsIos)
                const GhostSpeedButton(color: Colors.white, compact: true),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: progress > 0.5 ? onBackToTop : null,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Opacity(
                        opacity: 1 - progress,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: .14),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: accent,
                                  boxShadow: [
                                    BoxShadow(
                                      color: accent.withValues(alpha: .8),
                                      blurRadius: 8,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 7),
                              const Flexible(
                                child: Text(
                                  'SONANDO EN GHOSTMUSIC',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    letterSpacing: 1.3,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (progress > 0)
                        Opacity(
                          opacity: progress,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                artist ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _GhostGlassCircleButton(
                tooltip: 'Cola de reproducción',
                onPressed: onToggleQueue,
                icon: Icons.playlist_play_rounded,
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpotifyArtwork extends StatelessWidget {
  const _SpotifyArtwork({
    required this.source,
    required this.fallbackSource,
    required this.side,
  });

  final String? source;
  final String? fallbackSource;
  final double side;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: const Color(0xFF2A2A2A),
      child: Icon(
        Icons.music_note_rounded,
        size: side * 0.3,
        color: Colors.white38,
      ),
    );
    final value = source?.trim();
    final accent = AppColors.downloadAccentFor(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: .28),
            blurRadius: 44,
            spreadRadius: -6,
            offset: const Offset(0, 18),
          ),
          const BoxShadow(
            color: Color(0x80000000),
            blurRadius: 26,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: SizedBox.square(
          dimension: side,
          child: value == null || value.isEmpty
              ? placeholder
              : SourceImage(
                  source: value,
                  fallbackSource: fallbackSource,
                  fit: BoxFit.cover,
                  cacheWidth: 900,
                  fallback: placeholder,
                ),
        ),
      ),
    );
  }
}

class _SpotifyControls extends ConsumerWidget {
  const _SpotifyControls({
    required this.snapshot,
    required this.artworkSource,
    required this.hasTrack,
    required this.isFavorite,
    required this.savedTrackId,
    required this.hasError,
    required this.errorText,
    required this.onToggleQueue,
    required this.onOpenArtist,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final String? artworkSource;
  final bool hasTrack;
  final bool isFavorite;
  final String? savedTrackId;
  final bool hasError;
  final String? errorText;
  final VoidCallback onToggleQueue;
  final VoidCallback? onOpenArtist;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final isPlaying = snapshot.status == PlayerStatus.playing;
    final isLoading = snapshot.status == PlayerStatus.loading;
    final accent = AppColors.downloadAccentFor(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _TitleWithQuality(child: Text(
                    snapshot.title ?? strings.noPlayback,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 25,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.6,
                    ),
                  )),
                  const SizedBox(height: 2),
                  GestureDetector(
                    onTap: onOpenArtist,
                    child: Text(
                      snapshot.artist ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Color.lerp(Colors.white70, accent, .35),
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _PlayerFavoriteButton(
              snapshot: snapshot,
              isFavorite: isFavorite,
              savedTrackId: savedTrackId,
              strings: strings,
            ),
          ],
        ),
        const SizedBox(height: 10),
        _AppleMusicTimeline(
          strings: strings,
          activeTrackColor: accent,
          sliderKey: const ValueKey('spotify-player-seek'),
        ),
        if (hasError && errorText != null) ...[
          const SizedBox(height: 4),
          PlayerErrorMessage(message: errorText!),
        ],
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              tooltip: 'Aleatorio',
              onPressed: hasTrack ? controller.toggleShuffle : null,
              icon: Icon(
                Icons.shuffle_rounded,
                size: 26,
                color: snapshot.shuffleEnabled ? accent : Colors.white70,
              ),
            ),
            IconButton(
              tooltip: 'Anterior',
              onPressed: hasTrack ? () => controller.playPrevious() : null,
              icon: const Icon(
                Icons.fast_rewind_rounded,
                size: 40,
                color: Colors.white,
              ),
            ),
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(accent, Colors.white, .30)!,
                    accent,
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: .45),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: hasTrack ? () => controller.togglePlayPause() : null,
                  child: Center(
                    child: isLoading
                        ? const SizedBox.square(
                            dimension: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 44,
                            color: Colors.white,
                          ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Siguiente',
              onPressed: hasTrack ? () => controller.playNext() : null,
              icon: const Icon(
                Icons.fast_forward_rounded,
                size: 40,
                color: Colors.white,
              ),
            ),
            IconButton(
              tooltip: 'Repetir',
              onPressed: hasTrack ? controller.cycleRepeatMode : null,
              icon: Icon(
                snapshot.repeatMode == PlaybackRepeatMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                size: 26,
                color: snapshot.repeatMode == PlaybackRepeatMode.off
                    ? Colors.white70
                    : accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .07),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: Colors.white.withValues(alpha: .10)),
          ),
          child: Row(
            children: [
              Icon(Icons.blur_on_rounded, size: 18, color: accent),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'GhostMusic',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Cola de reproducción',
                onPressed: onToggleQueue,
                icon: const Icon(
                  Icons.playlist_play_rounded,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        // Estudio del reproductor: tus atajos.
        const GhostPlayerQuickRow(),
      ],
    );
  }
}

/// Tarjeta de letra: muestra las líneas actuales y se amplía a pantalla
/// completa con el botón o tocándola.
class _SpotifyLyricsCard extends ConsumerWidget {
  const _SpotifyLyricsCard({required this.onOpenLyrics});

  final VoidCallback onOpenLyrics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookup = ref.watch(currentLyricsLookupProvider);
    if (lookup == null) return const SizedBox.shrink();
    final request = ref.watch(lyricsProvider(lookup));
    final document = ref.watch(currentLyricsDocumentProvider);

    Widget body;
    if (document == null) {
      body = Text(
        request.isLoading
            ? 'Buscando la letra…'
            : 'No encontramos la letra de esta canción.',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      );
    } else if (document.instrumental) {
      body = const Text(
        '♪  Instrumental',
        style: TextStyle(
          color: Colors.white,
          fontSize: 22,
          fontWeight: FontWeight.w800,
        ),
      );
    } else if (document.hasSyncedLyrics) {
      body = _SpotifySyncedLyricsPreview(lines: document.lines);
    } else if (document.hasPlainLyrics) {
      final lines = document.plainLyrics!
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .take(6)
          .toList(growable: false);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(line, style: _spotifyLyricStyle(Colors.white)),
            ),
        ],
      );
    } else {
      body = const Text(
        'No encontramos la letra de esta canción.',
        style: TextStyle(color: Colors.white, fontSize: 18),
      );
    }

    final accent = AppColors.downloadAccentFor(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              accent.withValues(alpha: .42),
              const Color(0xFF1A1A20),
            ),
            const Color(0xFF141418),
          ],
        ),
        border: Border.all(color: accent.withValues(alpha: .28)),
      ),
      child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenLyrics,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 12, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent.withValues(alpha: .9),
                    ),
                    child: const Icon(
                      Icons.lyrics_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'LETRA',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        letterSpacing: 1.6,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.white.withValues(alpha: .10),
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: 'Ampliar letra',
                      onPressed: onOpenLyrics,
                      icon: const Icon(
                        Icons.open_in_full_rounded,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                alignment: Alignment.topCenter,
                child: body,
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

TextStyle _spotifyLyricStyle(Color color) => TextStyle(
  color: color,
  fontSize: 23,
  height: 1.22,
  fontWeight: FontWeight.w800,
  letterSpacing: -0.3,
);

class _SpotifySyncedLyricsPreview extends ConsumerWidget {
  const _SpotifySyncedLyricsPreview({required this.lines});

  final List<LyricLine> lines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(currentPlaybackPositionProvider);
    var current = -1;
    for (var index = 0; index < lines.length; index += 1) {
      if (lines[index].timestamp <= position) {
        current = index;
      } else {
        break;
      }
    }
    final start = current < 0 ? 0 : current;
    final end = math.min(lines.length, start + 5);
    final visible = lines.sublist(start, end);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.06),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: Column(
        key: ValueKey<int>(start),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var index = 0; index < visible.length; index += 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                visible[index].text.trim().isEmpty
                    ? '♪'
                    : visible[index].text.trim(),
                style: _spotifyLyricStyle(
                  start + index == current
                      ? Colors.white
                      : Colors.white.withValues(alpha: .34),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Acerca del artista": solo aparece si YouTube Music devuelve datos.
class _SpotifyArtistCard extends ConsumerStatefulWidget {
  const _SpotifyArtistCard({
    required this.snapshot,
    required this.savedTrackId,
    required this.strings,
    required this.onOpenArtist,
  });

  final PlayerSnapshot snapshot;
  final String? savedTrackId;
  final AppStrings strings;
  final VoidCallback? onOpenArtist;

  @override
  ConsumerState<_SpotifyArtistCard> createState() => _SpotifyArtistCardState();
}

class _SpotifyArtistCardState extends ConsumerState<_SpotifyArtistCard> {
  Future<InnerTubeArtistProfile?>? _future;
  String? _artistKey;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _maybeLoad();
  }

  @override
  void didUpdateWidget(covariant _SpotifyArtistCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeLoad();
  }

  void _maybeLoad() {
    final artist = widget.snapshot.artist?.split(',').first.trim();
    final key = widget.snapshot.isExternal || artist == null || artist.isEmpty
        ? null
        : artist.toLowerCase();
    if (key == _artistKey) return;
    _artistKey = key;
    _expanded = false;
    _future = key == null ? null : _load(widget.snapshot);
  }

  Future<InnerTubeArtistProfile?> _load(PlayerSnapshot snapshot) async {
    try {
      final target = await _resolveArtistNavigationTarget(
        snapshot,
        ref,
        widget.strings,
        savedTrackId: widget.savedTrackId,
      );
      if (target == null) return null;
      return await ref.read(
        artistProfileProvider((
          artistBrowseId: target.browseId,
          artistName: target.name,
          artistThumbnailUrl: null,
        )).future,
      );
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<InnerTubeArtistProfile?>(
      future: future,
      builder: (context, result) {
        final profile = result.data;
        if (profile == null) return const SizedBox.shrink();
        final thumbnail = _hiResArtistThumbnail(profile.artist.thumbnailUrl);
        final audience =
            profile.monthlyListenerCount ?? profile.subscriberCount;
        final description = profile.description?.trim();
        const label = Text(
          'Acerca del artista',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
            shadows: [Shadow(color: Color(0x99000000), blurRadius: 12)],
          ),
        );

        return Material(
          color: const Color(0xFF18181D),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(26),
            side: BorderSide(color: Colors.white.withValues(alpha: .08)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onOpenArtist,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (thumbnail != null)
                  Stack(
                    children: [
                      AspectRatio(
                        aspectRatio: 1.35,
                        child: SourceImage(
                          source: thumbnail,
                          fit: BoxFit.cover,
                          cacheWidth: 900,
                          fallback: const ColoredBox(color: Color(0xFF333333)),
                        ),
                      ),
                      const Positioned(top: 16, left: 18, child: label),
                    ],
                  )
                else
                  const Padding(
                    padding: EdgeInsets.fromLTRB(18, 16, 18, 0),
                    child: label,
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  profile.artist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (audience != null &&
                                    audience.trim().isNotEmpty)
                                  Text(
                                    audience,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13.5,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (widget.onOpenArtist != null)
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: const BorderSide(color: Colors.white54),
                                shape: const StadiumBorder(),
                              ),
                              onPressed: widget.onOpenArtist,
                              child: const Text('Ver artista'),
                            ),
                        ],
                      ),
                      if (description != null && description.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        GestureDetector(
                          onTap: () => setState(() => _expanded = !_expanded),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                description,
                                maxLines: _expanded ? null : 3,
                                overflow: _expanded
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 14,
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _expanded ? 'mostrar menos' : 'mostrar más',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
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

/// Las fotos de artista de YouTube Music llegan pequeñas; se pide una más
/// grande cambiando el tamaño en la URL.
String? _hiResArtistThumbnail(String? url) {
  final value = url?.trim();
  if (value == null || value.isEmpty) return null;
  final resized = value.replaceAllMapped(
    RegExp(r'=w\d+-h\d+'),
    (_) => '=w900-h900',
  );
  return resized.replaceAllMapped(RegExp(r'=s\d+'), (_) => '=s900');
}

class _GhostGlassCircleButton extends StatelessWidget {
  const _GhostGlassCircleButton({
    required this.tooltip,
    required this.onPressed,
    required this.icon,
    this.iconSize = 24,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final IconData icon;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: .10),
        shape: CircleBorder(
          side: BorderSide(color: Colors.white.withValues(alpha: .14)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox.square(
            dimension: 40,
            child: Icon(icon, size: iconSize, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
