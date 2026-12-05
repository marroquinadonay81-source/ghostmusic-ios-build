import '../themes/ghost_aether.dart';
import 'dart:math' as math;
import '../themes/ghost_player_controls.dart';
import 'ghost_audio_lab.dart';
import 'ghost_audio_lab_page.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';

import '../../core/constants/app_constants.dart';
import '../music/domain/entities/track_info.dart';
import '../personalize/ghost_whats_new.dart';
import 'ghost_audio_route.dart';
import 'ghost_flac_resolver.dart';
import 'ghost_offline.dart';
import 'ghost_speed.dart';
import 'ghost_sound.dart';

/// Tarjeta con la calidad real que está sonando (HI-RES FLAC, FLAC LOSSLESS,
/// ALAC LOSSLESS, HIFI o YOUTUBE) y sus bits y frecuencia reales
/// (ej. 24-bit · 48 kHz, 24-bit · 96 kHz o 16-bit · 44.1 kHz).
class GhostQualityCard extends StatelessWidget {
  const GhostQualityCard({
    required this.label,
    this.trackId,
    this.title,
    this.artist,
    this.localSource,
    this.tagOnly = false,
    super.key,
  });

  /// Solo la etiqueta pequeña (OPUS, HI-RES, FLAC...) para ir a la par del
  /// nombre de la canción, como en Mochy.
  final bool tagOnly;
  final String label;
  final String? trackId;
  final String? title;
  final String? artist;
  final String? localSource;

  ({String tier, String spec, Color color}) _resolve() {
    final localPath = (localSource ?? '').trim();
    if (localPath.toLowerCase().endsWith('.flac')) {
      final header = GhostFlacResolver.inspectLocalFlacHeaderSync(localPath);
      if (header != null) {
        final isHiRes = header.tier.contains('HI-RES');
        return (
          tier: header.tier,
          spec: header.specLabel,
          color: isHiRes ? const Color(0xFFFFC94D) : const Color(0xFF00E5A3),
        );
      }
    }

    final lower = label.toLowerCase();
    final khzMatch = RegExp(r'(\d+(?:\.\d+)?)\s*khz').firstMatch(lower);
    final khzValue = double.tryParse(khzMatch?.group(1) ?? '') ?? 0;
    final khzText = khzMatch != null ? '${khzMatch.group(1)} kHz' : null;
    final kbpsMatch = RegExp(r'(\d+)\s*kbps').firstMatch(lower);
    final kbps = int.tryParse(kbpsMatch?.group(1) ?? '') ?? 0;

    final settings = GhostSoundSettings.instance;
    final hifiMode = settings.hifiMultiSource;
    final verified = GhostFlacResolver.instance.qualityForPlayback(
      trackId: trackId,
      title: title,
      artist: artist,
    );

    // Códec con pérdida que el reproductor reporta de verdad (AAC, Opus, MP3,
    // Vorbis). Si lo dice el reproductor, manda sobre cualquier suposición:
    // un AAC nunca se muestra como HIFI ni "sin pérdida".
    final lossyCodec = _ghostLossyCodecIn(lower);
    if (lossyCodec == null &&
        (lower.contains('flac') ||
            lower.contains('alac') ||
            lower.contains('pcm') ||
            lower.contains('wav'))) {
      if (verified != null && !verified.isYoutubeFallback) {
        final isHiRes = verified.tier.contains('HI-RES');
        return (
          tier: verified.tier,
          spec: verified.specLabel,
          color: isHiRes ? const Color(0xFFFFC94D) : const Color(0xFF00E5A3),
        );
      }
      final hiRes = khzValue > 44.1 || kbps > 1100;
      final bits = hiRes ? '24-bit' : '16-bit';
      final freq = khzText ?? (hiRes ? '48 kHz' : '44.1 kHz');
      return (
        tier: lower.contains('alac')
            ? 'ALAC LOSSLESS'
            : (hiRes ? 'HI-RES FLAC' : 'FLAC LOSSLESS'),
        spec: '$bits · $freq',
        color: hiRes ? const Color(0xFFFFC94D) : const Color(0xFF00E5A3),
      );
    }

    // Por debajo de 500 kbps no existe audio sin pérdida: es comprimido.
    final kbpsSaysLossy = kbps > 0 && kbps < 500;
    final localLower = localPath.toLowerCase();
    final localLossy =
        localLower.endsWith('.m4a') ||
        localLower.endsWith('.mp4') ||
        localLower.endsWith('.aac') ||
        localLower.endsWith('.mp3') ||
        localLower.endsWith('.opus') ||
        localLower.endsWith('.caf') ||
        localLower.endsWith('.webm');

    if (lossyCodec == null && !kbpsSaysLossy && !localLossy) {
      // Fuente HiFi verificada (Qobuz/Tidal/Deezer) que sí está sonando.
      if (verified != null &&
          !verified.isYoutubeFallback &&
          (hifiMode || kbps >= 500)) {
        final isHiRes = verified.tier.contains('HI-RES');
        return (
          tier: verified.tier,
          spec: verified.specLabel,
          color: isHiRes ? const Color(0xFFFFC94D) : const Color(0xFF00E5A3),
        );
      }
      if (kbps >= 500) {
        // Mucho bitrate pero sin códec conocido: no inventamos los bits.
        return (
          tier: 'HIFI',
          spec: '$kbps kbps${khzText != null ? ' · $khzText' : ''}',
          color: const Color(0xFF00E5A3),
        );
      }
    }

    // Streaming normal: se muestra el códec real (AAC, Opus, MP3 o Vorbis),
    // nunca la palabra YouTube.
    final codec =
        lossyCodec ??
        (lower.contains('m4a') ||
                lower.contains('mp4') ||
                localLower.endsWith('.m4a') ||
                localLower.endsWith('.mp4') ||
                localLower.endsWith('.aac')
            ? 'AAC'
            : localLower.endsWith('.mp3')
            ? 'MP3'
            : 'OPUS');
    final defaultKhz = codec == 'OPUS' ? '48 kHz' : '44.1 kHz';
    return (
      tier: codec,
      spec: kbps > 0
          ? '$kbps kbps · ${khzText ?? defaultKhz}'
          : (khzText ?? defaultKhz),
      color: const Color(0xFF7FB2FF),
    );
  }

