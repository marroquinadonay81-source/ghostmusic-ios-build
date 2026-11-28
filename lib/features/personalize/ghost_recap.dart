// Estadísticas y "Tu Resumen" (tipo Wrapped) de GhostMusic.
// Todo se calcula con tu historial guardado en el teléfono.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/widgets/source_image.dart';

const _months = [
  'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
  'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre',
];

class _Play {
  _Play(this.key, this.title, this.artist, this.album, this.art, this.ms, this.at);
  final String key;
  final String title;
  final String artist;
  final String album;
  final String? art;
  final int ms;
  final DateTime at;
}

class GhostRecapItem {
  GhostRecapItem(this.name, this.subtitle, this.art, this.ms, this.plays);
  final String name;
  final String subtitle;
  final String? art;
  final int ms;
  final int plays;
}

class GhostRecapPeriod {
  GhostRecapPeriod({
    required this.totalMs,
    required this.songs,
    required this.artists,
    required this.albums,
    required this.byHour,
    required this.byDay,
  });

  final int totalMs;
  final List<GhostRecapItem> songs;
  final List<GhostRecapItem> artists;
  final List<GhostRecapItem> albums;
  final List<int> byHour;
  final List<int> byDay;

  int get songCount => songs.length;
  int get artistCount => artists.length;
  int get albumCount => albums.length;

  /// "Personalidad" según cuándo y cómo escuchás.
  ({String title, String body}) get personality {
    final night = byHour.sublist(0, 5).fold<int>(0, (a, b) => a + b) +
        byHour.sublist(22).fold<int>(0, (a, b) => a + b);
    final morning = byHour.sublist(5, 12).fold<int>(0, (a, b) => a + b);
    final total = byHour.fold<int>(0, (a, b) => a + b);
    final loyal = artists.isNotEmpty && totalMs > 0 && artists.first.ms / totalMs > 0.35;
    if (total > 0 && night / total > 0.35) {
      return (title: 'Fantasma nocturno', body: 'Tu música vive de noche: más de un tercio la escuchás después de las 10 pm.');
    }
    if (loyal) {
      return (title: 'Fan de corazón', body: '${artists.first.name} se lleva más de un tercio de todo lo que escuchás.');
    }
    if (artistCount > 60) {
      return (title: 'Explorador', body: 'Escuchaste $artistCount artistas distintos: siempre andás buscando algo nuevo.');
    }
    if (total > 0 && morning / total > 0.4) {
      return (title: 'Madrugador', body: 'Arrancás el día con música: casi la mitad la escuchás en la mañana.');
    }
    return (title: 'Equilibrado', body: 'Un poco de todo, a toda hora. Tu música te acompaña siempre.');
  }
}

List<_Play> _parse(List<Map<String, Object?>> rows) {
  final out = <_Play>[];
  for (final row in rows) {
    final ms = (row['listened_ms'] as num?)?.toInt() ?? 0;
    if (ms <= 0) continue;
    final at = DateTime.tryParse(row['played_at']?.toString() ?? '') ??
        DateTime.tryParse(row['started_at']?.toString() ?? '');
    if (at == null) continue;
    var artist = '';
    try {
      final list = jsonDecode(row['artists_json']?.toString() ?? '[]');
      if (list is List && list.isNotEmpty) artist = list.first.toString().trim();
    } on Object catch (_) {}
    final title = row['title']?.toString().trim() ?? '';
    if (title.isEmpty) continue;
    out.add(_Play(
      row['track_key']?.toString() ?? title,
      title,
      artist,
      row['album']?.toString().trim() ?? '',
      row['thumbnail_url']?.toString(),
      ms,
      at.toLocal(),
    ));
  }
  return out;
}

