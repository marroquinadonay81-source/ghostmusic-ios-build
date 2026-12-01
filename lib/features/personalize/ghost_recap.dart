// Estadísticas y "Tu Resumen" (tipo Wrapped) de GhostMusic.
// Todo se calcula con tu historial guardado en el teléfono.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audio_session/audio_session.dart' as asession;
import 'package:just_audio/just_audio.dart' as ja;

import '../../services/player/player_service.dart';
import '../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../services/spotify_canvas/youtube_clip_canvas.dart';
import '../music/presentation/providers/spotify_canvas_provider.dart';

import '../music/data/datasources/remote_music_datasource.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/widgets/source_image.dart';
import '../sound/ghost_ios_audio.dart';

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

/// "Tu Resumen" solo existe del 25 de noviembre al 31 de diciembre. El 1 de
/// enero desaparece y vuelve el 25 de noviembre del año siguiente.
bool ghostRecapSeasonOpen([DateTime? now]) {
  final date = now ?? DateTime.now();
  return (date.month == 11 && date.day >= 25) || date.month == 12;
}

/// Mínimo para tener Resumen: 60 minutos y 10 canciones distintas en el año.
bool _recapHasEnough(GhostRecapPeriod period) =>
    period.totalMs >= 60 * 60000 && period.songCount >= 10;

/// true si hoy se puede mostrar el Resumen de este año.
final ghostRecapReadyProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (!ghostRecapSeasonOpen()) return false;
  final rows = await ref.watch(databaseServiceProvider).ghostRecapRows();
  final year = DateTime.now().year;
  return _recapHasEnough(_summarize(_parse(rows).where((p) => p.at.year == year)));
});

/// Abre el Resumen del año actual (desde Inicio).
Future<void> openGhostRecapNow(BuildContext context, WidgetRef ref) async {
  final rows = await ref.read(databaseServiceProvider).ghostRecapRows();
  if (!context.mounted) return;
  await openGhostRecap(context, _parse(rows), DateTime.now().year);
}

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
  // Abre en "Todo el año" (antes abría en el mes actual y el 1 de
  // diciembre parecía que solo llevabas minutos).
  int _month = 0; // 0 = todo el año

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
          final now = DateTime.now();
          final yearHasData = ghostRecapSeasonOpen(now) &&
              _year == now.year &&
              _recapHasEnough(_summarize(all.where((p) => p.at.year == _year)));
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
// Tu Resumen: historias animadas a pantalla completa (estilo Wrapped).
// Cada historia se puede compartir como imagen (WhatsApp, Instagram...).
// ---------------------------------------------------------------------------

Future<void> openGhostRecap(BuildContext context, List<Object> plays, int year) {
  final period = _summarize(plays.whereType<_Play>().where((p) => p.at.year == year));
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 600),
      pageBuilder: (_, _, _) => _RecapStories(period: period, year: year),
      transitionsBuilder: (context, a, _, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween(begin: 1.12, end: 1.0)
              .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ),
  );
}

String _thousands(int value) {
  final text = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
    buffer.write(text[i]);
  }
  return buffer.toString();
}

String _hourLabel(int hour) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h ${hour < 12 ? 'am' : 'pm'}';
}

/// La música de fondo del Resumen: suena un pedacito (el coro) de tus
/// canciones más escuchadas, cambiando con suavidad entre historias.
class _RecapSoundtrack {
  _RecapSoundtrack(this.container);

  final ProviderContainer container;
  ja.AudioPlayer? _current;
  String? _currentKey;
  int _generation = 0;
  bool muted = false;
  bool _resumeMain = false;
  bool _ended = false;

  /// Pausa lo que estabas escuchando (se reanuda al salir).
  Future<void> begin() async {
    try {
      final snapshot = container.read(playerControllerProvider).value;
      if (snapshot?.status == PlayerStatus.playing) {
        _resumeMain = true;
        await container.read(playerControllerProvider.notifier).pause();
      }
    } on Object {
      // nada
    }
  }

