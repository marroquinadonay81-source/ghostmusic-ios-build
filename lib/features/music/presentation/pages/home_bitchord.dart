part of 'home_page.dart';

// Inicio con el diseño de BitChord: logo grande arriba, "Top Picks" con
// tarjetas altas 3:4, "Recientes" en páginas de 4 filas, "Encuentra tu mood"
// y luego los estantes con portadas cuadradas.

const double _bitGutter = 20;
const double _bitSectionGap = 26;

TextStyle _bitSectionTitle(BuildContext context) =>
    (Theme.of(context).textTheme.titleLarge ?? const TextStyle()).copyWith(
      fontSize: 21,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.3,
    );

class _BitHomeHeader extends StatelessWidget {
  const _BitHomeHeader({
    required this.strings,
    required this.refreshing,
    required this.onRefresh,
  });

  final AppStrings strings;
  final bool refreshing;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Row(
      children: [
        Expanded(
          // Solo el fantasmita arriba (sin el nombre en grande).
          child: Align(
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              key: const ValueKey('home-tab-title'),
              onTap: () => openGhostPersonalizePage(context),
              child: const GhostAppLogo(size: 38),
            ),
          ),
        ),
        // Botón "Recap" junto al logo, como el Replay de BitChord.
        Material(
          color: onSurface.withValues(alpha: 0.09),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => openGhostStats(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.replay_rounded, size: 16, color: onSurface),
                  const SizedBox(width: 4),
                  Text(
                    'Recap ${DateTime.now().year}',
                    style: TextStyle(
                      color: onSurface,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        SizedBox.square(
          dimension: 44,
          child: IconButton(
            key: const ValueKey('home-recommendations-refresh'),
            tooltip: strings.refreshHomeRecommendations,
            onPressed: refreshing ? null : onRefresh,
            icon: refreshing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  )
                : const Icon(Icons.refresh_rounded, size: 24),
          ),
        ),
        // El botón de la cuenta se quitó del inicio (está en Ajustes).
      ],
    );
  }
}

class _BitSectionHeader extends StatelessWidget {
  const _BitSectionHeader(
    this.title, {
    this.subtitle,
    this.onShowAll,
    super.key,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onShowAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_bitGutter, 0, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _bitSectionTitle(context),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (onShowAll != null)
            IconButton(
              onPressed: onShowAll,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
        ],
      ),
    );
  }
}

/// Una tarjeta de "Top Picks".
class _BitPick {
  const _BitPick({
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.artwork,
    required this.onTap,
    this.isArtist = false,
    this.quality,
  });

  final String eyebrow;
  final String title;
  final String? subtitle;
  final String? artwork;
  final VoidCallback? onTap;
  final bool isArtist;
  final GhostQuality? quality;
}