GhostRecapPeriod _summarize(Iterable<_Play> plays) {
  var total = 0;
  final songs = <String, GhostRecapItem>{};
  final artists = <String, GhostRecapItem>{};
  final albums = <String, GhostRecapItem>{};
  final byHour = List<int>.filled(24, 0);
  final byDay = List<int>.filled(7, 0);
  for (final p in plays) {
    total += p.ms;
    byHour[p.at.hour] += p.ms;
    byDay[p.at.weekday - 1] += p.ms;
    final s = songs[p.key];
    songs[p.key] = GhostRecapItem(p.title, p.artist, s?.art ?? p.art, (s?.ms ?? 0) + p.ms, (s?.plays ?? 0) + 1);
    if (p.artist.isNotEmpty) {
      final a = artists[p.artist];
      artists[p.artist] = GhostRecapItem(p.artist, '', a?.art ?? p.art, (a?.ms ?? 0) + p.ms, (a?.plays ?? 0) + 1);
    }
    if (p.album.isNotEmpty) {
      final al = albums[p.album];
      albums[p.album] = GhostRecapItem(p.album, p.artist, al?.art ?? p.art, (al?.ms ?? 0) + p.ms, (al?.plays ?? 0) + 1);
    }
  }
  List<GhostRecapItem> sorted(Map<String, GhostRecapItem> m) =>
      m.values.toList()..sort((a, b) => b.ms.compareTo(a.ms));
  return GhostRecapPeriod(
    totalMs: total,
    songs: sorted(songs),
    artists: sorted(artists),
    albums: sorted(albums),
    byHour: byHour,
    byDay: byDay,
  );
}

final _recapPlaysProvider = FutureProvider.autoDispose<List<_Play>>((ref) async {
  final rows = await ref.watch(databaseServiceProvider).ghostRecapRows();
  return _parse(rows);
});

String _hm(int ms) {
  final minutes = ms ~/ 60000;
  return '${minutes ~/ 60}h ${minutes % 60}m';
}

Future<void> openGhostStats(BuildContext context) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(builder: (_) => const GhostStatsPage()),
);

class GhostStatsPage extends ConsumerStatefulWidget {
  const GhostStatsPage({super.key});

  @override
  ConsumerState<GhostStatsPage> createState() => _GhostStatsPageState();
}

class _GhostStatsPageState extends ConsumerState<GhostStatsPage> {
  late int _year = DateTime.now().year;
  late int _month = DateTime.now().month; // 0 = todo el año

