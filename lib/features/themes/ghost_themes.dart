import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../music/presentation/providers/music_providers.dart';
import '../personalize/ghost_profile.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'ghost_metal.dart';
part 'ghost_arcade.dart';
part 'ghost_garden.dart';
part 'ghost_noir.dart';
part 'ghost_phantom.dart';

/// Temas visuales de GhostMusic. Se aplican encima del estilo de la app
/// (GhostMusic Glass, Spotify o Apple Music). "none" deja el estilo normal.
enum GhostVisualTheme {
  none,
  metal,
  comic,
  emerald,
  crimson,
  neon,
  pixel,
  ghostBall,
  sunflower,
  noir,
  phantom;

  String get label => switch (this) {
    GhostVisualTheme.none => 'Sin tema',
    GhostVisualTheme.metal => 'Metálica',
    GhostVisualTheme.comic => 'Cómic',
    GhostVisualTheme.emerald => 'Esmeralda',
    GhostVisualTheme.crimson => 'Rojo y negro',
    GhostVisualTheme.neon => 'Verde y negro',
    GhostVisualTheme.pixel => 'Pixel Ghost',
    GhostVisualTheme.ghostBall => 'Ghost-Ball',
    GhostVisualTheme.sunflower => 'Girasoles',
    GhostVisualTheme.noir => 'Blanco y negro',
    GhostVisualTheme.phantom => 'Fantasma',
  };

  String get description => switch (this) {
    GhostVisualTheme.none => 'Usa el estilo de la app tal cual',
    GhostVisualTheme.metal => 'Acero, remaches, cadenas y chispas de fuego',
    GhostVisualTheme.comic => 'Papel crema, trazos a mano y notas flotando',
    GhostVisualTheme.emerald => 'Verde y rosa mágico, dorado, brillos y burbujas',
    GhostVisualTheme.crimson => 'Negro profundo con rojo intenso y brasas',
    GhostVisualTheme.neon => 'Negro con verde neón y ecualizador animado',
    GhostVisualTheme.pixel =>
      'Videojuego retro 8 bits: montañas, árboles, ladrillos y monedas',
    GhostVisualTheme.ghostBall =>
      'Anime de poder: auras de fuego, rayos y orbes de energía',
    GhostVisualTheme.sunflower =>
      'Campo de girasoles al sol con mariposas y pétalos que caen',
    GhostVisualTheme.noir =>
      'Elegante y minimalista: negro puro, blanco y letras con serifa',
    GhostVisualTheme.phantom =>
      'Niebla espectral, telarañas en portadas, fantasmas, murciélagos y calabazas',
  };

  bool get isActive => this != GhostVisualTheme.none;
  bool get isDark =>
      this != GhostVisualTheme.comic &&
      this != GhostVisualTheme.pixel &&
      this != GhostVisualTheme.sunflower;

  Color get primary => switch (this) {
    GhostVisualTheme.none => const Color(0xFFBBA9FF),
    GhostVisualTheme.metal => const Color(0xFFFF7A1A),
    GhostVisualTheme.comic => const Color(0xFFE23D3D),
    GhostVisualTheme.emerald => const Color(0xFF2FD99A),
    GhostVisualTheme.crimson => const Color(0xFFFF2D3D),
    GhostVisualTheme.neon => const Color(0xFF2BFF7A),
    GhostVisualTheme.pixel => const Color(0xFFE53935),
    GhostVisualTheme.ghostBall => const Color(0xFFFF8A00),
    GhostVisualTheme.sunflower => const Color(0xFFE08A00),
    GhostVisualTheme.noir => const Color(0xFFF2F2F2),
    GhostVisualTheme.phantom => const Color(0xFF9FFFD9),
  };

  Color get secondary => switch (this) {
    GhostVisualTheme.none => const Color(0xFF5B43D6),
    GhostVisualTheme.metal => const Color(0xFFFFC14D),
    GhostVisualTheme.comic => const Color(0xFFFFCF3F),
    GhostVisualTheme.emerald => const Color(0xFFFF6FB5),
    GhostVisualTheme.crimson => const Color(0xFFFF8088),
    GhostVisualTheme.neon => const Color(0xFFB6FFD0),
    GhostVisualTheme.pixel => const Color(0xFFFFC107),
    GhostVisualTheme.ghostBall => const Color(0xFFFFD23F),
    GhostVisualTheme.sunflower => const Color(0xFF4E9F3D),
    GhostVisualTheme.noir => const Color(0xFF9A9A9A),
    GhostVisualTheme.phantom => const Color(0xFFFF8C24),
  };

  Color get base => switch (this) {
    GhostVisualTheme.none => const Color(0xFF05050B),
    GhostVisualTheme.metal => const Color(0xFF141110),
    GhostVisualTheme.comic => const Color(0xFFFFF4DC),
    GhostVisualTheme.emerald => const Color(0xFF071F1B),
    GhostVisualTheme.crimson => const Color(0xFF070304),
    GhostVisualTheme.neon => const Color(0xFF030705),
    GhostVisualTheme.pixel => const Color(0xFF5CB8F5),
    GhostVisualTheme.ghostBall => const Color(0xFF0B1A3A),
    GhostVisualTheme.sunflower => const Color(0xFFFFF1CC),
    GhostVisualTheme.noir => const Color(0xFF000000),
    GhostVisualTheme.phantom => const Color(0xFF0A1416),
  };

  Color get surface => switch (this) {
    GhostVisualTheme.none => const Color(0xFF0A0A12),
    GhostVisualTheme.metal => const Color(0xFF1F1B19),
    GhostVisualTheme.comic => const Color(0xFFFFF9EC),
    GhostVisualTheme.emerald => const Color(0xFF0E2B26),
    GhostVisualTheme.crimson => const Color(0xFF160A0C),
    GhostVisualTheme.neon => const Color(0xFF09140D),
    GhostVisualTheme.pixel => const Color(0xFFFFF8E7),
    GhostVisualTheme.ghostBall => const Color(0xFF13254D),
    GhostVisualTheme.sunflower => const Color(0xFFFFFAEB),
    GhostVisualTheme.noir => const Color(0xFF0D0D0D),
    GhostVisualTheme.phantom => const Color(0xFF132225),
  };

  Color get onSurface => switch (this) {
    GhostVisualTheme.none => Colors.white,
    GhostVisualTheme.metal => const Color(0xFFF1E9DF),
    GhostVisualTheme.comic => const Color(0xFF1C1B19),
    GhostVisualTheme.emerald => const Color(0xFFFCEFD6),
    GhostVisualTheme.crimson => const Color(0xFFF7ECEC),
    GhostVisualTheme.neon => const Color(0xFFE9F7EE),
    GhostVisualTheme.pixel => const Color(0xFF14213D),
    GhostVisualTheme.ghostBall => const Color(0xFFFFF6E5),
    GhostVisualTheme.sunflower => const Color(0xFF3B2210),
    GhostVisualTheme.noir => const Color(0xFFF5F5F5),
    GhostVisualTheme.phantom => const Color(0xFFEAF7F3),
  };