  /// El audio del coro. Primero por el mismo camino que tu música normal
  /// (HiFi, JioSaavn o YouTube, el que funcione) y, si falla, el fragmento
  /// del Canvas. Empieza cerca del coro.
  Future<GhostShareAudio?> _resolveAudio(GhostRecapItem song) async {
    try {
      final results = await container
          .read(youtubeMusicSearchProvider)
          .searchSongs('${song.name} ${song.subtitle}'.trim(), limit: 3)
          .timeout(const Duration(seconds: 10));
      for (final result in results) {
        final track = trackInfoFromInnerTubeSong(result);
        final resolved = await container
            .read(remoteTrackResolverProvider)
            .resolve(track)
            .timeout(const Duration(seconds: 20));
        final url = resolved.streamUrl?.trim();
        if (url == null || url.isEmpty) continue;
        final length = resolved.duration ?? track.duration;
        var start = const Duration(seconds: 45);
        if (length != null && length > Duration.zero) {
          final third = Duration(milliseconds: length.inMilliseconds ~/ 3);
          if (third < start) start = third;
        }
        return GhostShareAudio(
          uri: Uri.parse(url),
          headers: resolved.httpHeaders ?? const <String, String>{},
          start: start,
        );
      }
    } on Object catch (error) {
      debugPrint('[Resumen] camino normal falló: $error');
    }
    try {
      return await container
          .read(youtubeClipCanvasResolverProvider)
          .resolveShareAudio(
            SpotifyCanvasTrack(song.name, song.subtitle, Duration.zero),
          )
          .timeout(const Duration(seconds: 12));
    } on Object {
      return null;
    }
  }

  Future<void> play(GhostRecapItem? song) async {
    if (_ended || song == null) return;
    final key = '${song.name}|${song.subtitle}';
    if (key == _currentKey) return;
    _currentKey = key;
    final generation = ++_generation;
    final old = _current;
    _current = null;
    unawaited(_fadeOutAndDispose(old));
    ja.AudioPlayer? player;
    try {
      final audio = await _resolveAudio(song);
      if (audio == null || generation != _generation || _ended) return;
      // El mismo motor de audio que usa la app (en el iPhone suena con la
      // pantalla en silencio y por los audífonos, igual que tu música).
      // iPhone: la sesión de audio tiene que estar en modo "música" y
      // activa; si no, con el teléfono en silencio o sin otra canción
      // sonando antes, el Resumen queda mudo.
      await GhostIosAudio.ensureMusicSession();
      if (Platform.isIOS) {
        try {
          await (await asession.AudioSession.instance).setActive(true);
        } on Object {
          // sigue igual
        }
      }
      player = ja.AudioPlayer(useProxyForRequestHeaders: false);
      await player
          .setAudioSource(
            ja.AudioSource.uri(audio.uri, headers: audio.headers),
            initialPosition: audio.start,
          )
          .timeout(const Duration(seconds: 20));
      if (generation != _generation || _ended) {
        await player.dispose();
        return;
      }
      await player.setLoopMode(ja.LoopMode.one);
      await player.setVolume(0);
      unawaited(player.play());
      _current = player;
      await _fade(player, 0, muted ? 0 : 1, generation);
    } on Object catch (error) {
      debugPrint('[Resumen] sin música para ${song.name}: $error');
      if (player != null && !identical(player, _current)) {
        unawaited(player.dispose());
      }
    }
  }

  Future<void> _fade(
    ja.AudioPlayer player,
    double from,
    double to,
    int generation,
  ) async {
    const steps = 12;
    for (var i = 1; i <= steps; i++) {
      if (generation != _generation && to > from) return;
      try {
        await player.setVolume(from + (to - from) * i / steps);
      } on Object {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 70));
    }
  }

  Future<void> _fadeOutAndDispose(ja.AudioPlayer? player) async {
    if (player == null) return;
    try {
      await _fade(player, player.volume, 0, -1);
      await player.stop();
    } on Object {
      // nada
    }
    try {
      await player.dispose();
    } on Object {
      // nada
    }
  }

  void setMuted(bool value) {
    muted = value;
    unawaited(_current?.setVolume(value ? 0 : 1) ?? Future<void>.value());
  }

  Future<void> end() async {
    if (_ended) return;
    _ended = true;
    _generation++;
    final old = _current;
    _current = null;
    await _fadeOutAndDispose(old);
    if (_resumeMain) {
      try {
        await container.read(playerControllerProvider.notifier).resume();
      } on Object {
        // nada
      }
    }
  }
}

class _RecapStories extends StatefulWidget {
  const _RecapStories({required this.period, required this.year});
  final GhostRecapPeriod period;
  final int year;

  @override
  State<_RecapStories> createState() => _RecapStoriesState();
}

