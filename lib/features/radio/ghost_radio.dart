import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_live.dart';

/// Una emisora de Radio Browser (radio-browser.info, libre y gratis).
class GhostStation {
  const GhostStation({
    required this.id,
    required this.name,
    required this.streamUrl,
    this.favicon,
    this.tags = '',
    this.country = '',
    this.countryCode = '',
    this.codec = '',
    this.bitrate = 0,
  });

  final String id;
  final String name;
  final String streamUrl;
  final String? favicon;
  final String tags;
  final String country;
  final String countryCode;
  final String codec;
  final int bitrate;

  /// "Pop · Reguetón" con los dos primeros géneros.
  String get shortTags {
    final list = tags
        .split(',')
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .take(2)
        .map((tag) => tag[0].toUpperCase() + tag.substring(1))
        .toList();
    return list.join(' · ');
  }

  String get subtitle {
    final parts = <String>[
      if (shortTags.isNotEmpty) shortTags,
      if (country.isNotEmpty) country,
    ];
    return parts.isEmpty ? 'En vivo' : parts.join(' · ');
  }

  static GhostStation? fromApi(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['stationuuid']?.toString() ?? '';
    final name = (raw['name']?.toString() ?? '').trim();
    var url = (raw['url_resolved']?.toString() ?? '').trim();
    if (url.isEmpty) url = (raw['url']?.toString() ?? '').trim();
    if (id.isEmpty || name.isEmpty || url.isEmpty) return null;
    final favicon = (raw['favicon']?.toString() ?? '').trim();
    return GhostStation(
      id: id,
      name: name,
      streamUrl: url,
      favicon: favicon.startsWith('http') ? favicon : null,
      tags: raw['tags']?.toString() ?? '',
      country: raw['country']?.toString() ?? '',
      countryCode: raw['countrycode']?.toString() ?? '',
      codec: raw['codec']?.toString() ?? '',
      bitrate: (raw['bitrate'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toJson() => {
    'stationuuid': id,
    'name': name,
    'url_resolved': streamUrl,
    'favicon': favicon ?? '',
    'tags': tags,
    'country': country,
    'countrycode': countryCode,
    'codec': codec,
    'bitrate': bitrate,
  };

  TrackInfo toTrack() => TrackInfo(
    id: '$kGhostRadioPrefix$id',
    url: '$kGhostRadioPrefix$id',
    title: name,
    artist: subtitle,
    album: kGhostRadioAlbum,
    thumbnailUrl: favicon,
    streamUrl: streamUrl,
    extractor: kGhostDirectExtractor,
    streamCodec: codec.isEmpty ? null : codec.toLowerCase(),
    streamBitrate: bitrate > 0 ? bitrate * 1000 : null,
  );
}

/// Cliente de Radio Browser.
abstract final class GhostRadioApi {
  static const _base = 'https://all.api.radio-browser.info/json';

  static Future<List<GhostStation>> search({
    String? name,
    String? tag,
    String? countryCode,
    int limit = 40,
  }) async {
    final params = <String, String>{
      'hidebroken': 'true',
      'order': 'clickcount',
      'reverse': 'true',
      'limit': '$limit',
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      if (tag != null && tag.trim().isNotEmpty) 'tag': tag.trim(),
      if (countryCode != null) 'countrycode': countryCode,
    };
    final uri = Uri.parse(
      '$_base/stations/search',
    ).replace(queryParameters: params);
    final data = await ghostGetJson(uri);
    if (data is! List) return const <GhostStation>[];
    final seen = <String>{};
    return [
      for (final raw in data)
        if (GhostStation.fromApi(raw) case final station?)
          if (seen.add(station.name.toLowerCase())) station,
    ];
  }

  /// Avisa a Radio Browser que se escuchó (así mejora el orden para todos).
  static void countClick(GhostStation station) {
    unawaited(
      ghostGetText(
        Uri.parse('$_base/url/${station.id}'),
        timeout: const Duration(seconds: 8),
      ).then((_) {}, onError: (Object _) {}),
    );
  }
}

/// Tus emisoras favoritas y las últimas que escuchaste.
class GhostRadioStore {
  GhostRadioStore._();
  static final GhostRadioStore instance = GhostRadioStore._();

  static const _favKey = 'ghost_radio_favorites_v1';
  static const _recentKey = 'ghost_radio_recent_v1';

  final ValueNotifier<List<GhostStation>> favorites =
      ValueNotifier<List<GhostStation>>(const <GhostStation>[]);
  final ValueNotifier<List<GhostStation>> recent =
      ValueNotifier<List<GhostStation>>(const <GhostStation>[]);
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    favorites.value = _decode(prefs.getString(_favKey));
    recent.value = _decode(prefs.getString(_recentKey));
  }

  List<GhostStation> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const <GhostStation>[];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const <GhostStation>[];
      return [
        for (final item in list)
          if (GhostStation.fromApi(item) case final station?) station,
      ];
    } on Object {
      return const <GhostStation>[];
    }
  }

  Future<void> _save(String key, List<GhostStation> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      key,
      jsonEncode([for (final station in list) station.toJson()]),
    );
  }