  @override
  Widget build(BuildContext context) {
    final plays = ref.watch(_recapPlaysProvider);
    final padding = MediaQuery.paddingOf(context);
    final accent = Theme.of(context).colorScheme.primary;
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      body: plays.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e', style: const TextStyle(color: Colors.white))),
        data: (all) {
          final period = _summarize(all.where(
            (p) => p.at.year == _year && (_month == 0 || p.at.month == _month),
          ));
          final yearHasData = all.any((p) => p.at.year == _year);
          return ListView(
            padding: EdgeInsets.fromLTRB(16, padding.top + 8, 16, padding.bottom + 30),
            children: [
              Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  const Spacer(),
                  if (yearHasData)
                    FilledButton.icon(
                      onPressed: () => openGhostRecap(context, all, _year),
                      icon: const Icon(Icons.auto_awesome_rounded),
                      label: Text('Tu Resumen $_year'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'Estadísticas',
                style: TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800, letterSpacing: -1),
              ),
              const SizedBox(height: 10),
              _MonthStrip(
                year: _year,
                month: _month,
                onChanged: (y, m) => setState(() {
                  _year = y;
                  _month = m;
                }),
              ),
              const SizedBox(height: 14),
              _Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _month == 0
                          ? 'En $_year escuchaste'
                          : 'En ${_months[_month - 1].toLowerCase()} escuchaste',
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 4),
                    _BigTime(ms: period.totalMs),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 14,
                      children: [
                        _Count('${period.songCount}', 'canciones'),
                        _Count('${period.artistCount}', 'artistas'),
                        _Count('${period.albumCount}', 'álbumes'),
                      ],
                    ),
                  ],
                ),
              ),
              if (period.artists.isNotEmpty) ...[
                const SizedBox(height: 12),
                _Panel(
                  child: Row(
                    children: [
                      SizedBox(
                        width: 120,
                        height: 120,
                        child: CustomPaint(
                          painter: _DonutPainter(
                            [for (final a in period.artists.take(5)) a.ms.toDouble()],
                            period.totalMs.toDouble(),
                            accent,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Artista dominante', style: TextStyle(color: Colors.white60, fontSize: 12)),
                            Text(
                              period.artists.first.name,
                              maxLines: 2,
                              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                            ),
                            Text(
                              '${(period.artists.first.ms * 100 / math.max(1, period.totalMs)).round()}% de lo que escuchaste',
                              style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('¿A qué hora escuchás?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 90,
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _BarsPainter(period.byHour, accent),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('12am', style: TextStyle(color: Colors.white38, fontSize: 10)),
                        Text('6am', style: TextStyle(color: Colors.white38, fontSize: 10)),
                        Text('12pm', style: TextStyle(color: Colors.white38, fontSize: 10)),
                        Text('6pm', style: TextStyle(color: Colors.white38, fontSize: 10)),
                        Text('11pm', style: TextStyle(color: Colors.white38, fontSize: 10)),
                      ],
                    ),
                  ],
                ),
              ),
              _TopList(title: 'Canciones más escuchadas', items: period.songs.take(10).toList()),
              _TopList(title: 'Artistas', items: period.artists.take(10).toList(), round: true),
              _TopList(title: 'Álbumes', items: period.albums.take(6).toList()),
              if (period.totalMs == 0)
                const Padding(
                  padding: EdgeInsets.only(top: 40),
                  child: Center(
                    child: Text('Todavía no hay música en este periodo', style: TextStyle(color: Colors.white54)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _MonthStrip extends StatelessWidget {
  const _MonthStrip({required this.year, required this.month, required this.onChanged});

  final int year;
  final int month;
  final void Function(int year, int month) onChanged;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => onChanged(year - 1, 0),
              icon: const Icon(Icons.chevron_left_rounded, color: Colors.white54),
            ),
            Text('$year', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            IconButton(
              onPressed: year >= now.year ? null : () => onChanged(year + 1, 0),
              icon: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            ),
          ],
        ),
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var m = 0; m <= 12; m++)
                if (!(year == now.year && m > now.month))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(m == 0 ? 'Todo el año' : _months[m - 1]),
                      selected: month == m,
                      selectedColor: accent.withValues(alpha: 0.3),
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        onChanged(year, m);
                      },
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: const Color(0xFF15151B), borderRadius: BorderRadius.circular(26)),
    child: child,
  );
}

class _BigTime extends StatelessWidget {
  const _BigTime({required this.ms});
  final int ms;

  @override
  Widget build(BuildContext context) {
    final minutes = ms ~/ 60000;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: minutes.toDouble()),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) {
        final m = v.round();
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(text: '${m ~/ 60}', style: const TextStyle(fontSize: 54)),
              const TextSpan(text: 'h ', style: TextStyle(fontSize: 22)),
              TextSpan(text: '${m % 60}', style: const TextStyle(fontSize: 54)),
              const TextSpan(text: 'm', style: TextStyle(fontSize: 22)),
            ],
          ),
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, height: 1),
        );
      },
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 8, height: 8, color: Colors.white),
      const SizedBox(width: 6),
      Text('$value $label', style: const TextStyle(color: Colors.white70, fontSize: 13)),
    ],
  );
}

class _TopList extends StatelessWidget {
  const _TopList({required this.title, required this.items, this.round = false});