class _RecapStoriesState extends State<_RecapStories>
    with TickerProviderStateMixin {
  static const _storyDuration = Duration(seconds: 7);

  late final AnimationController _timer = AnimationController(
    vsync: this,
    duration: _storyDuration,
  )..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });

  /// Mueve el fondo todo el tiempo (las burbujas de color).
  late final AnimationController _ambient = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 14),
  )..repeat();

  final GlobalKey _captureKey = GlobalKey();
  int _page = 0;
  bool _sharing = false;
  late final _RecapSoundtrack _soundtrack = _RecapSoundtrack(
    ProviderScope.containerOf(context, listen: false),
  );

  /// Qué canción suena en cada historia (como en Wrapped).
  GhostRecapItem? _songForPage(int page) {
    final songs = widget.period.songs;
    if (songs.isEmpty) return null;
    GhostRecapItem pick(int index) =>
        songs[index < songs.length ? index : 0];
    switch (page) {
      case 0:
      case 1:
        return pick(1);
      case 2:
      case 3:
        final artist = widget.period.artists.firstOrNull?.name;
        for (final song in songs) {
          if (artist != null && song.subtitle == artist) return song;
        }
        return pick(0);
      case 6:
      case 7:
        return pick(2);
      default:
        return pick(0);
    }
  }

  static const _palettes = <List<Color>>[
    [Color(0xFF1B0B3A), Color(0xFF6A11CB), Color(0xFFFF2E93)],
    [Color(0xFF0B1E3A), Color(0xFF2575FC), Color(0xFF00E5FF)],
    [Color(0xFF3A0B0B), Color(0xFFFF512F), Color(0xFFFFC837)],
    [Color(0xFF0B2E25), Color(0xFF11998E), Color(0xFFB8FF3D)],
    [Color(0xFF2A0B3A), Color(0xFFFC466B), Color(0xFF3F5EFB)],
    [Color(0xFF1A1300), Color(0xFFF7971E), Color(0xFFFFE259)],
    [Color(0xFF070B1A), Color(0xFF7F00FF), Color(0xFFE100FF)],
    [Color(0xFF00151A), Color(0xFF00B4DB), Color(0xFF7CFFCB)],
    [Color(0xFF14001A), Color(0xFF8E2DE2), Color(0xFFFFB300)],
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_timer.forward());
    unawaited(() async {
      await _soundtrack.begin();
      await _soundtrack.play(_songForPage(0));
    }());
  }

  @override
  void dispose() {
    unawaited(_soundtrack.end());
    _timer.dispose();
    _ambient.dispose();
    super.dispose();
  }

  void _goTo(int page) {
    setState(() => _page = page);
    unawaited(_soundtrack.play(_songForPage(page)));
    unawaited(HapticFeedback.selectionClick());
    unawaited(_timer.forward(from: 0));
  }

  void _next() {
    if (_sharing) return;
    if (_page < _pageCount - 1) {
      _goTo(_page + 1);
    } else {
      // La última se queda quieta para que la puedas compartir.
      _timer.stop();
    }
  }

  void _prev() {
    if (_page > 0) {
      _goTo(_page - 1);
    } else {
      unawaited(_timer.forward(from: 0));
    }
  }

  int _pageCount = 10;

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    _timer.stop();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final origin = () {
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        return box.localToGlobal(Offset.zero) & box.size;
      }
      return null;
    }();
    try {
      // Espera a que terminen de entrar las animaciones de la historia.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final boundary = _captureKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) throw StateError('sin imagen');
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('sin imagen');
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/ghostmusic_resumen_${widget.year}_${_page + 1}.png',
      );
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: 'Mi Resumen ${widget.year} en GhostMusic 👻🎧',
          sharePositionOrigin: origin,
        ),
      );
    } on Object {
      messenger?.showSnackBar(
        const SnackBar(content: Text('No se pudo compartir. Probá otra vez.')),
      );
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
        if (_page < _pageCount - 1) unawaited(_timer.forward());
      }
    }
  }

  List<Widget> _buildPages() {
    final p = widget.period;
    final personality = p.personality;
    final topSong = p.songs.firstOrNull;
    final topArtist = p.artists.firstOrNull;
    final minutes = p.totalMs ~/ 60000;
    var bestHour = 0;
    for (var h = 1; h < 24; h++) {
      if (p.byHour[h] > p.byHour[bestHour]) bestHour = h;
    }
    final days = p.totalMs / 86400000;
    return <Widget>[
      _IntroStory(year: widget.year),
      _MinutesStory(minutes: minutes, days: days),
      _HeroStory(
        kicker: 'Tu artista #1',
        title: topArtist?.name ?? '—',
        body: topArtist == null
            ? 'Escuchá más música para descubrirlo.'
            : '${_hm(topArtist.ms)} juntos · ${topArtist.plays} reproducciones.',
        art: topArtist?.art,
        round: true,
      ),
      _RankStory(
        title: 'Tus artistas favoritos',
        items: p.artists.take(5).toList(),
        round: true,
      ),
      _HeroStory(
        kicker: 'Tu canción del año',
        title: topSong?.name ?? '—',
        body: topSong == null
            ? 'Todavía no hay canción del año.'
            : '${topSong.subtitle}\nLa pusiste ${topSong.plays} veces.',
        art: topSong?.art,
        spin: true,
      ),
      _RankStory(title: 'Tu top 5', items: p.songs.take(5).toList()),
      _HoursStory(byHour: p.byHour, bestHour: bestHour),
      _PersonalityStory(title: personality.title, body: personality.body),
      _SummaryCard(period: p, year: widget.year),
      _FarewellStory(nextYear: widget.year + 1),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final pages = _buildPages();
    _pageCount = pages.length;
    final padding = MediaQuery.paddingOf(context);
    final palette = _palettes[_page % _palettes.length];
    final last = _page == pages.length - 1;
    final summaryPage = _page == pages.length - 2;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final w = MediaQuery.sizeOf(context).width;
          if (d.localPosition.dx < w * 0.3) {
            _prev();
          } else {
            _next();
          }
        },
        onLongPressStart: (_) => _timer.stop(),
        onLongPressEnd: (_) {
          if (!last) unawaited(_timer.forward());
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Lo que se comparte: fondo + historia + marca GhostMusic.
            RepaintBoundary(
              key: _captureKey,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TweenAnimationBuilder<double>(
                    key: ValueKey('bg-$_page'),
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 900),
                    builder: (context, v, _) => AnimatedBuilder(
                      animation: _ambient,
                      builder: (context, _) => CustomPaint(
                        painter: _AmbientPainter(
                          palette: palette,
                          t: _ambient.value,
                          intro: Curves.easeOutCubic.transform(v),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      26,
                      padding.top + 70,
                      26,
                      padding.bottom + 96,
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 500),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: ScaleTransition(
                          scale: Tween(begin: 0.94, end: 1.0).animate(a),
                          child: child,
                        ),
                      ),
                      child: KeyedSubtree(
                        key: ValueKey(_page),
                        child: pages[_page],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: padding.bottom + 58,
                    child: const _Brand(),
                  ),
                ],
              ),
            ),
            // Barritas de progreso y cerrar (no salen en la imagen).
            Positioned(
              top: padding.top + 10,
              left: 14,
              right: 8,
              child: Row(
                children: [
                  for (var i = 0; i < pages.length; i++)
                    Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        clipBehavior: Clip.antiAlias,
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
                                  widthFactor: last ? 1 : _timer.value,
                                  child: const ColoredBox(color: Colors.white),
                                ),
                              )
                            : null,
                      ),
                    ),
                  IconButton(
                    tooltip: _soundtrack.muted ? 'Activar música' : 'Silenciar',
                    onPressed: () => setState(
                      () => _soundtrack.setMuted(!_soundtrack.muted),
                    ),
                    icon: Icon(
                      _soundtrack.muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      color: Colors.white,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: padding.bottom + 14,
              child: Center(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    padding: EdgeInsets.symmetric(
                      horizontal: summaryPage ? 30 : 22,
                      vertical: summaryPage ? 16 : 12,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: _sharing ? null : () => unawaited(_share()),
                  icon: _sharing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.ios_share_rounded),
                  label: Text(
                    summaryPage ? 'Compartir mi Resumen' : 'Compartir esta historia',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fondo con burbujas de color que se mueven solas.
class _AmbientPainter extends CustomPainter {
  _AmbientPainter({required this.palette, required this.t, required this.intro});

  final List<Color> palette;
  final double t;
  final double intro;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = palette[0]);
    final a = t * 2 * math.pi;
    final w = size.width;
    final h = size.height;
    void blob(Color color, double cx, double cy, double r) {
      canvas.drawCircle(
        Offset(cx, cy),
        r * (0.6 + 0.4 * intro),
        Paint()
          ..color = color.withValues(alpha: 0.75 * intro)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.55),
      );
    }

    blob(palette[1], w * (0.25 + 0.15 * math.sin(a)), h * (0.22 + 0.08 * math.cos(a * 2)), w * 0.62);
    blob(palette[2], w * (0.8 + 0.12 * math.cos(a)), h * (0.62 + 0.1 * math.sin(a)), w * 0.55);
    blob(
      Color.lerp(palette[1], palette[2], 0.5)!,
      w * (0.45 + 0.25 * math.sin(a + 2)),
      h * (0.95 + 0.05 * math.cos(a * 3)),
      w * 0.5,
    );
    // Lucecitas que suben.
    final dot = Paint()..color = Colors.white.withValues(alpha: 0.18 * intro);
    for (var i = 0; i < 14; i++) {
      final seed = i * 0.6180339;
      final x = (seed * 997 % 1) * w;
      final y = h - ((t + seed) % 1) * (h + 40) + 20;
      canvas.drawCircle(Offset(x + 10 * math.sin(a + i), y), 2 + (i % 3).toDouble(), dot);
    }
    // Viñeta para que se lea el texto.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x33000000), Color(0x00000000), Color(0x66000000)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.t != t || old.intro != intro || old.palette != palette;
}

/// Aparece con retraso: deslizándose, creciendo y con fundido.
class _Reveal extends StatefulWidget {
  const _Reveal({
    required this.child,
    this.delay = 0,
    this.from = const Offset(0, 0.25),
    this.scale = 1,
    this.duration = 650,
  });

  final Widget child;
  final int delay;
  final Offset from;
  final double scale;
  final int duration;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: widget.duration),
  );
  Timer? _start;

  @override
  void initState() {
    super.initState();
    _start = Timer(Duration(milliseconds: widget.delay), () {
      if (mounted) unawaited(_c.forward());
    });
  }

  @override
  void dispose() {
    _start?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(parent: _c, curve: Curves.easeOutBack);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final v = curve.value;
        return Opacity(
          opacity: _c.value.clamp(0.0, 1.0),
          child: FractionalTranslation(
            translation: Offset.lerp(widget.from, Offset.zero, v)!,
            child: Transform.scale(
              scale: widget.scale + (1 - widget.scale) * v,
              child: child,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

const _kicker = TextStyle(
  color: Colors.white70,
  letterSpacing: 2.4,
  fontSize: 13,
  fontWeight: FontWeight.w800,
);
const _bigTitle = TextStyle(
  color: Colors.white,
  fontSize: 40,
  height: 1.04,
  fontWeight: FontWeight.w900,
  letterSpacing: -1,
);
const _body = TextStyle(color: Colors.white, fontSize: 17, height: 1.35);

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.asset('assets/icons/ghost_icon.png', width: 22, height: 22),
        ),
        const SizedBox(width: 8),
        const Text(
          'GhostMusic',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: 16,
            letterSpacing: 0.4,
          ),
        ),
      ],
    );
  }
}

