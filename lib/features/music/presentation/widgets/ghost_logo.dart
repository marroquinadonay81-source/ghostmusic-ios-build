import 'package:flutter/material.dart';

import '../../../personalize/ghost_profile.dart';

/// Logo de la app: usa el ícono que eligió el usuario.
class GhostLogo extends StatelessWidget {
  const GhostLogo({this.size = 40, super.key});

  final double size;

  @override
  Widget build(BuildContext context) {
    return GhostAppLogo(size: size, circle: false);
  }
}
