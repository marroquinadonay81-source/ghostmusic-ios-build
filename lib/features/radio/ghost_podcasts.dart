import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../../services/player/player_service.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_live.dart';
import 'ghost_radio.dart' show GhostSeeMoreTile;

/// Un podcast (del buscador de Apple Podcasts, que es libre).
class GhostPodcast {
  const GhostPodcast({
    required this.id,
    required this.title,
    required this.author,
    required this.feedUrl,
    this.artwork,
  });

  final String id;
  final String title;
  final String author;
  final String feedUrl;
  final String? artwork;

  static GhostPodcast? fromItunes(Object? raw) {
    if (raw is! Map) return null;
    final feed = (raw['feedUrl']?.toString() ?? '').trim();
    final title = (raw['collectionName'] ?? raw['trackName'] ?? '')
        .toString()
        .trim();
    if (feed.isEmpty || title.isEmpty) return null;
    return GhostPodcast(
      id: (raw['collectionId'] ?? raw['trackId'] ?? feed).toString(),
      title: title,
      author: (raw['artistName']?.toString() ?? '').trim(),
      feedUrl: feed,
      artwork: (raw['artworkUrl600'] ?? raw['artworkUrl100'])?.toString(),
    );
  }

  static GhostPodcast? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final feed = raw['feedUrl']?.toString() ?? '';
    final title = raw['title']?.toString() ?? '';
    if (feed.isEmpty || title.isEmpty) return null;
    return GhostPodcast(
      id: raw['id']?.toString() ?? feed,
      title: title,
      author: raw['author']?.toString() ?? '',
      feedUrl: feed,
      artwork: raw['artwork']?.toString(),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'feedUrl': feedUrl,
    'artwork': artwork,
  };
}

/// Un episodio del RSS del podcast.
class GhostEpisode {
  const GhostEpisode({
    required this.key,
    required this.title,
    required this.audioUrl,
    required this.podcast,
    this.published,
    this.duration,
    this.artwork,
    this.summary = '',
  });

  final String key;
  final String title;
  final String audioUrl;
  final GhostPodcast podcast;
  final DateTime? published;
  final Duration? duration;
  final String? artwork;
  final String summary;

  String get trackId => '$kGhostPodcastPrefix$key';

  TrackInfo toTrack() => TrackInfo(
    id: trackId,
    url: trackId,
    title: title,
    artist: podcast.title,
    album: podcast.title,
    thumbnailUrl: artwork ?? podcast.artwork,
    duration: duration,
    streamUrl: audioUrl,
    extractor: kGhostDirectExtractor,
  );

  Map<String, Object?> toJson() => {
    'key': key,
    'title': title,
    'audioUrl': audioUrl,
    'podcast': podcast.toJson(),
    'published': published?.millisecondsSinceEpoch,
    'duration': duration?.inSeconds,
    'artwork': artwork,
  };

  static GhostEpisode? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final podcast = GhostPodcast.fromJson(raw['podcast']);
    final key = raw['key']?.toString() ?? '';
    final audio = raw['audioUrl']?.toString() ?? '';
    if (podcast == null || key.isEmpty || audio.isEmpty) return null;
    final published = (raw['published'] as num?)?.toInt();
    final seconds = (raw['duration'] as num?)?.toInt();
    return GhostEpisode(
      key: key,
      title: raw['title']?.toString() ?? '',
      audioUrl: audio,
      podcast: podcast,
      published: published == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(published),
      duration: seconds == null ? null : Duration(seconds: seconds),
      artwork: raw['artwork']?.toString(),
    );
  }
}

XmlElement? _firstOf(Iterable<XmlElement> elements) {
  for (final element in elements) {
    return element;
  }
  return null;
}

abstract final class GhostPodcastApi {
  static Future<List<GhostPodcast>> search(String term) async {
    final uri = Uri.https('itunes.apple.com', '/search', {
      'media': 'podcast',
      'term': term,
      'limit': '30',
    });
    final data = await ghostGetJson(uri);
    final results = data is Map ? data['results'] : null;
    if (results is! List) return const <GhostPodcast>[];
    return [
      for (final raw in results)
        if (GhostPodcast.fromItunes(raw) case final podcast?) podcast,
    ];
  }