  @override
  Widget build(BuildContext context) {
    GhostAudioRouteMonitor.instance.ensureStarted();
    return ListenableBuilder(
      listenable: Listenable.merge([
        GhostSoundSettings.instance,
        GhostFlacResolver.instance,
        GhostAudioRouteMonitor.instance,
      ]),
      builder: (context, _) {
        final info = _resolve();
        final route = GhostAudioRouteMonitor.instance.current;
        if (tagOnly) {
          final t = info.tier.toUpperCase();
          final short = t.contains('HI-RES')
              ? 'HI-RES'
              : t.contains('ALAC')
              ? 'ALAC'
              : t.contains('FLAC')
              ? 'FLAC'
              : t.contains('HIFI')
              ? 'HIFI'
              : t.contains('AAC')
              ? 'AAC'
              : t.contains('MP3')
              ? 'MP3'
              : t.contains('VORBIS')
              ? 'VORBIS'
              : 'OPUS';
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => showGhostQualityInfo(
              context,
              tier: const {'OPUS', 'AAC', 'MP3', 'VORBIS'}.contains(short)
                  ? short
                  : info.tier.replaceAll('YOUTUBE', 'OPUS'),
              spec: info.spec,
              color: info.color,
              rawLabel: label,
              routeText: route.isExternal ? route.displayText : null,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: info.color.withValues(alpha: 0.9), width: 1),
                ),
                child: Text(
                  short,
                  style: TextStyle(
                    color: info.color,
                    fontSize: 10.5,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Al tocar la etiqueta se abre la información de la calidad.
          onTap: () => showGhostQualityInfo(
            context,
            tier: info.tier,
            spec: info.spec,
            color: info.color,
            rawLabel: label,
            routeText: route.isExternal ? route.displayText : null,
          ),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xCC000000),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: info.color.withValues(alpha: 0.65)),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(5, 4, 12, 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: info.color,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        child: Text(
                          info.tier,
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.7,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        info.spec,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (route.isExternal) ...[
              const SizedBox(height: 5),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xCC071014),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: route.accent.withValues(alpha: 0.55),
                    width: 0.9,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(route.icon, size: 12, color: route.accent),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Salida: ${ghostRouteTextForTier(route.displayText, info.tier)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.94),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        );
      },
    );
  }
}

/// Barra con los 2 botones directos: [ HIFI / FLAC ] y [ YOUTUBE ].
/// Cuando [HIFI / FLAC] está activo, las búsquedas y listas muestran
/// exclusivamente música del catálogo HiFi / FLAC / Lossless (sin YouTube).
class GhostAudioSourceModeBar extends StatelessWidget {
  const GhostAudioSourceModeBar({
    this.onModeChanged,
    this.compact = false,
    super.key,
  });

