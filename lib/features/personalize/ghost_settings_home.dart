import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/local_track.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/widgets/source_image.dart';
import '../radio/ghost_live.dart';
import '../sound/ghost_license.dart';
import 'ghost_home_hero.dart';
import 'ghost_personalize_page.dart';
import 'ghost_profile.dart';

// ---------------------------------------------------------------------------
// Estadísticas del perfil
// ---------------------------------------------------------------------------

class GhostListeningStats {
  const GhostListeningStats({
    required this.totalMs,
    this.topArtist,
    this.topArtistMs = 0,
    this.topSong,
    this.topSongArtist,
    this.topSongArt,
    this.topSongMs = 0,
  });

  final int totalMs;
  final String? topArtist;
  final int topArtistMs;
  final String? topSong;
  final String? topSongArtist;
  final String? topSongArt;
  final int topSongMs;
}

final ghostListeningStatsProvider =
    FutureProvider.autoDispose<GhostListeningStats>((ref) async {
      final rows = await ref.watch(databaseServiceProvider).ghostListeningRows();
      var total = 0;
      final byArtist = <String, int>{};
      final bySong = <String, int>{};
      final songInfo = <String, (String, String, String?)>{};
      for (final row in rows) {
        final ms = (row['listened_ms'] as num?)?.toInt() ?? 0;
        if (ms <= 0) continue;
        // La radio y los podcasts no cuentan como canciones.
        if (row.values.any((v) => v is String && ghostIsDirectAudioKey(v))) {
          continue;
        }
        total += ms;
        var artist = '';
        try {
          final list = jsonDecode(row['artists_json']?.toString() ?? '[]');
          if (list is List && list.isNotEmpty) artist = list.first.toString().trim();
        } on Object catch (_) {}
        if (artist.isNotEmpty) byArtist[artist] = (byArtist[artist] ?? 0) + ms;
        final title = row['title']?.toString().trim() ?? '';
        final key = row['track_key']?.toString() ?? title;
        if (title.isEmpty) continue;
        bySong[key] = (bySong[key] ?? 0) + ms;
        songInfo[key] = (title, artist, row['thumbnail_url']?.toString());
      }
      MapEntry<String, int>? best(Map<String, int> map) {
        MapEntry<String, int>? top;
        for (final entry in map.entries) {
          if (top == null || entry.value > top.value) top = entry;
        }
        return top;
      }

      final artist = best(byArtist);
      final song = best(bySong);
      final info = song == null ? null : songInfo[song.key];
      return GhostListeningStats(
        totalMs: total,
        topArtist: artist?.key,
        topArtistMs: artist?.value ?? 0,
        topSong: info?.$1,
        topSongArtist: info?.$2,
        topSongArt: info?.$3,
        topSongMs: song?.value ?? 0,
      );
    });

String ghostFormatListening(int ms) {
  final minutes = ms ~/ 60000;
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours < 24) return rest == 0 ? '$hours h' : '$hours h $rest min';
  final days = hours ~/ 24;
  return '$days d ${hours % 24} h';
}

// ---------------------------------------------------------------------------
// Nombre del perfil
// ---------------------------------------------------------------------------

class GhostProfileName extends Notifier<String> {
  static const _key = 'ghost_profile_name_v1';

  @override
  String build() {
    void onCloud() {
      final cloud = GhostLicenseService.instance.cloudProfileName.value;
      if (cloud != null && cloud.trim().isNotEmpty && cloud.trim() != state) {
        state = cloud.trim();
      }
    }
    GhostLicenseService.instance.cloudProfileName.addListener(onCloud);
    ref.onDispose(
      () => GhostLicenseService.instance.cloudProfileName.removeListener(onCloud),
    );
    unawaited(_load());
    return '';
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_key) ?? '';
    if (value != state) state = value;
  }

  Future<void> set(String value) async {
    state = value.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, state);
    unawaited(GhostLicenseService.instance.pushProfileName(state));
  }
}

final ghostProfileNameProvider =
    NotifierProvider<GhostProfileName, String>(GhostProfileName.new);

// ---------------------------------------------------------------------------
// Cabecera grande del perfil
// ---------------------------------------------------------------------------

class GhostProfileHero extends ConsumerWidget {
  const GhostProfileHero({super.key});