  Color get outline => switch (this) {
    GhostVisualTheme.none => const Color(0x33FFFFFF),
    GhostVisualTheme.metal => const Color(0xFF5A4A3E),
    GhostVisualTheme.comic => const Color(0xFF2A2724),
    GhostVisualTheme.emerald => const Color(0xFFD9AE55),
    GhostVisualTheme.crimson => const Color(0xFF6A1820),
    GhostVisualTheme.neon => const Color(0xFF1D6A38),
    GhostVisualTheme.pixel => const Color(0xFF1B1B1B),
    GhostVisualTheme.ghostBall => const Color(0xFF2E5AA8),
    GhostVisualTheme.sunflower => const Color(0xFFD9A441),
    GhostVisualTheme.noir => const Color(0x33FFFFFF),
    GhostVisualTheme.phantom => const Color(0xFF2E5255),
  };

  String? get fontFamily => switch (this) {
    GhostVisualTheme.comic => 'Fredoka',
    GhostVisualTheme.metal => 'Bahnschrift',
    GhostVisualTheme.emerald => 'Lora',
    GhostVisualTheme.pixel => 'Fredoka',
    GhostVisualTheme.ghostBall => 'Oswald',
    GhostVisualTheme.sunflower => 'Lora',
    GhostVisualTheme.noir => 'EB Garamond',
    GhostVisualTheme.phantom => 'EB Garamond',
    _ => null,
  };

  /// Tema activo para este contexto (se actualiza solo al cambiar de tema).
  static GhostVisualTheme of(BuildContext context) =>
      Theme.of(context).extension<GhostThemeExt>()?.theme ??
      GhostVisualThemeNotifier.current;

  static GhostVisualTheme fromCode(String? code) => GhostVisualTheme.values
      .firstWhere((theme) => theme.name == code, orElse: () => none);
}

final ghostVisualThemeProvider =
    NotifierProvider<GhostVisualThemeNotifier, GhostVisualTheme>(
      GhostVisualThemeNotifier.new,
    );

class GhostVisualThemeNotifier extends Notifier<GhostVisualTheme> {
  static const _key = 'ghost_visual_theme_v1';
  static const _animKey = 'ghost_theme_animations_v1';

  /// Animaciones de los temas (chispas, notas, brillos).
  static final ValueNotifier<bool> animations = ValueNotifier<bool>(true);

  /// Movimiento suave: 60 cuadros por segundo (en computadora viene
  /// encendido; en teléfono, 30 cuadros para cuidar la batería).
  static const _smoothKey = 'ghost_theme_smooth_v1';
  static final ValueNotifier<bool> smooth = ValueNotifier<bool>(
    _isDesktopPlatform,
  );

  static bool get _isDesktopPlatform =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// Último tema elegido, para widgets fuera del árbol de temas.
  static GhostVisualTheme current = GhostVisualTheme.none;

  @override
  GhostVisualTheme build() {
    Future<void>.microtask(_load);
    return GhostVisualTheme.none;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      animations.value = prefs.getBool(_animKey) ?? true;
      smooth.value = prefs.getBool(_smoothKey) ?? _isDesktopPlatform;
      final theme = GhostVisualTheme.fromCode(prefs.getString(_key));
      if (!ref.mounted) return;
      current = theme;
      if (theme == GhostVisualTheme.metal) GhostImages.ensure();
      state = theme;
    } on Object {
      // Sin tema guardado.
    }
  }

  Future<void> select(GhostVisualTheme theme) async {
    current = theme;
    if (theme == GhostVisualTheme.metal) GhostImages.ensure();
    state = theme;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, theme.name);
    } on Object {
      // sin persistencia
    }
  }

  static Future<void> setSmooth(bool value) async {
    smooth.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_smoothKey, value);
    } on Object {
      // sin persistencia
    }
  }

  static Future<void> setAnimations(bool value) async {
    animations.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_animKey, value);
    } on Object {
      // sin persistencia
    }
  }
}

/// Aplica la paleta del tema a un ThemeData ya construido.
ThemeData applyGhostVisualTheme(
  ThemeData base,
  GhostVisualTheme theme, {
  String? userFont,
}) {
  if (!theme.isActive) return base;
  // La letra que elige el usuario gana sobre la del tema.
  final fontFamily = userFont ?? theme.fontFamily;
  final scheme = base.colorScheme.copyWith(
    primary: theme.primary,
    onPrimary: theme.isDark ? Colors.black : Colors.white,
    primaryContainer: theme.primary.withValues(alpha: 0.28),
    onPrimaryContainer: theme.onSurface,
    secondary: theme.secondary,
    onSecondary: Colors.black,
    tertiary: theme.secondary,
    surface: theme.surface,
    onSurface: theme.onSurface,
    onSurfaceVariant: theme.onSurface.withValues(alpha: 0.72),
    surfaceContainerHighest: Color.alphaBlend(
      theme.primary.withValues(alpha: 0.10),
      theme.surface,
    ),
    outline: theme.outline,
    outlineVariant: theme.outline.withValues(alpha: 0.6),
  );
  final textTheme = base.textTheme.apply(
    fontFamily: fontFamily,
    fontFamilyFallback: const ['Roboto'],
    bodyColor: theme.onSurface,
    displayColor: theme.onSurface,
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: theme.base,
    canvasColor: theme.surface,
    textTheme: textTheme,
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: fontFamily),
    iconTheme: base.iconTheme.copyWith(color: theme.onSurface),
    navigationRailTheme: base.navigationRailTheme.copyWith(
      backgroundColor: Colors.transparent,
      indicatorColor: theme.primary.withValues(alpha: 0.30),
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      backgroundColor: theme.surface.withValues(alpha: 0.92),
      indicatorColor: theme.primary.withValues(alpha: 0.30),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: theme.primary,
      thumbColor: theme.secondary,
      inactiveTrackColor: theme.onSurface.withValues(alpha: 0.18),
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: theme.primary,
    ),
    filledButtonTheme: theme == GhostVisualTheme.metal
        ? FilledButtonThemeData(
            style: (base.filledButtonTheme.style ?? const ButtonStyle())
                .copyWith(
                  backgroundColor: const WidgetStatePropertyAll(
                    Color(0xFF1F1B19),
                  ),
                  foregroundColor: const WidgetStatePropertyAll(
                    Color(0xFFFF8A2A),
                  ),
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  backgroundBuilder: (context, states, child) => CustomPaint(
                    painter: MetalPlatePainter(
                      radius: 7,
                      hot: states.contains(WidgetState.hovered) ? 0.5 : 0,
                    ),
                    child: child,
                  ),
                ),
          )
        : arcadeFilledButtons(theme, base) ?? base.filledButtonTheme,
    extensions: [...base.extensions.values, GhostThemeExt(theme)],
  );
}

