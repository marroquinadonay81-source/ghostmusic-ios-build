import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/app_platform.dart';
import '../../core/theme/app_theme.dart';
import '../music/presentation/providers/music_providers.dart';
import '../themes/ghost_themes.dart';

/// Windows con la apariencia "GhostMusic": menú a la izquierda, reproductor
/// arriba y el contenido en grande. Con los otros estilos (o con un tema como
/// Metálica) se queda el diseño de siempre. Linux usa el del celular.
final ghostStudioLayoutProvider = Provider<bool>((ref) {
  if (!AppPlatform.isDesktop || AppPlatform.isLinux) return false;
  if (ref.watch(ghostVisualThemeProvider).isActive) return false;
  return ref.watch(
    settingsControllerProvider.select((settings) {
      final value = settings.value;
      if (value == null) return false;
      // "GhostMusic2" es rojo y sigue el modo claro/oscuro del sistema.
      final ghostMusic2 =
          value.accent == AppAccent.red &&
          value.themeMode == AppThemeMode.system;
      return value.surfaceBackgroundMode.isLiquidGlass && !ghostMusic2;
    }),
  );
});

/// iPhone, Android y Linux con la apariencia "GhostMusic" o "GhostMusic2":
/// Radio abajo, biblioteca en filas, tarjetas altas en Inicio y álbumes con
/// los colores de su portada.
final ghostMusicLookProvider = Provider<bool>((ref) {
  if (!AppPlatform.isMobile && !AppPlatform.isLinux) return false;
  if (ref.watch(ghostVisualThemeProvider).isActive) return false;
  return ref.watch(
    settingsControllerProvider.select(
      (settings) =>
          settings.value?.surfaceBackgroundMode.isLiquidGlass ?? false,
    ),
  );
});