  final String title;
  final List<GhostRecapItem> items;
  final bool round;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text('${i + 1}', style: const TextStyle(color: Colors.white54, fontWeight: FontWeight.w700)),
                    ),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(round ? 24 : 8),
                      child: SizedBox(
                        width: 46,
                        height: 46,
                        child: SourceImage(
                          source: items[i].art,
                          fit: BoxFit.cover,
                          cacheWidth: 140,
                          fallback: const ColoredBox(color: Color(0xFF26262E)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(items[i].name, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          Text(
                            [if (items[i].subtitle.isNotEmpty) items[i].subtitle, '${items[i].plays} veces · ${_hm(items[i].ms)}']
                                .join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                        ],
                      ),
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

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.values, this.total, this.accent);
  final List<double> values;
  final double total;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = size.width * 0.14;
    final r = rect.deflate(stroke / 2);
    canvas.drawArc(r, 0, math.pi * 2, false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = Colors.white10);
    if (total <= 0) return;
    final colors = [
      accent,
      HSLColor.fromColor(accent).withHue((HSLColor.fromColor(accent).hue + 50) % 360).toColor(),
      HSLColor.fromColor(accent).withHue((HSLColor.fromColor(accent).hue + 110) % 360).toColor(),
      HSLColor.fromColor(accent).withHue((HSLColor.fromColor(accent).hue + 180) % 360).toColor(),
      HSLColor.fromColor(accent).withHue((HSLColor.fromColor(accent).hue + 250) % 360).toColor(),
    ];
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * math.pi * 2;
      canvas.drawArc(r, start, math.max(0.0, sweep - 0.04), false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt
        ..color = colors[i % colors.length]);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => old.values != values || old.total != total;
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values, this.accent);
  final List<int> values;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final maxV = values.fold<int>(1, math.max);
    final w = size.width / values.length;
    for (var i = 0; i < values.length; i++) {
      final h = math.max(2.0, size.height * values[i] / maxV);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * w + w * 0.18, size.height - h, w * 0.64, h),
          const Radius.circular(3),
        ),
        Paint()..color = values[i] == maxV ? accent : Colors.white24,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) => old.values != values;
}

// ---------------------------------------------------------------------------
// Tu Resumen: historias a pantalla completa
// ---------------------------------------------------------------------------

Future<void> openGhostRecap(BuildContext context, List<Object> plays, int year) {
  final period = _summarize(plays.whereType<_Play>().where((p) => p.at.year == year));
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 500),
      pageBuilder: (_, _, _) => _RecapStories(period: period, year: year),
      transitionsBuilder: (context, a, _, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween(begin: 1.08, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ),
  );
}

class _RecapStories extends StatefulWidget {
  const _RecapStories({required this.period, required this.year});
  final GhostRecapPeriod period;
  final int year;

  @override
  State<_RecapStories> createState() => _RecapStoriesState();
}

class _RecapStoriesState extends State<_RecapStories> with SingleTickerProviderStateMixin {
  late final AnimationController _timer = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
  int _page = 0;

  static const _gradients = [
    [Color(0xFF6A11CB), Color(0xFF2575FC)],
    [Color(0xFFFF512F), Color(0xFFDD2476)],
    [Color(0xFF11998E), Color(0xFF38EF7D)],
    [Color(0xFFFC466B), Color(0xFF3F5EFB)],
    [Color(0xFFF7971E), Color(0xFFFFD200)],
    [Color(0xFF141E30), Color(0xFF243B55)],
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_timer.forward());
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  int get _count => 6;