/// Lleva el tema visual dentro de ThemeData para que cualquier widget lo lea.
class GhostThemeExt extends ThemeExtension<GhostThemeExt> {
  const GhostThemeExt(this.theme);

  final GhostVisualTheme theme;

  @override
  GhostThemeExt copyWith({GhostVisualTheme? theme}) =>
      GhostThemeExt(theme ?? this.theme);

  @override
  GhostThemeExt lerp(ThemeExtension<GhostThemeExt>? other, double t) =>
      other is GhostThemeExt && t >= 0.5 ? other : this;
}

// ---------------------------------------------------------------------------
// Reloj compartido: avanza a 30 cuadros por segundo como máximo para que las
// animaciones se vean fluidas sin cargar la computadora.
// ---------------------------------------------------------------------------

class _ThemeClock extends ChangeNotifier {
  double seconds = 0;

  void tick(double value) {
    seconds = value;
    notifyListeners();
  }
}

mixin _ThrottledClockMixin<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  final _ThemeClock clock = _ThemeClock();
  Ticker? _ticker;
  AppLifecycleListener? _lifecycle;
  double _last = -1;
  double _offset = 0;

  void startClock() {
    _ticker = createTicker((elapsed) {
      final seconds = _offset + elapsed.inMicroseconds / 1000000.0;
      final step = GhostVisualThemeNotifier.smooth.value ? 1 / 62 : 1 / 30;
      if (seconds - _last >= step) {
        _last = seconds;
        clock.tick(seconds);
      }
    });
    GhostVisualThemeNotifier.animations.addListener(_syncTicker);
    // Con la ventana minimizada o en segundo plano las animaciones se
    // pausan solas: no gastan nada mientras escuchas música.
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _syncTicker());
    _syncTicker();
  }

  void _syncTicker() {
    final ticker = _ticker;
    if (ticker == null) return;
    final lifecycle = SchedulerBinding.instance.lifecycleState;
    final visible =
        lifecycle == null || lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    final enabled = GhostVisualThemeNotifier.animations.value && visible;
    if (enabled && !ticker.isActive) {
      // Sigue desde donde iba (sin saltos al volver).
      _offset = clock.seconds;
      _last = -1;
      ticker.start();
    } else if (!enabled && ticker.isActive) {
      ticker.stop();
    }
  }

  void stopClock() {
    _lifecycle?.dispose();
    _lifecycle = null;
    GhostVisualThemeNotifier.animations.removeListener(_syncTicker);
    _ticker?.dispose();
    _ticker = null;
    clock.dispose();
  }
}

// ---------------------------------------------------------------------------
// Fondo completo de la app.
// ---------------------------------------------------------------------------

class GhostThemeBackdrop extends StatefulWidget {
  const GhostThemeBackdrop({
    required this.theme,
    this.playerVisible = false,
    this.homeTabVisible = true,
    super.key,
  });

  final GhostVisualTheme theme;

  /// En el reproductor el fondo muestra las cadenas cruzadas o el fondo de reproductor.
  final bool playerVisible;

  /// En el tema Fantasma distingue Inicio de Local/Biblioteca/Ajustes.
  final bool homeTabVisible;

  @override
  State<GhostThemeBackdrop> createState() => _GhostThemeBackdropState();
}

class _GhostThemeBackdropState extends State<GhostThemeBackdrop>
    with SingleTickerProviderStateMixin, _ThrottledClockMixin {
  bool _needsClock(GhostVisualTheme t) =>
      t != GhostVisualTheme.comic &&
      t != GhostVisualTheme.pixel &&
      t != GhostVisualTheme.ghostBall &&
      t != GhostVisualTheme.none;

  @override
  void initState() {
    super.initState();
    if (_needsClock(widget.theme)) startClock();
  }

  @override
  void didUpdateWidget(covariant GhostThemeBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    final had = _needsClock(oldWidget.theme);
    final needs = _needsClock(widget.theme);
    if (!had && needs) {
      startClock();
    } else if (had && !needs) {
      stopClock();
    }
  }

  @override
  void dispose() {
    stopClock();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    if (theme == GhostVisualTheme.metal) GhostImages.ensure();
    final asset = ghostIllustratedBackdropAsset(
      theme,
      playerVisible: widget.playerVisible,
      homeTabVisible: widget.homeTabVisible,
    );
    if (asset != null) {
      final scrimColor = switch (theme) {
        GhostVisualTheme.phantom => const Color(0x36060D0F),
        GhostVisualTheme.comic => const Color(0x2EFFF8EA),
        GhostVisualTheme.pixel => const Color(0x28FFF8E7),
        GhostVisualTheme.ghostBall => const Color(0x38080D18),
        _ => const Color(0x30000000),
      };
      final mobileDecodeWidth =
          MediaQuery.sizeOf(context).shortestSide < 650 ? 720 : null;
      return Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: theme.base),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: Image.asset(
              asset,
              key: ValueKey(asset),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              cacheWidth: mobileDecodeWidth,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
            ),
          ),
          ColoredBox(color: scrimColor),
          if (theme == GhostVisualTheme.phantom)
            RepaintBoundary(
              child: CustomPaint(
                painter: _AnimatedBackdropPainter(theme, clock),
              ),
            ),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _StaticBackdropPainter(
              theme,
              playerVisible: widget.playerVisible,
            ),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(painter: _AnimatedBackdropPainter(theme, clock)),
        ),
      ],
    );
  }
}

/// Devuelve el fondo ilustrado correspondiente a cada pantalla para los temas
/// con wallpapers propios (Fantasma, Cómic y Pixel Ghost).
String? ghostIllustratedBackdropAsset(
  GhostVisualTheme theme, {
  required bool playerVisible,
  required bool homeTabVisible,
}) {
  switch (theme) {
    case GhostVisualTheme.phantom:
      if (playerVisible) return 'assets/themes/phantom_player.jpg';
      return homeTabVisible
          ? 'assets/themes/phantom_home.jpg'
          : 'assets/themes/phantom_sections.jpg';
    case GhostVisualTheme.comic:
      if (playerVisible) return 'assets/themes/comic_player.jpg';
      return homeTabVisible
          ? 'assets/themes/comic_home.jpg'
          : 'assets/themes/comic_sections.jpg';
    case GhostVisualTheme.pixel:
      if (playerVisible) return 'assets/themes/pixel_player.jpg';
      return homeTabVisible
          ? 'assets/themes/pixel_home.jpg'
          : 'assets/themes/pixel_sections.jpg';
    case GhostVisualTheme.ghostBall:
      if (playerVisible) return 'assets/themes/ghostball_player.jpg';
      return homeTabVisible
          ? 'assets/themes/ghostball_home.jpg'
          : 'assets/themes/ghostball_sections.jpg';
    default:
      return null;
  }
}

