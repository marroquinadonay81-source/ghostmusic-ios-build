// Indicador de descargas de GhostMusic: un circulito flotante con una
// flechita animada y el avance de todas las descargas juntas. Al tocarlo se
// abre la lista con cada canción (y se pueden cancelar). En Windows, además,
// el botón de GhostMusic en la barra de tareas se va llenando en verde.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../domain/entities/download_result.dart';
import '../providers/music_providers.dart';

class GhostDownloadsIndicator extends ConsumerStatefulWidget {
  const GhostDownloadsIndicator({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<GhostDownloadsIndicator> createState() =>
      _GhostDownloadsIndicatorState();
}

class _GhostDownloadsIndicatorState
    extends ConsumerState<GhostDownloadsIndicator>
    with SingleTickerProviderStateMixin {
  static const _window = MethodChannel('ghost/desktop_window');
  // Notificación de descargas del celular (Android: servicio con barra de
  // progreso; iPhone: aviso y tiempo extra en segundo plano).
  static const _androidDownloads = MethodChannel('ghost_music/downloads');
  static const _iosBridge = MethodChannel('ghost_music/lock_artwork');
  bool _systemActive = false;
  DateTime _lastSystemUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastSystemText = '';

  late final AnimationController _arrow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// Canciones terminadas en esta tanda (se reinicia cuando no queda nada).
  final Set<String> _done = <String>{};
  final Set<String> _failed = <String>{};
  bool _expanded = false;
  String _lastTaskbar = '';
  Timer? _hideTimer;
  bool _showFinished = false;

  Future<void> _systemUpdate(
    Map<String, DownloadTaskState> tasks, {
    required bool busy,
  }) async {
    if (!AppPlatform.isAndroid && !AppPlatform.isIOS) return;
    final summary = _summary(tasks);
    try {
      if (busy) {
        String? current;
        for (final task in tasks.values) {
          if (task.status == DownloadProgressStatus.running) {
            current = task.title;
            break;
          }
        }
        final percent = (summary.progress * 100).round();
        final text = current == null || current.isEmpty
            ? '${summary.finished} de ${summary.total} · $percent%'
            : '${summary.finished} de ${summary.total} · $current';
        final now = DateTime.now();
        // No más de una vez por segundo (salvo que cambie el conteo).
        if (_systemActive &&
            text == _lastSystemText &&
            now.difference(_lastSystemUpdate).inMilliseconds < 1000) {
          return;
        }
        if (_systemActive &&
            now.difference(_lastSystemUpdate).inMilliseconds < 1000 &&
            text.split(' · ').first == _lastSystemText.split(' · ').first) {
          return;
        }
        _systemActive = true;
        _lastSystemUpdate = now;
        _lastSystemText = text;
        final args = {
          'title': 'Descargando música · $percent%',
          'text': text,
          'percent': summary.running == 0 && summary.finished == 0 ? -1 : percent,
        };
        if (AppPlatform.isAndroid) {
          await _androidDownloads.invokeMethod<void>('update', args);
        } else {
          await _iosBridge.invokeMethod<void>('downloadsUpdate', args);
        }
      } else if (_systemActive) {
        _systemActive = false;
        _lastSystemText = '';
        final ok = _done.length;
        final failed = _failed.length;
        final title = ok == 0 && failed == 0
            ? null
            : failed == 0
            ? 'Descargas listas'
            : 'Descargas terminadas';
        final text = failed == 0
            ? '$ok ${ok == 1 ? 'canción descargada' : 'canciones descargadas'}'
            : '$ok listas · $failed no se pudieron bajar';
        final args = {'title': title, 'text': text};
        if (AppPlatform.isAndroid) {
          await _androidDownloads.invokeMethod<void>('finish', args);
        } else {
          await _iosBridge.invokeMethod<void>('downloadsFinish', args);
        }
      }
    } on Object {
      // Versión nativa sin esta función: no pasa nada.
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _arrow.dispose();
    unawaited(_setTaskbar('none', 0));
    super.dispose();
  }

  Future<void> _setTaskbar(String state, double value) async {
    if (!AppPlatform.isWindows) return;
    final key = '$state:${(value * 100).round()}';
    if (key == _lastTaskbar) return;
    _lastTaskbar = key;
    try {
      await _window.invokeMethod<void>('setTaskbarProgress', {
        'state': state,
        'value': value,
      });
    } on Object {
      // La versión de Windows sin esta función: no pasa nada.
    }
  }

  void _onTasks(
    Map<String, DownloadTaskState>? previous,
    Map<String, DownloadTaskState> next,
  ) {
    for (final entry in next.entries) {
      if (entry.value.status == DownloadProgressStatus.completed) {
        _done.add(entry.key);
        _failed.remove(entry.key);
      } else if (entry.value.status == DownloadProgressStatus.failed) {
        _failed.add(entry.key);
      } else {
        _done.remove(entry.key);
        _failed.remove(entry.key);
      }
    }
    final busy = next.values.any((task) => task.isCancellable);
    unawaited(_systemUpdate(next, busy: busy));
    if (busy) {
      _hideTimer?.cancel();
      _showFinished = false;
      if (!_arrow.isAnimating) unawaited(_arrow.repeat());
    } else {
      _arrow.stop();
      if (_done.isNotEmpty || _failed.isNotEmpty) {
        // Muestra "Listo" un ratito y después se esconde (si quedaron
        // canciones sin bajar, la lista sigue a la vista hasta que la quites).
        _showFinished = true;
        _hideTimer?.cancel();
        _hideTimer = Timer(const Duration(seconds: 4), () {
          if (!mounted) return;
          setState(() {
            _showFinished = false;
            _expanded = false;
            _done.clear();
            _failed.clear();
          });
          unawaited(_setTaskbar('none', 0));
        });
      }
    }
  }

  ({int total, int finished, double progress, int running, int queued})
  _summary(Map<String, DownloadTaskState> tasks) {
    var running = 0;
    var queued = 0;
    var partial = 0.0;
    for (final task in tasks.values) {
      if (task.status == DownloadProgressStatus.running) {
        running++;
        partial += (task.progress ?? 0).clamp(0.0, 1.0);
      } else if (task.status == DownloadProgressStatus.queued) {
        queued++;
      }
    }
    final finished = _done.length + _failed.length;
    final total = finished + running + queued;
    final progress = total == 0 ? 1.0 : (finished + partial) / total;
    return (
      total: total,
      finished: finished,
      progress: progress.clamp(0.0, 1.0),
      running: running,
      queued: queued,
    );
  }

  Future<void> _cancelAll(Map<String, DownloadTaskState> tasks) async {
    final controller = ref.read(downloadControllerProvider.notifier);
    for (final task in tasks.values.toList()) {
      if (task.isCancellable) await controller.cancelDownload(task.url);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<Map<String, DownloadTaskState>>(
      downloadControllerProvider,
      _onTasks,
    );
    final tasks = ref.watch(downloadControllerProvider);
    final failures = ref.watch(downloadFailuresProvider);
    final summary = _summary(tasks);
    final busy = summary.running + summary.queued > 0;
    final visible = busy || _showFinished || failures.isNotEmpty;
    final pendingFailures = !busy && failures.isNotEmpty;

    if (busy) {
      unawaited(
        _setTaskbar(
          summary.running == 0 && summary.finished == 0
              ? 'indeterminate'
              : 'normal',
          summary.progress,
        ),
      );
    } else if (_showFinished && _failed.isNotEmpty && _done.isEmpty) {
      unawaited(_setTaskbar('error', 1));
    } else if (_showFinished) {
      unawaited(_setTaskbar('normal', 1));
    }

    final media = MediaQuery.of(context);
    final desktop = AppPlatform.isDesktop;
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: media.padding.top + (desktop ? 14 : 6),
          right: 12,
          child: IgnorePointer(
            ignoring: !visible,
            child: AnimatedSlide(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              offset: visible ? Offset.zero : const Offset(0, -1.6),
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 220),
                opacity: visible ? 1 : 0,
                child: _expanded && visible
                    ? _DownloadsCard(
                        tasks: tasks,
                        summary: summary,
                        onClose: () => setState(() => _expanded = false),
                        onCancel: (url) => unawaited(
                          ref
                              .read(downloadControllerProvider.notifier)
                              .cancelDownload(url),
                        ),
                        onCancelAll: () => unawaited(_cancelAll(tasks)),
                        failures: failures,
                        onRetryFailed: () => unawaited(
                          ref
                              .read(downloadControllerProvider.notifier)
                              .retryFailed(),
                        ),
                        onClearFailed: () {
                          ref.read(downloadFailuresProvider.notifier).clear();
                          setState(() => _expanded = false);
                        },
                      )
                    : _DownloadsPill(
                        arrow: _arrow,
                        busy: busy,
                        failedOnly:
                            pendingFailures ||
                            (!busy && _failed.isNotEmpty && _done.isEmpty),
                        progress: summary.progress,
                        label: busy
                            ? '${summary.finished}/${summary.total}'
                            : pendingFailures
                            ? '${failures.length} no '
                                  '${failures.length == 1 ? 'bajó' : 'bajaron'}'
                            : (_failed.isNotEmpty && _done.isEmpty
                                  ? 'Error'
                                  : 'Listo'),
                        onTap: () => setState(() => _expanded = true),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DownloadsPill extends StatelessWidget {
  const _DownloadsPill({
    required this.arrow,
    required this.busy,
    required this.failedOnly,
    required this.progress,
    required this.label,
    required this.onTap,
  });

  final Animation<double> arrow;
  final bool busy;
  final bool failedOnly;
  final double progress;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = failedOnly
        ? Colors.redAccent
        : Theme.of(context).colorScheme.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(30),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(5, 5, 14, 5),
          decoration: BoxDecoration(
            color: const Color(0xE6141418),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: Colors.white.withValues(alpha: .12)),
            boxShadow: const [
              BoxShadow(color: Color(0x66000000), blurRadius: 14),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 32,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(end: progress),
                      duration: const Duration(milliseconds: 400),
                      builder: (context, value, _) => CircularProgressIndicator(
                        value: busy || progress >= 1 ? value : null,
                        strokeWidth: 3,
                        color: accent,
                        backgroundColor: Colors.white.withValues(alpha: .14),
                      ),
                    ),
                    if (busy)
                      AnimatedBuilder(
                        animation: arrow,
                        builder: (context, child) {
                          // La flechita baja y se desvanece, como cayendo.
                          final t = arrow.value;
                          return ClipRect(
                            child: SizedBox.square(
                              dimension: 20,
                              child: Transform.translate(
                                offset: Offset(0, -8 + 16 * t),
                                child: Opacity(
                                  opacity: math.sin(t * math.pi),
                                  child: child,
                                ),
                              ),
                            ),
                          );
                        },
                        child: const Icon(
                          Icons.arrow_downward_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      )
                    else
                      Icon(
                        failedOnly ? Icons.close_rounded : Icons.check_rounded,
                        size: 18,
                        color: accent,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                label,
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
    );
  }
}

class _DownloadsCard extends StatelessWidget {
  const _DownloadsCard({
    required this.tasks,
    required this.summary,
    required this.onClose,
    required this.onCancel,
    required this.onCancelAll,
    required this.failures,
    required this.onRetryFailed,
    required this.onClearFailed,
  });

  final List<DownloadFailure> failures;
  final VoidCallback onRetryFailed;
  final VoidCallback onClearFailed;
  final Map<String, DownloadTaskState> tasks;
  final ({int total, int finished, double progress, int running, int queued})
  summary;
  final VoidCallback onClose;
  final void Function(String url) onCancel;
  final VoidCallback onCancelAll;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    int rank(DownloadTaskState task) => switch (task.status) {
      DownloadProgressStatus.running => 0,
      DownloadProgressStatus.queued => 1,
      DownloadProgressStatus.failed => 2,
      DownloadProgressStatus.completed => 3,
    };
    final items = tasks.values.toList()
      ..sort((a, b) => rank(a).compareTo(rank(b)));
    final width = math.min(340.0, MediaQuery.sizeOf(context).width - 24);
    return Material(
      color: Colors.transparent,
      child: Container(
        width: width,
        constraints: const BoxConstraints(maxHeight: 380),
        decoration: BoxDecoration(
          color: const Color(0xF2141418),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: .12)),
          boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 24)],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 6, 4),
              child: Row(
                children: [
                  const Icon(Icons.download_rounded, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Descargas · ${summary.finished}/${summary.total}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    icon: const Icon(Icons.expand_less_rounded,
                        color: Colors.white70),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: summary.progress,
                  minHeight: 5,
                  color: accent,
                  backgroundColor: Colors.white.withValues(alpha: .12),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                children: [
                  for (final task in items.take(40))
                    ListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      // Si falló: tocar muestra el error completo (y se
                      // puede copiar para mandarlo).
                      onTap: task.status == DownloadProgressStatus.failed
                          ? () => _showFullDownloadError(
                              context,
                              task.title ?? task.url,
                              task.errorMessage ?? 'No se pudo descargar',
                            )
                          : null,
                      leading: Icon(
                        switch (task.status) {
                          DownloadProgressStatus.running =>
                            Icons.downloading_rounded,
                          DownloadProgressStatus.queued =>
                            Icons.schedule_rounded,
                          DownloadProgressStatus.completed =>
                            Icons.check_circle_rounded,
                          DownloadProgressStatus.failed =>
                            Icons.error_outline_rounded,
                        },
                        color: task.status == DownloadProgressStatus.failed
                            ? Colors.redAccent
                            : task.status == DownloadProgressStatus.completed
                            ? accent
                            : Colors.white70,
                        size: 20,
                      ),
                      title: Text(
                        task.title ?? task.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: Text(
                        switch (task.status) {
                          DownloadProgressStatus.running =>
                            task.progress == null
                                ? 'Descargando…'
                                : 'Descargando ${((task.progress ?? 0) * 100).round()}%',
                          DownloadProgressStatus.queued =>
                            task.errorMessage ?? 'En espera',
                          DownloadProgressStatus.completed => 'Lista',
                          DownloadProgressStatus.failed =>
                            task.errorMessage ?? 'No se pudo descargar',
                        },
                        maxLines:
                            task.status == DownloadProgressStatus.failed ? 3 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white60),
                      ),
                      trailing: task.isCancellable
                          ? IconButton(
                              onPressed: () => onCancel(task.url),
                              icon: const Icon(Icons.close_rounded,
                                  color: Colors.white54, size: 18),
                            )
                          : null,
                    ),
                  if (failures.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                      child: Text(
                        'No se pudieron bajar (${failures.length})',
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    for (final failure in failures.take(60))
                      ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        onTap: () => _showFullDownloadError(
                          context,
                          failure.track.title,
                          failure.message,
                        ),
                        leading: const Icon(
                          Icons.error_outline_rounded,
                          color: Colors.redAccent,
                          size: 20,
                        ),
                        title: Text(
                          failure.track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          failure.track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white60),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            if (failures.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: onRetryFailed,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Reintentar todas'),
                      ),
                    ),
                    TextButton(
                      onPressed: onClearFailed,
                      child: const Text(
                        'Quitar lista',
                        style: TextStyle(color: Colors.white60),
                      ),
                    ),
                  ],
                ),
              ),
            if (summary.running + summary.queued > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: TextButton.icon(
                  onPressed: onCancelAll,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('Cancelar todas'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Error completo de una descarga, con botón para copiarlo.
Future<void> _showFullDownloadError(
  BuildContext context,
  String title,
  String message,
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SingleChildScrollView(child: SelectableText(message)),
      actions: [
        TextButton(
          onPressed: () {
            unawaited(Clipboard.setData(ClipboardData(text: message)));
            Navigator.of(dialogContext).pop();
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(content: Text('Error copiado')),
            );
          },
          child: const Text('Copiar'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}
