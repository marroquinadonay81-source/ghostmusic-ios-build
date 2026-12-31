import 'dart:io';
import 'features/sound/ghost_shared_playlists.dart';
import 'features/sound/ghost_discord.dart';
import 'features/sound/ghost_license.dart';
import 'features/sound/ghost_sound.dart';
import 'features/sound/ghost_ios_audio.dart';
import 'features/themes/ghost_aether.dart';
import 'features/sound/ghost_silence.dart';
import 'core/performance/performance_guard.dart';
import 'core/stability/crash_guard.dart';
import 'features/themes/ghost_themes.dart';
import 'features/personalize/ghost_my_theme.dart';
import 'dart:ui' show PlatformDispatcher;
import 'features/ai/ghost_dj.dart';
import 'features/sound/ghost_mix_it.dart';
import 'features/sound/ghost_auto_downloads.dart';
import 'features/sound/ghost_android_auto.dart';
import 'features/sound/ghost_siri.dart';
import 'features/sound/ghost_tv.dart';
import 'features/sound/ghost_lyrics_live.dart';
import 'features/sound/ghost_usb_dac.dart';
import 'features/sound/ghost_video_choice.dart';
import 'features/sound/ghost_song_tuning.dart';
import 'features/sound/ghost_mini_window.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'core/utils/image_source.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/constants/app_constants.dart';
import 'features/personalize/ghost_whats_new.dart';
import 'features/sound/ghost_handoff.dart';
import 'features/sound/ghost_offline.dart';
import 'core/platform/app_platform.dart';
import 'core/startup/app_startup_coordinator.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/liquid_glass_surface.dart';
import 'core/widgets/desktop_window_shortcuts.dart';
import 'features/music/presentation/widgets/ghost_downloads_indicator.dart';
import 'features/music/presentation/pages/home_page.dart';
import 'features/music/presentation/providers/music_providers.dart';
import 'services/player/notification_artwork_service.dart';
import 'services/player/artwork_video_rendering.dart';
import 'services/media_session/audio_service_desktop_media_session.dart';

void main() {
  runZonedGuarded(
    () {
      launchGhostMusicApp();
    },
    (error, stack) => CrashGuard.instance.record(error, stack),
  );
}

typedef AppStartupScheduler = void Function(VoidCallback callback);

@visibleForTesting
Set<OptionalStartupService> startupServicesForPlatform({
  required AppPlatformType platform,
  bool? initializeAndroidServices,
}) {
  if (initializeAndroidServices != null) {
    return initializeAndroidServices
        ? const <OptionalStartupService>{
            OptionalStartupService.notificationArtwork,
            OptionalStartupService.audioService,
          }
        : const <OptionalStartupService>{};
  }
  return switch (platform) {
    AppPlatformType.android => const <OptionalStartupService>{
      OptionalStartupService.notificationArtwork,
      OptionalStartupService.audioService,
    },
    AppPlatformType.ios => const <OptionalStartupService>{
      OptionalStartupService.notificationArtwork,
      OptionalStartupService.audioService,
    },
    _ => const <OptionalStartupService>{},
  };
}

void _scheduleStartupAfterFirstFrame(VoidCallback callback) {
  WidgetsBinding.instance.addPostFrameCallback((_) => callback());
}