class _StaticBackdropPainter extends CustomPainter {
  _StaticBackdropPainter(this.theme, {this.playerVisible = false})
    : super(repaint: GhostImages.revision);

  final GhostVisualTheme theme;
  final bool playerVisible;

  @override
  void paint(Canvas canvas, Size size) {
    switch (theme) {
      case GhostVisualTheme.metal:
        paintMetalWall(canvas, size, chains: playerVisible);
      case GhostVisualTheme.comic:
        _paintComic(canvas, size);
      case GhostVisualTheme.emerald:
        _paintEmerald(canvas, size);
      case GhostVisualTheme.crimson:
        _paintDuo(canvas, size, const Color(0xFFFF2D3D));
      case GhostVisualTheme.neon:
        _paintDuo(canvas, size, const Color(0xFF2BFF7A), grid: true);
      case GhostVisualTheme.pixel:
        paintPixelWorld(canvas, size);
      case GhostVisualTheme.ghostBall:
        paintPowerSky(canvas, size);
      case GhostVisualTheme.sunflower:
        paintSunflowerSky(canvas, size);
      case GhostVisualTheme.noir:
        paintNoirBackdrop(canvas, size);
      case GhostVisualTheme.phantom:
        paintPhantomBackdrop(canvas, size);
      case GhostVisualTheme.none:
        canvas.drawRect(Offset.zero & size, Paint()..color = theme.base);
    }
  }

  /// Fondo negro con un color de acento (temas rojo/negro y verde/negro).
  void _paintDuo(Canvas canvas, Size size, Color accent, {bool grid = false}) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF040404));
    for (final glow in [
      (const Alignment(-0.9, -1.0), 0.20, 0.55),
      (const Alignment(1.0, 1.0), 0.26, 0.6),
      (const Alignment(0.2, 0.1), 0.06, 0.5),
    ]) {
      final center = glow.$1.alongSize(size);
      final radius = size.longestSide * glow.$3;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              accent.withValues(alpha: glow.$2),
              accent.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    final line = Paint()
      ..strokeWidth = 1
      ..color = accent.withValues(alpha: grid ? 0.07 : 0.05);
    if (grid) {
      for (var x = 0.0; x <= size.width; x += 46) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      }
      for (var y = 0.0; y <= size.height; y += 46) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
      }
    } else {
      for (var x = -size.height; x <= size.width; x += 34) {
        canvas.drawLine(
          Offset(x, size.height),
          Offset(x + size.height, 0),
          line,
        );
      }
    }
    // Marco fino de color.
    canvas.drawRect(
      rect.deflate(5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = accent.withValues(alpha: 0.35),
    );
  }

  void _paintComic(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFFFFF4DC));
    // Ola amarilla abajo a la derecha.
    final wave = Path()
      ..moveTo(size.width * 0.18, size.height)
      ..cubicTo(
        size.width * 0.35,
        size.height * 0.62,
        size.width * 0.62,
        size.height * 0.78,
        size.width * 0.82,
        size.height * 0.48,
      )
      ..cubicTo(
        size.width * 0.9,
        size.height * 0.36,
        size.width * 0.96,
        size.height * 0.4,
        size.width,
        size.height * 0.34,
      )
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(wave, Paint()..color = const Color(0xFFFBE29A));
    // Tramas de puntos en las esquinas.
    _halftone(canvas, Offset.zero, size, const Alignment(-1, -1));
    _halftone(canvas, Offset.zero, size, const Alignment(1, 1));
    _halftone(canvas, Offset.zero, size, const Alignment(-1, 1));
    // Marco dibujado a mano.
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xFF1C1B19)
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(sketchRect(rect.deflate(6), 11), ink);
    canvas.drawPath(
      sketchRect(rect.deflate(10), 23),
      ink
        ..strokeWidth = 1
        ..color = const Color(0x991C1B19),
    );
  }

  void _halftone(Canvas canvas, Offset origin, Size size, Alignment corner) {
    final anchor = corner.alongSize(size);
    final dot = Paint()..color = const Color(0x2E1C1B19);
    const spacing = 14.0;
    const reach = 260.0;
    for (var dx = 0.0; dx < reach; dx += spacing) {
      for (var dy = 0.0; dy < reach; dy += spacing) {
        final distance = math.sqrt(dx * dx + dy * dy);
        if (distance > reach) continue;
        final radius = 3.2 * (1 - distance / reach);
        if (radius < 0.4) continue;
        final x = corner.x < 0 ? anchor.dx + dx : anchor.dx - dx;
        final y = corner.y < 0 ? anchor.dy + dy : anchor.dy - dy;
        canvas.drawCircle(Offset(x, y), radius, dot);
      }
    }
  }

  void _paintEmerald(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF05201C), Color(0xFF0B2E28), Color(0xFF2C1036)],
          stops: [0, 0.5, 1],
        ).createShader(rect),
    );
    // Auroras suaves.
    for (final glow in [
      (const Alignment(0.6, -0.8), const Color(0xFF2FD99A), 0.20),
      (const Alignment(0.9, 0.7), const Color(0xFFFF6FB5), 0.16),
      (const Alignment(-0.7, 0.3), const Color(0xFF1FA77A), 0.14),
    ]) {
      final center = glow.$1.alongSize(size);
      final radius = size.longestSide * 0.45;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [glow.$2.withValues(alpha: glow.$3), glow.$2.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    // Estrellas fijas.
    final random = math.Random(11);
    final star = Paint();
    for (var i = 0; i < 160; i += 1) {
      star.color = Colors.white.withValues(alpha: 0.12 + random.nextDouble() * 0.3);
      canvas.drawCircle(
        Offset(random.nextDouble() * size.width, random.nextDouble() * size.height),
        0.6 + random.nextDouble() * 1.1,
        star,
      );
    }
    // Esquinas doradas.
    paintGoldCorners(canvas, rect.deflate(8), 120);
  }

  @override
  bool shouldRepaint(covariant _StaticBackdropPainter oldDelegate) =>
      oldDelegate.theme != theme || oldDelegate.playerVisible != playerVisible;
}

class _AnimatedBackdropPainter extends CustomPainter {
  _AnimatedBackdropPainter(this.theme, this.clock) : super(repaint: clock);

  final GhostVisualTheme theme;
  final _ThemeClock clock;

