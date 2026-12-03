import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_live.dart';
import 'ghost_podcasts.dart';
import 'ghost_radio.dart';

/// Abre "Radio y Podcasts" (0 = Radio, 1 = Podcasts).
void ghostOpenRadioHub(BuildContext context, {int tab = 0}) {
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
      length: 2,
      initialIndex: initialTab.clamp(0, 1),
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
            ],
          ),
        ),
        body: const TabBarView(
          children: [GhostRadioView(), GhostPodcastsView()],
        ),
        bottomNavigationBar: const _HubNowPlaying(),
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

/// La sección de Radio y Podcasts en Inicio.
class GhostRadioHomeShelf extends StatefulWidget {
  const GhostRadioHomeShelf({super.key});

  @override
  State<GhostRadioHomeShelf> createState() => _GhostRadioHomeShelfState();
}

class _GhostRadioHomeShelfState extends State<GhostRadioHomeShelf> {
  @override
  void initState() {
    super.initState();
    unawaited(GhostRadioStore.instance.load());
    unawaited(GhostPodcastStore.instance.load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Radio y Podcasts',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => ghostOpenRadioHub(context),
                child: const Text('Ver todo'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: _HubCard(
                  icon: Icons.radio_rounded,
                  title: 'Radio en vivo',
                  subtitle: 'Emisoras de aquí y del mundo',
                  colors: const [Color(0xFFE53935), Color(0xFF8E24AA)],
                  onTap: () => ghostOpenRadioHub(context),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _HubCard(
                  icon: Icons.podcasts_rounded,
                  title: 'Podcasts',
                  subtitle: 'Seguí donde te quedaste',
                  colors: const [Color(0xFF1E88E5), Color(0xFF00897B)],
                  onTap: () => ghostOpenRadioHub(context, tab: 1),
                ),
              ),
            ],
          ),
        ),
        ValueListenableBuilder<List<GhostStation>>(
          valueListenable: GhostRadioStore.instance.favorites,
          builder: (context, favorites, _) {
            if (favorites.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 14),
              child: GhostStationStrip(stations: favorites),
            );
          },
        ),
        ValueListenableBuilder<List<GhostEpisode>>(
          valueListenable: GhostPodcastStore.instance.continueListening,
          builder: (context, episodes, _) {
            if (episodes.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: GhostEpisodeTile(
                episode: episodes.first,
                showPodcast: true,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _HubCard extends StatelessWidget {
  const _HubCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Color> colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: Colors.white, size: 28),
                const SizedBox(height: 18),
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12,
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