  /// Los podcasts más escuchados (El Salvador; si no hay, México).
  static Future<List<GhostPodcast>> top() async {
    for (final country in const ['sv', 'mx']) {
      try {
        final chart = await ghostGetJson(
          Uri.parse(
            'https://rss.applemarketingtools.com/api/v2/$country/podcasts/top/25/podcasts.json',
          ),
        );
        final feed = chart is Map ? chart['feed'] : null;
        final items = feed is Map ? feed['results'] : null;
        if (items is! List || items.isEmpty) continue;
        final ids = [
          for (final item in items)
            if (item is Map && item['id'] != null) item['id'].toString(),
        ];
        final lookup = await ghostGetJson(
          Uri.https('itunes.apple.com', '/lookup', {'id': ids.join(',')}),
        );
        final results = lookup is Map ? lookup['results'] : null;
        if (results is! List) continue;
        final list = [
          for (final raw in results)
            if (GhostPodcast.fromItunes(raw) case final podcast?) podcast,
        ];
        if (list.isNotEmpty) return list;
      } on Object {
        // probar el siguiente país
      }
    }
    return const <GhostPodcast>[];
  }

  static Future<List<GhostEpisode>> episodes(GhostPodcast podcast) async {
    final text = await ghostGetText(
      Uri.parse(podcast.feedUrl),
      timeout: const Duration(seconds: 20),
    );
    final doc = XmlDocument.parse(text);
    final channel = _firstOf(doc.findAllElements('channel'));
    if (channel == null) return const <GhostEpisode>[];
    String? channelImage;
    for (final element in channel.childElements) {
      if (element.name.local == 'image') {
        channelImage ??=
            element.getAttribute('href') ??
            _firstOf(element.findElements('url'))?.innerText.trim();
      }
    }
    final base = GhostPodcast(
      id: podcast.id,
      title: podcast.title,
      author: podcast.author,
      feedUrl: podcast.feedUrl,
      artwork: podcast.artwork ?? channelImage,
    );
    final episodes = <GhostEpisode>[];
    for (final item in channel.findElements('item')) {
      String? child(String local) {
        for (final element in item.childElements) {
          if (element.name.local == local) return element.innerText.trim();
        }
        return null;
      }

      final enclosure = _firstOf(item.findElements('enclosure'));
      final audio = enclosure?.getAttribute('url')?.trim() ?? '';
      if (audio.isEmpty) continue;
      String? image;
      for (final element in item.childElements) {
        if (element.name.local == 'image') {
          image ??= element.getAttribute('href');
        }
      }
      final guid = child('guid') ?? audio;
      final title = child('title') ?? 'Episodio';
      episodes.add(
        GhostEpisode(
          key: _hash('${podcast.feedUrl}|$guid'),
          title: title,
          audioUrl: audio,
          podcast: base,
          published: _parseDate(child('pubDate')),
          duration: _parseDuration(child('duration')),
          artwork: image,
          summary: _stripHtml(child('summary') ?? child('description') ?? ''),
        ),
      );
      if (episodes.length >= 150) break;
    }
    return episodes;
  }

  static String _hash(String value) {
    var h = 0x811c9dc5;
    for (final unit in utf8.encode(value)) {
      h ^= unit;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0') +
        value.length.toRadixString(16);
  }

  static Duration? _parseDuration(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split(':').map((p) => int.tryParse(p.trim())).toList();
    if (parts.any((p) => p == null)) return null;
    var seconds = 0;
    for (final part in parts) {
      seconds = seconds * 60 + part!;
    }
    return seconds > 0 ? Duration(seconds: seconds) : null;
  }

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };

  static DateTime? _parseDate(String? raw) {
    if (raw == null) return null;
    final match = RegExp(
      r'(\d{1,2})\s+([A-Za-z]{3})[a-z]*\s+(\d{4})',
    ).firstMatch(raw);
    if (match == null) return DateTime.tryParse(raw);
    final month = _months[match.group(2)!.toLowerCase()];
    if (month == null) return null;
    return DateTime(
      int.parse(match.group(3)!),
      month,
      int.parse(match.group(1)!),
    );
  }

  static String _stripHtml(String raw) => raw
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Tus suscripciones y dónde te quedaste en cada episodio.
class GhostPodcastStore {
  GhostPodcastStore._();
  static final GhostPodcastStore instance = GhostPodcastStore._();

  static const _subsKey = 'ghost_podcast_subs_v1';
  static const _progressKey = 'ghost_podcast_progress_v1';
  static const _continueKey = 'ghost_podcast_continue_v1';

  final ValueNotifier<List<GhostPodcast>> subscriptions =
      ValueNotifier<List<GhostPodcast>>(const <GhostPodcast>[]);
  final ValueNotifier<List<GhostEpisode>> continueListening =
      ValueNotifier<List<GhostEpisode>>(const <GhostEpisode>[]);