  bool isFavorite(GhostStation station) =>
      favorites.value.any((item) => item.id == station.id);

  Future<void> toggleFavorite(GhostStation station) async {
    await load();
    final list = List<GhostStation>.of(favorites.value);
    if (list.any((item) => item.id == station.id)) {
      list.removeWhere((item) => item.id == station.id);
    } else {
      list.insert(0, station);
    }
    favorites.value = List.unmodifiable(list);
    await _save(_favKey, list);
  }

  Future<void> addRecent(GhostStation station) async {
    await load();
    final list = List<GhostStation>.of(recent.value)
      ..removeWhere((item) => item.id == station.id)
      ..insert(0, station);
    if (list.length > 12) list.removeRange(12, list.length);
    recent.value = List.unmodifiable(list);
    await _save(_recentKey, list);
  }
}

/// Pone una emisora en el reproductor.
Future<void> ghostPlayStation(
  BuildContext context,
  WidgetRef ref,
  GhostStation station,
) async {
  unawaited(HapticFeedback.selectionClick());
  GhostRadioApi.countClick(station);
  unawaited(GhostRadioStore.instance.addRecent(station));
  try {
    await ref
        .read(playerControllerProvider.notifier)
        .playRemote(station.toTrack());
  } on Object {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('No se pudo conectar con ${station.name}.')),
      );
    }
  }
}

/// Géneros para explorar.
const List<(String, String, IconData)> kGhostRadioGenres = [
  ('Pop', 'pop', Icons.star_rounded),
  ('Reguetón', 'reggaeton', Icons.local_fire_department_rounded),
  ('Rock', 'rock', Icons.bolt_rounded),
  ('Salsa', 'salsa', Icons.nightlife_rounded),
  ('Cumbia', 'cumbia', Icons.celebration_rounded),
  ('Baladas', 'ballad', Icons.favorite_rounded),
  ('Cristiana', 'christian', Icons.church_rounded),
  ('Electrónica', 'electronic', Icons.graphic_eq_rounded),
  ('Hip-hop', 'hip hop', Icons.mic_external_on_rounded),
  ('Jazz', 'jazz', Icons.piano_rounded),
  ('Clásica', 'classical', Icons.music_note_rounded),
  ('Noticias', 'news', Icons.newspaper_rounded),
];

/// Pestaña "Radio" dentro de Radio y Podcasts.
class GhostRadioView extends ConsumerStatefulWidget {
  const GhostRadioView({super.key});

  @override
  ConsumerState<GhostRadioView> createState() => _GhostRadioViewState();
}

