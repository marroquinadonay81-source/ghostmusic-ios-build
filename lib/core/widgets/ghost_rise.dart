// Entrada suave de GhostMusic: cada bloque sube un poquito y aparece, uno
// detrás de otro (como el inicio de Mochy, con valores propios).
// Solo se anima la primera vez que aparece cada bloque en la sesión.
// Código propio de GhostMusic.

import 'package:flutter/material.dart';

class GhostRise extends StatefulWidget {
  const GhostRise({
    required this.id,
    required this.child,
    this.order = 0,
    this.distance = 48,
    super.key,
  });

  /// Identificador del bloque: con el mismo id no se repite la animación.
  final String id;

  /// 0 sale primero; cada número más tarda 60 ms más.
  final int order;
  final double distance;
  final Widget child;

  static final Set<String> _seen = <String>{};

  @override
  State<GhostRise> createState() => _GhostRiseState();
}

class _GhostRiseState extends State<GhostRise>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _progress;

  @override
  void initState() {
    super.initState();
    if (GhostRise._seen.add(widget.id)) {
      final controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 540),
      );
      _controller = controller;
      _progress = CurvedAnimation(
        parent: controller,
        curve: const Cubic(0.2, 0, 0, 1),
      );
      Future<void>.delayed(
        Duration(milliseconds: 90 + widget.order.clamp(0, 6) * 60),
        () {
          if (mounted) controller.forward();
        },
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    if (progress == null) return widget.child;
    return AnimatedBuilder(
      animation: progress,
      child: widget.child,
      builder: (context, child) {
        final p = progress.value;
        if (p >= 1) return child!;
        return Opacity(
          opacity: p.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1 - p) * widget.distance),
            child: child,
          ),
        );
      },
    );
  }
}
