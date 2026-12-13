part of 'home_page.dart';

// Explorar de GhostMusic (idea de Monochrome, diseño y código propios):
// lo nuevo, lo que está pegando en tu país y los géneros, en una sola página.
// Se abre desde Inicio con la tarjeta "Explorar".

/// Tarjeta de Inicio que abre Explorar.
class _GhostExploreEntry extends StatelessWidget {
  const _GhostExploreEntry({
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(_bitGutter, 0, _bitGutter, _bitSectionGap),
      child: Material(
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('home-explore-entry'),
          onTap: () => openGhostExplore(
            context,
            onOpenPlayer: onOpenPlayer,
            onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
          ),
          child: Ink(
            height: 84,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFF5F6D), Color(0xFF7B2FF7)],
              ),
            ),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Icon(Icons.local_fire_department_rounded, color: Colors.white, size: 34),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Explorar',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Lo nuevo, lo que está pegando y los géneros',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> openGhostExplore(
  BuildContext context, {
  required VoidCallback onOpenPlayer,
  required AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (routeContext) => _GhostExplorePage(
        // Al tocar una canción se cierra Explorar y se abre el reproductor.
        onOpenPlayer: () {
          Navigator.of(routeContext).maybePop();
          onOpenPlayer();
        },
        onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
      ),
    ),
  );
}

class _GhostExplorePage extends ConsumerWidget {
  const _GhostExplorePage({
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final explore = ref.watch(ghostExploreProvider);
    final libraryTracks =
        ref.watch(libraryTracksProvider).value ?? const <LocalTrack>[];
    final sections = explore.value ?? const <HomeRecommendationSection>[];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Explorar'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: explore.isLoading
                ? null
                : () => ref.invalidate(ghostExploreProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(ghostExploreProvider.future),
        child: CustomScrollView(
          slivers: [
            // Géneros y moods (los mismos de Búsqueda).
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _BitMoodShelf(
                  onOpenPlayer: onOpenPlayer,
                  onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
                ),
              ),
            ),
            if (explore.isLoading && sections.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (sections.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    explore.hasError
                        ? 'No se pudo cargar Explorar. Revisá tu internet y '
                              'probá de nuevo.'
                        : 'Por ahora no hay nada nuevo que mostrar.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            for (final section in sections)
              SliverToBoxAdapter(
                child: _HomeRemoteRecommendationSection(
                  section: section,
                  libraryTracks: libraryTracks,
                  onOpenPlayer: onOpenPlayer,
                  onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 32),
            ),
          ],
        ),
      ),
    );
  }
}
