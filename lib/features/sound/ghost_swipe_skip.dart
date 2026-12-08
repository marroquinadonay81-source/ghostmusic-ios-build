// Deslizar la portada para cambiar de canción (como Spotify):
//   - hacia la izquierda  → siguiente canción
//   - hacia la derecha    → canción anterior
// La portada sigue al dedo; si se suelta antes de la mitad del gesto,
// regresa a su lugar y no pasa nada. Funciona con el dedo, el mouse y el
// touchpad. Código propio de GhostMusic.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';

class GhostSwipeToSkip extends ConsumerStatefulWidget {
  const GhostSwipeToSkip({
    required this.child,
    this.enabled = true,
    this.tilt = true,
    super.key,
  });

  final Widget child;

  /// Apagado (por ejemplo con la letra abierta) el gesto no hace nada.
  final bool enabled;

  /// Pequeña inclinación al arrastrar.
  final bool tilt;

  @override
  ConsumerState<GhostSwipeToSkip> createState() => _GhostSwipeToSkipState();
}

class _GhostSwipeToSkipState extends ConsumerState<GhostSwipeToSkip>
    with SingleTickerProviderStateMixin {
  /// -1 = fuera por la izquierda, 0 = en su lugar, 1 = fuera por la derecha.
  late final AnimationController _offset = AnimationController.unbounded(
    vsync: this,
  );
  double _width = 1;
  bool _busy = false;

  /// Qué tanto hay que arrastrar (fracción del ancho) para cambiar.
  static const _threshold = 0.26;
  static const _flingVelocity = 650.0;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _onStart(DragStartDetails _) {
    if (_busy) return;
    _offset.stop();
  }

  void _onUpdate(DragUpdateDetails details) {
    if (_busy) return;
    final delta = (details.primaryDelta ?? 0) / _width;
    _offset.value = (_offset.value + delta).clamp(-1.0, 1.0);
  }

  Future<void> _onEnd(DragEndDetails details) async {
    if (_busy) return;
    final velocity = details.primaryVelocity ?? 0;
    final value = _offset.value;
    final next = value < -_threshold || velocity < -_flingVelocity;
    final previous = value > _threshold || velocity > _flingVelocity;
    if (!next && !previous) {
      await _settle();
      return;
    }
    _busy = true;
    HapticFeedback.lightImpact();
    final out = next ? -1.0 : 1.0;
    try {
      await _offset.animateTo(
        out,
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeInCubic,
      );
      final player = ref.read(playerControllerProvider.notifier);
      unawaited(next ? player.playNext() : player.playPrevious());
      if (!mounted) return;
      // La canción nueva entra por el otro lado.
      _offset.value = -out;
      await _offset.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } finally {
      _busy = false;
    }
  }

  Future<void> _settle() => _offset.animateTo(
    0,
    duration: const Duration(milliseconds: 280),
    curve: Curves.easeOutBack,
  );

  void _onCancel() {
    if (!_busy) unawaited(_settle());
  }

  @override
  Widget build(BuildContext context) {
    // El árbol siempre es el mismo (prendido o apagado) para que la portada
    // o el video de adentro no se reinicien.
    final on = widget.enabled;
    if (!on && _offset.value != 0 && !_busy) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.enabled && !_busy) _offset.value = 0;
      });
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: on ? _onStart : null,
          onHorizontalDragUpdate: on ? _onUpdate : null,
          onHorizontalDragEnd: on ? (d) => unawaited(_onEnd(d)) : null,
          onHorizontalDragCancel: on ? _onCancel : null,
          child: AnimatedBuilder(
            animation: _offset,
            child: widget.child,
            builder: (context, child) {
              final v = _offset.value;
              final double fade = 1.0 - math.min(0.55, v.abs() * 0.7);
              return Opacity(
                opacity: fade.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(v * _width * 0.9, 0),
                  child: Transform.rotate(
                    angle: widget.tilt ? v * 0.05 : 0.0,
                    child: child,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