  final ValueChanged<bool>? onModeChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final settings = GhostSoundSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final hifiActive = settings.hifiMultiSource;
        final scheme = Theme.of(context).colorScheme;

        Widget modeButton({
          required bool selected,
          required String title,
          required String subtitle,
          required IconData icon,
          required Color accent,
          required VoidCallback onTap,
        }) {
          return Expanded(
            child: Material(
              color: selected
                  ? accent.withValues(alpha: 0.18)
                  : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 10 : 12,
                    vertical: compact ? 8 : 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected
                          ? accent
                          : scheme.outlineVariant.withValues(alpha: 0.45),
                      width: selected ? 1.6 : 1.0,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: compact ? 18 : 20,
                        color: selected
                            ? accent
                            : scheme.onSurface.withValues(alpha: 0.7),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: selected
                                          ? accent
                                          : scheme.onSurface,
                                      fontSize: compact ? 12.5 : 13.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                                if (selected) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (!compact) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: scheme.onSurface.withValues(
                                    alpha: selected ? 0.85 : 0.58,
                                  ),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              modeButton(
                selected: hifiActive,
                title: 'HIFI / FLAC',
                subtitle: 'Solo catálogo HiFi · FLAC · 24/16-bit',
                icon: Icons.high_quality_rounded,
                accent: const Color(0xFFFFC94D),
                onTap: () {
                  settings.setHifiMultiSource(true);
                  settings.setQuality(GhostAudioQuality.hifi);
                  onModeChanged?.call(true);
                },
              ),
              const SizedBox(width: 8),
              modeButton(
                selected: !hifiActive,
                title: 'OPUS',
                subtitle: 'Streaming normal · Opus 48 kHz',
                icon: Icons.play_circle_fill_rounded,
                accent: const Color(0xFF7FB2FF),
                onTap: () {
                  settings.setHifiMultiSource(false);
                  settings.setQuality(GhostAudioQuality.high);
                  onModeChanged?.call(false);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Etiqueta compacta para cada canción en listas (Búsqueda, Biblioteca,
/// Playlists y Música del dispositivo): muestra si la canción es HI-RES FLAC,
/// FLAC LOSSLESS, ALAC LOSSLESS, HIFI o YOUTUBE junto con sus bits y kHz.
class GhostTrackQualityBadge extends StatefulWidget {
  const GhostTrackQualityBadge({
    this.remoteTrack,
    this.track,
    this.filePath,
    this.trackId,
    this.title,
    this.artist,
    this.compact = false,
    super.key,
  });

  const GhostTrackQualityBadge.fromTitleArtist({
    this.trackId,
    this.title,
    this.artist,
    this.filePath,
    this.compact = false,
    super.key,
  }) : remoteTrack = null,
       track = null;

  final TrackInfo? remoteTrack;
  final TrackInfo? track;
  final String? filePath;
  final String? trackId;
  final String? title;
  final String? artist;
  final bool compact;

  @override
  State<GhostTrackQualityBadge> createState() => _GhostTrackQualityBadgeState();
}

class _GhostTrackQualityBadgeState extends State<GhostTrackQualityBadge> {
  TrackInfo? _effectiveTrack() {
    final remote = widget.remoteTrack ?? widget.track;
    if (remote != null) return remote;
    final t = widget.title?.trim() ?? '';
    final a = widget.artist?.trim() ?? '';
    if (t.isEmpty) return null;
    return TrackInfo(
      id: widget.trackId?.trim() ?? '',
      title: t,
      artist: a,
      url: '',
    );
  }

  @override
  void initState() {
    super.initState();
    _triggerProbeIfNeeded();
  }

  @override
  void didUpdateWidget(covariant GhostTrackQualityBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.remoteTrack?.id != widget.remoteTrack?.id ||
        oldWidget.filePath != widget.filePath ||
        oldWidget.title != widget.title ||
        oldWidget.artist != widget.artist) {
      _triggerProbeIfNeeded();
    }
  }

  void _triggerProbeIfNeeded() {
    final path = (widget.filePath ?? '').trim().toLowerCase();
    if (path.endsWith('.flac') ||
        path.endsWith('.wav') ||
        path.endsWith('.alac')) {
      return;
    }
    final remote = _effectiveTrack();
    if (remote == null) return;
    final settings = GhostSoundSettings.instance;
    if (settings.hifiMultiSource &&
        GhostFlacResolver.instance.qualityForTrack(remote) == null) {
      GhostFlacResolver.instance.probeTrackQuality(remote);
    }
  }

  ({String tier, String spec, Color color}) _resolveBadge() {
    final path = (widget.filePath ?? '').trim().toLowerCase();
    if (path.endsWith('.flac')) {
      final header = GhostFlacResolver.inspectLocalFlacHeaderSync(
        widget.filePath!,
      );
      if (header != null) {
        final isHiRes = header.tier.contains('HI-RES');
        return (
          tier: header.tier,
          spec: header.specLabel,
          color: isHiRes ? const Color(0xFFFFC94D) : const Color(0xFF00E5A3),
        );
      }
      return (
        tier: 'FLAC LOSSLESS',
        spec: '16-bit · 44.1 kHz',
        color: const Color(0xFF00E5A3),
      );
    }
    if (path.endsWith('.wav') || path.endsWith('.alac')) {
      return (
        tier: path.endsWith('.alac') ? 'ALAC LOSSLESS' : 'HI-RES FLAC',
        spec: '24-bit · 48 kHz',
        color: const Color(0xFFFFC94D),
      );
    }

    final settings = GhostSoundSettings.instance;
    final hifiMode = settings.hifiMultiSource;
    if (!hifiMode) {
      return (
        tier: 'OPUS',
        spec: '48 kHz',
        color: const Color(0xFF7FB2FF),
      );
    }

    final remote = _effectiveTrack();
    if (remote != null) {
      final probed = GhostFlacResolver.instance.qualityForTrack(remote);
      if (probed != null) {
        final color = switch (probed.tier) {
          'HI-RES FLAC' || 'HI-RES' => const Color(0xFFFFC94D),
          'FLAC LOSSLESS' ||
          'ALAC LOSSLESS' ||
          'FLAC' ||
          'HIFI' => const Color(0xFF00E5A3),
          _ => const Color(0xFF7FB2FF),
        };
        return (tier: probed.tier, spec: probed.specLabel, color: color);
      }
      // Si la pista viene del catálogo HiFi directo y aún se está leyendo su
      // cabecera binaria (16-bit vs 24-bit):
      if (GhostFlacResolver.extractMonochromeTrackId(remote) != null) {
        return (
          tier: 'FLAC LOSSLESS',
          spec: 'Verificando bits/kHz…',
          color: const Color(0xFF00E5A3),
        );
      }
      return (
        tier: 'HIFI / FLAC',
        spec: 'Verificando…',
        color: const Color(0xFFFFC94D),
      );
    }

    if (path.isNotEmpty) {
      if (path.endsWith('.m4a') || path.endsWith('.mp4')) {
        return (
          tier: 'AAC',
          spec: '44.1 kHz',
          color: const Color(0xFF7FB2FF),
        );
      }
      return (
        tier: 'OPUS',
        spec: '48 kHz',
        color: const Color(0xFF7FB2FF),
      );
    }

    return (
      tier: 'FLAC LOSSLESS',
      spec: '16-bit · 44.1 kHz',
      color: const Color(0xFF00E5A3),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        GhostSoundSettings.instance,
        GhostFlacResolver.instance,
      ]),
      builder: (context, _) {
        final badge = _resolveBadge();
        final tier = badge.tier.toUpperCase();
        // En las listas (Inicio, Búsqueda, Biblioteca) solo va un ícono
        // pequeño y el nombre corto: Hi-Res, FLAC, ALAC, HiFi u Opus.
        final (String short, IconData icon) = tier.contains('HI-RES')
            ? ('Hi-Res', Icons.high_quality_rounded)
            : tier.contains('ALAC')
            ? ('ALAC', Icons.graphic_eq_rounded)
            : tier.contains('HIFI')
            ? ('HiFi', Icons.graphic_eq_rounded)
            : tier.contains('FLAC')
            ? ('FLAC', Icons.graphic_eq_rounded)
            : tier.contains('AAC')
            ? ('AAC', Icons.music_note_rounded)
            : ('Opus', Icons.music_note_rounded);
        final verifying = badge.spec.startsWith('Verificando');
        return Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Tooltip(
            message: '${badge.tier} · ${badge.spec}',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: widget.compact ? 11 : 12.5, color: badge.color),
                const SizedBox(width: 3),
                Text(
                  verifying ? '$short…' : short,
                  style: TextStyle(
                    color: badge.color,
                    fontSize: widget.compact ? 9.5 : 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Botón "Música | Video" sobre la portada.
class GhostWatchModeToggle extends StatelessWidget {
  const GhostWatchModeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = GhostSoundSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final video = settings.watchMode == GhostWatchMode.video;
        Widget chip(String text, IconData icon, bool selected, VoidCallback onTap) {
          return GestureDetector(
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: selected ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 14,
                    color: selected ? Colors.black : Colors.white,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.black : Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return Tooltip(
          message: 'Escuchar solo la música o ver el video musical',
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0x99000000),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  chip('Música', Icons.music_note_rounded, !video,
                      () => settings.setWatchMode(GhostWatchMode.music)),
                  chip('Video', Icons.smart_display_rounded, video,
                      () => settings.setWatchMode(GhostWatchMode.video)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Sección "Sonido" para Ajustes: calidad, ecualizador, karaoke, salida.
class GhostSoundSettingsSection extends StatelessWidget {
  const GhostSoundSettingsSection({this.extra = const [], super.key});

  /// Filas extra (Spotify, Discord) que agrega la pantalla de Ajustes.
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    final settings = GhostSoundSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Tile(
              icon: Icons.music_video_rounded,
              color: const Color(0xFF00E5A3),
              title: 'Modo de audio: HiFi o YouTube',
              subtitle: settings.hifiMultiSource &&
                      settings.quality == GhostAudioQuality.hifi
                  ? 'HiFi / FLAC activo (24-bit · 44.1/96 kHz). Si la canción no está en HiFi, sale la de YouTube'
                  : 'Calidad YouTube activa (16-bit · 48 kHz directo de YouTube)',
              bottom: Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<bool>(
                        value: true,
                        label: Text('HiFi / FLAC'),
                      ),
                      ButtonSegment<bool>(
                        value: false,
                        label: Text('YouTube'),
                      ),
                    ],
                    selected: {
                      settings.hifiMultiSource &&
                          settings.quality == GhostAudioQuality.hifi,
                    },
                    onSelectionChanged: (value) {
                      final useHifi = value.first;
                      if (useHifi) {
                        settings.setQuality(GhostAudioQuality.hifi);
                        settings.setHifiMultiSource(true);
                      } else {
                        settings.setHifiMultiSource(false);
                        settings.setQuality(GhostAudioQuality.high);
                      }
                    },
                  ),
                ),
              ),
            ),
            // En Android la calidad se elige en el Audio Lab.
            if (!GhostAudioLab.available)
            _Tile(
              icon: Icons.high_quality_rounded,
              color: const Color(0xFFFFD166),
              title: 'Calidad de audio',
              subtitle:
                  '${settings.quality.label} · ${settings.quality.description}',
              bottom: Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<GhostAudioQuality>(
                    showSelectedIcon: false,
                    segments: [
                      for (final q in GhostAudioQuality.values)
                        ButtonSegment(value: q, label: Text(q.label)),
                    ],
                    selected: {settings.quality},
                    onSelectionChanged: (value) =>
                        settings.setQuality(value.first),
                  ),
                ),
              ),
            ),
            _Tile(
              icon: Icons.auto_awesome_rounded,
              color: const Color(0xFFFFD166),
              title: 'Realce HiFi Studio',
              subtitle:
                  'Claridad acústica, bajos profundos y brillo en agudos con protección anti-distorsión',
              trailing: Switch(
                value: settings.hifiEnhance,
                onChanged: settings.setHifiEnhance,
              ),
            ),
            _Tile(
              icon: Icons.album_rounded,
              color: const Color(0xFF00E5A3),
              title: 'Servidor FLAC (opcional)',
              subtitle: settings.flacEndpoint.isNotEmpty
                  ? settings.flacEndpoint
                  : 'Usá tu propio servidor Tidal/Qobuz para FLAC 24-bit',
              onTap: () => _configureFlacEndpoint(context),
            ),
              _Tile(
              icon: Icons.mic_off_rounded,
              color: const Color(0xFFFFB347),
              title: 'Modo karaoke (quitar voz)',
              subtitle:
                  'Quita la voz principal para cantar encima. Funciona mejor en canciones de estudio',
              trailing: Switch(
                value: settings.karaoke,
                onChanged: settings.setKaraoke,
              ),
            ),
            _Tile(
              icon: Icons.usb_rounded,
              color: const Color(0xFF4DB6FF),
              title: 'Salida de audio (DAC USB)',
              subtitle: !_desktop
                  ? 'DAC USB y Bluetooth (LDAC): toca para ver cómo usarlos'
                  : settings.outputDevice == 'auto'
                  ? 'Automático (el de Windows)'
                  : settings.outputDevice,
              onTap: () => _desktop ? _pickDevice(context) : _mobileOutputInfo(context),
            ),
            if (_desktop)
              _Tile(
              icon: Icons.graphic_eq_rounded,
              color: const Color(0xFF66E0E0),
              title: 'Modo exclusivo (bit-perfect)',
              subtitle:
                  'La app usa el DAC sola, sin mezclar con Windows (apaga el crossfade). Otros sonidos se silencian',
              trailing: Consumer(
                builder: (context, ref, _) => Switch(
                  value: settings.exclusive,
                  onChanged: (on) {
                    settings.setExclusive(on);
                    if (on) {
                      // En modo exclusivo solo un reproductor puede usar el
                      // DAC: el crossfade (dos a la vez) lo hace distorsionar.
                      ref
                          .read(settingsControllerProvider.notifier)
                          .setCrossfadeEnabled(false);
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Modo exclusivo activado: se apagó el crossfade para que el DAC no distorsione.',
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
            ),
            ...extra,
          ],
        );
      },
    );
  }

  Future<void> _configureFlacEndpoint(BuildContext context) async {
    final settings = GhostSoundSettings.instance;
    final controller = TextEditingController(text: settings.flacEndpoint);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Motor HiFi Mornye (FLAC / 320 kbps)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'El motor HiFi busca automáticamente la canción en catálogo '
              'Qobuz/JioSaavn (320 kbps Master con desencriptación DES-ECB). '
              'Si tienes un servidor compatible con hifi-api (Tidal FLAC) o '
              'qobuz-rest-api (Qobuz 24-bit FLAC), escríbelo abajo:',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'URL Servidor FLAC (opcional)',
                hintText: 'https://tu-servidor-hifi.ejemplo.com',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              settings.setFlacEndpoint('');
              Navigator.pop(dialogContext);
            },
            child: const Text('Limpiar'),
          ),
          FilledButton(
            onPressed: () {
              settings.setFlacEndpoint(controller.text);
              Navigator.pop(dialogContext);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  Future<void> _mobileOutputInfo(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Salida de audio en el celular'),
        content: const Text(
          'DAC USB: conectalo con un adaptador OTG y Android manda el audio '
          'ahí solo, en la mejor calidad que soporte.\n\n'
          'LDAC (audífonos Sony y otros): se activa en Ajustes del teléfono > '
          'Bluetooth > tus audífonos > Códec / Calidad de audio (o en Opciones '
          'de desarrollador > Códec de audio Bluetooth). GhostMusic usa lo que '
          'elijas ahí.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDevice(BuildContext context) async {
    final devices = await GhostAudioFx.instance.devices();
    if (!context.mounted) return;
    final settings = GhostSoundSettings.instance;
    await showDialog<void>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Salida de audio'),
        children: [
          for (final device in devices)
            RadioListTile<String>(
              value: device.name,
              groupValue: settings.outputDevice,
              title: Text(device.description),
              subtitle: device.name == 'auto'
                  ? null
                  : Text(device.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              onChanged: (value) {
                if (value != null) {
                  settings.setOutputDevice(value, name: device.description);
                }
                Navigator.of(context).pop();
              },
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 0),
            child: Text(
              'Conectá tu DAC USB y elegilo aquí. LDAC es un códec Bluetooth que Windows no tiene, así que no se puede activar desde la app.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

String _presetName(String id) {
  for (final preset in ghostEqPresets) {
    if (preset.id == id) return preset.label;
  }
  return 'Personalizado';
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Row(
        children: [
          Container(width: 3, height: 18, color: color),
          const SizedBox(width: 8),
          Text(
            text,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.bottom,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final Widget? bottom;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    // Burbuja estilo Mochy con el ícono en un círculo de color.
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: dark ? const Color(0xFF1C1C1E) : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            color,
                            Color.lerp(color, Colors.black, 0.4)!,
                          ],
                        ),
                      ),
                      child: Icon(icon, color: Colors.white, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurface.withValues(alpha: 0.55),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 10),
                      trailing!,
                    ],
                  ],
                ),
                if (bottom != null) ...[
                  const SizedBox(height: 10),
                  bottom!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fila reutilizable para otras opciones (Spotify, Discord).
class GhostSettingsTile extends StatelessWidget {
  const GhostSettingsTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
    super.key,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Tile(
    icon: icon,
    color: color,
    title: title,
    subtitle: subtitle,
    trailing: trailing,
    onTap: onTap,
  );
}

/// Ecualizador de 10 bandas con presets.
Future<void> showGhostEqualizer(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => const Dialog(
      insetPadding: EdgeInsets.all(24),
      child: SizedBox(width: 640, child: _GhostEqualizerPanel()),
    ),
  );
}

class _GhostEqualizerPanel extends StatelessWidget {
  const _GhostEqualizerPanel();

  String _band(int hz) => hz >= 1000 ? '${hz ~/ 1000}k' : '$hz';

  @override
  Widget build(BuildContext context) {
    final settings = GhostSoundSettings.instance;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.equalizer_rounded),
                  const SizedBox(width: 8),
                  Text(
                    'Ecualizador',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  Switch(
                    value: settings.eqEnabled,
                    onChanged: settings.setEqEnabled,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in ghostEqPresets)
                    ChoiceChip(
                      label: Text(preset.label),
                      selected: settings.eqPreset == preset.id,
                      onSelected: (_) => settings.applyPreset(preset),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 230,
                child: Row(
                  children: [
                    for (var i = 0; i < ghostEqBands.length; i++)
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              '${settings.eqGains[i] > 0 ? '+' : ''}${settings.eqGains[i].toStringAsFixed(0)}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            Expanded(
                              child: RotatedBox(
                                quarterTurns: 3,
                                child: Slider(
                                  min: -12,
                                  max: 12,
                                  divisions: 24,
                                  value: settings.eqGains[i],
                                  onChanged: settings.eqEnabled
                                      ? (value) => settings.setBand(i, value)
                                      : null,
                                ),
                              ),
                            ),
                            Text(
                              _band(ghostEqBands[i]),
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurface.withValues(alpha: 0.7),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Listo'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Información de la calidad que está sonando. Se abre al tocar la etiqueta
/// Hi-Res / FLAC / Opus del reproductor, con una animación que nace desde la
/// etiqueta.
Future<void> showGhostQualityInfo(
  BuildContext context, {
  required String tier,
  required String spec,
  required Color color,
  required String rawLabel,
  String? routeText,
}) {
  final box = context.findRenderObject() as RenderBox?;
  final size = MediaQuery.sizeOf(context);
  var origin = const Alignment(0, 0.2);
  if (box != null && box.hasSize) {
    final c = box.localToGlobal(box.size.center(Offset.zero));
    origin = Alignment(
      (c.dx / size.width) * 2 - 1,
      (c.dy / size.height) * 2 - 1,
    );
  }
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Calidad de audio',
    barrierColor: Colors.black.withValues(alpha: 0.55),
    transitionDuration: const Duration(milliseconds: 460),
    pageBuilder: (context, _, _) => _QualityInfoCard(
      tier: tier,
      spec: spec,
      color: color,
      rawLabel: rawLabel,
      routeText: routeText,
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: ScaleTransition(
          alignment: origin,
          scale: Tween<double>(begin: 0.2, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _QualityInfoCard extends StatelessWidget {
  const _QualityInfoCard({
    required this.tier,
    required this.spec,
    required this.color,
    required this.rawLabel,
    this.routeText,
  });

  final String tier;
  final String spec;
  final Color color;
  final String rawLabel;
  final String? routeText;

  ({String title, String body}) _explain() {
    final t = tier.toUpperCase();
    if (t.contains('HI-RES')) {
      final lower = '$rawLabel $spec'.toLowerCase();
      final bits =
          int.tryParse(RegExp(r'(\d+)\s*-?\s*bit').firstMatch(lower)?.group(1) ?? '');
      final khz = double.tryParse(
        RegExp(r'(\d+(?:\.\d+)?)\s*khz').firstMatch(lower)?.group(1) ?? '',
      );
      final moreBits = bits != null && bits > 16;
      final moreKhz = khz != null && khz > 44.1;
      final khzText = khz == null
          ? ''
          : (khz == khz.roundToDouble() ? khz.toStringAsFixed(0) : '$khz');
      final String detail;
      if (moreBits && moreKhz) {
        detail = 'Más que un CD: $bits bits a $khzText kHz (un CD es 16 bits a 44.1 kHz).';
      } else if (moreBits) {
        detail = 'Más detalle que un CD: $bits bits a ${khzText.isEmpty ? '44.1' : khzText} kHz '
            '(un CD es 16 bits a 44.1 kHz).';
      } else if (moreKhz) {
        detail = 'Más que un CD: $khzText kHz (un CD es 16 bits a 44.1 kHz).';
      } else {
        detail = 'Más datos que un CD (16 bits a 44.1 kHz).';
      }
      return (
        title: 'Alta resolución',
        body:
            '$detail Se nota en los detalles, el aire de los instrumentos y la '
            'separación con buenos audífonos o un DAC.',
      );
    }
    if (t.contains('FLAC') || t.contains('ALAC') || t.contains('HIFI')) {
      return (
        title: 'Sin pérdida (lossless)',
        body:
            'Calidad de CD exacta: no se quita nada del audio original. '
            'Ideal para audífonos con cable o Bluetooth LDAC / aptX HD.',
      );
    }
    if (t.contains('MP3')) {
      return (
        title: 'MP3',
        body:
            'Audio comprimido clásico. A 256–320 kbps suena muy bien, pero no '
            'es sin pérdida.',
      );
    }
    if (t.contains('VORBIS')) {
      return (
        title: 'Vorbis',
        body:
            'Códec comprimido libre, parecido a Opus. Suena bien y ahorra datos.',
      );
    }
    if (t.contains('AAC')) {
      return (
        title: 'AAC',
        body:
            'Audio comprimido eficiente. Suena muy bien y gasta pocos datos; '
            'perfecto para datos móviles.',
      );
    }
    return (
      title: 'Opus',
      body:
          'Códec moderno y muy eficiente: a 128–160 kbps suena casi como un CD y '
          'ahorra datos y batería.',
    );
  }

  List<(String, String)> _details() {
    final lower = rawLabel.toLowerCase();
    final out = <(String, String)>[];
    final codec = RegExp(r'(flac|alac|opus|aac|mp4a|vorbis|mp3|pcm|wav)')
        .firstMatch(lower)
        ?.group(1);
    final khz = RegExp(r'(\d+(?:\.\d+)?)\s*khz')
        .firstMatch('$lower ${spec.toLowerCase()}')
        ?.group(1);
    final kbps = RegExp(r'(\d+)\s*kbps').firstMatch(lower)?.group(1);
    final bits = RegExp(r'(\d+)\s*-?\s*bit').firstMatch('$lower $spec'.toLowerCase())?.group(1);
    out.add(('Formato', (codec ?? tier).toUpperCase().replaceAll('MP4A', 'AAC')));
    if (bits != null) out.add(('Profundidad', '$bits bits'));
    if (khz != null) out.add(('Frecuencia', '$khz kHz'));
    if (kbps != null) out.add(('Tasa de bits', '$kbps kbps'));
    if (lower.contains('stereo') || lower.contains('estéreo')) {
      out.add(('Canales', 'Estéreo'));
    } else if (lower.contains('mono')) {
      out.add(('Canales', 'Mono'));
    }
    if (routeText != null) {
      out.add(('Salida', ghostRouteTextForTier(routeText!, tier)));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final explain = _explain();
    final details = _details();
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: math.min(MediaQuery.sizeOf(context).width - 40, 380),
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(const Color(0xFF15151C), color, 0.22)!,
                const Color(0xFF0E0E13),
              ],
            ),
            border: Border.all(color: color.withValues(alpha: 0.45)),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.25),
                blurRadius: 40,
                spreadRadius: -6,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      tier,
                      style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                spec,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                explain.title,
                style: TextStyle(color: color, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                explain.body,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              // Las filas entran una por una.
              for (var i = 0; i < details.length; i += 1)
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: Duration(milliseconds: 320 + i * 70),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, child) => Opacity(
                    opacity: v,
                    child: Transform.translate(
                      offset: Offset(0, (1 - v) * 14),
                      child: child,
                    ),
                  ),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Text(
                          details[i].$1,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            details[i].$2,
                            textAlign: TextAlign.right,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Texto de la salida según el archivo: "Lossless real" solo si el archivo
/// también es sin pérdida. Con AAC u Opus el cable no le devuelve calidad,
/// solo no la comprime de nuevo.
String ghostRouteTextForTier(String routeText, String tier) {
  final t = tier.toUpperCase();
  final lossless = t.contains('FLAC') ||
      t.contains('ALAC') ||
      t.contains('HIFI') ||
      t.contains('HI-RES') ||
      t.contains('LOSSLESS') ||
      t.contains('WAV') ||
      t.contains('PCM');
  if (lossless) return routeText;
  return routeText.replaceAll('Lossless real', 'sin compresión extra');
}

/// Códec con pérdida nombrado en la etiqueta del reproductor, o null.
String? _ghostLossyCodecIn(String lowerLabel) {
  if (lowerLabel.contains('aac') || lowerLabel.contains('mp4a')) return 'AAC';
  if (lowerLabel.contains('opus')) return 'OPUS';
  if (lowerLabel.contains('mp3') || lowerLabel.contains('mpga')) return 'MP3';
  if (lowerLabel.contains('vorbis')) return 'VORBIS';
  return null;
}
