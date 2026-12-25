import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/widgets/ghost_library_browser.dart'
    show ghostHideNowPlayingStrips;
import '../music/presentation/providers/music_providers.dart';
import '../themes/ghost_look_widgets.dart';
import 'ghost_audiobooks.dart';
import 'ghost_live.dart';
import 'ghost_podcasts.dart';
import 'ghost_radio.dart';

/// Abre "Radio y Podcasts" (0 = Radio, 1 = Podcasts, 2 = Audiolibros).
void ghostOpenRadioHub(BuildContext context, {int tab = 0}) {
  // "Ver más" de los audiolibros (Inicio y Biblioteca) abre su pestaña.
  ghostOpenAudiobooksTab = (context) => ghostOpenRadioHub(context, tab: 2);
  unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GhostRadioHubPage(initialTab: tab),
        settings: const RouteSettings(name: 'ghost-radio-hub'),
      ),
    ),
  );
}

class GhostRadioHubPage extends StatelessWidget {
  const GhostRadioHubPage({this.initialTab = 0, super.key});
  final int initialTab;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: initialTab.clamp(0, 2),
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'Radio y Podcasts',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.radio_rounded), text: 'Radio'),
              Tab(icon: Icon(Icons.podcasts_rounded), text: 'Podcasts'),
              Tab(icon: Icon(Icons.menu_book_rounded), text: 'Audiolibros'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            GhostRadioView(),
            GhostPodcastsView(),
            GhostAudiobooksView(),
          ],
        ),
        bottomNavigationBar: const _HubNowPlaying(),
      ),
    );
  }
}