  void _next() {
    if (_page < _count - 1) {
      setState(() => _page++);
      unawaited(_timer.forward(from: 0));
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _prev() {
    if (_page > 0) setState(() => _page--);
    unawaited(_timer.forward(from: 0));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.period;
    final padding = MediaQuery.paddingOf(context);
    final personality = p.personality;
    final topSong = p.songs.firstOrNull;
    final topArtist = p.artists.firstOrNull;
    final pages = <Widget>[
      _Story(
        kicker: 'Tu Resumen ${widget.year}',
        title: 'Escuchaste ${(p.totalMs ~/ 60000)} minutos de música',
        body: 'Eso es ${_hm(p.totalMs)} con GhostMusic. ¡Vamos a ver qué sonó!',
      ),
      _Story(
        kicker: 'Tu artista #1',
        title: topArtist?.name ?? '—',
        body: topArtist == null ? '' : '${_hm(topArtist.ms)} juntos y ${topArtist.plays} reproducciones.',
        art: topArtist?.art,
        round: true,
      ),
      _Story(
        kicker: 'Tu canción del año',
        title: topSong?.name ?? '—',
        body: topSong == null ? '' : '${topSong.subtitle} · la pusiste ${topSong.plays} veces.',
        art: topSong?.art,
      ),
      _StoryList(title: 'Tu top 5', items: p.songs.take(5).toList()),
      _Story(
        kicker: 'Tu personalidad musical',
        title: personality.title,
        body: personality.body,
      ),
      _Story(
        kicker: 'Gracias por escuchar',
        title: '${p.songCount} canciones · ${p.artistCount} artistas',
        body: 'Seguí descubriendo. Nos vemos el próximo año 👻',
      ),
    ];
    final colors = _gradients[_page % _gradients.length];
    return Scaffold(
      body: GestureDetector(
        onTapUp: (d) {
          final w = MediaQuery.sizeOf(context).width;
          if (d.localPosition.dx < w * 0.3) {
            _prev();
          } else {
            _next();
          }
        },
        onLongPressStart: (_) => _timer.stop(),
        onLongPressEnd: (_) => unawaited(_timer.forward()),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 600),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, padding.top + 10, 20, padding.bottom + 20),
            child: Column(
              children: [
                Row(
                  children: [
                    for (var i = 0; i < _count; i++)
                      Expanded(
                        child: Container(
                          height: 3,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: i < _page
                              ? const ColoredBox(color: Colors.white)
                              : i == _page
                              ? AnimatedBuilder(
                                  animation: _timer,
                                  builder: (context, _) => FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: _timer.value,
                                    child: const ColoredBox(color: Colors.white),
                                  ),
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(begin: const Offset(0.08, 0), end: Offset.zero).animate(a),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(key: ValueKey(_page), child: pages[_page]),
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

class _Story extends StatelessWidget {
  const _Story({required this.kicker, required this.title, required this.body, this.art, this.round = false});

  final String kicker;
  final String title;
  final String body;
  final String? art;
  final bool round;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (art != null) ...[
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(round ? 140 : 24),
              child: SizedBox(
                width: 240,
                height: 240,
                child: SourceImage(source: art, fit: BoxFit.cover, cacheWidth: 600,
                    fallback: const ColoredBox(color: Colors.black26)),
              ),
            ),
          ),
          const SizedBox(height: 30),
        ],
        Text(kicker.toUpperCase(),
            style: const TextStyle(color: Colors.white70, letterSpacing: 2, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 40, height: 1.05, fontWeight: FontWeight.w900)),
        const SizedBox(height: 14),
        Text(body, style: const TextStyle(color: Colors.white, fontSize: 17)),
      ],
    );
  }
}

class _StoryList extends StatelessWidget {
  const _StoryList({required this.title, required this.items});
  final String title;
  final List<GhostRecapItem> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900)),
        const SizedBox(height: 20),
        for (var i = 0; i < items.length; i++)
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: 400 + i * 150),
            curve: Curves.easeOutBack,
            builder: (context, v, child) => Opacity(
              opacity: v.clamp(0.0, 1.0),
              child: Transform.translate(offset: Offset((1 - v) * 40, 0), child: child),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900)),
                  const SizedBox(width: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: SourceImage(source: items[i].art, fit: BoxFit.cover, cacheWidth: 160,
                          fallback: const ColoredBox(color: Colors.black26)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(items[i].name, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                        Text(items[i].subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