  static final List<_Particle> _particles = List<_Particle>.generate(
    70,
    (index) => _Particle(math.Random(index * 31 + 5)),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.seconds;
    switch (theme) {
      case GhostVisualTheme.metal:
        paintMetalFire(canvas, size, t, _particles);
      case GhostVisualTheme.comic:
        _paintNotes(canvas, size, t);
      case GhostVisualTheme.emerald:
        _paintMagic(canvas, size, t);
      case GhostVisualTheme.crimson:
        _paintEmbers(canvas, size, t, const Color(0xFFFF2D3D));
      case GhostVisualTheme.neon:
        _paintEqualizer(canvas, size, t, const Color(0xFF2BFF7A));
      case GhostVisualTheme.pixel:
        paintPixelMotion(canvas, size, t, _particles);
      case GhostVisualTheme.ghostBall:
        paintPowerEnergy(canvas, size, t, _particles);
      case GhostVisualTheme.sunflower:
        paintSunflowerMotion(canvas, size, t, _particles);
      case GhostVisualTheme.noir:
        paintNoirMotion(canvas, size, t);
      case GhostVisualTheme.phantom:
        paintPhantomMotion(canvas, size, t);
      case GhostVisualTheme.none:
        break;
    }
  }

  void _paintEmbers(Canvas canvas, Size size, double t, Color accent) {
    // Resplandor que late.
    final pulse = 0.5 + 0.5 * math.sin(t * 1.4);
    final glowRect = Rect.fromLTWH(
      0,
      size.height * 0.55,
      size.width,
      size.height * 0.45,
    );
    canvas.drawRect(
      glowRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            accent.withValues(alpha: 0.10 + 0.10 * pulse),
            accent.withValues(alpha: 0),
          ],
        ).createShader(glowRect),
    );
    // Barrido de luz diagonal.
    final sweep = ((t * 0.07) % 1.0) * (size.width + size.height) - size.height;
    canvas.drawLine(
      Offset(sweep, size.height),
      Offset(sweep + size.height, 0),
      Paint()
        ..strokeWidth = 90
        ..color = accent.withValues(alpha: 0.035),
    );
    final core = Paint();
    final halo = Paint();
    for (var i = 0; i < 44; i += 1) {
      final particle = _particles[i];
      final progress = (t * particle.speed * 0.06 + particle.phase) % 1.0;
      final x =
          particle.x * size.width + math.sin(t * particle.sway + i) * 26;
      final y = size.height * (1.04 - progress * 1.1);
      final fade = math.sin(progress * math.pi).clamp(0.0, 1.0);
      halo.color = accent.withValues(alpha: 0.16 * fade);
      core.color = Color.lerp(
        Colors.white,
        accent,
        0.55,
      )!.withValues(alpha: 0.9 * fade);
      canvas.drawCircle(Offset(x, y), 5 * particle.size, halo);
      canvas.drawCircle(Offset(x, y), 1.4 * particle.size, core);
    }
  }

  void _paintEqualizer(Canvas canvas, Size size, double t, Color accent) {
    const barWidth = 14.0;
    const gap = 8.0;
    final count = (size.width / (barWidth + gap)).ceil();
    final maxHeight = size.height * 0.30;
    final paint = Paint();
    for (var i = 0; i < count; i += 1) {
      final wave =
          0.5 +
          0.28 * math.sin(t * 2.3 + i * 0.45) +
          0.22 * math.sin(t * 3.7 + i * 1.3);
      final height = maxHeight * (0.12 + 0.88 * wave.clamp(0.0, 1.0));
      final rect = Rect.fromLTWH(
        i * (barWidth + gap),
        size.height - height,
        barWidth,
        height,
      );
      paint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accent.withValues(alpha: 0.30),
          accent.withValues(alpha: 0.03),
        ],
      ).createShader(rect);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        paint,
      );
    }
    // Línea de escaneo.
    final scanY = (t * 0.09 % 1.0) * size.height;
    canvas.drawRect(
      Rect.fromLTWH(0, scanY, size.width, 2),
      Paint()..color = accent.withValues(alpha: 0.10),
    );
    final dot = Paint();
    for (var i = 0; i < 30; i += 1) {
      final particle = _particles[i];
      final twinkle = (math.sin(t * (1 + particle.speed) + i) + 1) / 2;
      dot.color = accent.withValues(alpha: 0.15 + 0.5 * twinkle);
      canvas.drawCircle(
        Offset(particle.x * size.width, particle.y * size.height * 0.8),
        1.2 + particle.size,
        dot,
      );
    }
  }

  static final Map<String, TextPainter> _glyphs = {};

  TextPainter _glyph(String text, double size, int alphaLevel) {
    final key = '$text-${size.round()}-$alphaLevel';
    return _glyphs.putIfAbsent(key, () {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: size,
            color: const Color(0xFF1C1B19).withValues(
              alpha: 0.1 * alphaLevel,
            ),
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return painter;
    });
  }

  void _paintNotes(Canvas canvas, Size size, double t) {
    // Nubes que pasan.
    for (var i = 0; i < 3; i += 1) {
      final speed = 8.0 + i * 5;
      final width = size.width + 400;
      final x = ((t * speed + i * 520) % width) - 200;
      final y = 60.0 + i * 70;
      _cloud(canvas, Offset(x, y), 0.8 + i * 0.25);
    }
    // Notas musicales flotando.
    const symbols = ['♪', '♫', '♬', '♩'];
    for (var i = 0; i < 26; i += 1) {
      final particle = _particles[i];
      final progress = (t * particle.speed * 0.05 + particle.phase) % 1.0;
      final x =
          particle.x * size.width + math.sin(t * particle.sway + i) * 30;
      final y = size.height * (1.05 - progress * 1.1);
      final alpha = math.sin(progress * math.pi).clamp(0.0, 1.0) * 0.55;
      final alphaLevel = (alpha * 10).round().clamp(0, 6);
      if (alphaLevel == 0) continue;
      final glyph = _glyph(
        symbols[i % symbols.length],
        (18 + particle.size * 12).roundToDouble(),
        alphaLevel,
      );
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(math.sin(t * 1.3 + i) * 0.35);
      glyph.paint(canvas, Offset.zero);
      canvas.restore();
    }
  }

  void _cloud(Canvas canvas, Offset origin, double scale) {
    final path = Path()
      ..addOval(Rect.fromCircle(center: origin + Offset(0, 6) * scale, radius: 18 * scale))
      ..addOval(Rect.fromCircle(center: origin + Offset(22, -6) * scale, radius: 24 * scale))
      ..addOval(Rect.fromCircle(center: origin + Offset(48, 4) * scale, radius: 18 * scale))
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(origin.dx - 14 * scale, origin.dy + 4 * scale, 76 * scale, 20 * scale),
          Radius.circular(10 * scale),
        ),
      );
    canvas.drawPath(path, Paint()..color = const Color(0xFFBFE3F5));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = const Color(0x991C1B19),
    );
  }

  void _paintMagic(Canvas canvas, Size size, double t) {
    final star = Paint();
    for (var i = 0; i < 46; i += 1) {
      final particle = _particles[i];
      final twinkle = (math.sin(t * (1.2 + particle.speed) + particle.phase * 12) + 1) / 2;
      final color = switch (i % 3) {
        0 => const Color(0xFFFFE3A0),
        1 => const Color(0xFFFF8CCB),
        _ => const Color(0xFF7DFFC9),
      };
      star.color = color.withValues(alpha: 0.25 + twinkle * 0.7);
      final center = Offset(particle.x * size.width, particle.y * size.height);
      paintSparkle(canvas, center, 3 + twinkle * 6 * particle.size, star);
    }
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final shine = Paint();
    for (var i = 46; i < 64; i += 1) {
      final particle = _particles[i];
      final progress = (t * particle.speed * 0.04 + particle.phase) % 1.0;
      final x = particle.x * size.width + math.sin(t * particle.sway + i) * 40;
      final y = size.height * (1.08 - progress * 1.15);
      final radius = 8 + particle.size * 16;
      final color = i.isEven ? const Color(0xFFFF8CCB) : const Color(0xFF8CFFD8);
      final alpha = math.sin(progress * math.pi).clamp(0.0, 1.0);
      ring.color = color.withValues(alpha: 0.55 * alpha);
      shine.color = Colors.white.withValues(alpha: 0.5 * alpha);
      canvas.drawCircle(Offset(x, y), radius, ring);
      canvas.drawCircle(Offset(x - radius * 0.35, y - radius * 0.35), radius * 0.18, shine);
    }
  }

  @override
  bool shouldRepaint(covariant _AnimatedBackdropPainter oldDelegate) =>
      oldDelegate.theme != theme || oldDelegate.clock != clock;
}