class _GhostRadioViewState extends ConsumerState<GhostRadioView>
    with AutomaticKeepAliveClientMixin {
  final _searchController = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _genreLabel;
  late Future<List<GhostStation>> _nearby;
  Future<List<GhostStation>>? _results;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(GhostRadioStore.instance.load());
    _nearby = GhostRadioApi.search(countryCode: 'SV', limit: 30);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _genreLabel = null;
        _results = _query.isEmpty
            ? null
            : GhostRadioApi.search(name: _query, limit: 40);
      });
    });
  }

  void _openGenre(String label, String tag) {
    setState(() {
      _genreLabel = label;
      _query = '';
      _searchController.clear();
      _results = GhostRadioApi.search(tag: tag, limit: 50);
    });
  }

  void _clearFilter() {
    setState(() {
      _genreLabel = null;
      _query = '';
      _searchController.clear();
      _results = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final filtering = _results != null;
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
                hintText: 'Buscar emisoras',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: filtering
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: _clearFilter,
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
        if (filtering) ...[
          SliverToBoxAdapter(
            child: _SectionTitle(
              _genreLabel != null
                  ? 'Radio $_genreLabel'
                  : 'Resultados para "$_query"',
            ),
          ),
          _StationListSliver(future: _results!),
        ] else ...[
          SliverToBoxAdapter(
            child: ValueListenableBuilder<List<GhostStation>>(
              valueListenable: GhostRadioStore.instance.favorites,
              builder: (context, favorites, _) {
                if (favorites.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _SectionTitle('Tus emisoras'),
                    GhostStationStrip(stations: favorites),
                  ],
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: ValueListenableBuilder<List<GhostStation>>(
              valueListenable: GhostRadioStore.instance.recent,
              builder: (context, recent, _) {
                if (recent.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _SectionTitle('Escuchadas hace poco'),
                    GhostStationStrip(stations: recent),
                  ],
                );
              },
            ),
          ),
          const SliverToBoxAdapter(child: _SectionTitle('Géneros')),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 200,
                mainAxisExtent: 58,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final (label, tag, icon) = kGhostRadioGenres[index];
                final hue = (index * 29) % 360;
                final color = HSLColor.fromAHSL(
                  1,
                  hue.toDouble(),
                  0.55,
                  theme.brightness == Brightness.dark ? 0.32 : 0.55,
                ).toColor();
                return Material(
                  color: color,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _openGenre(label, tag),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          Icon(icon, color: Colors.white, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }, childCount: kGhostRadioGenres.length),
            ),
          ),
          const SliverToBoxAdapter(
            child: _SectionTitle('Cerca de vos · El Salvador'),
          ),
          _StationListSliver(future: _nearby),
        ],
        SliverToBoxAdapter(
          child: SizedBox(height: 120 + MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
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

class _StationListSliver extends StatelessWidget {
  const _StationListSliver({required this.future});
  final Future<List<GhostStation>> future;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<GhostStation>>(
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
        final stations = snapshot.data ?? const <GhostStation>[];
        if (snapshot.hasError || stations.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                snapshot.hasError
                    ? 'No se pudo cargar la radio. Revisá tu internet.'
                    : 'No se encontraron emisoras.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return SliverList.builder(
          itemCount: stations.length,
          itemBuilder: (context, index) =>
              GhostStationTile(station: stations[index]),
        );
      },
    );
  }
}

/// Logo de la emisora (o un ícono de radio si no tiene).
class GhostStationLogo extends StatelessWidget {
  const GhostStationLogo({required this.station, this.size = 52, super.key});
  final GhostStation station;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: colors.primary.withValues(alpha: 0.16),
      child: Center(
        child: Icon(
          Icons.radio_rounded,
          color: colors.primary,
          size: size * 0.48,
        ),
      ),
    );
    final favicon = station.favicon;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: SizedBox.square(
        dimension: size,
        child: favicon == null
            ? placeholder
            : ColoredBox(
                color: Colors.white,
                child: Image.network(
                  favicon,
                  fit: BoxFit.cover,
                  cacheWidth: (size * 3).round(),
                  errorBuilder: (_, _, _) => placeholder,
                ),
              ),
      ),
    );
  }
}

class GhostStationTile extends ConsumerWidget {
  const GhostStationTile({required this.station, super.key});
  final GhostStation station;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(
      playerControllerProvider.select(
        (value) =>
            value.value?.trackId == '$kGhostRadioPrefix${station.id}' ||
            value.value?.sourceUrl == '$kGhostRadioPrefix${station.id}',
      ),
    );
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: GhostStationLogo(station: station),
      title: Text(
        station.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: playing ? colors.primary : null,
        ),
      ),
      subtitle: Text(
        playing ? 'Sonando ahora · En vivo' : station.subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: ValueListenableBuilder<List<GhostStation>>(
        valueListenable: GhostRadioStore.instance.favorites,
        builder: (context, _, _) {
          final fav = GhostRadioStore.instance.isFavorite(station);
          return IconButton(
            tooltip: fav ? 'Quitar de tus emisoras' : 'Guardar emisora',
            onPressed: () => GhostRadioStore.instance.toggleFavorite(station),
            icon: Icon(
              fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: fav ? colors.primary : null,
            ),
          );
        },
      ),
      onTap: () => ghostPlayStation(context, ref, station),
    );
  }
}

/// Fila horizontal de emisoras (tus favoritas, recientes; también en Inicio).
class GhostStationStrip extends ConsumerWidget {
  const GhostStationStrip({required this.stations, this.onMore, super.key});
  final List<GhostStation> stations;

  /// Si viene, al final sale el círculo de "Ver más".
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      height: 124,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: stations.length + (onMore == null ? 0 : 1),
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (index >= stations.length) {
            return GhostSeeMoreTile(onTap: onMore!, size: 80);
          }
          final station = stations[index];
          return SizedBox(
            width: 86,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => ghostPlayStation(context, ref, station),
              child: Column(
                children: [
                  GhostStationLogo(station: station, size: 80),
                  const SizedBox(height: 8),
                  Text(
                    station.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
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

/// El círculo de "Ver más" al final de cada fila.
class GhostSeeMoreTile extends StatelessWidget {
  const GhostSeeMoreTile({
    required this.onTap,
    required this.size,
    super.key,
  });

  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: size,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Column(
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(size * 0.24),
                color: colors.primary.withValues(alpha: 0.12),
                border: Border.all(
                  color: colors.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Icon(
                Icons.arrow_forward_rounded,
                color: colors.primary,
                size: size * 0.36,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Ver más',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