@visibleForTesting
AppStartupCoordinator launchGhostMusicApp({
  bool? initializeAndroidServices,
  OptionalStartupOperation? initializeNotificationArtwork,
  OptionalStartupOperation? initializeAudioService,
  void Function(Widget application)? runApplication,
  AppStartupScheduler? scheduleStartup,
}) {
  WidgetsFlutterBinding.ensureInitialized();
  GhostLog.install();
  GhostProxy.install();
  unawaited(GhostSoundSettings.instance.load());
  unawaited(GhostLicenseService.instance.init());
  unawaited(GhostIosAudio.ensureMusicSession());
  if (Platform.isIOS) {
    unawaited(
      getApplicationDocumentsDirectory().then(
        (docs) => setIosContainerRoot(docs.parent.path),
        onError: (_) {},
      ),
    );
  }
  unawaited(GhostAetherPrefs.load());
  // GhostMusic: registra errores en vez de dejar que tumben la app.
  final previousFlutterErrorHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    CrashGuard.instance.record(details.exception, details.stack);
    previousFlutterErrorHandler?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    CrashGuard.instance.record(error, stack);
    return true;
  };
  unawaited(PerformanceGuard.init());
  unawaited(CrashGuard.instance.init());
  configureArtworkVideoRendering();
  // Keep artwork memory bounded across long sessions with many searches and
  // queue transitions. The default Flutter image cache allows 100 MiB and
  // 1,000 entries, which is excessive for music thumbnails.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 100;
  imageCache.maximumSizeBytes = 48 * 1024 * 1024;
  if (AppPlatform.isDesktop) {
    // En computadora hay memoria de sobra: una caché más grande evita volver
    // a decodificar carátulas al desplazarse (eso causaba tirones).
    imageCache.maximumSize = 600;
    imageCache.maximumSizeBytes = 220 * 1024 * 1024;
  }
  void applyLiteImageBudget() {
    if (PerformanceGuard.lite.value && !AppPlatform.isDesktop) {
      imageCache.maximumSize = 60;
      imageCache.maximumSizeBytes = 28 * 1024 * 1024;
      imageCache.clear();
    }
  }

  applyLiteImageBudget();
  PerformanceGuard.lite.addListener(applyLiteImageBudget);
  // Begin compiling the optional Impeller lens before Liquid Glass surfaces
  // mount. Unsupported desktop renderers keep the portable fallback.
  unawaited(LiquidGlassSurface.warmUp());
  final startupServices = startupServicesForPlatform(
    platform: AppPlatform.current,
    initializeAndroidServices: initializeAndroidServices,
  );
  final startup = AppStartupCoordinator(
    operations: <OptionalStartupService, OptionalStartupOperation>{
      if (startupServices.contains(OptionalStartupService.notificationArtwork))
        OptionalStartupService.notificationArtwork:
            initializeNotificationArtwork ??
            NotificationArtworkService.instance.initialize,
      if (startupServices.contains(OptionalStartupService.audioService))
        OptionalStartupService.audioService:
            initializeAudioService ??
            AudioServiceDesktopMediaSession.ensureInitialized,
    },
  );

  // The UI is intentionally mounted before optional mobile integrations are
  // attempted. Transient failures retry in the background with a bounded
  // backoff, without trapping the user on a blank launch screen.
  (runApplication ?? runApp)(
    const ProviderScope(
      child: _LocalArtworkMaintenance(
        // Avisa si hay una versión nueva en los Releases de GitHub.
        child: GhostMusicApp(checkForUpdatesOnStartup: true),
      ),
    ),
  );
  (scheduleStartup ?? _scheduleStartupAfterFirstFrame)(() {
    unawaited(startup.initialize());
  });
  return startup;
}

/// Runs non-blocking library maintenance only for the production app shell.
/// Widget tests that mount [GhostMusicApp] directly remain deterministic.
class _LocalArtworkMaintenance extends ConsumerStatefulWidget {
  const _LocalArtworkMaintenance({required this.child});

  final Widget child;

  @override
  ConsumerState<_LocalArtworkMaintenance> createState() =>
      _LocalArtworkMaintenanceState();
}