  /// key → [posición en segundos, duración en segundos, terminado 0/1].
  final ValueNotifier<Map<String, List<int>>> progress =
      ValueNotifier<Map<String, List<int>>>(const <String, List<int>>{});
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    try {
      final subs = jsonDecode(prefs.getString(_subsKey) ?? '[]');
      if (subs is List) {
        subscriptions.value = [
          for (final raw in subs)
            if (GhostPodcast.fromJson(raw) case final podcast?) podcast,
        ];
      }
      final cont = jsonDecode(prefs.getString(_continueKey) ?? '[]');
      if (cont is List) {
        continueListening.value = [
          for (final raw in cont)
            if (GhostEpisode.fromJson(raw) case final episode?) episode,
        ];
      }
      final prog = jsonDecode(prefs.getString(_progressKey) ?? '{}');
      if (prog is Map) {
        progress.value = {
          for (final entry in prog.entries)
            if (entry.value is List)
              entry.key.toString(): [
                for (final n in entry.value as List) (n as num).toInt(),
              ],
        };
      }
    } on Object {
      // datos viejos o dañados: se empieza de cero
    }
  }

  bool isSubscribed(GhostPodcast podcast) =>
      subscriptions.value.any((item) => item.feedUrl == podcast.feedUrl);

  Future<void> toggleSubscription(GhostPodcast podcast) async {
    await load();
    final list = List<GhostPodcast>.of(subscriptions.value);
    if (list.any((item) => item.feedUrl == podcast.feedUrl)) {
      list.removeWhere((item) => item.feedUrl == podcast.feedUrl);
    } else {
      list.insert(0, podcast);
    }
    subscriptions.value = List.unmodifiable(list);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _subsKey,
      jsonEncode([for (final item in list) item.toJson()]),
    );
  }

  Duration? resumePosition(GhostEpisode episode) {
    final entry = progress.value[episode.key];
    if (entry == null || entry.length < 3 || entry[2] == 1) return null;
    return entry[0] > 10 ? Duration(seconds: entry[0]) : null;
  }

  double? fraction(GhostEpisode episode) {
    final entry = progress.value[episode.key];
    if (entry == null || entry.length < 3) return null;
    if (entry[2] == 1) return 1;
    if (entry[1] <= 0) return null;
    return (entry[0] / entry[1]).clamp(0.0, 1.0);
  }

  Future<void> saveProgress(
    GhostEpisode episode,
    Duration position,
    Duration? duration,
  ) async {
    final total = duration?.inSeconds ?? episode.duration?.inSeconds ?? 0;
    final pos = position.inSeconds;
    final done = total > 0 && pos >= total - 30;
    final map = Map<String, List<int>>.of(progress.value)
      ..[episode.key] = [pos, total, done ? 1 : 0];
    if (map.length > 400) {
      map.remove(map.keys.first);
    }
    progress.value = map;
    var cont = List<GhostEpisode>.of(continueListening.value)
      ..removeWhere((item) => item.key == episode.key);
    if (!done) cont.insert(0, episode);
    if (cont.length > 10) cont = cont.sublist(0, 10);
    continueListening.value = List.unmodifiable(cont);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_progressKey, jsonEncode(map));
    await prefs.setString(
      _continueKey,
      jsonEncode([for (final item in cont) item.toJson()]),
    );
  }
}

/// Sigue la posición del episodio que suena para retomarlo después.
class _GhostEpisodeTracker {
  static Timer? _timer;
  static GhostEpisode? _episode;

  static void start(ProviderContainer container, GhostEpisode episode) {
    _timer?.cancel();
    _episode = episode;
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      final current = _episode;
      if (current == null) return;
      final PlayerSnapshot? snapshot = container
          .read(playerControllerProvider)
          .value;
      if (snapshot == null ||
          (snapshot.trackId != current.trackId &&
              snapshot.sourceUrl != current.trackId)) {
        _timer?.cancel();
        _timer = null;
        _episode = null;
        return;
      }
      if (snapshot.status != PlayerStatus.playing) return;
      unawaited(
        GhostPodcastStore.instance.saveProgress(
          current,
          snapshot.position,
          snapshot.duration,
        ),
      );
    });
  }
}

