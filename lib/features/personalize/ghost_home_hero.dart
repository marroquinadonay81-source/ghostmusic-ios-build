import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../music/domain/entities/local_track.dart';
import '../music/presentation/widgets/source_image.dart';
import '../sound/ghost_flac_resolver.dart';
import '../sound/ghost_sound.dart';

/// Calidad de audio que se muestra en cada carátula.
class GhostQuality {
  const GhostQuality(this.label, {this.lossless = false, this.miniLabel});
  final String label;
  final bool lossless;
  final String? miniLabel;
}

/// Qué calidad tiene una canción según su archivo (descargada) o según el
/// motor activo (HiFi / FLAC Lossless vs YouTube).
GhostQuality ghostQualityOf(LocalTrack track) {
  final path = track.filePath.trim().toLowerCase();
  final isFile = path.isNotEmpty &&
      !path.startsWith('http') &&
      !path.startsWith('content://');
  if (isFile) {
    final dot = path.lastIndexOf('.');
    final ext = dot < 0 ? '' : path.substring(dot + 1);
    switch (ext) {
      case 'flac':
        final header = GhostFlacResolver.inspectLocalFlacHeaderSync(
          track.filePath,
        );
        if (header != null) {
          return GhostQuality(
            header.fullLabel,
            lossless: true,
            miniLabel: header.tier.contains('HI-RES') ? 'HI-RES' : 'FLAC',
          );
        }
        return const GhostQuality(
          'FLAC LOSSLESS · 16-bit · 44.1 kHz',
          lossless: true,
          miniLabel: 'FLAC',
        );
      case 'alac':
        return const GhostQuality(
          'ALAC LOSSLESS · 24-bit · 48 kHz',
          lossless: true,
          miniLabel: 'ALAC',
        );
      case 'wav' || 'wave' || 'aif' || 'aiff':
        return const GhostQuality(
          'LOSSLESS PCM · 24-bit · 48 kHz',
          lossless: true,
          miniLabel: 'PCM',
        );
    }
  }
  final verified = GhostFlacResolver.instance.qualityForPlayback(
    trackId: track.id,
    title: track.title,
    artist: track.artist,
  );
  if (verified != null) {
    final isLossless = !verified.isYoutubeFallback;
    return GhostQuality(
      verified.fullLabel,
      lossless: isLossless,
      miniLabel: isLossless
          ? (verified.tier.contains('HI-RES')
                ? 'HI-RES'
                : (verified.tier.contains('FLAC') ? 'FLAC' : 'HIFI'))
          : 'OPUS',
    );
  }
  return ghostStreamQuality();
}

/// Chip pequeño con la calidad (dorado cuando es lossless).
class GhostQualityChip extends StatelessWidget {
  const GhostQualityChip({required this.quality, super.key});
  final GhostQuality quality;