class _IntroStory extends StatelessWidget {
  const _IntroStory({required this.year});
  final int year;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _Reveal(
          scale: 0.2,
          from: Offset.zero,
          duration: 900,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(seconds: 7),
            builder: (context, v, child) => Transform.translate(
              offset: Offset(0, -10 * math.sin(v * math.pi * 6)),
              child: Transform.rotate(angle: 0.08 * math.sin(v * math.pi * 4), child: child),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(36),
              child: Image.asset('assets/icons/ghost_icon.png', width: 150, height: 150),
            ),
          ),
        ),
        const SizedBox(height: 34),
        const _Reveal(delay: 350, child: Text('TU RESUMEN', style: _kicker)),
        const SizedBox(height: 8),
        _Reveal(
          delay: 550,
          scale: 0.6,
          child: Text(
            '$year',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 96,
              fontWeight: FontWeight.w900,
              letterSpacing: -4,
              height: 1,
            ),
          ),
        ),
        const SizedBox(height: 14),
        const _Reveal(
          delay: 900,
          child: Text(
            'Tu año en música, en GhostMusic.\n¿Listo para verlo?',
            textAlign: TextAlign.center,
            style: _body,
          ),
        ),
      ],
    );
  }
}

class _MinutesStory extends StatelessWidget {
  const _MinutesStory({required this.minutes, required this.days});
  final int minutes;
  final double days;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Reveal(child: Text('ESTE AÑO ESCUCHASTE', style: _kicker)),
        const SizedBox(height: 10),
        _Reveal(
          delay: 200,
          scale: 0.7,
          child: TweenAnimationBuilder<int>(
            tween: IntTween(begin: 0, end: minutes),
            duration: const Duration(milliseconds: 2400),
            curve: Curves.easeOutExpo,
            builder: (context, value, _) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                _thousands(value),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 92,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -3,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
        const _Reveal(
          delay: 400,
          child: Text('minutos de música', style: _bigTitle),
        ),
        const SizedBox(height: 18),
        _Reveal(
          delay: 1600,
          child: Text(
            days >= 1
                ? 'Eso es como ${days.toStringAsFixed(1)} días seguidos con los audífonos puestos 🎧'
                : 'Y esto apenas empieza. ¡A darle play! 🎧',
            style: _body,
          ),
        ),
      ],
    );
  }
}

