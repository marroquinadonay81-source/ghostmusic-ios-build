import 'package:flutter/widgets.dart';

import '../music/presentation/providers/player_style.dart';

/// Antes pintaba las capas animadas de Onda, Aurora y Espectro neón.
/// Esos estilos se quitaron; se deja como envoltura vacía para no romper
/// a quien todavía la use. Se puede borrar este archivo cuando quieras.
class GhostPlayerStyleLayer extends StatelessWidget {
  const GhostPlayerStyleLayer({
    required this.style,
    required this.child,
    this.artworkSource,
    this.isPlaying = false,
    this.themed = false,
    super.key,
  });

  final PlayerStyle style;
  final Widget child;
  final String? artworkSource;
  final bool isPlaying;
  final bool themed;

  @override
  Widget build(BuildContext context) => child;
}