class _Particle {
  _Particle(math.Random random)
    : x = random.nextDouble(),
      y = random.nextDouble(),
      phase = random.nextDouble(),
      speed = 0.6 + random.nextDouble() * 1.4,
      sway = 0.4 + random.nextDouble() * 1.6,
      size = 0.6 + random.nextDouble() * 0.9;

  final double x;
  final double y;
  final double phase;
  final double speed;
  final double sway;
  final double size;
}

// ---------------------------------------------------------------------------
// Adornos animados en las esquinas (no tapan los toques).
// ---------------------------------------------------------------------------

class GhostThemeOrnaments extends StatefulWidget {
  const GhostThemeOrnaments({required this.theme, super.key});

  final GhostVisualTheme theme;

  @override
  State<GhostThemeOrnaments> createState() => _GhostThemeOrnamentsState();
}

class _GhostThemeOrnamentsState extends State<GhostThemeOrnaments>
    with SingleTickerProviderStateMixin, _ThrottledClockMixin {
  @override
  void initState() {
    super.initState();
    startClock();
  }

  @override
  void dispose() {
    stopClock();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final roomy = constraints.maxWidth >= 900 && constraints.maxHeight >= 700;
          return Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _OrnamentPainter(theme, clock, roomy: roomy),
                  ),
                ),
              ),
              // En PC ya no sale el fantasmita flotando (tapaba Inicio).
              if (roomy && !GhostVisualThemeNotifier._isDesktopPlatform)
                Positioned(
                  left: 52,
                  bottom: 118,
                  child: _Mascot(theme: theme, clock: clock),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Mascot extends StatelessWidget {
  const _Mascot({required this.theme, required this.clock});

  final GhostVisualTheme theme;
  final _ThemeClock clock;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: clock,
      builder: (context, child) {
        final t = clock.seconds;
        final bob = math.sin(t * 2.2) * 6;
        return Transform.translate(
          offset: Offset(0, bob),
          child: Transform.rotate(angle: math.sin(t * 1.4) * 0.06, child: child),
        );
      },
      child: SizedBox.square(
        dimension: 116,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _MascotFramePainter(theme, clock)),
            ),
            GhostAppLogo(
              size: 70,
              fallbackAsset: theme == GhostVisualTheme.metal
                  ? 'assets/themes/skull.png'
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _MascotFramePainter extends CustomPainter {
  _MascotFramePainter(this.theme, this.clock) : super(repaint: clock);

  final GhostVisualTheme theme;
  final _ThemeClock clock;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final t = clock.seconds;
    switch (theme) {
      case GhostVisualTheme.metal:
        // Engrane girando.
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(t * 0.35);
        final gear = Path();
        const teeth = 12;
        for (var i = 0; i < teeth * 2; i += 1) {
          final angle = i * math.pi / teeth;
          final radius = i.isEven ? 56.0 : 48.0;
          final point = Offset(math.cos(angle) * radius, math.sin(angle) * radius);
          if (i == 0) {
            gear.moveTo(point.dx, point.dy);
          } else {
            gear.lineTo(point.dx, point.dy);
          }
        }
        gear.close();
        canvas.drawPath(
          gear,
          Paint()
            ..shader = const RadialGradient(
              colors: [Color(0xFF8A6B4A), Color(0xFF4A3426)],
            ).createShader(Rect.fromCircle(center: Offset.zero, radius: 56)),
        );
        canvas.drawCircle(Offset.zero, 40, Paint()..color = const Color(0xFF1A1512));
        for (var i = 0; i < 6; i += 1) {
          final angle = i * math.pi / 3;
          paintRivet(canvas, Offset(math.cos(angle) * 46, math.sin(angle) * 46), 3);
        }
        canvas.restore();
      case GhostVisualTheme.comic:
        final ink = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = const Color(0xFF1C1B19);
        canvas.drawCircle(center, 46, Paint()..color = const Color(0xFFFFE27A));
        canvas.drawPath(sketchCircle(center, 46, 3), ink);
        // Rayitas de movimiento.
        final wiggle = math.sin(t * 4) * 2;
        for (final side in [-1.0, 1.0]) {
          for (var i = 0; i < 3; i += 1) {
            final r = 54.0 + i * 7 + wiggle;
            canvas.drawArc(
              Rect.fromCircle(center: center, radius: r),
              side < 0 ? math.pi * 0.85 : -math.pi * 0.15,
              math.pi * 0.3,
              false,
              ink..strokeWidth = 1.6,
            );
          }
        }
      case GhostVisualTheme.emerald:
        final pulse = (math.sin(t * 2) + 1) / 2;
        canvas.drawCircle(
          center,
          58,
          Paint()
            ..shader = RadialGradient(
              colors: [
                const Color(0xFF2FD99A).withValues(alpha: 0.35 + pulse * 0.25),
                const Color(0x00FF6FB5),
              ],
            ).createShader(Rect.fromCircle(center: center, radius: 58)),
        );
        canvas.drawCircle(
          center,
          44,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..shader = const SweepGradient(
              colors: [Color(0xFFE9C46A), Color(0xFFB8862F), Color(0xFFFFE7A6), Color(0xFFE9C46A)],
            ).createShader(Rect.fromCircle(center: center, radius: 44)),
        );
        final sparkle = Paint()..color = const Color(0xFFFFE3A0).withValues(alpha: 0.9);
        for (var i = 0; i < 4; i += 1) {
          final angle = t * 0.8 + i * math.pi / 2;
          paintSparkle(
            canvas,
            center + Offset(math.cos(angle) * 54, math.sin(angle) * 54),
            5 + pulse * 3,
            sparkle,
          );
        }
      case GhostVisualTheme.crimson:
      case GhostVisualTheme.neon:
        final pulse = (math.sin(t * 2.4) + 1) / 2;
        for (var ring = 0; ring < 3; ring += 1) {
          canvas.drawCircle(
            center,
            40.0 + ring * 7 + pulse * 3,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.2 - ring * 0.6
              ..color = theme.primary.withValues(
                alpha: (0.85 - ring * 0.28) * (0.6 + 0.4 * pulse),
              ),
          );
        }
      case GhostVisualTheme.pixel:
        paintPixelMascotFrame(canvas, center, t);
      case GhostVisualTheme.ghostBall:
        paintPowerMascotFrame(canvas, center, t);
      case GhostVisualTheme.sunflower:
        paintSunflowerMascotFrame(canvas, center, t);
      case GhostVisualTheme.noir:
        paintNoirMascotFrame(canvas, center, t);
      case GhostVisualTheme.phantom:
        paintPhantomMascotFrame(canvas, center, t);
      case GhostVisualTheme.none:
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _MascotFramePainter oldDelegate) =>
      oldDelegate.theme != theme;
}

class _OrnamentPainter extends CustomPainter {
  _OrnamentPainter(this.theme, this.clock, {required this.roomy})
    : super(repaint: clock);

  final GhostVisualTheme theme;
  final _ThemeClock clock;
  final bool roomy;

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.seconds;
    switch (theme) {
      case GhostVisualTheme.metal:
        // Cadenas que cuelgan y se mecen en la esquina superior derecha.
        final sway = math.sin(t * 1.1) * 0.045;
        paintMetalChain(
          canvas,
          Offset(size.width - 26, -14),
          math.pi / 2 + 0.10 + sway,
          roomy ? 210 : 120,
          width: 34,
        );
        if (roomy) {
          paintMetalChain(
            canvas,
            Offset(size.width - 86, -14),
            math.pi / 2 - 0.04 - sway * 0.7,
            120,
            width: 28,
          );
        }
      case GhostVisualTheme.comic:
      case GhostVisualTheme.crimson:
      case GhostVisualTheme.neon:
        break;
      case GhostVisualTheme.emerald:
        // Estrellas colgando que se mecen.
        final gold = Paint()
          ..color = const Color(0xFFE4B95B)
          ..strokeWidth = 1.2;
        final starPaint = Paint()..color = const Color(0xFFF1CC74);
        for (var i = 0; i < 5; i += 1) {
          final x = size.width - 70.0 - i * 34;
          final length = 50.0 + (i % 3) * 30;
          final angle = math.sin(t * 1.3 + i) * 0.08;
          final end = Offset(x + math.sin(angle) * length, math.cos(angle) * length);
          canvas.drawLine(Offset(x, 0), end, gold);
          paintSparkle(canvas, end, 8 + (i % 2) * 3, starPaint);
        }
      case GhostVisualTheme.pixel:
        paintPixelOrnaments(canvas, size, t, roomy: roomy);
      case GhostVisualTheme.ghostBall:
        paintPowerOrnaments(canvas, size, t, roomy: roomy);
      case GhostVisualTheme.sunflower:
        paintSunflowerOrnaments(canvas, size, t, roomy: roomy);
      case GhostVisualTheme.noir:
        break;
      case GhostVisualTheme.phantom:
        paintPhantomOrnaments(canvas, size, t, roomy: roomy);
      case GhostVisualTheme.none:
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _OrnamentPainter oldDelegate) =>
      oldDelegate.theme != theme || oldDelegate.roomy != roomy;
}

// ---------------------------------------------------------------------------
// Marco temático para la carátula grande del reproductor.
// ---------------------------------------------------------------------------

/// true mientras el Canvas o el video de YouTube se está viendo a pantalla
/// completa (lo actualiza GhostClipVideo).
final ValueNotifier<bool> ghostCanvasShowing = ValueNotifier<bool>(false);

class GhostArtworkFrame extends ConsumerWidget {
  const GhostArtworkFrame({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(ghostVisualThemeProvider);
    return ValueListenableBuilder<bool>(
      valueListenable: ghostCanvasShowing,
      builder: (context, showing, _) => AnimatedOpacity(
        // Con el Canvas/Video de YouTube a pantalla completa la portada se
        // esconde. Vuelve si el video no carga o se traba.
        opacity: showing ? 0 : 1,
        duration: const Duration(milliseconds: 380),
        child: IgnorePointer(ignoring: showing, child: _framed(theme)),
      ),
    );
  }

  Widget _framed(GhostVisualTheme theme) {
    // La portada siempre lleva el marco del tema (el Canvas ahora va a
    // pantalla completa detrás, no dentro de la portada).
    if (!theme.isActive) return child;
    final framed = Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: _ArtworkFramePainter(theme)),
          ),
        ),
      ],
    );
    if (theme == GhostVisualTheme.comic) {
      return Transform.rotate(angle: -0.012, child: framed);
    }
    return framed;
  }
}