class _HeroStory extends StatelessWidget {
  const _HeroStory({
    required this.kicker,
    required this.title,
    required this.body,
    this.art,
    this.round = false,
    this.spin = false,
  });

  final String kicker;
  final String title;
  final String body;
  final String? art;
  final bool round;
  final bool spin;

  @override
  Widget build(BuildContext context) {
    final size = math.min(MediaQuery.sizeOf(context).width * 0.66, 280.0);
    Widget cover = ClipRRect(
      borderRadius: BorderRadius.circular(round || spin ? size : 26),
      child: SizedBox(
        width: size,
        height: size,
        child: SourceImage(
          source: art,
          fit: BoxFit.cover,
          cacheWidth: 700,
          fallback: const ColoredBox(color: Colors.black26),
        ),
      ),
    );
    if (spin) {
      // Gira despacito como un disco.
      cover = TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(seconds: 7),
        builder: (context, v, child) =>
            Transform.rotate(angle: v * math.pi * 0.9, child: child),
        child: Stack(
          alignment: Alignment.center,
          children: [
            cover,
            Container(
              width: size * 0.16,
              height: size * 0.16,
              decoration: const BoxDecoration(
                color: Color(0xFF111111),
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: _Reveal(
            scale: 0.5,
            from: Offset.zero,
            duration: 900,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(seconds: 7),
              builder: (context, v, child) => Container(
                decoration: BoxDecoration(
                  shape: round || spin ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius:
                      round || spin ? null : BorderRadius.circular(26),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.white.withValues(
                        alpha: 0.18 + 0.14 * math.sin(v * math.pi * 6).abs(),
                      ),
                      blurRadius: 40,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: child,
              ),
              child: cover,
            ),
          ),
        ),
        const SizedBox(height: 34),
        _Reveal(delay: 450, child: Text(kicker.toUpperCase(), style: _kicker)),
        const SizedBox(height: 8),
        _Reveal(
          delay: 650,
          scale: 0.8,
          child: Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: _bigTitle,
          ),
        ),
        const SizedBox(height: 12),
        _Reveal(delay: 1000, child: Text(body, style: _body)),
      ],
    );
  }
}

class _RankStory extends StatelessWidget {
  const _RankStory({required this.title, required this.items, this.round = false});
  final String title;
  final List<GhostRecapItem> items;
  final bool round;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Reveal(child: Text(title, style: _bigTitle)),
        const SizedBox(height: 22),
        if (items.isEmpty)
          const _Reveal(delay: 300, child: Text('Todavía no hay suficiente música.', style: _body)),
        for (var i = 0; i < items.length; i++)
          _Reveal(
            delay: 350 + i * 220,
            from: const Offset(0.4, 0),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  SizedBox(
                    width: 38,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: i == 0 ? 34 : 28,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(round ? 40 : 10),
                    child: SizedBox(
                      width: i == 0 ? 68 : 58,
                      height: i == 0 ? 68 : 58,
                      child: SourceImage(
                        source: items[i].art,
                        fit: BoxFit.cover,
                        cacheWidth: 200,
                        fallback: const ColoredBox(color: Colors.black26),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          items[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: i == 0 ? 19 : 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          items[i].subtitle.isNotEmpty
                              ? items[i].subtitle
                              : '${items[i].plays} reproducciones',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70),
                        ),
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

class _HoursStory extends StatelessWidget {
  const _HoursStory({required this.byHour, required this.bestHour});
  final List<int> byHour;
  final int bestHour;

  @override
  Widget build(BuildContext context) {
    final maxValue = byHour.fold<int>(1, math.max);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Reveal(child: Text('TU HORA FAVORITA', style: _kicker)),
        const SizedBox(height: 8),
        _Reveal(
          delay: 200,
          scale: 0.7,
          child: Text(
            _hourLabel(bestHour),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 76,
              fontWeight: FontWeight.w900,
              letterSpacing: -2,
            ),
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          height: 150,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 1600),
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var h = 0; h < 24; h++)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      height: math.max(
                        4,
                        150 *
                            (byHour[h] / maxValue) *
                            Curves.easeOutBack.transform(
                              ((v * 1.6) - h / 24).clamp(0.0, 1.0),
                            ),
                      ),
                      decoration: BoxDecoration(
                        color: h == bestHour ? Colors.white : Colors.white38,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('12am', style: TextStyle(color: Colors.white54, fontSize: 11)),
            Text('6am', style: TextStyle(color: Colors.white54, fontSize: 11)),
            Text('12pm', style: TextStyle(color: Colors.white54, fontSize: 11)),
            Text('6pm', style: TextStyle(color: Colors.white54, fontSize: 11)),
            Text('11pm', style: TextStyle(color: Colors.white54, fontSize: 11)),
          ],
        ),
        const SizedBox(height: 18),
        _Reveal(
          delay: 1400,
          child: Text(
            bestHour >= 22 || bestHour < 5
                ? 'La música te acompaña de madrugada 🌙'
                : bestHour < 12
                ? 'Arrancás el día con buena música ☀️'
                : bestHour < 18
                ? 'Tus tardes tienen soundtrack 🎶'
                : 'Las noches son tuyas 🌆',
            style: _body,
          ),
        ),
      ],
    );
  }
}

class _PersonalityStory extends StatelessWidget {
  const _PersonalityStory({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Reveal(child: Text('TU PERSONALIDAD MUSICAL', style: _kicker)),
        const SizedBox(height: 14),
        _Reveal(
          delay: 250,
          scale: 0.4,
          from: Offset.zero,
          duration: 900,
          child: ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (b) => const LinearGradient(
              colors: [Color(0xFFFFF59D), Color(0xFFFFB300), Color(0xFFFF6F91)],
            ).createShader(b),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 54,
                height: 1,
                fontWeight: FontWeight.w900,
                letterSpacing: -1.5,
                color: Colors.white,
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _Reveal(delay: 800, child: Text(body, style: _body.copyWith(fontSize: 19))),
      ],
    );
  }
}

/// La tarjeta final para compartir (como la de Wrapped).
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.period, required this.year});
  final GhostRecapPeriod period;
  final int year;

  @override
  Widget build(BuildContext context) {
    final p = period;
    final topArtist = p.artists.firstOrNull;
    Widget column(String title, List<GhostRecapItem> items) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '${i + 1}  ${items[i].name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 14.5,
                ),
              ),
            ),
        ],
      ),
    );
    return Center(
      child: _Reveal(
        scale: 0.85,
        from: const Offset(0, 0.1),
        duration: 800,
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.32),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: SizedBox(
                      width: 110,
                      height: 110,
                      child: SourceImage(
                        source: topArtist?.art,
                        fit: BoxFit.cover,
                        cacheWidth: 400,
                        fallback: const ColoredBox(color: Colors.black26),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('MI RESUMEN $year', style: _kicker),
                        const SizedBox(height: 6),
                        Text(
                          p.personality.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            height: 1.05,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  column('Top artistas', p.artists.take(5).toList()),
                  const SizedBox(width: 14),
                  column('Top canciones', p.songs.take(5).toList()),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _Stat(
                      label: 'Minutos',
                      value: _thousands(p.totalMs ~/ 60000),
                    ),
                  ),
                  Expanded(child: _Stat(label: 'Canciones', value: '${p.songCount}')),
                  Expanded(child: _Stat(label: 'Artistas', value: '${p.artistCount}')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}

/// La despedida: "Te esperamos en el 2027 para seguir escuchando música
/// juntos", con el fantasmita y confeti cayendo.
class _FarewellStory extends StatefulWidget {
  const _FarewellStory({required this.nextYear});
  final int nextYear;

  @override
  State<_FarewellStory> createState() => _FarewellStoryState();
}

class _FarewellStoryState extends State<_FarewellStory>
    with SingleTickerProviderStateMixin {
  late final AnimationController _confetti = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..repeat();

  @override
  void dispose() {
    _confetti.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _confetti,
              builder: (context, _) =>
                  CustomPaint(painter: _ConfettiPainter(_confetti.value)),
            ),
          ),
        ),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Reveal(
                scale: 0.2,
                from: Offset.zero,
                duration: 1000,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(seconds: 8),
                  builder: (context, v, child) => Transform.translate(
                    offset: Offset(0, -12 * math.sin(v * math.pi * 6)),
                    child: Transform.rotate(
                      angle: 0.1 * math.sin(v * math.pi * 5),
                      child: child,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: Image.asset(
                      'assets/icons/ghost_icon.png',
                      width: 120,
                      height: 120,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              const _Reveal(
                delay: 500,
                child: Text(
                  'TE ESPERAMOS EN EL',
                  textAlign: TextAlign.center,
                  style: _kicker,
                ),
              ),
              const SizedBox(height: 6),
              _Reveal(
                delay: 800,
                scale: 0.3,
                from: Offset.zero,
                duration: 1100,
                child: ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (b) => const LinearGradient(
                    colors: [
                      Color(0xFFFFF59D),
                      Color(0xFFFFB300),
                      Color(0xFFFF6F91),
                    ],
                  ).createShader(b),
                  child: Text(
                    '${widget.nextYear}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 104,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -4,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const _Reveal(
                delay: 1500,
                child: Text(
                  'para seguir escuchando\nmúsica juntos 👻🎧',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const _Reveal(
                delay: 2200,
                child: Text(
                  'Gracias por escuchar con GhostMusic.',
                  textAlign: TextAlign.center,
                  style: _body,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.t);
  final double t;

  static const _colors = [
    Color(0xFFFFD54F),
    Color(0xFFFF6F91),
    Color(0xFF64FFDA),
    Color(0xFF8C9EFF),
    Colors.white,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < 46; i++) {
      final seed = (i * 0.618034) % 1;
      final speed = 0.6 + (i % 5) * 0.12;
      final progress = (t * speed + seed) % 1;
      final x = seed * size.width +
          18 * math.sin((t * 2 * math.pi) + i);
      final y = -20 + progress * (size.height + 60);
      paint.color = _colors[i % _colors.length].withValues(alpha: 0.85);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(t * 6 * math.pi * (i.isEven ? 1 : -1) + i);
      if (i % 3 == 0) {
        canvas.drawCircle(Offset.zero, 3.5, paint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(-4, -2, 8, 4),
            const Radius.circular(1.5),
          ),
          paint,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}

// ---------------------------------------------------------------------------
// Tarjeta de "Tu Resumen" en Inicio (solo en temporada y con suficiente
// música). La grande sale una sola vez por año; después queda una barrita.
// ---------------------------------------------------------------------------

class GhostRecapHomeEntry extends ConsumerStatefulWidget {
  const GhostRecapHomeEntry({super.key});

  @override
  ConsumerState<GhostRecapHomeEntry> createState() =>
      _GhostRecapHomeEntryState();
}

class _GhostRecapHomeEntryState extends ConsumerState<GhostRecapHomeEntry> {
  bool? _bigSeen;

  String get _seenKey => 'ghost_recap_big_seen_${DateTime.now().year}';

  @override
  void initState() {
    super.initState();
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (mounted) setState(() => _bigSeen = prefs.getBool(_seenKey) ?? false);
      } on Object {
        if (mounted) setState(() => _bigSeen = true);
      }
    }());
  }

  Future<void> _markSeen() async {
    if (_bigSeen == true) return;
    setState(() => _bigSeen = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_seenKey, true);
    } on Object {
      // nada
    }
  }

  Future<void> _open() async {
    unawaited(_markSeen());
    await openGhostRecapNow(context, ref);
  }

  @override
  Widget build(BuildContext context) {
    if (!ghostRecapSeasonOpen()) return const SizedBox.shrink();
    final ready = ref.watch(ghostRecapReadyProvider).value ?? false;
    final seen = _bigSeen;
    if (!ready || seen == null) return const SizedBox.shrink();
    final year = DateTime.now().year;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      child: seen
          ? _RecapHomeBar(key: const ValueKey('bar'), year: year, onTap: _open)
          : _RecapHomeBigCard(
              key: const ValueKey('big'),
              year: year,
              onOpen: _open,
              onClose: _markSeen,
            ),
    );
  }
}

class _RecapHomeBigCard extends StatefulWidget {
  const _RecapHomeBigCard({
    required this.year,
    required this.onOpen,
    required this.onClose,
    super.key,
  });

  final int year;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  State<_RecapHomeBigCard> createState() => _RecapHomeBigCardState();
}

class _RecapHomeBigCardState extends State<_RecapHomeBigCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ambient = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  )..repeat();

  @override
  void dispose() {
    _ambient.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: SizedBox(
          height: 300,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedBuilder(
                animation: _ambient,
                builder: (context, _) => CustomPaint(
                  painter: _AmbientPainter(
                    palette: const [
                      Color(0xFF14001A),
                      Color(0xFF8E2DE2),
                      Color(0xFFFFB300),
                    ],
                    t: _ambient.value,
                    intro: 1,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.asset(
                            'assets/icons/ghost_icon.png',
                            width: 34,
                            height: 34,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'GhostMusic',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 16,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Cerrar',
                          onPressed: widget.onClose,
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    const Text('TU RESUMEN', style: _kicker),
                    Text(
                      '${widget.year}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 82,
                        height: 1,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Tu año en música ya está listo 🎁',
                      style: TextStyle(color: Colors.white, fontSize: 16),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 13,
                        ),
                      ),
                      onPressed: widget.onOpen,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text(
                        'Ver mi Resumen',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecapHomeBar extends StatelessWidget {
  const _RecapHomeBar({required this.year, required this.onTap, super.key});
  final int year;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Ink(
            padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(
                colors: [Color(0xFF8E2DE2), Color(0xFFFFB300)],
              ),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(
                    'assets/icons/ghost_icon.png',
                    width: 30,
                    height: 30,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '🎁 Tu Resumen $year',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