  Future<void> _editName(BuildContext context, WidgetRef ref, String current) async {
    final controller = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tu nombre'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Cómo querés que te diga'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null) await ref.read(ghostProfileNameProvider.notifier).set(value);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = ref.watch(ghostProfileNameProvider);
    final stats = ref.watch(ghostListeningStatsProvider).value;
    return ListenableBuilder(
      listenable: GhostLicenseService.instance,
      builder: (context, _) {
        final isPremium = GhostLicenseService.instance.isPremium;
        final displayName = name.isEmpty ? 'Tu perfil' : name;
        final nameStyle = theme.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w900,
          letterSpacing: -0.8,
        );
        return _GhostEntrance(
          index: 0,
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(
                    colors: isPremium
                        ? const [
                            Color(0xFFFFF176),
                            Color(0xFFFFB300),
                            Color(0xFFE65100),
                            Color(0xFFFFD54F),
                            Color(0xFFFFF176),
                          ]
                        : [
                            scheme.primary,
                            scheme.tertiary,
                            scheme.secondary,
                            scheme.primary,
                          ],
                  ),
                  boxShadow: isPremium
                      ? const [
                          BoxShadow(
                            color: Color(0x66FFB300),
                            blurRadius: 18,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.surface,
                  ),
                  child: GhostAvatar(
                    size: 104,
                    onTap: () => openGhostPersonalizePage(context),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              GestureDetector(
                onTap: () => _editName(context, ref, name),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: isPremium
                          ? GhostGoldShimmerText(displayName, style: nameStyle)
                          : Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: nameStyle,
                            ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.edit_rounded,
                      size: 16,
                      color: isPremium
                          ? const Color(0xFFFFD54F)
                          : scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
              // Sin etiqueta PREMIUM: solo queda el nombre dorado.
              const SizedBox(height: 4),
              Text(
                name.isEmpty ? 'Tocá para poner tu nombre' : 'GhostMusic',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _StatCard(
                      icon: Icons.schedule_rounded,
                      color: const Color(0xFF6EC6FF),
                      label: 'Escuchado',
                      value: stats == null
                          ? '—'
                          : ghostFormatListening(stats.totalMs),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StatCard(
                      icon: Icons.mic_external_on_rounded,
                      color: const Color(0xFFFF8FB1),
                      label: 'Artista favorito',
                      value: stats?.topArtist ?? '—',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _FavoriteSongCard(stats: stats),
            ],
          ),
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 96,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
        border: Border.all(color: theme.colorScheme.onSurface.withValues(alpha: 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const Spacer(),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
          ),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _FavoriteSongCard extends StatelessWidget {
  const _FavoriteSongCard({required this.stats});
  final GhostListeningStats? stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final song = stats?.topSong;
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Stack(
        children: [
          if (stats?.topSongArt != null)
            Positioned.fill(
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                child: Opacity(
                  opacity: 0.45,
                  child: ProportionalArtwork(
                    source: stats!.topSongArt,
                    cacheWidth: 200,
                    fallback: const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
              border: Border.all(color: theme.colorScheme.onSurface.withValues(alpha: 0.07)),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox.square(
                    dimension: 60,
                    child: ProportionalArtwork(
                      source: stats?.topSongArt,
                      cacheWidth: 200,
                      fallback: Container(
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                        child: const Icon(Icons.favorite_rounded),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CANCIÓN FAVORITA',
                        style: theme.textTheme.labelSmall?.copyWith(
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFFFFD27A),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        song ?? 'Escuchá música para descubrirla',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      if (song != null)
                        Text(
                          '${stats!.topSongArtist ?? ''}'
                          '${stats!.topSongMs > 0 ? ' · ${ghostFormatListening(stats!.topSongMs)}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Apartados
// ---------------------------------------------------------------------------

class GhostSettingsItem {
  const GhostSettingsItem({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
}

/// Cuadrícula de apartados con entrada animada (uno tras otro).
class GhostSettingsGrid extends StatelessWidget {
  const GhostSettingsGrid({required this.items, super.key});
  final List<GhostSettingsItem> items;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final columns = wide ? 3 : 2;
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += columns) {
      final cells = <Widget>[];
      for (var j = 0; j < columns; j++) {
        final index = i + j;
        cells.add(
          Expanded(
            child: index < items.length
                ? _GhostEntrance(
                    index: index + 1,
                    child: _GhostSettingsCard(item: items[index]),
                  )
                : const SizedBox.shrink(),
          ),
        );
        if (j < columns - 1) cells.add(const SizedBox(width: 10));
      }
      rows.add(Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: cells),
      ));
    }
    return Column(children: rows);
  }
}

class _GhostSettingsCard extends StatefulWidget {
  const _GhostSettingsCard({required this.item});
  final GhostSettingsItem item;

  @override
  State<_GhostSettingsCard> createState() => _GhostSettingsCardState();
}

class _GhostSettingsCardState extends State<_GhostSettingsCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    return GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: item.onTap,
      child: AnimatedScale(
        scale: _down ? 0.95 : 1,
        duration: const Duration(milliseconds: 120),
        child: Container(
          height: 118,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                item.color.withValues(alpha: 0.18),
                theme.colorScheme.onSurface.withValues(alpha: 0.03),
              ],
            ),
            border: Border.all(color: item.color.withValues(alpha: 0.20)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: item.color.withValues(alpha: 0.22),
                ),
                child: Icon(item.icon, size: 20, color: item.color),
              ),
              const Spacer(),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              Text(
                item.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Aparece subiendo y aclarándose, con un pequeño retraso según [index].
class _GhostEntrance extends StatelessWidget {
  const _GhostEntrance({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = Duration(milliseconds: 380 + index * 55);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Interval(
        (index * 55) / duration.inMilliseconds,
        1,
        curve: Curves.easeOutCubic,
      ),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 18), child: child),
      ),
      child: child,
    );
  }
}

// ---------------------------------------------------------------------------
// Portadas animadas (Apple Music / Spotify)
// ---------------------------------------------------------------------------

class GhostCanvasSettings extends ConsumerWidget {
  const GhostCanvasSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(settingsControllerProvider).value;
    if (state == null) return const SizedBox.shrink();
    final notifier = ref.read(settingsControllerProvider.notifier);
    final theme = Theme.of(context);
    final apple = state.appleAnimatedArtworkEnabled;
    final spotify = state.spotifyCanvasEnabled;
    final on = state.animatedArtworkEnabled;
    final choice = !on
        ? 'off'
        : apple && spotify
        ? 'both'
        : apple
        ? 'apple'
        : spotify
        ? 'spotify'
        : 'off';

    Future<void> select(String value) async {
      switch (value) {
        case 'off':
          await notifier.setAnimatedArtworkEnabled(false);
        case 'apple':
          await notifier.setAnimatedArtworkEnabled(true);
          await notifier.setAppleAnimatedArtworkEnabled(true);
          await notifier.setSpotifyCanvasEnabled(false);
        case 'spotify':
          await notifier.setAnimatedArtworkEnabled(true);
          await notifier.setAppleAnimatedArtworkEnabled(false);
          await notifier.setSpotifyCanvasEnabled(true);
        default:
          await notifier.setAnimatedArtworkEnabled(true);
          await notifier.setAppleAnimatedArtworkEnabled(true);
          await notifier.setSpotifyCanvasEnabled(true);
      }
    }

    Widget option(String value, IconData icon, Color color, String title, String body) {
      final selected = choice == value;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: GestureDetector(
          onTap: () => unawaited(select(value)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: selected
                  ? color.withValues(alpha: 0.16)
                  : theme.colorScheme.onSurface.withValues(alpha: 0.04),
              border: Border.all(
                color: selected ? color : theme.colorScheme.onSurface.withValues(alpha: 0.08),
                width: selected ? 1.6 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(icon, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                      Text(
                        body,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                AnimatedOpacity(
                  opacity: selected ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(Icons.check_circle_rounded, color: color),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
          child: Text(
            'Elegí de dónde salen las portadas que se mueven en el reproductor.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        option('apple', Icons.apple, const Color(0xFFFF4E6B), 'Apple Music',
            'Portadas animadas de álbum (estilo Apple Music).'),
        option('spotify', Icons.graphic_eq_rounded, const Color(0xFF1ED760), 'Spotify Canvas',
            'Videos cortos en bucle de cada canción.'),
        option('both', Icons.auto_awesome_rounded, const Color(0xFFB388FF), 'Las dos',
            'Primero Apple Music y si no hay, Spotify.'),
        option('off', Icons.image_rounded, const Color(0xFF9E9E9E), 'Apagadas',
            'Solo la carátula normal (gasta menos datos y batería).'),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Descargas: cuánto pesa cada canción
// ---------------------------------------------------------------------------

class _SizedTrack {
  const _SizedTrack(this.track, this.bytes);
  final LocalTrack track;
  final int bytes;
}

final _ghostDownloadSizesProvider =
    FutureProvider.autoDispose<List<_SizedTrack>>((ref) async {
      final tracks = await ref.watch(libraryTracksProvider.future);
      final out = <_SizedTrack>[];
      for (final track in tracks) {
        final path = track.filePath.trim();
        if (path.isEmpty || path.startsWith('http') || path.startsWith('content://')) {
          continue;
        }
        try {
          final file = File(path);
          if (!await file.exists()) continue;
          out.add(_SizedTrack(track, await file.length()));
        } on Object catch (_) {}
      }
      out.sort((a, b) => b.bytes.compareTo(a.bytes));
      return out;
    });

String ghostFormatBytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  final mb = bytes / (1024 * 1024);
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

class GhostDownloadsSizes extends ConsumerWidget {
  const GhostDownloadsSizes({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final data = ref.watch(_ghostDownloadSizesProvider);
    return data.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Text(error.toString()),
      data: (items) {
        final total = items.fold<int>(0, (a, b) => a + b.bytes);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFF4DB6FF).withValues(alpha: 0.22),
                    const Color(0xFF9C7BFF).withValues(alpha: 0.12),
                  ],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ghostFormatBytes(total),
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1,
                    ),
                  ),
                  Text(
                    '${items.length} ${items.length == 1 ? 'canción descargada' : 'canciones descargadas'}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox.square(
                        dimension: 46,
                        child: ProportionalArtwork(
                          source: item.track.thumbnailPath ?? item.track.thumbnailUrl,
                          cacheWidth: 120,
                          fallback: Container(
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                            child: const Icon(Icons.music_note_rounded, size: 20),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '${item.track.artist} · ${ghostQualityOf(item.track).label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      ghostFormatBytes(item.bytes),
                      style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Todavía no hay canciones descargadas.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