class _ArtworkFramePainter extends CustomPainter {
  _ArtworkFramePainter(this.theme) : super(repaint: GhostImages.revision);

  final GhostVisualTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final border = (size.shortestSide * 0.035).clamp(6.0, 16.0);
    switch (theme) {
      case GhostVisualTheme.metal:
        paintMetalFrame(canvas, rect, border * 1.5);
      case GhostVisualTheme.comic:
        final path = Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect)
          ..addRect(rect.deflate(border));
        canvas.drawPath(path, Paint()..color = const Color(0xFFFDFBF6));
        final ink = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = const Color(0xFF1C1B19)
          ..strokeCap = StrokeCap.round;
        canvas.drawPath(sketchRect(rect.deflate(1), 5), ink);
        canvas.drawPath(sketchRect(rect.deflate(border), 9), ink..strokeWidth = 1.4);
      case GhostVisualTheme.emerald:
        final path = Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect)
          ..addRect(rect.deflate(border));
        canvas.drawPath(
          path,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFFFE7A6), Color(0xFFB8862F), Color(0xFFE9C46A), Color(0xFF8C6420)],
            ).createShader(rect),
        );
        canvas.drawRect(
          rect.deflate(border + 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = const Color(0xFFFF6FB5),
        );
        paintGoldCorners(canvas, rect.deflate(border * 0.2), border * 3.2);
        final gem = Paint();
        for (final point in [rect.topCenter, rect.bottomCenter]) {
          final dy = point.dy == 0 ? border / 2 : -border / 2;
          final center = point + Offset(0, dy);
          gem.color = const Color(0xFF2FD99A);
          canvas.drawPath(_diamond(center, border * 0.9), gem);
        }
        for (final point in [rect.centerLeft, rect.centerRight]) {
          final dx = point.dx == 0 ? border / 2 : -border / 2;
          gem.color = const Color(0xFFFF6FB5);
          canvas.drawPath(_diamond(point + Offset(dx, 0), border * 0.8), gem);
        }
      case GhostVisualTheme.crimson:
      case GhostVisualTheme.neon:
        canvas.drawRect(
          rect.deflate(1),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = theme.primary,
        );
        canvas.drawRect(
          rect.inflate(3),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6
            ..color = theme.primary.withValues(alpha: 0.22),
        );
      case GhostVisualTheme.pixel:
        paintPixelArtworkFrame(canvas, rect, border);
      case GhostVisualTheme.ghostBall:
        paintPowerArtworkFrame(canvas, rect, border);
      case GhostVisualTheme.sunflower:
        paintSunflowerArtworkFrame(canvas, rect, border);
      case GhostVisualTheme.noir:
        paintNoirArtworkFrame(canvas, rect, border);
      case GhostVisualTheme.phantom:
        paintPhantomArtworkFrame(canvas, rect, border);
      case GhostVisualTheme.none:
        break;
    }
  }

  Path _diamond(Offset c, double r) => Path()
    ..moveTo(c.dx, c.dy - r)
    ..lineTo(c.dx + r * 0.7, c.dy)
    ..lineTo(c.dx, c.dy + r)
    ..lineTo(c.dx - r * 0.7, c.dy)
    ..close();

  @override
  bool shouldRepaint(covariant _ArtworkFramePainter oldDelegate) =>
      oldDelegate.theme != theme;
}