/// Pone un episodio en el reproductor, retomando donde te quedaste.
Future<void> ghostPlayEpisode(
  BuildContext context,
  WidgetRef ref,
  GhostEpisode episode,
) async {
  unawaited(HapticFeedback.selectionClick());
  final container = ProviderScope.containerOf(context, listen: false);
  await GhostPodcastStore.instance.load();
  final resume = GhostPodcastStore.instance.resumePosition(episode);
  final notifier = ref.read(playerControllerProvider.notifier);
  try {
    await notifier.playRemote(episode.toTrack());
    unawaited(
      GhostPodcastStore.instance.saveProgress(
        episode,
        resume ?? Duration.zero,
        episode.duration,
      ),
    );
    _GhostEpisodeTracker.start(container, episode);
    if (resume != null) {
      // Esperar a que cargue antes de saltar a donde te quedaste.
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        final snap = container.read(playerControllerProvider).value;
        if (snap != null && snap.status == PlayerStatus.playing) {
          await notifier.seek(resume);
          break;
        }
      }
    }
  } on Object {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('No se pudo reproducir el episodio.')),
      );
    }
  }
}

String _formatDuration(Duration? d) {
  if (d == null) return '';
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  return h > 0 ? '$h h $m min' : '${d.inMinutes} min';
}

String _formatDate(DateTime? date) {
  if (date == null) return '';
  const months = [
    'ene', 'feb', 'mar', 'abr', 'may', 'jun', //
    'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

class GhostPodcastArt extends StatelessWidget {
  const GhostPodcastArt({required this.url, this.size = 56, super.key});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: colors.primary.withValues(alpha: 0.16),
      child: Icon(Icons.podcasts_rounded, color: colors.primary),
    );
    final image = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.18),
      child: SizedBox.square(
        dimension: size,
        child: image == null || image.isEmpty
            ? placeholder
            : Image.network(
                image,
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round(),
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

/// Pestaña "Podcasts" dentro de Radio y Podcasts.
class GhostPodcastsView extends ConsumerStatefulWidget {
  const GhostPodcastsView({super.key});

  @override
  ConsumerState<GhostPodcastsView> createState() => _GhostPodcastsViewState();
}

class _GhostPodcastsViewState extends ConsumerState<GhostPodcastsView>
    with AutomaticKeepAliveClientMixin {
  final _searchController = TextEditingController();
  Timer? _debounce;
  String _query = '';
  Future<List<GhostPodcast>>? _results;
  late final Future<List<GhostPodcast>> _top = GhostPodcastApi.top();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(GhostPodcastStore.instance.load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _results = _query.isEmpty ? null : GhostPodcastApi.search(_query);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: _onSearch,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Buscar podcasts',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _results != null
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _results = null;
                          });
                        },
                      )
                    : null,
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
        if (_results != null) ...[
          SliverToBoxAdapter(child: _PodTitle('Resultados para "$_query"')),
          _PodcastListSliver(future: _results!),
        ] else ...[
          SliverToBoxAdapter(
            child: ValueListenableBuilder<List<GhostEpisode>>(
              valueListenable: GhostPodcastStore.instance.continueListening,
              builder: (context, episodes, _) {
                if (episodes.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _PodTitle('Seguir escuchando'),
                    for (final episode in episodes.take(5))
                      GhostEpisodeTile(episode: episode, showPodcast: true),
                  ],
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: ValueListenableBuilder<List<GhostPodcast>>(
              valueListenable: GhostPodcastStore.instance.subscriptions,
              builder: (context, subs, _) {
                if (subs.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _PodTitle('Tus podcasts'),
                    GhostPodcastStrip(podcasts: subs),
                  ],
                );
              },
            ),
          ),
          const SliverToBoxAdapter(child: _PodTitle('Populares')),
          _PodcastListSliver(future: _top),
        ],
        SliverToBoxAdapter(
          child: SizedBox(height: 120 + MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }
}

class _PodTitle extends StatelessWidget {
  const _PodTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),
    );
  }
}

void ghostOpenPodcast(BuildContext context, GhostPodcast podcast) {
  unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GhostPodcastPage(podcast: podcast),
      ),
    ),
  );
}

class _PodcastListSliver extends StatelessWidget {
  const _PodcastListSliver({required this.future});
  final Future<List<GhostPodcast>> future;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<GhostPodcast>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        final podcasts = snapshot.data ?? const <GhostPodcast>[];
        if (snapshot.hasError || podcasts.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                snapshot.hasError
                    ? 'No se pudieron cargar los podcasts. Revisá tu internet.'
                    : 'No se encontraron podcasts.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return SliverList.builder(
          itemCount: podcasts.length,
          itemBuilder: (context, index) {
            final podcast = podcasts[index];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: GhostPodcastArt(url: podcast.artwork),
              title: Text(
                podcast.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                podcast.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => ghostOpenPodcast(context, podcast),
            );
          },
        );
      },
    );
  }
}

