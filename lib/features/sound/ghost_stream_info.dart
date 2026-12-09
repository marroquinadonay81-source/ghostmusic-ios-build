// "Info del audio" de la canción que suena:
//   - Camino de la señal: fuente → decodificador → procesamiento → salida.
//   - Por qué suena así (FLAC u Opus) y cómo le fue a cada fuente.
//   - Buscar en otra fuente a mano y cambiar sin perder el punto.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_audio_route.dart';
import 'ghost_audio_sources.dart';
import 'ghost_flac_resolver.dart';
import 'ghost_sound.dart';

TrackInfo? _currentTrack(WidgetRef ref) {
  final p = ref.read(playerControllerProvider).value;
  final title = p?.title?.trim() ?? '';
  if (p == null || title.isEmpty || !p.isRemote) return null;
  return TrackInfo(
    id: p.trackId ?? '',
    title: title,
    artist: p.artist?.trim() ?? '',
    url: p.sourceUrl ?? '',
    duration: p.duration,
  );
}

/// Se pone debajo de los datos de calidad (al tocar la etiqueta HI-RES /
/// FLAC / OPUS del reproductor).
class GhostStreamInfoPanel extends ConsumerWidget {
  const GhostStreamInfoPanel({required this.tier, super.key});

  final String tier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = _currentTrack(ref);
    final local = ref.read(playerControllerProvider).value?.isRemote == false;
    return ListenableBuilder(
      listenable: Listenable.merge([
        GhostFlacResolver.instance,
        GhostSoundSettings.instance,
      ]),
      builder: (context, _) {
        final settings = GhostSoundSettings.instance;
        final report = track == null
            ? null
            : GhostFlacResolver.instance.reportFor(track);
        final t = tier.toUpperCase();
        final lossless =
            t.contains('FLAC') || t.contains('ALAC') || t.contains('HI-RES');
        final aac = t.contains('AAC') || t.contains('HIFI');
        final okSource = report?.attempts
            .where((a) => a.ok)
            .firstOrNull
            ?.sourceName;
        final source = local
            ? 'Archivo en tu equipo'
            : okSource ??
            (lossless || aac
                ? 'Fuente HiFi'
                : (settings.hifiMultiSource
                      ? 'Respaldo Opus'
                      : 'Opus (modo elegido)'));
        final mobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
        final decoder = lossless
            ? 'FLAC por software · sin pérdida'
            : aac
            ? 'AAC · chip del equipo'
            : (!kIsWeb && Platform.isIOS
                  ? 'Opus por software'
                  : 'Opus · decodificador del sistema');
        final processing = <String>[
          if (settings.eqEnabled) 'Ecualizador',
          if (settings.hifiEnhance) 'Realce HiFi',
          if (settings.playbackRate != 1.0)
            'Velocidad ${settings.playbackRate.toStringAsFixed(2)}x',
        ];
        final bitPerfect =
            !mobile && settings.bitPerfect && processing.isEmpty;
        final route = GhostAudioRouteMonitor.instance.current;
        final steps = <(IconData, String, String)>[
          (Icons.cloud_rounded, 'Fuente', source),
          (Icons.memory_rounded, 'Decodificador', decoder),
          (
            Icons.tune_rounded,
            'Procesamiento',
            processing.isEmpty ? 'Ninguno (audio intacto)' : processing.join(' · '),
          ),
          (
            route.icon,
            'Salida',
            bitPerfect
                ? '${route.displayText} · bit-perfect'
                : route.displayText,
          ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Text(
              'Camino de la señal',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < steps.length; i += 1)
              _PathStep(
                icon: steps[i].$1,
                label: steps[i].$2,
                value: steps[i].$3,
                last: i == steps.length - 1,
              ),
            if (report != null) ...[
              const SizedBox(height: 8),
              Text(
                report.summary,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ],
            if (track != null && settings.hifiMultiSource) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
                  ),
                  onPressed: () =>
                      unawaited(showGhostSourcePicker(context, ref, track)),
                  icon: const Icon(Icons.manage_search_rounded),
                  label: const Text('Buscar en otra fuente'),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _PathStep extends StatelessWidget {
  const _PathStep({
    required this.icon,
    required this.label,
    required this.value,
    required this.last,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 26,
            child: Column(
              children: [
                Icon(icon, size: 18, color: Colors.white70),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      color: Colors.white24,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 11.5,
                    ),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lista de fuentes para buscar la canción a mano y cambiar a esa.
Future<void> showGhostSourcePicker(
  BuildContext context,
  WidgetRef ref,
  TrackInfo track,
) async {
  final store = GhostAudioSources.instance;
  await store.ensureLoaded();
  if (!context.mounted) return;
  final player = ref.read(playerControllerProvider.notifier);
  final messenger = ScaffoldMessenger.maybeOf(context);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF14141B),
    showDragHandle: true,
    builder: (sheetContext) => _SourcePickerSheet(
      track: track,
      sources: store.sources.toList(),
      onPicked: (report, ok) {
        messenger?.showSnackBar(SnackBar(content: Text(report.summary)));
        if (ok) unawaited(player.ghostReloadCurrentStream());
      },
    ),
  );
}

class _SourcePickerSheet extends StatefulWidget {
  const _SourcePickerSheet({
    required this.track,
    required this.sources,
    required this.onPicked,
  });

  final TrackInfo track;
  final List<GhostAudioSource> sources;
  final void Function(GhostResolveReport report, bool ok) onPicked;

  @override
  State<_SourcePickerSheet> createState() => _SourcePickerSheetState();
}

class _SourcePickerSheetState extends State<_SourcePickerSheet> {
  String? _busyId;
  final Map<String, String> _results = {};

  Future<void> _try(GhostAudioSource source) async {
    if (_busyId != null) return;
    HapticFeedback.selectionClick();
    setState(() => _busyId = source.id);
    final report = await GhostFlacResolver.instance.forceSource(
      widget.track,
      source,
    );
    if (!mounted) return;
    final ok = report.providerKey != null;
    setState(() {
      _busyId = null;
      _results[source.id] = report.attempts.firstOrNull?.note ?? '';
    });
    if (ok) {
      Navigator.of(context).pop();
      widget.onPicked(report, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Buscar en otra fuente',
            style: TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '"${widget.track.title}" · tocá una fuente y, si la tiene, '
            'cambia sin perder el punto donde ibas.',
            style: const TextStyle(color: Colors.white70, height: 1.35),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final s in widget.sources)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: _busyId == s.id
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            s.kind == GhostSourceKind.jiosaavn
                                ? Icons.music_note_rounded
                                : Icons.graphic_eq_rounded,
                            color: s.enabled ? Colors.white : Colors.white38,
                          ),
                    title: Text(
                      s.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      _results[s.id] ??
                          '${s.kind.label}${s.enabled ? '' : ' · apagada'}',
                      style: const TextStyle(color: Colors.white60),
                    ),
                    onTap: _busyId == null ? () => unawaited(_try(s)) : null,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