class _LocalArtworkMaintenanceState
    extends ConsumerState<_LocalArtworkMaintenance>
    with WidgetsBindingObserver {
  static const _resumeRepairCooldown = Duration(seconds: 30);

  Future<void>? _repairInFlight;
  DateTime? _lastRepairStartedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _requestArtworkRepair(force: true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      // A legacy download may have started while offline or before artwork
      // persistence existed. Resuming gives the cache/network repair another
      // chance without touching its already downloaded audio.
      _requestArtworkRepair();
    }
  }

  void _requestArtworkRepair({bool force = false}) {
    if (_repairInFlight != null) {
      return;
    }
    final now = DateTime.now();
    final previousStart = _lastRepairStartedAt;
    if (!force &&
        previousStart != null &&
        now.difference(previousStart) < _resumeRepairCooldown) {
      return;
    }
    _lastRepairStartedAt = now;
    late final Future<void> repair;
    repair = _repairStoredArtwork().whenComplete(() {
      if (identical(_repairInFlight, repair)) {
        _repairInFlight = null;
      }
    });
    _repairInFlight = repair;
    unawaited(repair);
  }

  Future<void> _repairStoredArtwork() async {
    try {
      // Android may first rewrite managed-media paths during reconciliation.
      // Repair only after those paths are stable.
      await ref.read(localLibraryReconciliationProvider.future);
      final tracks = await ref.read(libraryRepositoryProvider).getLocalTracks();
      await ref
          .read(localTrackDownloadHelperProvider)
          .repairStoredArtwork(tracks);
    } catch (error, stackTrace) {
      debugPrint('Stored artwork repair failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class GhostMusicApp extends ConsumerWidget {
  const GhostMusicApp({this.checkForUpdatesOnStartup = false, super.key});

  final bool checkForUpdatesOnStartup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(desktopMediaSessionProvider);
    ref.watch(homeScreenWidgetSyncProvider);
    // Ghost AI: mantiene vivo el modo locutor en toda la app.
    ref.watch(ghostDjProvider);
    // Sonido por canción: velocidad, tono y ecualizador guardados.
    ref.watch(ghostSongTuningProvider);
    ref.watch(ghostMixItProvider);
    ref.watch(ghostUsbDacProvider);
    ref.watch(ghostVideoChoiceProvider);
    ref.watch(ghostLyricsLiveProvider);
    ref.watch(ghostAutoDownloadsProvider);
    ref.watch(ghostAndroidAutoProvider);
    ref.watch(ghostSiriProvider);
    final liteMode = ref.watch(performanceLiteProvider);
    // GhostMusic: temas visuales (Metálica, Cómic, Esmeralda).
    final ghostTheme = ref.watch(ghostVisualThemeProvider);
    // GhostMusic: "Mi tema" (colores propios) cuando no hay tema puesto.
    final myTheme = ref.watch(ghostMyThemeProvider);
    final useMyColors = myTheme.colorsOn && !ghostTheme.isActive;
    // Keep the per-track lyrics offset synchronized even while its route is
    // closed, without rebuilding the app when the offset itself changes.
    ref.watch(lyricsOffsetControllerProvider.select((_) => null));
    final appearance = ref.watch(
      settingsControllerProvider.select((settings) {
        final value = settings.value;
        return (
          language: value?.language ?? AppLanguage.spanish,
          accent: value?.accent ?? AppAccent.lavender,
          surfaceBackgroundMode:
              value?.surfaceBackgroundMode ?? SurfaceBackgroundMode.liquidGlass,
          playerFont: value?.playerFont ?? defaultPlayerFont,
          themeMode: value?.themeMode.materialMode ?? ThemeMode.dark,
        );
      }),
    );
    final language = appearance.language;
    final accent = switch (ghostTheme) {
      GhostVisualTheme.metal => AppAccent.orange,
      GhostVisualTheme.comic => AppAccent.red,
      GhostVisualTheme.emerald => AppAccent.mint,
      GhostVisualTheme.crimson => AppAccent.red,
      GhostVisualTheme.neon => AppAccent.green,
      GhostVisualTheme.pixel => AppAccent.red,
      GhostVisualTheme.ghostBall => AppAccent.orange,
      GhostVisualTheme.sunflower => AppAccent.yellow,
      GhostVisualTheme.noir => AppAccent.white,
      GhostVisualTheme.phantom => AppAccent.mint,
      GhostVisualTheme.none => appearance.accent,
    };
    // En equipos lentos el Liquid Glass se cambia por superficies simples.
    // Los temas también usan superficies transparentes para lucir su fondo.
    final surfaceBackgroundMode = ghostTheme.isActive
        ? SurfaceBackgroundMode.transparent
        : liteMode &&
              appearance.surfaceBackgroundMode ==
                  SurfaceBackgroundMode.liquidGlass
        ? SurfaceBackgroundMode.transparent
        : appearance.surfaceBackgroundMode;
    final playerFont = appearance.playerFont;
    final themeMode = ghostTheme.isActive
        ? (ghostTheme.isDark ? ThemeMode.dark : ThemeMode.light)
        : useMyColors
        ? (myTheme.isDark ? ThemeMode.dark : ThemeMode.light)
        : appearance.themeMode;
    final isDesktop = AppPlatform.isDesktop;
    final iconButtonSize = isDesktop ? 52.0 : 48.0;
    final textButtonHeight = isDesktop ? 52.0 : 48.0;

    return MaterialApp(
      navigatorKey: GhostTv.navigatorKey,
      debugShowCheckedModeBanner: false,
      title: AppConstants.appName,
      locale: Locale(language.code),
      supportedLocales: const [
        Locale('es'),
        Locale('en'),
        Locale('pt'),
        Locale('fr'),
        Locale('ko'),
        Locale('zh'),
        Locale('ja'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: themeMode,
      theme: applyGhostMyTheme(applyGhostVisualTheme(
        _buildLightTheme(
          accent: accent,
          surfaceBackgroundMode: surfaceBackgroundMode,
          playerFont: playerFont,
          isDesktop: isDesktop,
          iconButtonSize: iconButtonSize,
          textButtonHeight: textButtonHeight,
        ),
        ghostTheme,
        userFont: playerFont.fontFamily,
      ), useMyColors ? myTheme : const GhostMyTheme()),
      darkTheme: applyGhostMyTheme(applyGhostVisualTheme(
        _buildDarkTheme(
          accent: accent,
          surfaceBackgroundMode: surfaceBackgroundMode,
          playerFont: playerFont,
          isDesktop: isDesktop,
          iconButtonSize: iconButtonSize,
          textButtonHeight: textButtonHeight,
        ),
        ghostTheme,
        userFont: playerFont.fontFamily,
      ), useMyColors ? myTheme : const GhostMyTheme()),
      builder: (context, child) => GhostTvRemote(
        child: GhostDiscordBridge(
        child: GhostSharedPlaylistSync(
        child: GhostSilenceSkipper(
        child: GhostOfflinePrefetcher(
        child: GhostHandoff(
        child: DesktopWindowShortcuts(
          // PC: mini reproductor flotante, encima de las demás aplicaciones.
          child: GhostMiniWindowHost(
            child: GhostDownloadsIndicator(
              child: ScrollNotificationObserver(
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        ),
        ),
        ),
        ),
        ),
      ),
      ),
      home: GhostWhatsNewGate(
        child: HomePage(checkForUpdatesOnStartup: checkForUpdatesOnStartup),
      ),
    );
  }
}

ThemeData _buildDarkTheme({
  required AppAccent accent,
  required SurfaceBackgroundMode surfaceBackgroundMode,
  required PlayerFont playerFont,
  required bool isDesktop,
  required double iconButtonSize,
  required double textButtonHeight,
}) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent.seedColor,
        brightness: Brightness.dark,
      ).copyWith(
        surface: const Color(0xFF0A0A12),
        surfaceContainerHighest: const Color(0xFF181826),
        primary: accent.seedColor,
        primaryContainer: accent.darkColor,
        secondary: accent.darkColor,
        tertiary: accent.seedColor,
      );
  final menuIcon = Color.alphaBlend(
    accent.seedColor.withValues(alpha: 0.62),
    AppColors.menuForeground,
  );
  final menuForeground = Color.alphaBlend(
    accent.seedColor.withValues(alpha: 0.04),
    Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily:
        playerFont.fontFamily ?? (AppPlatform.isLinux ? 'Roboto' : null),
    fontFamilyFallback: AppPlatform.isLinux && playerFont == PlayerFont.current
        ? const []
        : null,
    brightness: Brightness.dark,
    colorScheme: scheme,
    extensions: [
      AppAccentTheme.fromAccent(accent),
      AppSurfaceTheme(backgroundMode: surfaceBackgroundMode),
    ],
    scaffoldBackgroundColor: const Color(0xFF05050B),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: const Color(0xFF07070E),
      indicatorColor: accent.darkColor.withValues(alpha: 0.34),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xFF07070E),
      indicatorColor: accent.darkColor.withValues(alpha: 0.34),
    ),
    cardTheme: CardThemeData(
      color: Color.alphaBlend(
        accent.seedColor.withValues(alpha: 0.055),
        scheme.surface,
      ).withValues(alpha: 0.72),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: Color.alphaBlend(
            accent.seedColor.withValues(alpha: 0.18),
            scheme.outlineVariant,
          ).withValues(alpha: 0.78),
        ),
      ),
    ),
    segmentedButtonTheme: _segmentedButtonTheme(accent, scheme),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.dialogSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      barrierColor: AppColors.dialogBarrierForTheme(
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      shadowColor: const Color(0xB8000000),
      elevation: 18,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(
          color: AppColors.dialogBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.menuBackgroundForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0xB3000000),
      elevation: 14,
      textStyle: TextStyle(color: menuForeground, fontWeight: FontWeight.w600),
      iconColor: menuIcon,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: AppColors.menuBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.inputSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
    iconButtonTheme: _iconButtonTheme(iconButtonSize),
    filledButtonTheme: _filledButtonTheme(isDesktop, textButtonHeight),
    textButtonTheme: _textButtonTheme(isDesktop, textButtonHeight),
  );
}

ThemeData _buildLightTheme({
  required AppAccent accent,
  required SurfaceBackgroundMode surfaceBackgroundMode,
  required PlayerFont playerFont,
  required bool isDesktop,
  required double iconButtonSize,
  required double textButtonHeight,
}) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent.seedColor,
        brightness: Brightness.light,
      ).copyWith(
        primary: accent.darkColor,
        primaryContainer: accent.seedColor.withValues(alpha: 0.18),
        secondary: accent.darkColor,
        tertiary: accent.seedColor,
        // Claro es blanco de verdad; el color va en botones y detalles.
        surface: Colors.white,
      );
  final menuForeground = Color.alphaBlend(
    accent.darkColor.withValues(alpha: 0.12),
    scheme.onSurface,
  );
  final menuIcon = Color.alphaBlend(
    accent.darkColor.withValues(alpha: 0.72),
    scheme.onSurface,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily:
        playerFont.fontFamily ?? (AppPlatform.isLinux ? 'Roboto' : null),
    fontFamilyFallback: AppPlatform.isLinux && playerFont == PlayerFont.current
        ? const []
        : null,
    brightness: Brightness.light,
    colorScheme: scheme,
    extensions: [
      AppAccentTheme.fromAccent(accent),
      AppSurfaceTheme(backgroundMode: surfaceBackgroundMode),
    ],
    scaffoldBackgroundColor: Colors.white,
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.white,
      indicatorColor: accent.seedColor.withValues(alpha: 0.21),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: accent.seedColor.withValues(alpha: 0.21),
    ),
    cardTheme: CardThemeData(
      color: Color.alphaBlend(
        accent.seedColor.withValues(alpha: 0.055),
        scheme.surface,
      ).withValues(alpha: 0.72),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: Color.alphaBlend(
            accent.seedColor.withValues(alpha: 0.18),
            scheme.outlineVariant,
          ).withValues(alpha: 0.78),
        ),
      ),
    ),
    segmentedButtonTheme: _segmentedButtonTheme(accent, scheme),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.dialogSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      barrierColor: AppColors.dialogBarrierForTheme(
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      shadowColor: const Color(0x40000000),
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(
          color: AppColors.dialogBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.menuBackgroundForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0x40000000),
      elevation: 8,
      textStyle: TextStyle(color: menuForeground, fontWeight: FontWeight.w600),
      iconColor: menuIcon,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: AppColors.menuBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.inputSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
    ),
    iconButtonTheme: _iconButtonTheme(iconButtonSize),
    filledButtonTheme: _filledButtonTheme(isDesktop, textButtonHeight),
    textButtonTheme: _textButtonTheme(isDesktop, textButtonHeight),
  );
}

IconButtonThemeData _iconButtonTheme(double size) {
  return IconButtonThemeData(
    style: ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.square(size)),
      tapTargetSize: MaterialTapTargetSize.padded,
      padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
    ),
  );
}

FilledButtonThemeData _filledButtonTheme(bool isDesktop, double height) {
  return FilledButtonThemeData(
    style: ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, height)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: isDesktop ? 20 : 16),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
  );
}

TextButtonThemeData _textButtonTheme(bool isDesktop, double height) {
  return TextButtonThemeData(
    style: ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, height)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: isDesktop ? 18 : 14),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
  );
}

SegmentedButtonThemeData _segmentedButtonTheme(
  AppAccent accent,
  ColorScheme scheme,
) {
  final selectedBorder = scheme.brightness == Brightness.dark
      ? accent.seedColor
      : accent.darkColor;
  return SegmentedButtonThemeData(
    style: ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (!states.contains(WidgetState.selected)) {
          return null;
        }
        return accent.seedColor.withValues(alpha: 0.22);
      }),
      side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
        if (!states.contains(WidgetState.selected)) {
          return null;
        }
        return BorderSide(
          color: selectedBorder.withValues(alpha: 0.66),
          width: 1.2,
        );
      }),
    ),
  );
}
