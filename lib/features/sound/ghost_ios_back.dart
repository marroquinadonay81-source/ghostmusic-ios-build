import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Solo iPhone: en iOS no existe el gesto/botón "atrás" de Android, así que
/// los reproductores llevan una flechita para regresar y se puede deslizar
/// desde el borde izquierdo de la pantalla, como en las apps nativas.
bool get ghostIsIos => !kIsWeb && Platform.isIOS;

/// true mientras el reproductor tiene los controles escondidos (se tocó la
/// pantalla para ver solo el video). Los botones de encima también se van.
final ValueNotifier<bool> ghostPlayerChromeHidden = ValueNotifier(false);

/// true mientras la letra está abierta dentro del reproductor (la carátula
/// subió). Ahí el selector Música/Video estorba y se esconde.
final ValueNotifier<bool> ghostPlayerLyricsOpen = ValueNotifier(false);

/// Flechita "⌄" para cerrar el reproductor.
class GhostIosBackButton extends StatelessWidget {
  const GhostIosBackButton({
    super.key,
    required this.onPressed,
    this.icon = Icons.keyboard_arrow_down_rounded,
  });

  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Regresar',
      child: Material(
        color: Colors.black.withValues(alpha: 0.32),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onPressed();
          },
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, color: Colors.white, size: 30),
          ),
        ),
      ),
    );
  }
}

/// Franja invisible en el borde izquierdo: deslizar hacia la derecha regresa.
class GhostIosEdgeSwipe extends StatefulWidget {
  const GhostIosEdgeSwipe({super.key, required this.onBack, this.width = 24});

  final VoidCallback onBack;
  final double width;

  @override
  State<GhostIosEdgeSwipe> createState() => _GhostIosEdgeSwipeState();
}

class _GhostIosEdgeSwipeState extends State<GhostIosEdgeSwipe> {
  double _dragged = 0;
  bool _fired = false;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) {
          _dragged = 0;
          _fired = false;
        },
        onHorizontalDragUpdate: (details) {
          _dragged += details.delta.dx;
          if (!_fired && _dragged > 70) {
            _fired = true;
            HapticFeedback.lightImpact();
            widget.onBack();
          }
        },
        onHorizontalDragEnd: (details) {
          if (!_fired && (details.primaryVelocity ?? 0) > 650) {
            _fired = true;
            widget.onBack();
          }
        },
      ),
    );
  }
}

/// Envuelve una pantalla completa con el gesto de regresar (solo iPhone).
class GhostIosBackSwipe extends StatelessWidget {
  const GhostIosBackSwipe({super.key, required this.onBack, required this.child});

  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!ghostIsIos) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          child: GhostIosEdgeSwipe(onBack: onBack),
        ),
      ],
    );
  }
}