/// Fila horizontal de podcasts (tus suscripciones; también en Inicio).
class GhostPodcastStrip extends StatelessWidget {
  const GhostPodcastStrip({required this.podcasts, this.onMore, super.key});
  final List<GhostPodcast> podcasts;

  /// Si viene, al final sale el círculo de "Ver más".
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 150,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: podcasts.length + (onMore == null ? 0 : 1),
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (index >= podcasts.length) {
            return GhostSeeMoreTile(onTap: onMore!, size: 104);
          }
          final podcast = podcasts[index];
          return SizedBox(
            width: 104,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => ghostOpenPodcast(context, podcast),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GhostPodcastArt(url: podcast.artwork, size: 104),
                  const SizedBox(height: 6),
                  Text(
                    podcast.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class GhostEpisodeTile extends ConsumerWidget {
  const GhostEpisodeTile({
    required this.episode,
    this.showPodcast = false,
    super.key,
  });

  final GhostEpisode episode;
  final bool showPodcast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(
      playerControllerProvider.select(
        (value) =>
            value.value?.trackId == episode.trackId ||
            value.value?.sourceUrl == episode.trackId,
      ),
    );
    final colors = Theme.of(context).colorScheme;
    return ValueListenableBuilder<Map<String, List<int>>>(
      valueListenable: GhostPodcastStore.instance.progress,
      builder: (context, _, _) {
        final fraction = GhostPodcastStore.instance.fraction(episode);
        final done = fraction == 1;
        final meta = <String>[
          if (showPodcast) episode.podcast.title,
          if (!showPodcast && episode.published != null)
            _formatDate(episode.published),
          if (episode.duration != null) _formatDuration(episode.duration),
          if (done) 'Escuchado',
        ].join(' · ');
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          leading: GhostPodcastArt(
            url: episode.artwork ?? episode.podcast.artwork,
            size: 52,
          ),
          title: Text(
            episode.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: playing
                  ? colors.primary
                  : done
                  ? colors.onSurface.withValues(alpha: 0.55)
                  : null,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (fraction != null && !done) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 3,
                  ),
                ),
              ],
            ],
          ),
          trailing: Icon(
            playing ? Icons.graphic_eq_rounded : Icons.play_circle_rounded,
            color: colors.primary,
            size: 30,
          ),
          onTap: () => ghostPlayEpisode(context, ref, episode),
        );
      },
    );
  }
}

/// La página de un podcast con sus episodios.
class GhostPodcastPage extends StatefulWidget {
  const GhostPodcastPage({required this.podcast, super.key});
  final GhostPodcast podcast;

  @override
  State<GhostPodcastPage> createState() => _GhostPodcastPageState();
}

class _GhostPodcastPageState extends State<GhostPodcastPage> {
  late Future<List<GhostEpisode>> _episodes = GhostPodcastApi.episodes(
    widget.podcast,
  );

  @override
  void initState() {
    super.initState();
    unawaited(GhostPodcastStore.instance.load());
  }

  @override
  Widget build(BuildContext context) {
    final podcast = widget.podcast;
    final theme = Theme.of(context);
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(pinned: true, title: Text(podcast.title)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GhostPodcastArt(url: podcast.artwork, size: 120),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          podcast.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          podcast.author,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 12),
                        ValueListenableBuilder<List<GhostPodcast>>(
                          valueListenable:
                              GhostPodcastStore.instance.subscriptions,
                          builder: (context, _, _) {
                            final subscribed = GhostPodcastStore.instance
                                .isSubscribed(podcast);
                            return subscribed
                                ? OutlinedButton.icon(
                                    onPressed: () => GhostPodcastStore.instance
                                        .toggleSubscription(podcast),
                                    icon: const Icon(Icons.check_rounded),
                                    label: const Text('Suscrito'),
                                  )
                                : FilledButton.icon(
                                    onPressed: () => GhostPodcastStore.instance
                                        .toggleSubscription(podcast),
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Suscribirme'),
                                  );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          FutureBuilder<List<GhostEpisode>>(
            future: _episodes,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                );
              }
              final episodes = snapshot.data ?? const <GhostEpisode>[];
              if (snapshot.hasError || episodes.isEmpty) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      children: [
                        Text(
                          snapshot.hasError
                              ? 'No se pudieron cargar los episodios.'
                              : 'Este podcast no tiene episodios.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () => setState(() {
                            _episodes = GhostPodcastApi.episodes(podcast);
                          }),
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return SliverList.builder(
                itemCount: episodes.length,
                itemBuilder: (context, index) =>
                    GhostEpisodeTile(episode: episodes[index]),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 60)),
        ],
      ),
    );
  }
}