class _BitTopPicks extends ConsumerWidget {
  const _BitTopPicks({
    required this.sections,
    required this.libraryTracks,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final List<HomeRecommendationSection> sections;
  final List<LocalTrack> libraryTracks;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  List<_BitPick> _picks(BuildContext context, WidgetRef ref) {
    final strings = ref.read(appStringsProvider);
    final picks = <_BitPick>[];
    final seen = <String>{};
    // Lo primero de cada estante, y después el resto en orden, hasta 8.
    for (var round = 0; round < 3 && picks.length < 8; round++) {
      for (final section in sections) {
        if (picks.length >= 8) break;
        if (round >= section.items.length) continue;
        final item = section.items[round];
        final helper = _HomeRemoteRecommendationSection(
          section: section,
          libraryTracks: libraryTracks,
          onOpenPlayer: onOpenPlayer,
          onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
        );
        switch (item) {
          case HomeRecommendationTrackItem(:final track):
            if (!seen.add('t:${track.id}')) continue;
            final local = helper._localTrackForRecommendation(item);
            picks.add(
              _BitPick(
                eyebrow: section.title,
                title: track.title,
                subtitle: track.artist,
                artwork: _firstHomeArtworkSource([
                  local?.thumbnailPath,
                  track.thumbnailUrl,
                  track.catalogThumbnailUrl,
                ]),
                // En Inicio ya no se muestra la calidad (solo en el
                // reproductor y en Biblioteca).
                onTap: helper._trackTap(item, ref, localTrack: local),
              ),
            );
          case HomeRecommendationCollectionItem(:final collection):
            if (!seen.add('c:${collection.browseId}')) continue;
            final card = _RecommendedCollectionCard(
              collection: collection,
              strings: strings,
              width: 0,
              onOpenPlayer: onOpenPlayer,
              onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
            );
            final rawSubtitle = collection.subtitle?.trim();
            final subtitle = rawSubtitle == null || rawSubtitle.isEmpty
                ? card._collectionKindLabel(collection, strings)
                : rawSubtitle;
            picks.add(
              _BitPick(
                eyebrow: section.title,
                title: collection.title,
                subtitle: subtitle,
                artwork: collection.thumbnailUrl,
                onTap: () => card._openCollection(context, subtitle),
              ),
            );
          case HomeRecommendationArtistItem(:final artist):
            if (!seen.add('a:${artist.browseId}')) continue;
            picks.add(
              _BitPick(
                eyebrow: section.title,
                title: artist.name,
                subtitle: null,
                artwork: artist.thumbnailUrl,
                isArtist: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ArtistProfilePage(
                      artistBrowseId: artist.browseId,
                      artistName: artist.name,
                      artistThumbnailUrl: artist.thumbnailUrl,
                      seedVideoId: artist.seedVideoId,
                      onOpenPlayer: onOpenPlayer,
                    ),
                  ),
                ),
              ),
            );
        }
      }
    }
    return picks;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picks = _picks(context, ref);
    if (picks.isEmpty) return const SizedBox.shrink();
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = math.min(320.0, (width - _bitGutter) * 0.6);
    final cardHeight = cardWidth * 4 / 3;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: _bitSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _BitSectionHeader('Top Picks para ti'),
          SizedBox(
            height: cardHeight,
            child: HorizontalShelfScroll(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: _bitGutter),
                scrollDirection: Axis.horizontal,
                itemCount: picks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, index) => _BitTopPickCard(
                  pick: picks[index],
                  width: cardWidth,
                  height: cardHeight,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BitTopPickCard extends StatelessWidget {
  const _BitTopPickCard({
    required this.pick,
    required this.width,
    required this.height,
  });

  final _BitPick pick;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final eyebrowColor = Color.lerp(
      theme.colorScheme.primary,
      Colors.white,
      0.45,
    )!;
    const fallback = ColoredBox(
      color: Color(0xFF2A2A2E),
      child: Center(
        child: Icon(Icons.music_note_rounded, color: Colors.white38, size: 42),
      ),
    );
    final caption = Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            pick.eyebrow,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: eyebrowColor,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            pick.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              height: 1.15,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (pick.subtitle != null && pick.subtitle!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Row(
              children: [
                Flexible(
                  child: Text(
                    pick.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 14,
                    ),
                  ),
                ),
                if (pick.quality != null) ...[
                  const SizedBox(width: 6),
                  GhostQualityInline(quality: pick.quality!),
                ],
              ],
            ),
          ],
        ],
      ),
    );

    final Widget body;
    if (pick.isArtist) {
      // Artista destacado: la foto completa con un degradado oscuro.
      body = Stack(
        fit: StackFit.expand,
        children: [
          SourceImage(source: pick.artwork, fallback: fallback),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.35, 1],
                colors: [Color(0x00000000), Color(0xD9000000)],
              ),
            ),
          ),
          caption,
        ],
      );
    } else {
      // Lanzamiento: portada cuadrada arriba que se funde con la misma
      // portada desenfocada abajo. El desenfoque sale de decodificar la
      // imagen chiquita (barato), no de un filtro en vivo.
      body = Stack(
        fit: StackFit.expand,
        children: [
          SourceImage(
            source: pick.artwork,
            cacheWidth: 24,
            filterQuality: FilterQuality.high,
            fallback: const ColoredBox(color: Color(0xFF1C1C20)),
          ),
          const ColoredBox(color: Color(0x59000000)),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: width,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.62, 1],
                colors: [Colors.white, Colors.transparent],
              ).createShader(rect),
              child: SourceImage(
                source: pick.artwork,
                cacheWidth: 900,
                fallback: fallback,
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.55, 1],
                colors: [Color(0x00000000), Color(0x8C000000)],
              ),
            ),
          ),
          caption,
        ],
      );
    }

    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Material(
          color: Colors.black,
          child: InkWell(
            onTap: pick.onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                body,
                Positioned(
                  top: 10,
                  right: 10,
                  child: Opacity(
                    opacity: 0.9,
                    child: const GhostAppLogo(size: 16),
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

/// "Recientes": páginas deslizables con 4 filas compactas cada una.
class _BitRecentsPager extends StatefulWidget {
  const _BitRecentsPager({required this.tracks, required this.onTrackSelected});

  final List<LocalTrack> tracks;
  final void Function(LocalTrack track, List<LocalTrack> queue) onTrackSelected;

  @override
  State<_BitRecentsPager> createState() => _BitRecentsPagerState();
}

class _BitRecentsPagerState extends State<_BitRecentsPager> {
  late final PageController _controller = PageController(
    viewportFraction: 0.9,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracks = widget.tracks;
    if (tracks.isEmpty) return const SizedBox.shrink();
    final pages = <List<LocalTrack>>[
      for (var i = 0; i < tracks.length; i += 4)
        tracks.sublist(i, math.min(i + 4, tracks.length)),
    ];
    final rowHeight =
        64.0 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    return Padding(
      padding: const EdgeInsets.only(bottom: _bitSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _BitSectionHeader('Recientes'),
          SizedBox(
            height: rowHeight * 4,
            child: PageView.builder(
              controller: _controller,
              padEnds: false,
              itemCount: pages.length,
              itemBuilder: (context, page) => Padding(
                padding: EdgeInsets.only(
                  left: page == 0 ? _bitGutter - 4 : 0,
                  right: 8,
                ),
                child: Column(
                  children: [
                    for (final track in pages[page])
                      SizedBox(
                        height: rowHeight,
                        child: _BitRecentRow(
                          track: track,
                          onTap: () => widget.onTrackSelected(track, tracks),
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

class _BitRecentRow extends StatelessWidget {
  const _BitRecentRow({required this.track, required this.onTap});

  final LocalTrack track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: SizedBox.square(
                dimension: 48,
                child: SourceImage(
                  source: track.thumbnailPath ?? track.thumbnailUrl,
                  fallbackSource: track.thumbnailUrl,
                  cacheWidth: 160,
                  fallback: const _HomeImageFallback(
                    icon: Icons.music_note_rounded,
                  ),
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
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.play_arrow_rounded,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              onPressed: onTap,
            ),
          ],
        ),
      ),
    );
  }
}

/// Canciones sin repetir (la misma canción escuchada varias veces sale una
/// sola vez).
List<LocalTrack> _bitUniqueTracks(List<LocalTrack> history, int max) {
  final seen = <String>{};
  final out = <LocalTrack>[];
  for (final track in history) {
    final key = (track.sourceId?.trim().isNotEmpty ?? false)
        ? track.sourceId!.trim()
        : '${track.title.toLowerCase()}|${track.artist.toLowerCase()}';
    if (!seen.add(key)) continue;
    out.add(track);
    if (out.length >= max) break;
  }
  return out;
}

/// "Volver a escuchar": cuadrícula de 3 columnas con las portadas de lo que
/// más reciente escuchaste (como el Speed dial de BitChord / YouTube Music).
class _BitSpeedDial extends StatelessWidget {
  const _BitSpeedDial({required this.tracks, required this.onTrackSelected});

  final List<LocalTrack> tracks;
  final void Function(LocalTrack track, List<LocalTrack> queue) onTrackSelected;

  @override
  Widget build(BuildContext context) {
    if (tracks.isEmpty) return const SizedBox.shrink();
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 900 ? 6 : (width >= 600 ? 4 : 3);
    final shown = tracks.take(columns * 3).toList(growable: false);
    return Padding(
      padding: const EdgeInsets.only(bottom: _bitSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _BitSectionHeader('Volver a escuchar'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _bitGutter),
            child: GridView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: shown.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemBuilder: (context, index) {
                final track = shown[index];
                return _BitSpeedDialTile(
                  track: track,
                  onTap: () => onTrackSelected(track, tracks),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _BitSpeedDialTile extends StatelessWidget {
  const _BitSpeedDialTile({required this.track, required this.onTap});

  final LocalTrack track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            SourceImage(
              source: track.thumbnailPath ?? track.thumbnailUrl,
              fallbackSource: track.thumbnailUrl,
              cacheWidth: 300,
              fallback: const _HomeImageFallback(
                icon: Icons.music_note_rounded,
              ),
            ),
            // Degradado abajo para que se lea el nombre.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Color(0xCC000000)],
                  stops: [0.45, 1],
                ),
              ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 7,
              child: Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Chips de categorías arriba de Inicio (como YouTube Music / BitChord).
class _BitCategoryChips extends ConsumerWidget {
  const _BitCategoryChips({
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final cached = ref.watch(searchBrowseCachedCatalogProvider).asData?.value;
    final categories = (cached?.categories ??
            fallbackSearchBrowseCategories(strings))
        .take(14)
        .toList(growable: false);
    if (categories.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 14),
      child: SizedBox(
        height: 38,
        child: HorizontalShelfScroll(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: _bitGutter),
            scrollDirection: Axis.horizontal,
            itemCount: categories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final category = categories[index];
              return Material(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                shape: StadiumBorder(
                  side: BorderSide(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.12),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => SearchBrowseCategoryPage(
                        category: category,
                        onOpenPlayer: onOpenPlayer,
                        onAddToPlaylist: onAddRemoteTracksToPlaylist,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Center(
                      child: Text(
                        category.title,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// "Encuentra tu mood": mosaicos cuadrados de color con el nombre abajo.
class _BitMoodShelf extends ConsumerWidget {
  const _BitMoodShelf({
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  static const _palette = <(Color, Color)>[
    (Color(0xFF1EBD38), Color(0xFFE2F6A2)),
    (Color(0xFF31AFF3), Color(0xFFB4E9FF)),
    (Color(0xFF253AB2), Color(0xFF6CC4FF)),
    (Color(0xFFF2A900), Color(0xFFFFE8A0)),
    (Color(0xFFF28400), Color(0xFFFFD6A4)),
    (Color(0xFFEA3520), Color(0xFFFFA690)),
    (Color(0xFFF34CA0), Color(0xFFFFB8DC)),
    (Color(0xFF3A1F78), Color(0xFFC9B6FF)),
    (Color(0xFF138A86), Color(0xFFA6F0E6)),
    (Color(0xFFC2287A), Color(0xFFFFC0E0)),
  ];

  /// Cada vez que abrís la app (o jalás para refrescar) los moods salen en
  /// otro orden, como en BitChord.
  static int _seed = DateTime.now().millisecondsSinceEpoch;
  static void reshuffle() => _seed = DateTime.now().millisecondsSinceEpoch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final cached = ref.watch(searchBrowseCachedCatalogProvider).asData?.value;
    final categories = (cached?.categories ??
            fallbackSearchBrowseCategories(strings))
        .toList()
      ..shuffle(math.Random(_seed));
    categories.length = math.min(categories.length, 10);
    if (categories.isEmpty) return const SizedBox.shrink();
    final tile = MediaQuery.sizeOf(context).width >= 700 ? 168.0 : 140.0;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: _bitSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _BitSectionHeader('Encuentra tu mood'),
          SizedBox(
            height: tile + 34,
            child: HorizontalShelfScroll(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: _bitGutter),
                scrollDirection: Axis.horizontal,
                itemCount: categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final category = categories[index];
                  final (base, glow) = _palette[index % _palette.length];
                  return GestureDetector(
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => SearchBrowseCategoryPage(
                          category: category,
                          onOpenPlayer: onOpenPlayer,
                          onAddToPlaylist: onAddRemoteTracksToPlaylist,
                        ),
                      ),
                    ),
                    child: SizedBox(
                      width: tile,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox.square(
                              dimension: tile,
                              child: CustomPaint(
                                painter: _BitMoodPainter(base, glow),
                                child: const Align(
                                  alignment: Alignment.topRight,
                                  child: Padding(
                                    padding: EdgeInsets.all(8),
                                    child: GhostAppLogo(size: 13),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            category.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BitMoodPainter extends CustomPainter {
  const _BitMoodPainter(this.base, this.glow);

  final Color base;
  final Color glow;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = base);
    // Manchas de luz suaves, como el arte de los moods de BitChord.
    canvas.drawCircle(
      Offset(size.width * 0.28, size.height * 0.78),
      size.width * 0.62,
      Paint()
        ..shader = RadialGradient(
          colors: [glow.withValues(alpha: 0.85), glow.withValues(alpha: 0)],
        ).createShader(
          Rect.fromCircle(
            center: Offset(size.width * 0.28, size.height * 0.78),
            radius: size.width * 0.62,
          ),
        ),
    );
    canvas.drawCircle(
      Offset(size.width * 0.9, size.height * 0.12),
      size.width * 0.45,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.35),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(
          Rect.fromCircle(
            center: Offset(size.width * 0.9, size.height * 0.12),
            radius: size.width * 0.45,
          ),
        ),
    );
  }

  @override
  bool shouldRepaint(_BitMoodPainter old) =>
      old.base != base || old.glow != glow;
}