  @override
  Widget build(BuildContext context) {
    // Sin desenfoque en vivo: en listas largas el desenfoque traba el
    // desplazamiento en teléfonos Android. Se ve casi igual con un fondo
    // oscuro semitransparente.
    final color = quality.lossless ? const Color(0xFFFFD27A) : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            quality.lossless ? Icons.diamond_rounded : Icons.graphic_eq_rounded,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            ghostQualityShort(quality),
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

/// Texto corto de la calidad (Hi-Res, FLAC, ALAC, HiFi u Opus).
String ghostQualityShort(GhostQuality q) {
  final l = '${q.miniLabel ?? ''} ${q.label}'.toUpperCase();
  if (l.contains('HI-RES')) return 'Hi-Res';
  if (l.contains('ALAC')) return 'ALAC';
  if (l.contains('PCM')) return 'PCM';
  if (l.contains('FLAC')) return 'FLAC';
  if (l.contains('HIFI')) return 'HiFi';
  if (l.contains('AAC')) return 'AAC';
  return 'Opus';
}

/// Ícono + nombre corto de la calidad, para ir abajo del nombre de la canción.
class GhostQualityInline extends StatelessWidget {
  const GhostQualityInline({required this.quality, this.color, super.key});
  final GhostQuality quality;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? (quality.lossless ? const Color(0xFFFFD27A) : const Color(0xFF9EC5FF));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          quality.lossless ? Icons.diamond_rounded : Icons.graphic_eq_rounded,
          size: 13,
          color: c,
        ),
        const SizedBox(width: 4),
        Text(
          ghostQualityShort(quality),
          style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}

/// Cabecera grande de Inicio: la portada de lo último que escuchaste de borde
/// a borde, el nombre grande y botones redondos (aleatorio, reproducir y
/// "seguir escuchando"). Se desliza para ver las demás.
class GhostHomeHero extends StatefulWidget {
  const GhostHomeHero({
    required this.tracks,
    required this.onTrackSelected,
    super.key,
  });

  final List<LocalTrack> tracks;
  final void Function(LocalTrack track, List<LocalTrack> queue) onTrackSelected;

  @override
  State<GhostHomeHero> createState() => _GhostHomeHeroState();
}

class _GhostHomeHeroState extends State<GhostHomeHero> {
  final PageController _controller = PageController();
  final ValueNotifier<double> _page = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => _page.value = _controller.page ?? 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    _page.dispose();
    super.dispose();
  }

  void _play(LocalTrack track, {bool shuffle = false}) {
    final queue = List<LocalTrack>.of(widget.tracks);
    if (shuffle) {
      queue.shuffle();
      widget.onTrackSelected(queue.first, queue);
      return;
    }
    widget.onTrackSelected(track, queue);
  }

  @override
  Widget build(BuildContext context) {
    final tracks = widget.tracks;
    if (tracks.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final bg = theme.scaffoldBackgroundColor;
    final width = MediaQuery.sizeOf(context).width;
    final height = math.min(width * 1.08, 560.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: Stack(
              children: [
                // Portadas de borde a borde (con un poco de parallax).
                PageView.builder(
                  controller: _controller,
                  itemCount: tracks.length,
                  itemBuilder: (context, i) {
                    final track = tracks[i];
                    return ValueListenableBuilder<double>(
                      valueListenable: _page,
                      builder: (context, page, child) {
                        final offset = (page - i).clamp(-1.0, 1.0);
                        return Transform.translate(
                          offset: Offset(offset * width * 0.25, 0),
                          child: Transform.scale(scale: 1 + 0.06 * offset.abs(), child: child),
                        );
                      },
                      child: GestureDetector(
                        onTap: () => _play(track),
                        child: RepaintBoundary(
                          child: ProportionalArtwork(
                            source: track.thumbnailPath ?? track.thumbnailUrl,
                            fallbackSource: track.catalogThumbnailUrl,
                            cacheWidth: 1000,
                            fallback: Container(
                              color: theme.colorScheme.surfaceContainerHighest,
                              child: const Icon(Icons.music_note_rounded, size: 64),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                // Se funde con el fondo de la app.
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.25),
                            Colors.transparent,
                            bg.withValues(alpha: 0.65),
                            bg,
                          ],
                          stops: const [0, 0.3, 0.75, 1],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 22,
                  right: 22,
                  bottom: 6,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _page,
                    builder: (context, page, _) {
                      final index = page.round().clamp(0, tracks.length - 1);
                      final current = tracks[index];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 280),
                            transitionBuilder: (child, a) => FadeTransition(
                              opacity: a,
                              child: SlideTransition(
                                position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
                                child: child,
                              ),
                            ),
                            child: Column(
                              key: ValueKey(current.id),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'ESCUCHADO RECIENTEMENTE',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    letterSpacing: 1.6,
                                    fontWeight: FontWeight.w800,
                                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  current.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.headlineMedium?.copyWith(
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -0.8,
                                    height: 1.05,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        current.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall?.copyWith(
                                          color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    ListenableBuilder(
                                      listenable: Listenable.merge([
                                        GhostSoundSettings.instance,
                                        GhostFlacResolver.instance,
                                      ]),
                                      builder: (context, _) =>
                                          GhostQualityInline(quality: ghostQualityOf(current)),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              _HeroRound(
                                icon: Icons.shuffle_rounded,
                                onTap: () => _play(current, shuffle: true),
                              ),
                              const SizedBox(width: 14),
                              _HeroPlay(onTap: () => _play(current)),
                              const Spacer(),
                              for (var i = 0; i < tracks.length; i++)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  margin: const EdgeInsets.symmetric(horizontal: 2.5),
                                  width: i == index ? 16 : 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(3),
                                    color: theme.colorScheme.onSurface.withValues(
                                      alpha: i == index ? 0.9 : 0.25,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Tarjetas de vidrio para seguir escuchando.
          SizedBox(
            height: 84,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: tracks.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final t = tracks[i];
                return GestureDetector(
                  onTap: () => _play(t),
                  child: Container(
                    width: math.min(width * 0.72, 300),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.07),
                      border: Border.all(color: theme.colorScheme.onSurface.withValues(alpha: 0.06)),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: 62,
                            height: 62,
                            child: ProportionalArtwork(
                              source: t.thumbnailPath ?? t.thumbnailUrl,
                              fallbackSource: t.catalogThumbnailUrl,
                              cacheWidth: 200,
                              fallback: Container(color: theme.colorScheme.surfaceContainerHighest),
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
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                              ),
                              Text(
                                t.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                                ),
                              ),
                              const SizedBox(height: 2),
                              GhostQualityInline(quality: ghostQualityOf(t)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroRound extends StatelessWidget {
  const _HeroRound({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).colorScheme.onSurface;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fg.withValues(alpha: 0.1),
          border: Border.all(color: fg.withValues(alpha: 0.14)),
        ),
        child: Icon(icon, color: fg),
      ),
    );
  }
}

class _HeroPlay extends StatefulWidget {
  const _HeroPlay({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_HeroPlay> createState() => _HeroPlayState();
}

class _HeroPlayState extends State<_HeroPlay> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.9 : 1,
        duration: const Duration(milliseconds: 120),
        child: Container(
          width: 66,
          height: 66,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            boxShadow: [BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 8))],
          ),
          child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 40),
        ),
      ),
    );
  }
}

/// Calidad al escuchar por internet según el modo activo (HiFi / FLAC o YouTube).
GhostQuality ghostStreamQuality() {
  if (GhostSoundSettings.instance.hifiMultiSource) {
    return const GhostQuality(
      'FLAC LOSSLESS · 24-bit · 48 kHz',
      lossless: true,
      miniLabel: 'HIFI',
    );
  }
  return const GhostQuality(
    'OPUS · 48 kHz',
    lossless: false,
    miniLabel: 'OPUS',
  );
}

/// Etiqueta mini para carátulas chiquitas (listas).
class GhostQualityMini extends StatelessWidget {
  const GhostQualityMini({required this.quality, super.key});
  final GhostQuality quality;

  @override
  Widget build(BuildContext context) {
    final color = quality.lossless ? const Color(0xFFFFD27A) : Colors.white;
    final text =
        quality.miniLabel ??
        (quality.lossless ? 'HIFI' : quality.label.split(' ').first);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 7.5,
          height: 1.1,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

/// Pone la calidad encima de cualquier carátula: chip completo en las
/// grandes y etiqueta mini ([compact]) en las chiquitas de las listas.
class GhostQualityOverlay extends StatelessWidget {
  const GhostQualityOverlay({
    required this.child,
    required this.quality,
    this.compact = false,
    super.key,
  });

  final Widget child;
  final GhostQuality quality;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // Sobre la carátula solo va un ícono pequeño (sin texto).
    final color = quality.lossless ? const Color(0xFFFFD27A) : Colors.white;
    return Stack(
      children: [
        child,
        Positioned(
          left: compact ? 3 : 8,
          bottom: compact ? 3 : 8,
          child: IgnorePointer(
            child: Container(
              padding: EdgeInsets.all(compact ? 2 : 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.5),
                shape: BoxShape.circle,
              ),
              child: Icon(
                quality.lossless ? Icons.diamond_rounded : Icons.graphic_eq_rounded,
                size: compact ? 9 : 13,
                color: color,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