// ---------------------------------------------------------------------------
// Utilidades de dibujo.
// ---------------------------------------------------------------------------

void paintRivet(Canvas canvas, Offset center, double radius) {
  canvas.drawCircle(
    center + const Offset(0.8, 1.2),
    radius,
    Paint()..color = const Color(0x99000000),
  );
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.4, -0.4),
        colors: const [Color(0xFFC9B8A6), Color(0xFF5E4A3B)],
      ).createShader(Rect.fromCircle(center: center, radius: radius)),
  );
}

void paintSparkle(Canvas canvas, Offset center, double radius, Paint paint) {
  final path = Path()
    ..moveTo(center.dx, center.dy - radius)
    ..quadraticBezierTo(center.dx, center.dy, center.dx + radius, center.dy)
    ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + radius)
    ..quadraticBezierTo(center.dx, center.dy, center.dx - radius, center.dy)
    ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - radius)
    ..close();
  canvas.drawPath(path, paint);
}

void paintGoldCorners(Canvas canvas, Rect rect, double size) {
  final gold = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.2
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xFFE4B95B);
  final thin = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.1
    ..color = const Color(0xCCE4B95B);
  for (final corner in [
    (rect.topLeft, 1.0, 1.0),
    (rect.topRight, -1.0, 1.0),
    (rect.bottomLeft, 1.0, -1.0),
    (rect.bottomRight, -1.0, -1.0),
  ]) {
    final origin = corner.$1;
    final sx = corner.$2;
    final sy = corner.$3;
    final path = Path()
      ..moveTo(origin.dx, origin.dy + sy * size)
      ..lineTo(origin.dx, origin.dy)
      ..lineTo(origin.dx + sx * size, origin.dy);
    canvas.drawPath(path, gold);
    final curl = Path()
      ..moveTo(origin.dx + sx * size * 0.15, origin.dy + sy * size * 0.75)
      ..quadraticBezierTo(
        origin.dx + sx * size * 0.15,
        origin.dy + sy * size * 0.15,
        origin.dx + sx * size * 0.75,
        origin.dy + sy * size * 0.15,
      );
    canvas.drawPath(curl, thin);
    canvas.drawCircle(
      origin + Offset(sx * size * 0.3, sy * size * 0.3),
      size * 0.06,
      Paint()..color = const Color(0xFFE4B95B),
    );
  }
}

/// Rectángulo con trazo "a mano": líneas ligeramente temblorosas.
Path sketchRect(Rect rect, int seed) {
  final random = math.Random(seed);
  double jitter() => (random.nextDouble() - 0.5) * 2.2;
  final path = Path();
  final corners = [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft, rect.topLeft];
  path.moveTo(corners.first.dx + jitter(), corners.first.dy + jitter());
  for (var i = 1; i < corners.length; i += 1) {
    final from = corners[i - 1];
    final to = corners[i];
    const steps = 6;
    for (var s = 1; s <= steps; s += 1) {
      final point = Offset.lerp(from, to, s / steps)!;
      path.lineTo(point.dx + jitter(), point.dy + jitter());
    }
  }
  return path;
}

Path sketchCircle(Offset center, double radius, int seed) {
  final random = math.Random(seed);
  final path = Path();
  const steps = 40;
  for (var i = 0; i <= steps + 2; i += 1) {
    final angle = i * 2 * math.pi / steps;
    final r = radius + (random.nextDouble() - 0.5) * 2.4;
    final point = center + Offset(math.cos(angle) * r, math.sin(angle) * r);
    if (i == 0) {
      path.moveTo(point.dx, point.dy);
    } else {
      path.lineTo(point.dx, point.dy);
    }
  }
  return path;
}

/// Portada con el marco del tema activo (para el reproductor de la pantalla
/// de bloqueo y la notificación). Devuelve PNG o null si no hay tema.
Future<Uint8List?> ghostFramedArtworkPng(Uint8List encoded) async {
  final theme = GhostVisualThemeNotifier.current;
  if (!theme.isActive) return null;
  try {
    final codec = await ui.instantiateImageCodec(encoded);
    final frame = await codec.getNextFrame();
    final source = frame.image;
    final size = Size(source.width.toDouble(), source.height.toDouble());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImage(source, Offset.zero, Paint());
    _ArtworkFramePainter(theme).paint(canvas, size);
    final picture = recorder.endRecording();
    final framed = await picture.toImage(source.width, source.height);
    final data = await framed.toByteData(format: ui.ImageByteFormat.png);
    source.dispose();
    framed.dispose();
    return data?.buffer.asUint8List();
  } on Object {
    return null;
  }
}

/// Esconde lo que tenga adentro (portadas) mientras el Canvas o el video de
/// YouTube se está viendo a pantalla completa. Vuelve si el video se traba.
class GhostCanvasHide extends StatelessWidget {
  const GhostCanvasHide({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ghostCanvasShowing,
      builder: (context, showing, _) => AnimatedOpacity(
        opacity: showing ? 0 : 1,
        duration: const Duration(milliseconds: 380),
        child: IgnorePointer(ignoring: showing, child: child),
      ),
    );
  }
}