/// La pestaña "Radio" de abajo (apariencia GhostMusic): lo mismo que "Radio y
/// Podcasts", sin flecha para regresar.
class GhostRadioTab extends StatelessWidget {
  const GhostRadioTab({required this.bottomPadding, super.key});

  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    return DefaultTabController(
      length: 3,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 16, 4),
              child: GhostLookTitle('Radio'),
            ),
            TabBar(
              dividerColor: Colors.transparent,
              labelColor: scheme.onSurface,
              unselectedLabelColor: scheme.onSurface.withValues(alpha: 0.55),
              labelStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
              tabs: const [
                Tab(text: 'En vivo'),
                Tab(text: 'Podcasts'),
                Tab(text: 'Audiolibros'),
              ],
            ),
            Expanded(
              child: MediaQuery(
                // Lo último de la lista queda arriba del mini reproductor.
                data: media.copyWith(
                  padding: media.padding.copyWith(
                    top: 0,
                    bottom: bottomPadding,
                  ),
                ),
                child: const TabBarView(
                  children: [
                    GhostRadioView(),
                    GhostPodcastsView(),
                    GhostAudiobooksView(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Barrita de "sonando ahora" dentro de Radio y Podcasts.
class _HubNowPlaying extends ConsumerWidget {
  const _HubNowPlaying();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(playerControllerProvider).value;
    if (snapshot == null ||
        ghostHideNowPlayingStrips ||
        snapshot.status == PlayerStatus.idle ||
        (snapshot.title ?? '').isEmpty) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    final live = ghostIsLiveRadio(snapshot);
    final playing = snapshot.status == PlayerStatus.playing;
    final art = snapshot.thumbnailUrl;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(color: Color(0x33000000), blurRadius: 16),
          ],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox.square(
                dimension: 44,
                child: art == null || !art.startsWith('http')
                    ? ColoredBox(
                        color: colors.primary.withValues(alpha: 0.16),
                        child: Icon(
                          live ? Icons.radio_rounded : Icons.music_note_rounded,
                          color: colors.primary,
                        ),
                      )
                    : Image.network(
                        art,
                        fit: BoxFit.cover,
                        cacheWidth: 132,
                        errorBuilder: (_, _, _) => ColoredBox(
                          color: colors.primary.withValues(alpha: 0.16),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    snapshot.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (live) ...[
                        const GhostLiveBadge(),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          snapshot.artist ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              iconSize: 34,
              onPressed: () =>
                  ref.read(playerControllerProvider.notifier).togglePlayPause(),
              icon: Icon(
                playing
                    ? Icons.pause_circle_filled_rounded
                    : Icons.play_circle_fill_rounded,
                color: colors.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Etiqueta roja "EN VIVO".
class GhostLiveBadge extends StatelessWidget {
  const GhostLiveBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFE53935),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Text(
        'EN VIVO',
        style: TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

/// Radio y Podcasts en Inicio (abajo): las primeras 7 emisoras y los
/// primeros 7 podcasts, cada uno con su "Ver más".
class GhostRadioHomeShelf extends StatefulWidget {
  const GhostRadioHomeShelf({super.key});

  @override
  State<GhostRadioHomeShelf> createState() => _GhostRadioHomeShelfState();
}

class _GhostRadioHomeShelfState extends State<GhostRadioHomeShelf> {
  // Se piden una sola vez por sesión (Inicio se reconstruye seguido).
  static Future<List<GhostStation>>? _stations;
  static Future<List<GhostPodcast>>? _podcasts;

  @override
  void initState() {
    super.initState();
    ghostOpenAudiobooksTab = (context) => ghostOpenRadioHub(context, tab: 2);
    unawaited(GhostRadioStore.instance.load());
    unawaited(GhostPodcastStore.instance.load());
    _stations ??= GhostRadioApi.search(countryCode: 'SV', limit: 14)
        .catchError((Object _) => const <GhostStation>[]);
    _podcasts ??= GhostPodcastApi.top()
        .catchError((Object _) => const <GhostPodcast>[]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ShelfHeader(
          icon: Icons.radio_rounded,
          title: 'Radio en vivo',
          onMore: () => ghostOpenRadioHub(context),
        ),
        ValueListenableBuilder<List<GhostStation>>(
          valueListenable: GhostRadioStore.instance.favorites,
          builder: (context, favorites, _) {
            return FutureBuilder<List<GhostStation>>(
              future: _stations,
              builder: (context, snapshot) {
                final seen = <String>{};
                final stations = <GhostStation>[
                  for (final station in [
                    ...favorites,
                    ...?snapshot.data,
                  ])
                    if (seen.add(station.id)) station,
                ].take(7).toList();
                if (stations.isEmpty) {
                  return snapshot.connectionState == ConnectionState.done
                      ? const SizedBox.shrink()
                      : const SizedBox(
                          height: 124,
                          child: Center(child: CircularProgressIndicator()),
                        );
                }
                return GhostStationStrip(
                  stations: stations,
                  onMore: () => ghostOpenRadioHub(context),
                );
              },
            );
          },
        ),
        _ShelfHeader(
          icon: Icons.podcasts_rounded,
          title: 'Podcasts',
          onMore: () => ghostOpenRadioHub(context, tab: 1),
        ),
        ValueListenableBuilder<List<GhostPodcast>>(
          valueListenable: GhostPodcastStore.instance.subscriptions,
          builder: (context, subs, _) {
            return FutureBuilder<List<GhostPodcast>>(
              future: _podcasts,
              builder: (context, snapshot) {
                final seen = <String>{};
                final podcasts = <GhostPodcast>[
                  for (final podcast in [...subs, ...?snapshot.data])
                    if (seen.add(podcast.feedUrl)) podcast,
                ].take(7).toList();
                if (podcasts.isEmpty) {
                  return snapshot.connectionState == ConnectionState.done
                      ? const SizedBox.shrink()
                      : const SizedBox(
                          height: 150,
                          child: Center(child: CircularProgressIndicator()),
                        );
                }
                return GhostPodcastStrip(
                  podcasts: podcasts,
                  onMore: () => ghostOpenRadioHub(context, tab: 1),
                );
              },
            );
          },
        ),
        // Audiolibros, abajo de Podcasts.
        GhostAudiobooksHomeShelf(
          header: _ShelfHeader(
            icon: Icons.menu_book_rounded,
            title: 'Audiolibros',
            onMore: () => ghostOpenRadioHub(context, tab: 2),
          ),
        ),
      ],
    );
  }
}

class _ShelfHeader extends StatelessWidget {
  const _ShelfHeader({
    required this.icon,
    required this.title,
    required this.onMore,
  });

  final IconData icon;
  final String title;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 20, 8, 8),
      child: Row(
        children: [
          Icon(icon, size: 22, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
          ),
          TextButton(onPressed: onMore, child: const Text('Ver más')),
        ],
      ),
    );
  }
}
