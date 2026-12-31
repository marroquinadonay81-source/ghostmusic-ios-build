import '../../../sound/ghost_auto_downloads.dart';
import '../../../sound/ghost_library_transfer.dart';
import '../../../sound/ghost_link.dart';
import '../../../sound/ghost_devices.dart';
import '../../../sound/ghost_player_studio.dart';
import '../../../sound/ghost_tv.dart';
import '../../../sound/ghost_sound_widgets.dart';
import '../../../sound/ghost_spotify.dart';
import '../../../sound/ghost_discord.dart';
import '../../../themes/ghost_player_gallery.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dialog.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../platform_channels/android_file_export_channel.dart';
import '../../../../platform_channels/android_supported_links_settings_channel.dart';
import '../../../../platform_channels/ios_file_export_channel.dart';
import '../../../../services/app_update/github_release_checker.dart';
import '../../../../services/live/tiktok_live_command_service.dart';
import '../../../../services/storage/library_csv_service.dart';
import '../providers/live_overlay_controller.dart';
import '../providers/music_providers.dart';
import '../providers/youtube_music_auth_controller.dart';
import '../../../personalize/ghost_app_icon.dart';
import '../../../personalize/ghost_profile.dart';
import '../../../personalize/ghost_settings_home.dart';
import '../../../personalize/ghost_settings_kit.dart';
import '../../../personalize/ghost_settings_pickers.dart';
import '../../../personalize/ghost_whats_new.dart' show showGhostWhatsNew;
import '../../../sound/ghost_offline.dart' show showGhostDiagnostics;
import '../../../themes/ghost_aether.dart'
    show GhostAetherPrefs, GhostLyricsStyle, GhostLyricsStylePicker;
import '../../../themes/ghost_player_controls.dart' show showGhostControlsEditor;
import '../../../personalize/ghost_recap.dart';
import '../../../personalize/ghost_screen_awake.dart';
import '../../../sound/ghost_audio_lab.dart';
import '../../../sound/ghost_audio_lab_page.dart';
import '../../../sound/ghost_import_hub.dart';
import '../../../sound/ghost_listen_together.dart';
import '../../../sound/ghost_autoplay.dart';
import '../../../sound/ghost_sleep_timer.dart';
import '../../../sound/ghost_sound.dart' show GhostSoundSettings, GhostWatchMode;
import '../../../personalize/ghost_personalize_page.dart';
import '../../../personalize/ghost_my_theme.dart';
import '../../../themes/ghost_themes.dart';
import 'app_update_dialog.dart';
import 'library_csv_import_dialog.dart';
import 'lyrics_animation_transition.dart';
import 'live_widget_style_settings.dart';
import 'scrolled_under_tab_frame.dart';
import 'youtube_music_settings_account_card.dart';

typedef DownloadDirectoryPicker =
    Future<String?> Function({String? dialogTitle, String? initialDirectory});

double _settingsContentMaxWidth(BuildContext context, double compactWidth) {
  final desktopLayout =
      AppPlatform.isDesktop &&
      Theme.of(context).platform != TargetPlatform.android;
  return desktopLayout ? double.infinity : compactWidth;
}

final downloadDirectoryPickerProvider = Provider<DownloadDirectoryPicker>((
  ref,
) {
  return ({String? dialogTitle, String? initialDirectory}) =>
      FilePicker.getDirectoryPath(
        dialogTitle: dialogTitle,
        initialDirectory: initialDirectory,
      );
});

typedef StorageImportFilePicker =
    Future<String?> Function({
      required String dialogTitle,
      required List<String> allowedExtensions,
    });

final storageImportFilePickerProvider = Provider<StorageImportFilePicker>((
  ref,
) {
  return ({
    required String dialogTitle,
    required List<String> allowedExtensions,
  }) async {
    final file = await FilePicker.pickFile(
      dialogTitle: dialogTitle,
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
      windowsOptions: const WindowsOptions(lockParentWindow: true),
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    );
    return file?.path;
  };
});

typedef AppBackgroundPhotoPicker = Future<File?> Function();

final appBackgroundPhotoPickerProvider = Provider<AppBackgroundPhotoPicker>((
  ref,
) {
  return () async {
    if (AppPlatform.isMobile) {
      final selected = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 88,
      );
      return selected == null ? null : File(selected.path);
    }
    final selected = await FilePicker.pickFile(
      type: FileType.image,
      windowsOptions: const WindowsOptions(lockParentWindow: true),
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    );
    return selected?.path == null ? null : File(selected!.path!);
  };
});

typedef SettingsExternalLauncher = Future<bool> Function(Uri url);

final settingsExternalLauncherProvider = Provider<SettingsExternalLauncher>(
  (ref) =>
      (url) => launchUrl(url, mode: LaunchMode.externalApplication),
);

typedef SettingsReleaseChecker =
    Future<AppReleaseCheckResult> Function({required String currentVersion});

final settingsReleaseCheckerProvider = Provider<SettingsReleaseChecker>((ref) {
  final checker = GitHubReleaseChecker();
  Future<AppReleaseCheckResult>? pendingCheck;
  return ({required currentVersion}) {
    return pendingCheck ??= checker
        .check(currentVersion: currentVersion)
        .whenComplete(() => pendingCheck = null);
  };
});

typedef SettingsSupportedLinksLauncher = Future<bool> Function();

typedef _TikTokCommandPermissionChanged =
    void Function(
      TikTokCommandAudience audience,
      TikTokLiveCommand command,
      bool enabled,
    );

final settingsSupportedLinksLauncherProvider =
    Provider<SettingsSupportedLinksLauncher>((ref) {
      const channel = AndroidSupportedLinksSettingsChannel();
      return channel.open;
    });

enum _SettingsRoute {
  root,
  player,
  canvas,
  downloads,
  account,
  privacy,
  general,
  appearance,
  liveWidget,
  lyrics,
  lyricsProviders,
  storage,
  live,
  about,
}

const double _settingsRootCardHorizontalPadding = 6.0;

class SettingsNavigationController extends ChangeNotifier {
  _SettingsPanelState? _state;
  bool _disposed = false;

  bool get canPop => _state?._canPop ?? false;

  bool maybePop() => _state?._popRoute() ?? false;

  void _attach(_SettingsPanelState state) {
    _state = state;
  }

  void _detach(_SettingsPanelState state) {
    if (_state == state) {
      _state = null;
    }
  }

  void _routeChanged() => _notifySafely();

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _state = null;
    super.dispose();
  }
}

class SettingsPanel extends ConsumerStatefulWidget {
  const SettingsPanel({
    this.active = true,
    this.navigationController,
    this.bottomContentPadding = 0,
    super.key,
  });

  final bool active;
  final SettingsNavigationController? navigationController;
  final double bottomContentPadding;

  @override
  ConsumerState<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends ConsumerState<SettingsPanel> {
  final _downloadPathController = TextEditingController();
  final _tiktokLiveController = TextEditingController();
  final _downloadPathFocusNode = FocusNode();
  final _tiktokLiveFocusNode = FocusNode();
  bool _backupBusy = false;
  bool _recommendationClearBusy = false;
  bool _releaseCheckBusy = false;
  _SettingsRoute _route = _SettingsRoute.root;

  @override
  void initState() {
    super.initState();
    widget.navigationController?._attach(this);
  }

  @override
  void didUpdateWidget(covariant SettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigationController != widget.navigationController) {
      oldWidget.navigationController?._detach(this);
      widget.navigationController?._attach(this);
    }
    if (!oldWidget.active && widget.active) {
      _route = _SettingsRoute.root;
    }
  }

  @override
  void dispose() {
    widget.navigationController?._detach(this);
    _downloadPathController.dispose();
    _tiktokLiveController.dispose();
    _downloadPathFocusNode.dispose();
    _tiktokLiveFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsControllerProvider);
    // Import progress can publish several updates per second. The storage
    // page only needs to know when actions must be disabled; the progress
    // dialog owns the detailed subscription below. Selecting this single bit
    // keeps the complete Settings navigator out of those progress frames.
    final csvTransferBusy = _route == _SettingsRoute.storage
        ? ref.watch(
            libraryCsvTransferControllerProvider.select(
              (transfer) => transfer.isBusy,
            ),
          )
        : false;
    final supportsTikTokLive =
        AppPlatform.supportsTikTokLive ||
        AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);
    final tiktokLive = supportsTikTokLive && _route == _SettingsRoute.live
        ? ref.watch(tiktokLiveControllerProvider)
        : null;
    final strings = ref.watch(appStringsProvider);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final transitionDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 220);

    Widget routeFrame(Widget body, {List<Widget>? rootSlivers}) {
      final header = _SettingsHeader(
        route: _route,
        title: _routeTitle(_route, strings),
        strings: strings,
        onBack: _goBack,
      );
      if (_route != _SettingsRoute.root) {
        final desktopLayout =
            AppPlatform.isDesktop &&
            Theme.of(context).platform != TargetPlatform.android;
        return ScrolledUnderTabFrame(
          surfaceKey: ValueKey('settings-detail-header-surface-${_route.name}'),
          scrollKey: ValueKey('settings-detail-scroll-${_route.name}'),
          header: header,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                12,
                appTabFirstSectionTopGap,
                12,
                widget.bottomContentPadding + 28,
              ),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: desktopLayout ? double.infinity : null,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: desktopLayout ? double.infinity : 760,
                      ),
                      child: body,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      }
      return ScrolledUnderTabFrame(
        surfaceKey: const ValueKey('settings-tab-header-surface'),
        scrollKey: const ValueKey('settings-root'),
        header: header,
        slivers:
            rootSlivers ??
            [
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: body,
                ),
              ),
            ],
      );
    }

    return settings.when(
      data: (state) {
        _syncControllers(state);
        final tiktokState = tiktokLive?.value;
        if (tiktokState != null) {
          _syncTikTokController(tiktokState);
        }
        final rootSelected = _route == _SettingsRoute.root;
        final routeBody = rootSelected
            ? const SizedBox.shrink()
            : _buildRoute(
                state: state,
                tiktokLive: tiktokLive,
                csvTransferBusy: csvTransferBusy,
                strings: strings,
              );
        return AnimatedSwitcher(
          key: const ValueKey('settings-route-switcher'),
          duration: transitionDuration,
          reverseDuration: transitionDuration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            fit: StackFit.expand,
            alignment: Alignment.topLeft,
            children: <Widget>[...previousChildren, ?currentChild],
          ),
          child: RepaintBoundary(
            key: ValueKey('settings-detail-${_route.name}'),
            child: KeyedSubtree(
              child: routeFrame(
                routeBody,
                rootSlivers: rootSelected
                    ? _buildRootSlivers(
                        state: state,
                        supportsTikTokLive: supportsTikTokLive,
                        strings: strings,
                      )
                    : null,
              ),
            ),
          ),
        );
      },
      loading: () =>
          routeFrame(const Center(child: CircularProgressIndicator())),
      error: (error, _) => routeFrame(Center(child: Text(error.toString()))),
    );
  }

  bool get _canPop => _route != _SettingsRoute.root;

  bool _popRoute() {
    if (!_canPop) {
      return false;
    }
    _goBack();
    return true;
  }

  void _openRoute(_SettingsRoute route) {
    if (route == _route) {
      return;
    }
    setState(() => _route = route);
    widget.navigationController?._routeChanged();
  }

  void _goBack() {
    if (_route == _SettingsRoute.root) {
      return;
    }
    setState(() {
      _route = switch (_route) {
        _SettingsRoute.liveWidget ||
        _SettingsRoute.player ||
        _SettingsRoute.lyrics => _SettingsRoute.appearance,
        _SettingsRoute.downloads => _SettingsRoute.general,
        _SettingsRoute.lyricsProviders => _SettingsRoute.lyrics,
        _SettingsRoute.storage => _SettingsRoute.downloads,
        _SettingsRoute.live => _SettingsRoute.account,
        _ => _SettingsRoute.root,
      };
    });
    widget.navigationController?._routeChanged();
  }

  String _routeTitle(_SettingsRoute route, AppStrings strings) {
    return switch (route) {
      _SettingsRoute.root => strings.settings,
      _SettingsRoute.player => 'Reproductor',
      _SettingsRoute.canvas => 'Portadas animadas',
      _SettingsRoute.downloads => 'Descargas y almacenamiento',
      _SettingsRoute.account => 'Cuentas e importar',
      _SettingsRoute.privacy => 'Privacidad',
      _SettingsRoute.general => 'General',

      _SettingsRoute.appearance => strings.appearance,
      _SettingsRoute.liveWidget => strings.liveWidget,
      _SettingsRoute.lyrics => strings.lyricsAppearance,
      _SettingsRoute.lyricsProviders => strings.lyricsProviders,
      _SettingsRoute.storage => strings.storage,
      _SettingsRoute.live => strings.liveConnection,
      _SettingsRoute.about => strings.aboutApplication,
    };
  }

  Widget _buildRoute({
    required SettingsState state,
    required AsyncValue<TikTokLiveState>? tiktokLive,
    required bool csvTransferBusy,
    required AppStrings strings,
  }) {
    final content = switch (_route) {
      _SettingsRoute.player => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GhostPlayerStyleGallery(),
          const SizedBox(height: appSectionGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-player-buttons'),
            icon: Icons.tune_rounded,
            title: 'Botones del reproductor',
            subtitle:
                'Cambiá "Me encanta" por Descargar o Playlist y el diseño de pausa',
            onTap: () => unawaited(showGhostControlsEditor(context)),
          ),
          const SizedBox(height: appCardGap),
          ListenableBuilder(
            listenable: GhostSoundSettings.instance,
            builder: (context, _) {
              final sound = GhostSoundSettings.instance;
              return _SettingsEntryCard(
                key: const ValueKey('settings-player-video'),
                icon: Icons.smart_display_rounded,
                title: 'Ver el video musical',
                subtitle: 'Muestra el video de la canción en vez de la portada',
                onTap: () => sound.setWatchMode(
                  sound.watchMode == GhostWatchMode.video
                      ? GhostWatchMode.music
                      : GhostWatchMode.video,
                ),
                trailing: Switch.adaptive(
                  value: sound.watchMode == GhostWatchMode.video,
                  onChanged: (on) => sound.setWatchMode(
                    on ? GhostWatchMode.video : GhostWatchMode.music,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: appSectionGap),
          const GhostSetSectionTitle('Portadas animadas'),
          const GhostCanvasSettings(),
          const SizedBox(height: appSectionGap),
          _buildAppearance(state, strings, playerSection: true),
        ],
      ),
      _SettingsRoute.canvas => const GhostCanvasSettings(),
      _SettingsRoute.downloads => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GhostDownloadsSizes(),
          const SizedBox(height: appSectionGap),
          ListenableBuilder(
            listenable: GhostAutoDownloads.instance,
            builder: (context, _) {
              final count = GhostAutoDownloads.instance.ids.length;
              return _SettingsEntryCard(
                key: const ValueKey('settings-card-auto-downloads'),
                icon: Icons.downloading_rounded,
                title: 'Descargas automáticas',
                subtitle: count == 0
                    ? 'Elegí playlists que se bajen solas'
                    : '$count ${count == 1 ? 'playlist' : 'playlists'} se bajan solas',
                onTap: () => unawaited(openGhostAutoDownloads(context)),
              );
            },
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-transfer'),
            icon: Icons.phonelink_ring_rounded,
            title: 'Pasar a otro teléfono',
            subtitle: 'Toda tu biblioteca por Wi-Fi con un QR',
            onTap: () => unawaited(openGhostLibraryTransfer(context)),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-storage'),
            icon: Icons.storage_rounded,
            title: strings.backupAndRestore,
            subtitle: strings.storageSummary,
            onTap: () => _openRoute(_SettingsRoute.storage),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('storage-local-music-filters'),
            icon: Icons.filter_alt_rounded,
            title: strings.localMusicFilters,
            subtitle: strings.localMusicFiltersSummary(
              state.localMusicFilters.length,
            ),
            onTap: () => _chooseLocalMusicFilters(
              filters: state.localMusicFilters,
              strings: strings,
            ),
          ),
        ],
      ),
      _SettingsRoute.account => _buildAccountRoute(state, strings),
      _SettingsRoute.privacy => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingsEntryCard(
            key: const ValueKey('settings-card-recommendation-history'),
            icon: Icons.manage_history_rounded,
            title: strings.recommendationHistory,
            subtitle: state.recommendationHistoryEnabled
                ? strings.recommendationHistoryEnabled
                : strings.recommendationHistoryDisabled,
            onTap: _recommendationClearBusy || _backupBusy
                ? null
                : () => ref
                      .read(settingsControllerProvider.notifier)
                      .setRecommendationHistoryEnabled(
                        !state.recommendationHistoryEnabled,
                      ),
            trailing: Switch.adaptive(
              key: const ValueKey('recommendation-history-switch'),
              value: state.recommendationHistoryEnabled,
              onChanged: _recommendationClearBusy || _backupBusy
                  ? null
                  : ref
                        .read(settingsControllerProvider.notifier)
                        .setRecommendationHistoryEnabled,
            ),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-clear-recommendations'),
            icon: Icons.cleaning_services_rounded,
            title: strings.clearRecommendationHistory,
            subtitle: strings.clearRecommendationHistorySummary,
            accent: Theme.of(context).colorScheme.error,
            onTap: _recommendationClearBusy || _backupBusy
                ? null
                : _clearRecommendationHistory,
            trailing: _recommendationClearBusy
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  )
                : null,
          ),
        ],
      ),
      _SettingsRoute.general => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingsEntryCard(
            key: const ValueKey('settings-card-ghost-personalize'),
            leading: const GhostAvatar(size: 40),
            title: 'Personalizar',
            subtitle:
                'Foto o ícono de perfil, fondo, descargas al teléfono '
                'y modo ligero',
            onTap: () => openGhostPersonalizePage(context),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-language'),
            icon: Icons.translate_rounded,
            title: strings.language,
            subtitle: state.language.label,
            onTap: () => _chooseLanguage(
              currentLanguage: state.language,
              strings: strings,
            ),
          ),
          const SizedBox(height: appSectionGap),
          const GhostSetSectionTitle('Tu música'),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-downloads'),
            icon: Icons.download_done_rounded,
            title: 'Descargas y almacenamiento',
            subtitle: 'Cuánto pesa cada canción · Respaldo',
            onTap: () => _openRoute(_SettingsRoute.downloads),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-stats'),
            icon: Icons.insights_rounded,
            title: 'Estadísticas y Recap',
            subtitle: 'Lo que más escuchás, por mes y por año',
            onTap: () => unawaited(openGhostStats(context)),
          ),
          const SizedBox(height: appSectionGap),
          const GhostSetSectionTitle('Tus equipos'),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-link'),
            icon: Icons.devices_rounded,
            title: 'Conectar dispositivos',
            subtitle: 'Controlá la PC desde el cel o mandale lo que suena',
            onTap: () => unawaited(openGhostLink(context)),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-devices'),
            icon: Icons.speaker_group_rounded,
            title: 'Mis dispositivos',
            subtitle: 'Elegí en qué equipo suena, aunque estén lejos',
            onTap: () => unawaited(showGhostDevices(context)),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-tv'),
            icon: Icons.tv_rounded,
            title: 'Auto y TV',
            subtitle: Platform.isAndroid
                ? 'Android Auto en el carro · Modo TV para la tele'
                : 'Modo TV: pantalla grande para el sillón',
            onTap: () => unawaited(openGhostAutoTv(context)),
          ),
        ],
      ),
      _SettingsRoute.appearance => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GhostSetSectionTitle('Reproductor y letras'),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-player'),
            icon: Icons.album_rounded,
            title: 'Reproductor',
            subtitle:
                '${strings.playerStyleLabel(state.playerStyle)} · Botones · Portadas animadas',
            onTap: () => _openRoute(_SettingsRoute.player),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-player-studio'),
            icon: Icons.dashboard_customize_rounded,
            title: 'Estudio del reproductor',
            subtitle: 'Tus atajos, qué se ve y qué no',
            onTap: () => unawaited(openGhostPlayerStudio(context)),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-lyrics'),
            icon: Icons.lyrics_rounded,
            title: strings.lyrics,
            subtitle: strings.lyricsAnimationLabel(state.lyricsAnimationStyle),
            onTap: () => _openRoute(_SettingsRoute.lyrics),
          ),
          const SizedBox(height: appSectionGap),
          const GhostSetSectionTitle('La app'),
          if (ghostAppIconSupported) ...[
            _SettingsEntryCard(
              key: const ValueKey('settings-card-app-icon'),
              icon: Icons.apps_rounded,
              title: 'Ícono de la app',
              subtitle: 'Fantasmita, gatito o calaverita en tu pantalla',
              onTap: () => unawaited(showGhostAppIcons(context)),
            ),
            const SizedBox(height: appCardGap),
          ],
          const _GhostQuickThemes(),
          const SizedBox(height: appCardGap),
          const _GhostMotionToggles(),
          const SizedBox(height: appSectionGap),
          _buildAppearance(state, strings, playerSection: false),
        ],
      ),
      _SettingsRoute.liveWidget => LiveWidgetStyleSettings(
        style: state.liveWidgetStyle,
        accent: state.accent,
        strings: strings,
        onChanged: (style) => ref
            .read(settingsControllerProvider.notifier)
            .setLiveWidgetStyle(style),
      ),
      _SettingsRoute.lyrics => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ValueListenableBuilder<GhostLyricsStyle>(
            valueListenable: GhostAetherPrefs.lyrics,
            builder: (context, style, _) => _SettingsEntryCard(
              key: const ValueKey('settings-constellation-lyrics'),
              icon: Icons.auto_awesome_outlined,
              title: 'Letras del reproductor Constelación',
              subtitle: '${style.label} · ${style.description}',
              onTap: () => showModalBottomSheet<void>(
                context: context,
                backgroundColor: const Color(0xFF0D0D0D),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(22),
                  ),
                ),
                builder: (context) => const GhostLyricsStylePicker(),
              ),
            ),
          ),
          const SizedBox(height: appSectionGap),
          _LyricsAppearanceSettings(
        enabledProviders: state.enabledLyricsProviders,
        onOpenProviders: () => _openRoute(_SettingsRoute.lyricsProviders),
        animationStyle: state.lyricsAnimationStyle,
        alignment: state.lyricsTextAlignment,
        romanizationEnabled: state.lyricsRomanizationEnabled,
        romanizationLanguages: state.lyricsRomanizationLanguages,
        strings: strings,
        onAnimationChanged: (style) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsAnimationStyle(style),
        onAlignmentChanged: (alignment) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsTextAlignment(alignment),
        onRomanizationEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsRomanizationEnabled(enabled),
        onRomanizationLanguagesChanged: (languages) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsRomanizationLanguages(languages),
      ),
        ],
      ),
      _SettingsRoute.lyricsProviders => _LyricsProvidersSettings(
        enabledProviders: state.enabledLyricsProviders,
        strings: strings,
        onChanged: (provider, enabled) => ref
            .read(settingsControllerProvider.notifier)
            .toggleLyricsProvider(provider, enabled),
      ),
      _SettingsRoute.storage => _StorageSettings(
        strings: strings,
        canChangeDownloadDirectory:
            AppPlatform.isDesktop &&
            Theme.of(context).platform != TargetPlatform.android,
        downloadPathController: _downloadPathController,
        downloadPathFocusNode: _downloadPathFocusNode,
        busy: _backupBusy || csvTransferBusy,
        onBrowse: _pickDownloadDirectory,
        onImportBackup: _importBackup,
        onImportCsv: _importCsv,
        onExportBackup: _exportBackup,
        onExportCsv: _exportCsv,
      ),
      _SettingsRoute.live =>
        tiktokLive == null
            ? Text(strings.liveUnavailable)
            : tiktokLive.when(
                data: (liveState) => _TikTokLiveSettings(
                  controller: _tiktokLiveController,
                  focusNode: _tiktokLiveFocusNode,
                  state: liveState,
                  strings: strings,
                  onConnect: () => ref
                      .read(tiktokLiveControllerProvider.notifier)
                      .connect(_tiktokLiveController.text),
                  onDisconnect: () => ref
                      .read(tiktokLiveControllerProvider.notifier)
                      .disconnect(),
                  onCommandPermissionChanged: (audience, command, enabled) =>
                      ref
                          .read(tiktokLiveControllerProvider.notifier)
                          .setCommandPermission(audience, command, enabled),
                ),
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Text(error.toString()),
              ),
      _SettingsRoute.about => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingsEntryCard(
            key: const ValueKey('settings-whats-new'),
            icon: Icons.celebration_rounded,
            title: 'Novedades (versión ${AppConstants.appVersion})',
            subtitle: 'Mejoras y arreglos de esta versión',
            onTap: () => unawaited(showGhostWhatsNew(context)),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('settings-diagnostics'),
            icon: Icons.network_check_rounded,
            title: 'Diagnóstico de Wi-Fi',
            subtitle: 'Revisa la conexión, las descargas y el registro',
            onTap: () => unawaited(showGhostDiagnostics(context)),
          ),
          const SizedBox(height: appSectionGap),
          _AboutApplicationSettings(
            strings: strings,
            checkingForUpdates: _releaseCheckBusy,
            onVersion: _checkForAppUpdate,
            onSupport: _openSupportDevelopment,
            onGitHub: _openGitHubRepository,
          ),
        ],
      ),
      _SettingsRoute.root => const SizedBox.shrink(),
    };

    return content;
  }


  /// "Mi tema" tapa el modo, el color y el fondo. Si elegís algo aquí, manda lo
  /// de aquí: se apaga, pero queda guardado por si lo querés de vuelta.
  void _appearanceWins() {
    final mine = ref.read(ghostMyThemeProvider);
    if (!mine.colorsOn) return;
    unawaited(
      ref
          .read(ghostMyThemeProvider.notifier)
          .update(mine.copyWith(colorsOn: false)),
    );
  }

  Widget _buildAppearance(
    SettingsState state,
    AppStrings strings, {
    required bool playerSection,
  }) {
    return _AppearanceSettings(
      playerSection: playerSection,
        themeMode: state.themeMode,
        accent: state.accent,
        surfaceBackgroundMode: state.surfaceBackgroundMode,
        appBackgroundPath: state.appBackgroundPath,
        playerFont: state.playerFont,
        liveWidgetStyle: state.liveWidgetStyle,
        onOpenLiveWidget:
            AppPlatform.isDesktop &&
                !AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)
            ? () => _openRoute(_SettingsRoute.liveWidget)
            : null,
        playerStyle: state.playerStyle,
        showAudioQuality: state.showAudioQuality,
        animatedArtworkEnabled: state.animatedArtworkEnabled,
        playerArtworkStyle: state.playerArtworkStyle,
        appleAnimatedArtworkEnabled: state.appleAnimatedArtworkEnabled,
        spotifyCanvasEnabled: state.spotifyCanvasEnabled,
        miniPlayerMode: state.miniPlayerMode,
        miniPlayerBackgroundMode: state.miniPlayerBackgroundMode,
        strings: strings,
        onThemeModeChanged: (mode) {
          _appearanceWins();
          unawaited(
            ref.read(settingsControllerProvider.notifier).setThemeMode(mode),
          );
        },
        onAccentChanged: (accent) {
          _appearanceWins();
          unawaited(
            ref.read(settingsControllerProvider.notifier).setAccent(accent),
          );
        },
        onSurfaceBackgroundModeChanged: (mode) => ref
            .read(settingsControllerProvider.notifier)
            .setSurfaceBackgroundMode(mode),
        onPickAppBackgroundPhoto: ref.read(appBackgroundPhotoPickerProvider),
        onAppBackgroundPhotoSelected: (file) {
          _appearanceWins();
          return ref
              .read(settingsControllerProvider.notifier)
              .setAppBackgroundPhoto(file);
        },
        onAppBackgroundCleared: () => ref
            .read(settingsControllerProvider.notifier)
            .clearAppBackgroundPhoto(),
        onPlayerFontChanged: (font) =>
            ref.read(settingsControllerProvider.notifier).setPlayerFont(font),
        onPlayerStyleChanged: (style) =>
            ref.read(settingsControllerProvider.notifier).setPlayerStyle(style),
        onGhostAppLookSelected: (look) {
          _appearanceWins();
          return ref
              .read(settingsControllerProvider.notifier)
              .applyGhostAppLook(look);
        },
        onShowAudioQualityChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setShowAudioQuality(enabled),
        onAnimatedArtworkEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setAnimatedArtworkEnabled(enabled),
        onPlayerArtworkStyleChanged: (style) => ref
            .read(settingsControllerProvider.notifier)
            .setPlayerArtworkStyle(style),
        onAppleAnimatedArtworkEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setAppleAnimatedArtworkEnabled(enabled),
        onSpotifyCanvasEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setSpotifyCanvasEnabled(enabled),
        onMiniPlayerModeChanged: (mode) => ref
            .read(settingsControllerProvider.notifier)
            .setMiniPlayerMode(mode),
        onMiniPlayerBackgroundModeChanged: (mode) => ref
            .read(settingsControllerProvider.notifier)
            .setMiniPlayerBackgroundMode(mode),
      );
  }

  Widget _buildAccountRoute(SettingsState state, AppStrings strings) {
    final isSignedIn = ref.watch(youtubeMusicAuthControllerProvider).isAuthenticated;
    final showSupportedLinks =
        AppPlatform.isAndroid ||
        Theme.of(context).platform == TargetPlatform.android;
    final supportsTikTokLive =
        AppPlatform.supportsTikTokLive ||
        AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GhostSetSectionTitle('Tu cuenta'),
        // Tarjeta de la cuenta con un marco de color.
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFFF4D67), Color(0xFF7C3AED), Color(0xFF1ED760)],
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(23),
            child: YouTubeMusicSettingsAccountCard(strings: strings),
          ),
        ),
        // Importar playlists no necesita cuenta de YouTube Music (antes se
        // escondía si no habías iniciado sesión).
        const SizedBox(height: appSectionGap),
        const GhostSetSectionTitle('Pasar tu música'),
        const GhostSpotifyImportTile(),
        // Discord solo deja mostrar la actividad desde la PC.
        if (Platform.isWindows) const GhostDiscordTile(),
        if (isSignedIn) ...[
          const SizedBox(height: appSectionGap),
          if (showSupportedLinks || supportsTikTokLive)
            Consumer(
              builder: (context, scopedRef, _) {
                final tiktokLive = supportsTikTokLive
                    ? scopedRef.watch(tiktokLiveControllerProvider)
                    : null;
                final liveState = tiktokLive?.value;
                return _SettingsGroup(
                  title: strings.integrations,
                  children: [
                    if (showSupportedLinks)
                      _SettingsEntryCard(
                        key: const ValueKey('settings-card-supported-links'),
                        icon: Icons.add_link_rounded,
                        title: strings.supportedLinks,
                        subtitle: strings.supportedLinksSummary,
                        onTap: _openSupportedLinksSettings,
                      ),
                    if (showSupportedLinks && tiktokLive != null)
                      const SizedBox(height: appCardGap),
                    if (tiktokLive != null) ...[
                      _SettingsEntryCard(
                        key: const ValueKey('settings-card-live'),
                        icon: Icons.sensors_rounded,
                        title: strings.liveConnection,
                        subtitle:
                            liveState?.message ??
                            strings.liveConnectionSummary,
                        status: switch (liveState?.status) {
                          TikTokLiveStatus.connected => true,
                          TikTokLiveStatus.error ||
                          TikTokLiveStatus.liveEnded => false,
                          _ => null,
                        },
                        onTap: () => _openRoute(_SettingsRoute.live),
                      ),
                      const SizedBox(height: appCardGap),
                      _LiveRequestStorageCard(
                        state: liveState,
                        strings: strings,
                        onChanged: (value) => scopedRef
                            .read(tiktokLiveControllerProvider.notifier)
                            .setSaveRequestsToLibrary(value),
                      ),
                    ],
                  ],
                );
              },
            ),
        ],
      ],
    );
  }

  List<Widget> _buildRootSlivers({
    required SettingsState state,
    required bool supportsTikTokLive,
    required AppStrings strings,
  }) {
    final sound = GhostSoundSettings.instance;
    final hasLab = GhostAudioLab.available;
    final spotify = GhostSpotifyAccount.instance;
    // Sin sesión iniciada, solo se habilita Reproductor (para cambiar el estilo)
    // y Cuenta (para iniciar sesión). Al iniciar sesión se desbloquea todo.
    // La cuenta es opcional: Ajustes se ve completo con o sin sesión.
    final categories = <GhostSettingsCategory>[
      if (hasLab)
        GhostSettingsCategory(
          icon: Icons.science_rounded,
          colors: (const Color(0xFF9C7BFF), const Color(0xFF5B3FD9)),
          doodle: GhostSetDoodle.waves,
          title: 'GhostLab',
          subtitle: 'Ecualizador, efectos, calidad y temporizador',
          keywords:
              'audio lab laboratorio ecualizador eq bajos 3d volumen crossfade automix velocidad tono calidad',
          onTap: () => unawaited(openGhostAudioLab(context)),
        )
      else
        GhostSettingsCategory(
          icon: Icons.equalizer_rounded,
          colors: (const Color(0xFF9C7BFF), const Color(0xFF5B3FD9)),
          doodle: GhostSetDoodle.waves,
          title: 'Ecualizador',
          subtitle: sound.eqEnabled ? 'Activado' : 'Desactivado',
          keywords: 'eq bajos agudos',
          onTap: () => unawaited(showGhostEqualizer(context)),
        ),
      GhostSettingsCategory(
        icon: Icons.palette_rounded,
        colors: (const Color(0xFFFFB347), const Color(0xFFEF6C00)),
        doodle: GhostSetDoodle.palette,
        title: strings.appearance,
        subtitle: 'Reproductor · Letras · Tema · Fuente',
        keywords: 'tema oscuro claro color acento fondo fuente letra animaciones',
        onTap: () => _openRoute(_SettingsRoute.appearance),
      ),
      GhostSettingsCategory(
        icon: Icons.account_circle_rounded,
        colors: (const Color(0xFF1ED760), const Color(0xFF0B8F3E)),
        doodle: GhostSetDoodle.link,
        title: 'Cuentas e importar',
        subtitle: spotify.isLoggedIn
            ? 'YouTube Music · Spotify conectado'
            : 'YouTube Music · Spotify · Importar playlists',
        keywords: 'spotify youtube discord importar playlists deezer apple tiktok enlaces',
        onTap: () => _openRoute(_SettingsRoute.account),
      ),
      GhostSettingsCategory(
        icon: Icons.groups_rounded,
        colors: (const Color(0xFF4DD0E1), const Color(0xFF00838F)),
        doodle: GhostSetDoodle.people,
        title: 'Escuchar juntos',
        subtitle: 'La misma canción, al mismo tiempo, con tus amigos',
        keywords: 'amigos sala juntos',
        onTap: () => unawaited(showGhostListenTogether(context)),
      ),
      GhostSettingsCategory(
        icon: Icons.tune_rounded,
        colors: (const Color(0xFFB0BEC5), const Color(0xFF607D8B)),
        doodle: GhostSetDoodle.gear,
        title: 'General',
        subtitle: 'Perfil · Descargas · Dispositivos · Recap',
        keywords: 'idioma perfil foto personalizar',
        onTap: () => _openRoute(_SettingsRoute.general),
      ),
      GhostSettingsCategory(
        icon: Icons.shield_moon_rounded,
        colors: (const Color(0xFF90A4AE), const Color(0xFF455A64)),
        doodle: GhostSetDoodle.lock,
        title: 'Privacidad',
        subtitle: state.recommendationHistoryEnabled
            ? 'Historial activado'
            : 'Historial apagado',
        keywords: 'historial recomendaciones borrar',
        onTap: () => _openRoute(_SettingsRoute.privacy),
      ),
      GhostSettingsCategory(
        icon: Icons.info_outline_rounded,
        colors: (const Color(0xFFCE93D8), const Color(0xFF8E24AA)),
        doodle: GhostSetDoodle.info,
        title: strings.aboutApplication,
        subtitle: 'Versión ${AppConstants.appVersion} · Novedades',
        keywords: 'version novedades diagnostico wifi github actualizar',
        onTap: () => _openRoute(_SettingsRoute.about),
      ),
    ];
    // Lo que quedó dentro del GhostLab, Apariencia y General: el buscador
    // lo sigue encontrando directo.
    final nested = <GhostSettingsCategory>[
      if (ghostAppIconSupported)
        GhostSettingsCategory(
          icon: Icons.apps_rounded,
          colors: (const Color(0xFFA78BFA), const Color(0xFF5B35C9)),
          title: 'Ícono de la app',
          subtitle: 'Fantasmita, gatito o calaverita en tu pantalla',
          keywords: 'icono logo pantalla inicio cambiar calavera pixel',
          onTap: () => unawaited(showGhostAppIcons(context)),
        ),
      GhostSettingsCategory(
        icon: Icons.graphic_eq_rounded,
        colors: (const Color(0xFF00E5A3), const Color(0xFF00916A)),
        doodle: GhostSetDoodle.notes,
        title: 'Sonido y calidad',
        subtitle: sound.hifiMultiSource
            ? 'HiFi / FLAC · Karaoke · Salida de audio'
            : 'Opus · Karaoke · Salida de audio',
        keywords: 'hifi flac opus youtube karaoke dac usb exclusivo realce',
        onTap: () => unawaited(openGhostAudioLab(context)),
      ),
      GhostSettingsCategory(
        icon: Icons.album_rounded,
        colors: (const Color(0xFFFF6B8B), const Color(0xFFC2185B)),
        doodle: GhostSetDoodle.play,
        title: 'Reproductor',
        subtitle: '${strings.playerStyleLabel(state.playerStyle)} · Botones · Portadas animadas',
        keywords:
            'estilo vinilo prisma lienzo constelacion apple botones portadas animadas canvas video mini reproductor',
        onTap: () => _openRoute(_SettingsRoute.player),
      ),
      GhostSettingsCategory(
        icon: Icons.play_circle_fill_rounded,
        colors: (const Color(0xFF4DB6FF), const Color(0xFF1565C0)),
        doodle: GhostSetDoodle.play,
        title: 'Reproducción',
        subtitle: hasLab
            ? 'Temporizador para dormir · Saltar silencios'
            : 'Temporizador · Crossfade · Velocidad',
        keywords: 'temporizador dormir silencios crossfade velocidad',
        onTap: () => unawaited(openGhostAudioLab(context)),
      ),
      GhostSettingsCategory(
        icon: Icons.lyrics_rounded,
        colors: (const Color(0xFF7CE0C3), const Color(0xFF26A69A)),
        doodle: GhostSetDoodle.sparkle,
        title: strings.lyrics,
        subtitle: strings.lyricsAnimationLabel(state.lyricsAnimationStyle),
        keywords: 'letras karaoke romanizacion proveedores constelacion',
        onTap: () => _openRoute(_SettingsRoute.lyrics),
      ),
      GhostSettingsCategory(
        icon: Icons.dashboard_customize_rounded,
        colors: (const Color(0xFFFFB547), const Color(0xFFFF4E9B)),
        title: 'Estudio del reproductor',
        subtitle: 'Tus atajos, qué se ve y qué no',
        keywords: 'reproductor personalizar atajos botones editor estudio volumen calidad',
        onTap: () => unawaited(openGhostPlayerStudio(context)),
      ),
      GhostSettingsCategory(
        icon: Icons.download_done_rounded,
        colors: (const Color(0xFF64B5F6), const Color(0xFF3949AB)),
        doodle: GhostSetDoodle.box,
        title: 'Descargas y almacenamiento',
        subtitle: 'Cuánto pesa cada canción · Respaldo',
        keywords: 'descargas almacenamiento respaldo csv exportar filtros',
        onTap: () => _openRoute(_SettingsRoute.downloads),
      ),
      GhostSettingsCategory(
        icon: Icons.devices_rounded,
        colors: (const Color(0xFF38EF7D), const Color(0xFF11998E)),
        title: 'Conectar dispositivos',
        subtitle: 'Controlá la PC desde el cel o mandale lo que suena',
        keywords: 'control remoto pc wifi dispositivos conectar mandar',
        onTap: () => unawaited(openGhostLink(context)),
      ),
      GhostSettingsCategory(
        icon: Icons.speaker_group_rounded,
        colors: (const Color(0xFF7F7FD5), const Color(0xFF5B5BD6)),
        title: 'Mis dispositivos',
        subtitle: 'Elegí en qué equipo suena, aunque estén lejos',
        keywords: 'dispositivos equipos mandar traer escuchar en connect sonar',
        onTap: () => unawaited(showGhostDevices(context)),
      ),
      GhostSettingsCategory(
        icon: Icons.tv_rounded,
        colors: (const Color(0xFF00C9FF), const Color(0xFF8E2DE2)),
        title: 'Auto y TV',
        subtitle: Platform.isAndroid
            ? 'Android Auto en el carro · Modo TV para la tele'
            : 'Modo TV: pantalla grande para el sillón',
        keywords: 'android auto carro tv tele television control remoto modo tv',
        onTap: () => unawaited(openGhostAutoTv(context)),
      ),
      GhostSettingsCategory(
        icon: Icons.insights_rounded,
        colors: (const Color(0xFFFFD27A), const Color(0xFFF9A825)),
        doodle: GhostSetDoodle.chart,
        title: 'Estadísticas y Recap',
        subtitle: 'Lo que más escuchás, por mes y por año',
        keywords: 'recap resumen wrapped estadisticas',
        onTap: () => unawaited(openGhostStats(context)),
      ),
    ];
    final recommended = <GhostSettingsCategory>[
      if (!spotify.isLoggedIn)
        GhostSettingsCategory(
          icon: Icons.playlist_add_rounded,
          colors: (const Color(0xFF1ED760), const Color(0xFF0B8F3E)),
          title: 'Pasá tus playlists',
          subtitle: 'Pegá un enlace de Spotify, YouTube, Apple Music, Deezer o SoundCloud',
          onTap: () => unawaited(openGhostImportHub(context)),
        ),
      if (hasLab)
        GhostSettingsCategory(
          icon: Icons.science_rounded,
          colors: (const Color(0xFF9C7BFF), const Color(0xFF5B3FD9)),
          title: 'Probá el GhostLab',
          subtitle: 'Ecualizador de 10 bandas, bajos, 3D y escenarios',
          onTap: () => unawaited(openGhostAudioLab(context)),
        ),
      GhostSettingsCategory(
        icon: Icons.auto_awesome_rounded,
        colors: (const Color(0xFFFFD27A), const Color(0xFFF9A825)),
        title: 'Tu Recap ${DateTime.now().year}',
        subtitle: 'Tus canciones y artistas del año',
        onTap: () => unawaited(openGhostStats(context)),
      ),
    ];
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          20,
          appTabFirstSectionTopGap,
          20,
          widget.bottomContentPadding + 24,
        ),
        sliver: SliverToBoxAdapter(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListenableBuilder(
                listenable: Listenable.merge([sound, spotify]),
                builder: (context, _) => GhostSettingsRootView(
                  categories: categories,
                  nested: nested,
                  recommended: recommended,
                  version: AppConstants.appVersion,
                ),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  void _syncControllers(SettingsState state) {
    if (!_downloadPathFocusNode.hasFocus &&
        _downloadPathController.text != state.downloadDirectory) {
      _downloadPathController.text = state.downloadDirectory;
    }
  }

  Future<void> _clearRecommendationHistory() async {
    if (_recommendationClearBusy || _backupBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        key: const ValueKey('recommendation-history-clear-confirmation'),
        title: Text(strings.clearRecommendationHistoryTitle),
        content: Text(strings.clearRecommendationHistoryMessage),
        actions: [
          TextButton(
            key: const ValueKey('recommendation-history-clear-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const ValueKey('recommendation-history-clear-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(strings.clearRecommendationHistory),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    setState(() => _recommendationClearBusy = true);
    try {
      await ref
          .read(settingsControllerProvider.notifier)
          .clearRecommendationHistory();
      if (mounted) {
        _showSnackBar(strings.recommendationHistoryCleared);
      }
    } finally {
      if (mounted) {
        setState(() => _recommendationClearBusy = false);
      }
    }
  }

  Future<void> _chooseFontQuick(PlayerFont current, AppStrings strings) async {
    final selected = await showAppDialog<PlayerFont>(
      context: context,
      builder: (_) => _PlayerFontSelectorDialog(font: current, strings: strings),
    );
    if (!mounted || selected == null || selected == current) return;
    await ref.read(settingsControllerProvider.notifier).setPlayerFont(selected);
  }

  Future<void> _chooseLanguage({
    required AppLanguage currentLanguage,
    required AppStrings strings,
  }) async {
    final selected = await showAppDialog<AppLanguage>(
      context: context,
      builder: (_) =>
          _LanguageSelectorDialog(language: currentLanguage, strings: strings),
    );
    if (!mounted || selected == null || selected == currentLanguage) {
      return;
    }
    await ref.read(settingsControllerProvider.notifier).setLanguage(selected);
  }

  Future<void> _chooseLocalMusicFilters({
    required Set<LocalMusicFilter> filters,
    required AppStrings strings,
  }) async {
    final selected = await showAppDialog<Set<LocalMusicFilter>>(
      context: context,
      builder: (_) =>
          _LocalMusicFiltersDialog(filters: filters, strings: strings),
    );
    if (!mounted ||
        selected == null ||
        _sameLocalMusicFilters(selected, filters)) {
      return;
    }
    await ref
        .read(settingsControllerProvider.notifier)
        .setLocalMusicFilters(selected);
  }

  void _syncTikTokController(TikTokLiveState state) {
    if (!_tiktokLiveFocusNode.hasFocus &&
        _tiktokLiveController.text != state.creatorInput) {
      _tiktokLiveController.text = state.creatorInput;
    }
  }

  Future<void> _openSupportDevelopment() async {
    await _openExternalPage(
      url: AppConstants.supportDevelopmentUrl,
      failureMessage: ref.read(appStringsProvider).supportDevelopmentOpenFailed,
    );
  }

  Future<void> _checkForAppUpdate() async {
    if (_releaseCheckBusy) {
      return;
    }
    setState(() => _releaseCheckBusy = true);
    final strings = ref.read(appStringsProvider);
    AppReleaseCheckResult result;
    try {
      result = await ref.read(settingsReleaseCheckerProvider)(
        currentVersion: AppConstants.appVersion,
      );
    } catch (_) {
      if (mounted && _route == _SettingsRoute.about) {
        _showSnackBar(strings.updateCheckFailed);
      }
      return;
    } finally {
      if (mounted) {
        setState(() => _releaseCheckBusy = false);
      }
    }
    if (!mounted || _route != _SettingsRoute.about) {
      return;
    }
    if (!result.updateAvailable) {
      _showSnackBar(strings.appIsUpToDate);
      return;
    }
    await showAppUpdateAvailableDialog(
      context: context,
      strings: strings,
      release: result,
      onDownload: _openUpdateDownloadPage,
    );
  }

  Future<void> _openUpdateDownloadPage() async {
    await _openExternalPage(
      url: AppConstants.appDownloadUrl,
      failureMessage: ref.read(appStringsProvider).updateDownloadOpenFailed,
    );
  }

  Future<void> _openGitHubRepository() async {
    await _openExternalPage(
      url: AppConstants.githubRepositoryUrl,
      failureMessage: ref.read(appStringsProvider).githubRepositoryOpenFailed,
    );
  }

  Future<void> _openSupportedLinksSettings() async {
    try {
      final opened = await ref.read(settingsSupportedLinksLauncherProvider)();
      if (!mounted || opened) {
        return;
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
    }
    _showSnackBar(ref.read(appStringsProvider).supportedLinksOpenFailed);
  }

  Future<void> _openExternalPage({
    required String url,
    required String failureMessage,
  }) async {
    try {
      final opened = await ref.read(settingsExternalLauncherProvider)(
        Uri.parse(url),
      );
      if (!mounted || opened) {
        return;
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
    }
    _showSnackBar(failureMessage);
  }

  Future<void> _pickDownloadDirectory() async {
    final strings = ref.read(appStringsProvider);
    final controller = ref.read(settingsControllerProvider.notifier);
    final pickDirectory = ref.read(downloadDirectoryPickerProvider);
    final previousPath = _downloadPathController.text;
    try {
      final selected = await pickDirectory(
        dialogTitle: strings.selectDownloadFolder,
        initialDirectory: previousPath.isEmpty ? null : previousPath,
      );
      if (!mounted || selected == null) {
        return;
      }
      await controller.setDownloadDirectory(selected);
      if (!mounted) {
        return;
      }
      _downloadPathController.text =
          ref.read(settingsControllerProvider).value?.downloadDirectory ??
          selected;
    } catch (_) {
      if (!mounted) {
        return;
      }
      _downloadPathController.text =
          ref.read(settingsControllerProvider).value?.downloadDirectory ??
          previousPath;
      _showSnackBar(strings.downloadFolderSaveFailed);
    }
  }

  Future<void> _exportBackup() async {
    if (_backupBusy) {
      return;
    }
    setState(() => _backupBusy = true);
    File? backupFile;
    try {
      final strings = ref.read(appStringsProvider);
      backupFile = await ref
          .read(settingsControllerProvider.notifier)
          .createBackupFile();
      if (!mounted) {
        return;
      }
      final fileName = _backupFileName();
      final String? path;
      if (AppPlatform.isAndroid) {
        path = await const AndroidFileExportChannel().saveFile(
          sourcePath: backupFile.path,
          fileName: fileName,
        );
      } else if (AppPlatform.isIOS) {
        path = await const IosFileExportChannel().saveFile(
          sourcePath: backupFile.path,
          fileName: fileName,
        );
      } else {
        final destination = await FilePicker.saveFile(
          dialogTitle: strings.exportBackupTitle,
          fileName: fileName,
          bytes: await backupFile.readAsBytes(),
          initialDirectory: _downloadPathController.text,
          type: FileType.custom,
          allowedExtensions: const ['zip'],
          windowsOptions: const WindowsOptions(lockParentWindow: true),
          linuxOptions: const LinuxOptions(lockParentWindow: true),
        );
        path = destination?.toString();
      }
      if (!mounted) {
        return;
      }
      _showSnackBar(
        path == null ? strings.backupCancelled : strings.backupExported,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      _showSnackBar('${ref.read(appStringsProvider).backupFailed} $error');
    } finally {
      try {
        if (backupFile != null && await backupFile.exists()) {
          await backupFile.delete();
        }
      } catch (_) {
        // Cleanup failure must never leave Storage permanently disabled.
      }
      if (mounted) {
        setState(() => _backupBusy = false);
      }
    }
  }

  Future<void> _importBackup() async {
    if (_backupBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        key: const ValueKey('backup-import-confirmation'),
        title: Text(strings.replaceLibraryTitle),
        content: Text(strings.replaceLibraryMessage),
        actions: [
          TextButton(
            key: const ValueKey('backup-import-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const ValueKey('backup-import-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(strings.restoreAndReplace),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    setState(() => _backupBusy = true);
    try {
      final path = await ref.read(storageImportFilePickerProvider)(
        dialogTitle: strings.importBackupTitle,
        allowedExtensions: const ['zip'],
      );
      if (path == null) {
        if (mounted) {
          _showSnackBar(strings.backupCancelled);
        }
        return;
      }
      if (path.trim().isEmpty) {
        throw const FormatException('No se pudo leer el archivo seleccionado.');
      }
      await ref
          .read(settingsControllerProvider.notifier)
          .restoreBackupFile(path);
      if (!mounted) {
        return;
      }
      _showSnackBar(strings.backupImported);
    } catch (error) {
      if (!mounted) {
        return;
      }
      _showSnackBar('${ref.read(appStringsProvider).backupFailed} $error');
    } finally {
      if (mounted) {
        setState(() => _backupBusy = false);
      }
    }
  }

  Future<void> _importCsv() async {
    if (_backupBusy || ref.read(libraryCsvTransferControllerProvider).isBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    setState(() => _backupBusy = true);
    try {
      final path = await ref.read(storageImportFilePickerProvider)(
        dialogTitle: strings.importFromCsv,
        allowedExtensions: const ['csv', 'tsv', 'txt'],
      );
      if (path == null) {
        if (mounted) _showSnackBar(strings.backupCancelled);
        return;
      }
      if (path.trim().isEmpty) {
        throw const FormatException('No se pudo leer el archivo seleccionado.');
      }

      if (!mounted) return;
      await showLibraryCsvImportFlow(context: context, ref: ref, path: path);
    } catch (error) {
      if (mounted) {
        _showSnackBar('${strings.csvImportFailed} ${readableCsvError(error)}');
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _exportCsv() => runLibraryCsvTransferFlow(
    ref: ref,
    operation: () async {
      if (mounted) await _exportCsvNow();
    },
  );

  Future<void> _exportCsvNow() async {
    if (_backupBusy || ref.read(libraryCsvTransferControllerProvider).isBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    final profile = await showAppDialog<LibraryCsvProfile>(
      context: context,
      builder: (dialogContext) => _CsvProfileDialog(
        strings: strings,
        onSelected: (value) => Navigator.of(dialogContext).pop(value),
        onCancel: () => Navigator.of(dialogContext).pop(),
      ),
    );
    if (!mounted || profile == null) return;

    setState(() => _backupBusy = true);
    Directory? transferDirectory;
    try {
      final controller = ref.read(
        libraryCsvTransferControllerProvider.notifier,
      );
      controller.reset();
      final document = await controller.prepareExport();
      final temporaryRoot = await getTemporaryDirectory();
      transferDirectory = await temporaryRoot.createTemp('ghost-csv-');
      final fileName = _csvFileName(profile);
      final source = await ref
          .read(libraryCsvServiceProvider)
          .createExportFile(
            document: document,
            profile: profile,
            outputPath:
                '${transferDirectory.path}${Platform.pathSeparator}$fileName',
          );
      if (!mounted) return;

      final String? destination;
      if (AppPlatform.isAndroid) {
        destination = await const AndroidFileExportChannel().saveFile(
          sourcePath: source.path,
          fileName: fileName,
          mimeType: 'text/csv',
        );
      } else if (AppPlatform.isIOS) {
        destination = await const IosFileExportChannel().saveFile(
          sourcePath: source.path,
          fileName: fileName,
          mimeType: 'text/csv',
        );
      } else {
        final selectedPath = await FilePicker.saveFile(
          dialogTitle: strings.exportToCsv,
          fileName: fileName,
          bytes: await source.readAsBytes(),
          mimeType: 'text/csv',
          initialDirectory: _downloadPathController.text,
          type: FileType.custom,
          allowedExtensions: const ['csv'],
          windowsOptions: const WindowsOptions(lockParentWindow: true),
          linuxOptions: const LinuxOptions(lockParentWindow: true),
        );
        destination = selectedPath == null
            ? null
            : _ensureCsvExtension(selectedPath.toString());
      }
      if (!mounted) return;
      _showSnackBar(
        destination == null ? strings.backupCancelled : strings.csvExported,
      );
      controller.reset();
    } catch (error) {
      ref.read(libraryCsvTransferControllerProvider.notifier).reset();
      if (mounted) {
        _showSnackBar('${strings.csvExportFailed} ${readableCsvError(error)}');
      }
    } finally {
      try {
        if (transferDirectory != null && await transferDirectory.exists()) {
          await transferDirectory.delete(recursive: true);
        }
      } catch (_) {
        // Cleanup must never leave Storage permanently disabled.
      }
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  String _backupFileName() {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    return 'ghost-music-backup-$stamp.zip';
  }

  String _csvFileName(LibraryCsvProfile profile) {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    return 'ghost-music-${profile.name}-$stamp.csv';
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _CsvProfileDialog extends StatelessWidget {
  const _CsvProfileDialog({
    required this.strings,
    required this.onSelected,
    required this.onCancel,
  });

  final AppStrings strings;
  final ValueChanged<LibraryCsvProfile> onSelected;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final options = <(LibraryCsvProfile, String)>[
      (LibraryCsvProfile.ghost, strings.csvProfileGhost),
      (LibraryCsvProfile.metroList, strings.csvProfileMetroList),
      (LibraryCsvProfile.harmony, strings.csvProfileHarmony),
      (LibraryCsvProfile.soundiiz, strings.csvProfileSoundiiz),
    ];
    return AppAlertDialog(
      key: const ValueKey('csv-export-profile-dialog'),
      scrollable: true,
      title: Text(strings.chooseCsvProfile),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var index = 0; index < options.length; index++) ...[
                if (index > 0) const SizedBox(height: 6),
                Material(
                  key: ValueKey(
                    'csv-profile-surface-${options[index].$1.name}',
                  ),
                  color: AppColors.cardSurfaceFor(context),
                  borderRadius: BorderRadius.circular(appCardRadius),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    key: ValueKey('csv-profile-${options[index].$1.name}'),
                    minVerticalPadding: 10,
                    title: Text(options[index].$2),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => onSelected(options[index].$1),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('csv-export-profile-cancel'),
          onPressed: onCancel,
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

String _ensureCsvExtension(String path) =>
    path.toLowerCase().endsWith('.csv') ? path : '$path.csv';

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({
    required this.route,
    required this.title,
    required this.strings,
    required this.onBack,
  });

  final _SettingsRoute route;
  final String title;
  final AppStrings strings;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final style = appTabTitleStyle(context);
    if (route == _SettingsRoute.root) {
      // El "Ajustes" grande va dentro de la página (estilo Mochy).
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('settings-detail-back'),
            tooltip: strings.back,
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              key: const ValueKey('settings-detail-title'),
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsEntryCard extends StatelessWidget {
  const _SettingsEntryCard({
    this.icon,
    this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.accent,
    this.status,
    this.trailing,
    super.key,
  }) : assert(icon != null || leading != null);

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Color? accent;
  final bool? status;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final desktopLayout =
        AppPlatform.isDesktop && theme.platform != TargetPlatform.android;
    final highlight = accent ?? colors.primary;
    final tile = accent != null
        ? (accent!, Color.lerp(accent!, Colors.black, 0.35)!)
        : _ghostTileColors(icon);
    // Burbuja estilo Mochy: fondo #1C1C1E, esquinas de 22 y el ícono en un
    // círculo de color.
    final dark = theme.brightness == Brightness.dark;
    final card = Material(
      color: dark ? const Color(0xFF1C1C1E) : colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 66),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
            child: Row(
              children: [
                if (leading != null)
                  SizedBox.square(
                    dimension: 40,
                    child: IconTheme.merge(
                      data: IconThemeData(color: highlight, size: 22),
                      child: Center(child: leading),
                    ),
                  )
                else
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [tile.$1, tile.$2],
                      ),
                    ),
                    child: Icon(icon, color: Colors.white, size: 20),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurface.withValues(alpha: 0.55),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                if (status != null) ...[
                  const SizedBox(width: 8),
                  Icon(
                    status! ? Icons.check_circle_rounded : Icons.error_rounded,
                    color: status! ? colors.primary : colors.error,
                    size: 19,
                  ),
                ],
                if (trailing case final trailing?) ...[
                  const SizedBox(width: 8),
                  trailing,
                ] else if (onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurface.withValues(alpha: 0.45),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: desktopLayout ? double.infinity : 760,
      ),
      child: card,
    );
  }
}

class _AboutApplicationSettings extends StatelessWidget {
  const _AboutApplicationSettings({
    required this.strings,
    required this.checkingForUpdates,
    required this.onVersion,
    required this.onSupport,
    required this.onGitHub,
  });

  final AppStrings strings;
  final bool checkingForUpdates;
  final VoidCallback onVersion;
  final VoidCallback onSupport;
  final VoidCallback onGitHub;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingsEntryCard(
          key: const ValueKey('settings-about-version'),
          icon: Icons.verified_rounded,
          title: strings.versionLabel,
          subtitle: AppConstants.appVersion,
          // Toca para buscar una versión nueva en GitHub (cuando el repo esté
          // configurado en AppConstants.githubRepository).
          onTap: AppConstants.githubRepository.isEmpty ? null : onVersion,
          trailing: checkingForUpdates
              ? const SizedBox.square(
                  key: ValueKey('settings-version-check-progress'),
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                )
              : null,
        ),
      ],
    );
  }

  Future<void> _showWhatsNew(BuildContext context) async {
    final legacyHighlights = strings.isEnglish
        ? const <String>[
            'The player widget is now available for your home screen.',
            'Personalize the app background with an image from your gallery.',
            'You can now change the font throughout the app.',
            'Animated artwork performance has been optimized.',
            'Select multiple songs in albums, mixes, and search results to add them to a playlist or download them.',
            'Interface performance and smoothness have been improved.',
            'Album, mix, and artist pages now inherit colors from their cover art.',
            'Portuguese, French, Korean, Chinese, and Japanese are now supported.',
            'Share up to five song lyric lines as an image with artwork, blur, gradient, or a photo from your gallery.',
          ]
        : const <String>[
            'Ya está disponible el widget del reproductor para la pantalla de inicio.',
            'Personaliza el fondo de la aplicación con una imagen de tu galería.',
            'Ahora puedes cambiar la fuente de toda la aplicación.',
            'Se optimizó el rendimiento de los artworks animados.',
            'Selecciona varias canciones en álbumes, mixes y resultados de búsqueda para añadirlas a una playlist o descargarlas.',
            'Se hicieron mejoras en la interfaz para ofrecer más rendimiento y fluidez.',
            'Los fondos de álbumes, mixes y artistas ahora heredan los tonos de sus portadas.',
            'La aplicación ahora es compatible con portugués, francés, coreano, chino y japonés.',
            'Comparte hasta cinco líneas de una canción como imagen con portada, desenfoque, gradiente o una foto de tu galería.',
          ];
    const englishHighlights = <String>[
      'The player widget is now available for your home screen.',
      'Personalize the app background with an image from your gallery.',
      'You can now change the font throughout the app.',
      'Animated artwork performance has been optimized.',
      'Select multiple songs in albums, mixes, and search results to add them to a playlist or download them.',
      'Interface performance and smoothness have been improved.',
      'Album, mix, and artist pages now inherit colors from their cover art.',
      'Portuguese, French, Korean, Chinese, and Japanese are now supported.',
      'Share up to five song lyric lines as an image with artwork, blur, gradient, or a photo from your gallery.',
    ];
    final highlights = List<String>.generate(
      englishHighlights.length,
      (index) =>
          strings.choose(legacyHighlights[index], englishHighlights[index]),
    );
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        key: const ValueKey('settings-about-whats-new-dialog'),
        title: Text(
          strings.choose(
            'Novedades de ${AppConstants.appVersion}',
            "What's new in ${AppConstants.appVersion}",
          ),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < highlights.length; index++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: index == highlights.length - 1 ? 0 : 14,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Icon(
                            Icons.check_circle_outline_rounded,
                            size: 18,
                            color: Theme.of(dialogContext).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text(highlights[index])),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('settings-about-whats-new-close'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(strings.close),
          ),
        ],
      ),
    );
  }
}

class _LanguageSelectorDialog extends StatelessWidget {
  const _LanguageSelectorDialog({
    required this.language,
    required this.strings,
  });

  final AppLanguage language;
  final AppStrings strings;

  static const _palette = <(Color, Color)>[
    (Color(0xFFFF8A65), Color(0xFFD84315)),
    (Color(0xFF64B5F6), Color(0xFF1565C0)),
    (Color(0xFF81C784), Color(0xFF2E7D32)),
    (Color(0xFFBA68C8), Color(0xFF6A1B9A)),
    (Color(0xFFFFD54F), Color(0xFFF57F17)),
    (Color(0xFF4DD0E1), Color(0xFF00838F)),
    (Color(0xFFF06292), Color(0xFFAD1457)),
    (Color(0xFF90A4AE), Color(0xFF37474F)),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final panel = dark ? const Color(0xFF121216) : theme.colorScheme.surface;
    final bubble = dark ? const Color(0xFF1E1E24) : theme.colorScheme.surfaceContainerHigh;
    return Dialog(
      key: const ValueKey('settings-language-dialog'),
      backgroundColor: panel,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 20, 18, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFF7CE0C3), Color(0xFF26A69A)],
                      ),
                    ),
                    child: const Icon(Icons.translate_rounded, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      strings.language,
                      style: TextStyle(
                        color: onSurface,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('settings-language-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: AppLanguage.values.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final option = AppLanguage.values[index];
                    final selected = option == language;
                    final (a, b) = _palette[index % _palette.length];
                    final code = option.name.length >= 2
                        ? option.name.substring(0, 2).toUpperCase()
                        : option.name.toUpperCase();
                    return Material(
                      key: ValueKey('settings-language-option-${option.name}'),
                      color: bubble,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: selected ? a : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(context).pop(option),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: LinearGradient(colors: [a, b]),
                                ),
                                child: Text(
                                  code,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  option.label,
                                  style: TextStyle(
                                    color: onSurface,
                                    fontSize: 16,
                                    fontWeight: selected
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (selected)
                                Icon(Icons.check_circle_rounded, color: a),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsDialogOption extends StatelessWidget {
  const _SettingsDialogOption({
    required this.selected,
    this.icon,
    this.leading,
    required this.label,
    required this.onTap,
    super.key,
  }) : assert(icon != null || leading != null);

  final bool selected;
  final IconData? icon;
  final Widget? leading;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(
                alpha: AppColors.cardSurfaceOpacityFor(context),
              )
            : AppColors.cardSurfaceFor(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(appListCardIconRadius),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  IconTheme.merge(
                    data: IconThemeData(
                      color: selected
                          ? colors.primary
                          : colors.onSurfaceVariant,
                      size: 24,
                    ),
                    child:
                        leading ??
                        Icon(
                          icon,
                          color: selected
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: selected ? colors.onPrimaryContainer : null,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerFontSelectorDialog extends StatefulWidget {
  const _PlayerFontSelectorDialog({required this.font, required this.strings});

  final PlayerFont font;
  final AppStrings strings;

  @override
  State<_PlayerFontSelectorDialog> createState() =>
      _PlayerFontSelectorDialogState();
}

class _PlayerFontSelectorDialogState extends State<_PlayerFontSelectorDialog> {
  late PlayerFont selected = widget.font;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-player-font-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(widget.strings.playerFont),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _GhostFontPreviewBanner(font: selected),
            for (final category in <String>{
              for (final font in PlayerFont.values) font.category,
            }) ...[
              const SizedBox(height: 14),
              Text(
                category,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  const gap = 8.0;
                  // Sin LayoutBuilder: los diálogos miden su contenido y
                  // LayoutBuilder no lo permite.
                  final screen = MediaQuery.sizeOf(context).width;
                  final available = math.min(460.0, screen - 32 - 48);
                  final width = ((available - gap) / 2).clamp(120.0, 230.0);
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final font in PlayerFont.values)
                        if (font.category == category)
                          SizedBox(
                            width: width,
                            child: _PlayerFontOption(
                              key: ValueKey(
                                'settings-player-font-option-${font.code}',
                              ),
                              font: font,
                              selected: selected == font,
                              strings: widget.strings,
                              onTap: () => setState(() => selected = font),
                            ),
                          ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.strings.cancel),
        ),
        FilledButton(
          key: const ValueKey('settings-player-font-apply'),
          onPressed: () => Navigator.of(context).pop(selected),
          child: Text(widget.strings.apply),
        ),
      ],
    );
  }
}

class _PlayerFontOption extends StatelessWidget {
  const _PlayerFontOption({
    required this.font,
    required this.selected,
    required this.strings,
    required this.onTap,
    super.key,
  });

  final PlayerFont font;
  final bool selected;
  final AppStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = selected ? colors.onPrimaryContainer : colors.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: strings.playerFontLabel(font),
      excludeSemantics: true,
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(
                alpha: AppColors.cardSurfaceOpacityFor(context),
              )
            : AppColors.cardSurfaceFor(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Aa',
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: font.fontFamily,
                          fontSize: 30 * font.previewScale,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          color: selected ? colors.primary : foreground,
                        ),
                      ),
                    ),
                    Icon(
                      selected
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 20,
                      color: selected
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  strings.playerFontLabel(font),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: font.fontFamily,
                    fontSize: 15 * font.previewScale,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  strings.playerFontDescription(font),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: foreground.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Vista previa grande de la letra elegida.
class _GhostFontPreviewBanner extends StatelessWidget {
  const _GhostFontPreviewBanner({required this.font});

  final PlayerFont font;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.primary.withValues(alpha: 0.30),
            colors.secondary.withValues(alpha: 0.12),
          ],
        ),
        border: Border.all(color: colors.primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'GhostMusic',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: font.fontFamily,
              fontSize: 30 * font.previewScale,
              fontWeight: FontWeight.w800,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Así se verán tus canciones, letras y menús.',
            style: TextStyle(
              fontFamily: font.fontFamily,
              fontSize: 14 * font.previewScale,
              color: colors.onSurface.withValues(alpha: 0.78),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerStyleSelectorDialog extends StatelessWidget {
  const _PlayerStyleSelectorDialog({
    required this.style,
    required this.strings,
  });

  final PlayerStyle style;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-player-style-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.player),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey('settings-player-style-option-ghost-music'),
              selected: style == PlayerStyle.ghostMusic,
              icon: Icons.graphic_eq_rounded,
              label: strings.playerStyleGhostMusic,
              onTap: () => Navigator.of(context).pop(PlayerStyle.ghostMusic),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-player-style-option-apple-music'),
              selected: style == PlayerStyle.appleMusic,
              icon: Icons.music_note_rounded,
              label: strings.playerStyleAppleMusic,
              onTap: () => Navigator.of(context).pop(PlayerStyle.appleMusic),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-player-style-option-classic-vinyl'),
              selected: style == PlayerStyle.classicVinyl,
              icon: Icons.album_rounded,
              label: strings.playerStyleClassicVinyl,
              onTap: () => Navigator.of(context).pop(PlayerStyle.classicVinyl),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-player-style-option-prisma'),
              selected: style == PlayerStyle.prisma,
              icon: Icons.diamond_outlined,
              label: 'Ghost',
              onTap: () => Navigator.of(context).pop(PlayerStyle.prisma),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-player-style-option-lienzo'),
              selected: style == PlayerStyle.lienzo,
              icon: Icons.wallpaper_rounded,
              label: 'Ghost 2',
              onTap: () => Navigator.of(context).pop(PlayerStyle.lienzo),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-player-style-option-aether'),
              selected: style == PlayerStyle.aether,
              icon: Icons.auto_awesome_outlined,
              label: 'Constelación',
              onTap: () => Navigator.of(context).pop(PlayerStyle.aether),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-player-style-option-nube'),
              selected: style == PlayerStyle.nube,
              icon: Icons.cloud_outlined,
              label: 'Nube',
              onTap: () => Navigator.of(context).pop(PlayerStyle.nube),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-player-style-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

class _PlayerArtworkStyleSelectorDialog extends StatelessWidget {
  const _PlayerArtworkStyleSelectorDialog({
    required this.style,
    required this.strings,
  });

  final PlayerArtworkStyle style;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-player-artwork-style-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.playerArtworkStyle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-player-artwork-style-option-classic',
              ),
              selected: style == PlayerArtworkStyle.classic,
              icon: Icons.crop_square_rounded,
              label: strings.playerArtworkStyleClassic,
              onTap: () =>
                  Navigator.of(context).pop(PlayerArtworkStyle.classic),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-player-artwork-style-option-expanded',
              ),
              selected: style == PlayerArtworkStyle.expanded,
              icon: Icons.aspect_ratio_rounded,
              label: strings.playerArtworkStyleExpanded,
              onTap: () =>
                  Navigator.of(context).pop(PlayerArtworkStyle.expanded),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-player-artwork-style-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

class _MiniPlayerModeSelectorDialog extends StatelessWidget {
  const _MiniPlayerModeSelectorDialog({
    required this.mode,
    required this.strings,
  });

  final MiniPlayerMode mode;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-mini-player-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.miniPlayer),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey('settings-mini-player-option-default'),
              selected: mode == MiniPlayerMode.standard,
              leading: const _MiniPlayerStyleIcon(
                key: ValueKey('settings-mini-player-icon-default'),
                mode: MiniPlayerMode.standard,
              ),
              label: strings.miniPlayerClassic,
              onTap: () => Navigator.of(context).pop(MiniPlayerMode.standard),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-mini-player-option-capsule'),
              selected: mode == MiniPlayerMode.capsule,
              leading: const _MiniPlayerStyleIcon(
                key: ValueKey('settings-mini-player-icon-capsule'),
                mode: MiniPlayerMode.capsule,
              ),
              label: strings.miniPlayerCapsule,
              onTap: () => Navigator.of(context).pop(MiniPlayerMode.capsule),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-mini-player-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

class _SurfaceBackgroundSelectorDialog extends StatelessWidget {
  const _SurfaceBackgroundSelectorDialog({
    required this.mode,
    required this.strings,
  });

  final SurfaceBackgroundMode mode;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-surface-background-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.surfaceBackground),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey('settings-surface-background-option-accent'),
              selected: mode == SurfaceBackgroundMode.accent,
              icon: Icons.format_color_fill_rounded,
              label: strings.surfaceBackgroundAccent,
              onTap: () =>
                  Navigator.of(context).pop(SurfaceBackgroundMode.accent),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-surface-background-option-transparent',
              ),
              selected: mode == SurfaceBackgroundMode.transparent,
              icon: Icons.blur_on_rounded,
              label: strings.surfaceBackgroundTransparent,
              onTap: () =>
                  Navigator.of(context).pop(SurfaceBackgroundMode.transparent),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-surface-background-option-liquid-glass',
              ),
              selected: mode == SurfaceBackgroundMode.liquidGlass,
              icon: Icons.water_drop_rounded,
              label: strings.surfaceBackgroundLiquidGlass,
              onTap: () =>
                  Navigator.of(context).pop(SurfaceBackgroundMode.liquidGlass),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-surface-background-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

enum _AppBackgroundChoice { none, custom }

class _AppBackgroundSelectorDialog extends StatelessWidget {
  const _AppBackgroundSelectorDialog({
    required this.customSelected,
    required this.strings,
  });

  final bool customSelected;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-app-background-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.appBackground),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey('settings-app-background-option-none'),
              selected: !customSelected,
              icon: Icons.hide_image_rounded,
              label: strings.appBackgroundNone,
              onTap: () => Navigator.of(context).pop(_AppBackgroundChoice.none),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-app-background-option-custom'),
              selected: customSelected,
              icon: Icons.add_photo_alternate_rounded,
              label: strings.appBackgroundCustom,
              onTap: () =>
                  Navigator.of(context).pop(_AppBackgroundChoice.custom),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-app-background-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

class _MiniPlayerBackgroundSelectorDialog extends StatelessWidget {
  const _MiniPlayerBackgroundSelectorDialog({
    required this.mode,
    required this.strings,
  });

  final MiniPlayerBackgroundMode mode;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-mini-player-background-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.miniPlayerBackground),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-mini-player-background-option-accent',
              ),
              selected: mode == MiniPlayerBackgroundMode.accent,
              icon: Icons.format_color_fill_rounded,
              label: strings.miniPlayerBackgroundAccent,
              onTap: () =>
                  Navigator.of(context).pop(MiniPlayerBackgroundMode.accent),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-mini-player-background-option-artwork',
              ),
              selected: mode == MiniPlayerBackgroundMode.artwork,
              icon: Icons.image_rounded,
              label: strings.miniPlayerBackgroundArtwork,
              onTap: () =>
                  Navigator.of(context).pop(MiniPlayerBackgroundMode.artwork),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-mini-player-background-option-transparent',
              ),
              selected: mode == MiniPlayerBackgroundMode.transparent,
              icon: Icons.blur_on_rounded,
              label: strings.miniPlayerBackgroundTransparent,
              onTap: () => Navigator.of(
                context,
              ).pop(MiniPlayerBackgroundMode.transparent),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey(
                'settings-mini-player-background-option-liquid-glass',
              ),
              selected: mode == MiniPlayerBackgroundMode.liquidGlass,
              icon: Icons.water_drop_rounded,
              label: strings.miniPlayerBackgroundLiquidGlass,
              onTap: () => Navigator.of(
                context,
              ).pop(MiniPlayerBackgroundMode.liquidGlass),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-mini-player-background-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings({
    this.playerSection = false,
    required this.themeMode,
    required this.accent,
    required this.surfaceBackgroundMode,
    required this.appBackgroundPath,
    required this.playerFont,
    required this.liveWidgetStyle,
    this.onOpenLiveWidget,
    required this.playerStyle,
    required this.showAudioQuality,
    required this.animatedArtworkEnabled,
    required this.playerArtworkStyle,
    required this.appleAnimatedArtworkEnabled,
    required this.spotifyCanvasEnabled,
    required this.miniPlayerMode,
    required this.miniPlayerBackgroundMode,
    required this.strings,
    required this.onThemeModeChanged,
    required this.onAccentChanged,
    required this.onSurfaceBackgroundModeChanged,
    required this.onPickAppBackgroundPhoto,
    required this.onAppBackgroundPhotoSelected,
    required this.onAppBackgroundCleared,
    required this.onPlayerFontChanged,
    required this.onPlayerStyleChanged,
    required this.onGhostAppLookSelected,
    required this.onShowAudioQualityChanged,
    required this.onAnimatedArtworkEnabledChanged,
    required this.onPlayerArtworkStyleChanged,
    required this.onAppleAnimatedArtworkEnabledChanged,
    required this.onSpotifyCanvasEnabledChanged,
    required this.onMiniPlayerModeChanged,
    required this.onMiniPlayerBackgroundModeChanged,
  });

  final Future<void> Function(GhostAppLook) onGhostAppLookSelected;
  /// true: solo lo del reproductor; false: solo tema, colores y fondo.
  final bool playerSection;
  final AppThemeMode themeMode;
  final AppAccent accent;
  final SurfaceBackgroundMode surfaceBackgroundMode;
  final String? appBackgroundPath;
  final PlayerFont playerFont;
  final LiveWidgetStyle liveWidgetStyle;
  final VoidCallback? onOpenLiveWidget;
  final PlayerStyle playerStyle;
  final bool showAudioQuality;
  final bool animatedArtworkEnabled;
  final PlayerArtworkStyle playerArtworkStyle;
  final bool appleAnimatedArtworkEnabled;
  final bool spotifyCanvasEnabled;
  final MiniPlayerMode miniPlayerMode;
  final MiniPlayerBackgroundMode miniPlayerBackgroundMode;
  final AppStrings strings;
  final ValueChanged<AppThemeMode> onThemeModeChanged;
  final ValueChanged<AppAccent> onAccentChanged;
  final Future<void> Function(SurfaceBackgroundMode)
  onSurfaceBackgroundModeChanged;
  final AppBackgroundPhotoPicker onPickAppBackgroundPhoto;
  final Future<void> Function(File) onAppBackgroundPhotoSelected;
  final Future<void> Function() onAppBackgroundCleared;
  final Future<void> Function(PlayerFont) onPlayerFontChanged;
  final Future<void> Function(PlayerStyle) onPlayerStyleChanged;
  final Future<void> Function(bool) onShowAudioQualityChanged;
  final Future<void> Function(bool) onAnimatedArtworkEnabledChanged;
  final Future<void> Function(PlayerArtworkStyle) onPlayerArtworkStyleChanged;
  final Future<void> Function(bool) onAppleAnimatedArtworkEnabledChanged;
  final Future<void> Function(bool) onSpotifyCanvasEnabledChanged;
  final Future<void> Function(MiniPlayerMode) onMiniPlayerModeChanged;
  final Future<void> Function(MiniPlayerBackgroundMode)
  onMiniPlayerBackgroundModeChanged;

  bool _isLook(GhostAppLook look) =>
      // En PC GhostMusic y GhostMusic2 usan el mismo rojo: los distingue que
      // GhostMusic2 sigue el modo claro/oscuro del sistema.
      (!AppPlatform.isDesktop ||
          look == GhostAppLook.spotify ||
          (themeMode == AppThemeMode.system) ==
              (look == GhostAppLook.appleMusic)) &&
      accent == look.accent &&
      surfaceBackgroundMode == look.surfaceBackgroundMode &&
      playerStyle ==
          (look == GhostAppLook.spotify
              ? PlayerStyle.ghostMusic
              : PlayerStyle.appleMusic);

  Future<void> _chooseMiniPlayerMode(BuildContext context) async {
    final selected = await showGhostPreviewPicker<MiniPlayerMode>(
      context: context,
      title: 'Estilo del mini reproductor',
      subtitle: 'Así se ve la barra de abajo mientras suena algo.',
      selected: miniPlayerMode,
      options: const [
        GhostPickerOption(
          value: MiniPlayerMode.standard,
          label: 'Barra',
          icon: Icons.horizontal_rule_rounded,
          description: 'Pegada abajo de punta a punta.',
          colors: (Color(0xFF64B5F6), Color(0xFF1E5BB8)),
        ),
        GhostPickerOption(
          value: MiniPlayerMode.capsule,
          label: 'Cápsula',
          icon: Icons.panorama_wide_angle_select_rounded,
          description: 'Redonda, con la portada en círculo y el progreso alrededor.',
          colors: (Color(0xFFFF8A80), Color(0xFFC2185B)),
        ),
        GhostPickerOption(
          value: MiniPlayerMode.floating,
          label: 'Flotante',
          icon: Icons.picture_in_picture_alt_rounded,
          description: 'Nuevo: una tarjeta que flota separada de los bordes.',
          colors: (Color(0xFF69F0AE), Color(0xFF00897B)),
        ),
      ],
      previewBuilder: (context, mode) => GhostMiniPlayerPreview(
        shape: switch (mode) {
          MiniPlayerMode.standard => GhostMiniPreviewShape.bar,
          MiniPlayerMode.capsule => GhostMiniPreviewShape.capsule,
          MiniPlayerMode.floating => GhostMiniPreviewShape.floating,
        },
        fill: _miniFill(miniPlayerBackgroundMode),
      ),
    );
    if (!context.mounted || selected == null || selected == miniPlayerMode) {
      return;
    }
    await onMiniPlayerModeChanged(selected);
  }

  static GhostMiniPreviewFill _miniFill(MiniPlayerBackgroundMode mode) =>
      switch (mode) {
        MiniPlayerBackgroundMode.accent => GhostMiniPreviewFill.accent,
        MiniPlayerBackgroundMode.artwork => GhostMiniPreviewFill.artwork,
        MiniPlayerBackgroundMode.transparent =>
          GhostMiniPreviewFill.transparent,
        MiniPlayerBackgroundMode.liquidGlass => GhostMiniPreviewFill.glass,
      };

  GhostMiniPreviewShape get _miniShape => switch (miniPlayerMode) {
    MiniPlayerMode.standard => GhostMiniPreviewShape.bar,
    MiniPlayerMode.capsule => GhostMiniPreviewShape.capsule,
    MiniPlayerMode.floating => GhostMiniPreviewShape.floating,
  };

  Future<void> _choosePlayerStyle(BuildContext context) async {
    final selected = await showAppDialog<PlayerStyle>(
      context: context,
      builder: (_) =>
          _PlayerStyleSelectorDialog(style: playerStyle, strings: strings),
    );
    if (!context.mounted || selected == null || selected == playerStyle) {
      return;
    }
    await onPlayerStyleChanged(selected);
  }

  Future<void> _choosePlayerFont(BuildContext context) async {
    final selected = await showAppDialog<PlayerFont>(
      context: context,
      builder: (_) =>
          _PlayerFontSelectorDialog(font: playerFont, strings: strings),
    );
    if (!context.mounted || selected == null || selected == playerFont) return;
    await onPlayerFontChanged(selected);
  }

  Future<void> _choosePlayerArtworkStyle(BuildContext context) async {
    final selected = await showGhostPreviewPicker<PlayerArtworkStyle>(
      context: context,
      title: 'Estilo de la portada',
      subtitle: 'Cómo se acomoda la portada en el reproductor.',
      selected: playerArtworkStyle,
      options: const [
        GhostPickerOption(
          value: PlayerArtworkStyle.classic,
          label: 'Enmarcada',
          icon: Icons.filter_frames_rounded,
          description: 'La portada con margen y esquinas redondas.',
          colors: (Color(0xFFFFB74D), Color(0xFFE65100)),
        ),
        GhostPickerOption(
          value: PlayerArtworkStyle.expanded,
          label: 'De borde a borde',
          icon: Icons.fullscreen_rounded,
          description: 'La portada llena todo el ancho de la pantalla.',
          colors: (Color(0xFFB388FF), Color(0xFF5E35B1)),
        ),
      ],
      previewBuilder: (context, style) => GhostArtworkStylePreview(
        expanded: style == PlayerArtworkStyle.expanded,
      ),
    );
    if (!context.mounted ||
        selected == null ||
        selected == playerArtworkStyle) {
      return;
    }
    await onPlayerArtworkStyleChanged(selected);
  }

  Future<void> _chooseSurfaceBackgroundMode(BuildContext context) async {
    final selected = await showGhostPreviewPicker<SurfaceBackgroundMode>(
      context: context,
      title: 'Efecto de la app',
      subtitle: 'Cómo se ven las tarjetas y menús de toda la app.',
      selected: surfaceBackgroundMode,
      options: const [
        GhostPickerOption(
          value: SurfaceBackgroundMode.accent,
          label: 'Color',
          icon: Icons.palette_rounded,
          description: 'Tarjetas sólidas teñidas con el color de la app.',
          colors: (Color(0xFFFF8A65), Color(0xFFD84315)),
        ),
        GhostPickerOption(
          value: SurfaceBackgroundMode.transparent,
          label: 'Sombra',
          icon: Icons.opacity_rounded,
          description: 'Tarjetas suaves y transparentes.',
          colors: (Color(0xFF90A4AE), Color(0xFF37474F)),
        ),
        GhostPickerOption(
          value: SurfaceBackgroundMode.liquidGlass,
          label: 'Cristal',
          icon: Icons.diamond_rounded,
          description: 'Vidrio esmerilado que deja ver los colores de atrás.',
          colors: (Color(0xFF80DEEA), Color(0xFF00838F)),
        ),
      ],
      previewBuilder: (context, mode) => GhostSurfaceEffectPreview(
        kind: switch (mode) {
          SurfaceBackgroundMode.accent => GhostSurfacePreviewKind.solid,
          SurfaceBackgroundMode.transparent =>
            GhostSurfacePreviewKind.transparent,
          SurfaceBackgroundMode.liquidGlass => GhostSurfacePreviewKind.glass,
        },
      ),
    );
    if (!context.mounted ||
        selected == null ||
        selected == surfaceBackgroundMode) {
      return;
    }
    await onSurfaceBackgroundModeChanged(selected);
  }

  Future<void> _chooseAppBackground(BuildContext context) async {
    final selected = await showAppDialog<_AppBackgroundChoice>(
      context: context,
      builder: (_) => _AppBackgroundSelectorDialog(
        customSelected: appBackgroundPath != null,
        strings: strings,
      ),
    );
    if (!context.mounted || selected == null) return;
    try {
      if (selected == _AppBackgroundChoice.none) {
        await onAppBackgroundCleared();
        return;
      }
      final image = await onPickAppBackgroundPhoto();
      if (image != null) {
        await onAppBackgroundPhotoSelected(image);
      }
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.appBackgroundSelectionFailed)),
      );
      debugPrint('Could not select app background: $error');
    }
  }

  Future<void> _chooseMiniPlayerBackgroundMode(BuildContext context) async {
    final selected = await showGhostPreviewPicker<MiniPlayerBackgroundMode>(
      context: context,
      title: 'Fondo del mini reproductor',
      selected: miniPlayerBackgroundMode,
      options: const [
        GhostPickerOption(
          value: MiniPlayerBackgroundMode.accent,
          label: 'Color de la app',
          icon: Icons.color_lens_rounded,
          description: 'Un fondo sólido con el color de la app.',
          colors: (Color(0xFFFF8A65), Color(0xFFD84315)),
        ),
        GhostPickerOption(
          value: MiniPlayerBackgroundMode.artwork,
          label: 'Colores de la portada',
          icon: Icons.gradient_rounded,
          description: 'Toma los colores de la canción que suena.',
          colors: (Color(0xFFFFD54F), Color(0xFFF57F17)),
        ),
        GhostPickerOption(
          value: MiniPlayerBackgroundMode.transparent,
          label: 'Humo',
          icon: Icons.cloud_rounded,
          description: 'Oscuro y transparente, deja ver la app detrás.',
          colors: (Color(0xFF90A4AE), Color(0xFF37474F)),
        ),
        GhostPickerOption(
          value: MiniPlayerBackgroundMode.liquidGlass,
          label: 'Cristal',
          icon: Icons.diamond_rounded,
          description: 'Vidrio esmerilado con borde brillante.',
          colors: (Color(0xFF80DEEA), Color(0xFF00838F)),
        ),
      ],
      previewBuilder: (context, mode) =>
          GhostMiniPlayerPreview(shape: _miniShape, fill: _miniFill(mode)),
    );
    if (!context.mounted ||
        selected == null ||
        selected == miniPlayerBackgroundMode) {
      return;
    }
    await onMiniPlayerBackgroundModeChanged(selected);
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 520),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!playerSection) ...[
          Text(
            strings.ghostAppLook,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _GhostModernChoiceTile(
                  key: const ValueKey('ghost-app-look-glass'),
                  selected: _isLook(GhostAppLook.glass),
                  icon: Icons.auto_awesome_rounded,
                  label: strings.ghostAppLookGlass,
                  swatch: const Color(0xFFBBA9FF),
                  onTap: () => onGhostAppLookSelected(GhostAppLook.glass),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _GhostModernChoiceTile(
                  key: const ValueKey('ghost-app-look-spotify'),
                  selected: _isLook(GhostAppLook.spotify),
                  icon: Icons.waves_rounded,
                  label: strings.ghostAppLookSpotify,
                  swatch: const Color(0xFF1ED760),
                  onTap: () => onGhostAppLookSelected(GhostAppLook.spotify),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _GhostModernChoiceTile(
                  key: const ValueKey('ghost-app-look-apple-music'),
                  selected: _isLook(GhostAppLook.appleMusic),
                  icon: Icons.diamond_rounded,
                  label: strings.ghostAppLookAppleMusic,
                  swatch: const Color(0xFFFF4D67),
                  onTap: () => onGhostAppLookSelected(GhostAppLook.appleMusic),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            strings.theme,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          if (GhostVisualTheme.of(context).isActive)
            Text(
              'El tema que tenés puesto trae sus propios colores. Quitalo para '
              'escoger claro u oscuro.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
          Row(
            children: [
              Expanded(
                child: _GhostModernChoiceTile(
                  key: const ValueKey('ghost-theme-mode-system'),
                  selected: themeMode == AppThemeMode.system,
                  icon: Icons.brightness_auto_rounded,
                  label: strings.themeSystem,
                  swatch: Theme.of(context).colorScheme.primary,
                  onTap: () => onThemeModeChanged(AppThemeMode.system),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _GhostModernChoiceTile(
                  key: const ValueKey('ghost-theme-mode-light'),
                  selected: themeMode == AppThemeMode.light,
                  icon: Icons.wb_sunny_rounded,
                  label: strings.themeLight,
                  swatch: const Color(0xFFFFC857),
                  onTap: () => onThemeModeChanged(AppThemeMode.light),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _GhostModernChoiceTile(
                  key: const ValueKey('ghost-theme-mode-dark'),
                  selected: themeMode == AppThemeMode.dark,
                  icon: Icons.nights_stay_rounded,
                  label: strings.themeDark,
                  swatch: const Color(0xFF7B9CFF),
                  onTap: () => onThemeModeChanged(AppThemeMode.dark),
                ),
              ),
            ],
          ),
          // Color de la app (solo sin tema; los temas traen sus colores).
          if (!GhostVisualTheme.of(context).isActive) ...[
            const SizedBox(height: 16),
            Text(
              'Color de la app',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            GhostAppColorPicker(
              key: const ValueKey('accent-palette-grid'),
              colors: [
                for (final option in AppAccent.values)
                  (option.seedColor, option.darkColor),
              ],
              labels: [
                for (final option in AppAccent.values)
                  strings.accentLabel(option),
              ],
              selectedIndex: AppAccent.values.indexOf(accent),
              onSelected: (index) => onAccentChanged(AppAccent.values[index]),
            ),
          ],
          const SizedBox(height: 24),
          Text(
            'Efecto de la app',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          _SettingsEntryCard(
            key: const ValueKey('surface-background-selector'),
            icon: switch (surfaceBackgroundMode) {
              SurfaceBackgroundMode.accent => Icons.palette_rounded,
              SurfaceBackgroundMode.transparent => Icons.opacity_rounded,
              SurfaceBackgroundMode.liquidGlass => Icons.diamond_rounded,
            },
            title: 'Efecto de la app',
            subtitle: switch (surfaceBackgroundMode) {
              SurfaceBackgroundMode.accent => 'Color',
              SurfaceBackgroundMode.transparent => 'Sombra',
              SurfaceBackgroundMode.liquidGlass => 'Cristal',
            },
            onTap: () => _chooseSurfaceBackgroundMode(context),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('app-background-selector'),
            icon: Icons.wallpaper_rounded,
            title: strings.appBackground,
            subtitle: appBackgroundPath == null
                ? strings.appBackgroundNone
                : strings.appBackgroundCustom,
            onTap: () => _chooseAppBackground(context),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('player-font-selector'),
            icon: Icons.text_fields_rounded,
            title: strings.playerFont,
            subtitle: strings.playerFontLabel(playerFont),
            onTap: () => _choosePlayerFont(context),
          ),
          ],
          if (playerSection) ...[
          Text(
            strings.player,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          _SettingsEntryCard(
            key: const ValueKey('show-audio-quality-toggle'),
            icon: Icons.graphic_eq_rounded,
            title: 'Mostrar códec y calidad',
            subtitle: 'Etiqueta Hi-Res, FLAC u Opus junto al nombre',
            onTap: () => onShowAudioQualityChanged(!showAudioQuality),
            trailing: Switch.adaptive(
              key: const ValueKey('show-audio-quality-switch'),
              value: showAudioQuality,
              onChanged: onShowAudioQualityChanged,
            ),
          ),
          const SizedBox(height: 8),
          GhostQualityTagPreview(show: showAudioQuality),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('player-artwork-style-selector'),
            icon: switch (playerArtworkStyle) {
              PlayerArtworkStyle.classic => Icons.filter_frames_rounded,
              PlayerArtworkStyle.expanded => Icons.fullscreen_rounded,
            },
            title: 'Estilo de la portada',
            subtitle: switch (playerArtworkStyle) {
              PlayerArtworkStyle.classic => 'Enmarcada',
              PlayerArtworkStyle.expanded => 'De borde a borde',
            },
            onTap: () => _choosePlayerArtworkStyle(context),
          ),
          const SizedBox(height: 24),
          Text(
            strings.miniPlayer,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          _SettingsEntryCard(
            key: const ValueKey('mini-player-mode-selector'),
            icon: switch (miniPlayerMode) {
              MiniPlayerMode.standard => Icons.horizontal_rule_rounded,
              MiniPlayerMode.capsule => Icons.panorama_wide_angle_select_rounded,
              MiniPlayerMode.floating => Icons.picture_in_picture_alt_rounded,
            },
            title: strings.miniPlayerStyle,
            subtitle: strings.miniPlayerModeLabel(miniPlayerMode),
            onTap: () => _chooseMiniPlayerMode(context),
          ),
          const SizedBox(height: appCardGap),
          _SettingsEntryCard(
            key: const ValueKey('mini-player-background-selector'),
            icon: switch (miniPlayerBackgroundMode) {
              MiniPlayerBackgroundMode.accent => Icons.color_lens_rounded,
              MiniPlayerBackgroundMode.artwork => Icons.gradient_rounded,
              MiniPlayerBackgroundMode.transparent => Icons.cloud_rounded,
              MiniPlayerBackgroundMode.liquidGlass => Icons.diamond_rounded,
            },
            title: strings.miniPlayerBackground,
            subtitle: switch (miniPlayerBackgroundMode) {
              MiniPlayerBackgroundMode.accent => 'Color de la app',
              MiniPlayerBackgroundMode.artwork => 'Colores de la portada',
              MiniPlayerBackgroundMode.transparent => 'Humo',
              MiniPlayerBackgroundMode.liquidGlass => 'Cristal',
            },
            onTap: () => _chooseMiniPlayerBackgroundMode(context),
          ),
          if (onOpenLiveWidget != null) ...[
            const SizedBox(height: 24),
            _SettingsEntryCard(
              key: const ValueKey('live-widget-style-selector'),
              icon: Icons.live_tv_rounded,
              title: strings.liveWidget,
              subtitle: strings.liveWidgetStyleLabel(liveWidgetStyle),
              onTap: onOpenLiveWidget,
            ),
          ],
          ],
        ],
      ),
    );
  }
}

class _MiniPlayerStyleIcon extends StatelessWidget {
  const _MiniPlayerStyleIcon({required this.mode, super.key});

  final MiniPlayerMode mode;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 24,
      child: CustomPaint(
        painter: _MiniPlayerStyleIconPainter(
          mode: mode,
          color:
              IconTheme.of(context).color ??
              Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _MiniPlayerStyleIconPainter extends CustomPainter {
  const _MiniPlayerStyleIconPainter({required this.mode, required this.color});

  final MiniPlayerMode mode;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final rect = mode == MiniPlayerMode.capsule
        ? Rect.fromLTRB(1.5, 5.5, size.width - 1.5, size.height - 5.5)
        : Rect.fromLTRB(1.5, 4.5, size.width - 1.5, size.height - 3.5);

    if (mode == MiniPlayerMode.capsule) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
        paint,
      );
    } else {
      final radius = 3.5;
      final path = Path()
        ..moveTo(rect.left, rect.bottom)
        ..lineTo(rect.left, rect.top + radius)
        ..quadraticBezierTo(rect.left, rect.top, rect.left + radius, rect.top)
        ..lineTo(rect.right - radius, rect.top)
        ..quadraticBezierTo(rect.right, rect.top, rect.right, rect.top + radius)
        ..lineTo(rect.right, rect.bottom)
        ..close();
      canvas.drawPath(path, paint);
    }

    final artworkCenter = Offset(rect.left + 4.5, rect.center.dy);
    if (mode == MiniPlayerMode.capsule) {
      canvas.drawCircle(artworkCenter, 2.2, paint);
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: artworkCenter, width: 4.4, height: 4.4),
          const Radius.circular(0.8),
        ),
        paint,
      );
    }
    canvas
      ..drawLine(
        Offset(rect.left + 8.5, rect.center.dy - 1.8),
        Offset(rect.right - 3, rect.center.dy - 1.8),
        paint,
      )
      ..drawLine(
        Offset(rect.left + 8.5, rect.center.dy + 2),
        Offset(rect.right - 7, rect.center.dy + 2),
        paint,
      );
  }

  @override
  bool shouldRepaint(covariant _MiniPlayerStyleIconPainter oldDelegate) {
    return mode != oldDelegate.mode || color != oldDelegate.color;
  }
}

class _LyricsAppearanceSettings extends StatelessWidget {
  const _LyricsAppearanceSettings({
    required this.enabledProviders,
    required this.onOpenProviders,
    required this.animationStyle,
    required this.alignment,
    required this.romanizationEnabled,
    required this.romanizationLanguages,
    required this.strings,
    required this.onAnimationChanged,
    required this.onAlignmentChanged,
    required this.onRomanizationEnabledChanged,
    required this.onRomanizationLanguagesChanged,
  });

  final Set<LyricsProvider> enabledProviders;
  final VoidCallback onOpenProviders;
  final LyricsAnimationStyle animationStyle;
  final LyricsTextAlignment alignment;
  final bool romanizationEnabled;
  final Set<LyricsRomanizationLanguage> romanizationLanguages;
  final AppStrings strings;
  final ValueChanged<LyricsAnimationStyle> onAnimationChanged;
  final ValueChanged<LyricsTextAlignment> onAlignmentChanged;
  final ValueChanged<bool> onRomanizationEnabledChanged;
  final ValueChanged<Set<LyricsRomanizationLanguage>>
  onRomanizationLanguagesChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final dark = theme.brightness == Brightness.dark;
    final bubble = dark ? const Color(0xFF1C1C1E) : theme.colorScheme.surfaceContainerHigh;
    TextStyle sectionStyle() => TextStyle(
      color: onSurface,
      fontSize: 15,
      fontWeight: FontWeight.w800,
    );
    const animationLooks = <LyricsAnimationStyle, (IconData, Color, Color, String)>{
      LyricsAnimationStyle.smooth: (
        Icons.blur_linear_rounded,
        Color(0xFF80DEEA),
        Color(0xFF00838F),
        'Aparece de a poco',
      ),
      LyricsAnimationStyle.slide: (
        Icons.keyboard_double_arrow_up_rounded,
        Color(0xFFB388FF),
        Color(0xFF5E35B1),
        'Sube como una ola',
      ),
      LyricsAnimationStyle.highlight: (
        Icons.flare_rounded,
        Color(0xFFFFD180),
        Color(0xFFEF6C00),
        'Brilla la línea que suena',
      ),
    };
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 520),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // La vista previa va primero: cada cambio se ve al instante.
          Text(strings.lyricsPreview, style: sectionStyle()),
          const SizedBox(height: 10),
          _LyricsAnimationPreview(
            animationStyle: animationStyle,
            alignment: alignment,
            romanizationEnabled: romanizationEnabled,
            romanizationLanguages: romanizationLanguages,
            strings: strings,
          ),
          const SizedBox(height: 22),
          Text(strings.lyricsAnimation, style: sectionStyle()),
          const SizedBox(height: 10),
          Row(
            key: const ValueKey('lyrics-animation-options'),
            children: [
              for (final (i, option) in LyricsAnimationStyle.values.indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: _LyricsLookTile(
                    key: ValueKey('lyrics-animation-option-${option.code}'),
                    selected: animationStyle == option,
                    icon: animationLooks[option]!.$1,
                    colors: (
                      animationLooks[option]!.$2,
                      animationLooks[option]!.$3,
                    ),
                    label: strings.lyricsAnimationLabel(option),
                    caption: animationLooks[option]!.$4,
                    onTap: () => onAnimationChanged(option),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 22),
          Text(strings.lyricsAlignment, style: sectionStyle()),
          const SizedBox(height: 10),
          Row(
            key: const ValueKey('lyrics-alignment-options'),
            children: [
              for (final (i, option) in LyricsTextAlignment.values.indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: _LyricsAlignTile(
                    selected: alignment == option,
                    centered: option == LyricsTextAlignment.centered,
                    label: option == LyricsTextAlignment.centered
                        ? strings.centeredLyricsAlignment
                        : strings.normalLyricsAlignment,
                    onTap: () => onAlignmentChanged(option),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 22),
          Text(strings.lyricsRomanization, style: sectionStyle()),
          const SizedBox(height: 10),
          Material(
            key: const ValueKey('lyrics-romanization-card'),
            color: bubble,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile.adaptive(
                  key: const ValueKey('lyrics-romanization-toggle'),
                  value: romanizationEnabled,
                  title: Text(
                    strings.romanizeLyrics,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    strings.romanizeLyricsSummary,
                    style: appListCardSubtitleStyle(context),
                  ),
                  secondary: Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFFFF8A80), Color(0xFFC2185B)],
                      ),
                    ),
                    child: const Icon(
                      Icons.abc_rounded,
                      color: Colors.white,
                    ),
                  ),
                  onChanged: onRomanizationEnabledChanged,
                ),
                if (romanizationEnabled) ...[
                  Divider(height: 1, color: onSurface.withValues(alpha: 0.08)),
                  Padding(
                    key: const ValueKey('lyrics-romanization-languages'),
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final language in LyricsRomanizationLanguage.values)
                            FilterChip(
                              key: ValueKey(
                                'lyrics-romanization-language-${language.code}',
                              ),
                              shape: const StadiumBorder(),
                              selected: romanizationLanguages.contains(language),
                              showCheckmark: false,
                              label: Text(
                                strings.romanizationLanguageLabel(language),
                              ),
                              onSelected:
                                  romanizationLanguages.contains(language) &&
                                      romanizationLanguages.length == 1
                                  ? null
                                  : (selected) {
                                      final next = romanizationLanguages.toSet();
                                      if (selected) {
                                        next.add(language);
                                      } else {
                                        next.remove(language);
                                      }
                                      onRomanizationLanguagesChanged(next);
                                    },
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 22),
          _SettingsEntryCard(
            key: const ValueKey('settings-card-lyrics-providers'),
            icon: Icons.manage_search_rounded,
            title: strings.lyricsProviders,
            subtitle: enabledProviders.isEmpty
                ? strings.noLyricsProvidersEnabled
                : LyricsProvider.values
                      .where(enabledProviders.contains)
                      .map((provider) => provider.label)
                      .join(' · '),
            onTap: onOpenProviders,
          ),
        ],
      ),
    );
  }
}

/// Opción de animación de letra (tarjeta con ícono de color).
class _LyricsLookTile extends StatelessWidget {
  const _LyricsLookTile({
    required this.selected,
    required this.icon,
    required this.colors,
    required this.label,
    required this.caption,
    required this.onTap,
    super.key,
  });

  final bool selected;
  final IconData icon;
  final (Color, Color) colors;
  final String label;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: selected
            ? Color.lerp(colors.$2, Colors.black, dark ? 0.55 : 0.1)
            : (dark ? const Color(0xFF1C1C1E) : theme.colorScheme.surfaceContainerHigh),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: selected ? colors.$1 : Colors.transparent,
          width: 2,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
            child: Column(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [colors.$1, colors.$2]),
                  ),
                  child: Icon(icon, color: Colors.white, size: 22),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : onSurface,
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  caption,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: (selected ? Colors.white : onSurface)
                        .withValues(alpha: 0.6),
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opción de alineación con un dibujito de cómo quedan las líneas.
class _LyricsAlignTile extends StatelessWidget {
  const _LyricsAlignTile({
    required this.selected,
    required this.centered,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final bool centered;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onSurface = theme.colorScheme.onSurface;
    Widget line(double width, {bool active = false}) => Container(
      width: width,
      height: active ? 7 : 5,
      margin: const EdgeInsets.symmetric(vertical: 2.5),
      decoration: BoxDecoration(
        color: active ? accent : onSurface.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1C1C1E) : theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: selected ? accent : Colors.transparent,
          width: 2,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: centered
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                line(60),
                line(84, active: true),
                line(48),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (selected)
                      Icon(Icons.check_circle_rounded, size: 16, color: accent),
                    if (selected) const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        color: onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LyricsProvidersSettings extends StatelessWidget {
  const _LyricsProvidersSettings({
    required this.enabledProviders,
    required this.strings,
    required this.onChanged,
  });

  final Set<LyricsProvider> enabledProviders;
  final AppStrings strings;
  final void Function(LyricsProvider provider, bool enabled) onChanged;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 520),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            strings.lyricsProvidersHint,
            style: appListCardSubtitleStyle(context),
          ),
          const SizedBox(height: 16),
          Material(
            key: const ValueKey('lyrics-providers-card'),
            color: AppColors.cardSurfaceFor(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(appCardRadius),
              side: BorderSide(
                color: AppColors.cardBorderFor(
                  context,
                  solidInLiquidGlass: true,
                ),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final provider in LyricsProvider.values) ...[
                  if (provider != LyricsProvider.values.first)
                    const Divider(height: 1),
                  SwitchListTile.adaptive(
                    key: ValueKey('lyrics-provider-toggle-${provider.name}'),
                    title: Text(provider.label),
                    subtitle: provider == LyricsProvider.betterLyrics
                        ? Text(
                            strings.betterLyricsAvailabilityHint,
                            style: appListCardSubtitleStyle(context),
                          )
                        : null,
                    value: enabledProviders.contains(provider),
                    onChanged: (enabled) => onChanged(provider, enabled),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            enabledProviders.isEmpty
                ? strings.lyricsProvidersDisabledHint
                : strings.lyricsProvidersFallbackHint,
            key: const ValueKey('lyrics-providers-status'),
            style: appListCardSubtitleStyle(context),
          ),
        ],
      ),
    );
  }
}

IconData _lyricsAnimationIcon(LyricsAnimationStyle style) => switch (style) {
  LyricsAnimationStyle.smooth => Icons.auto_awesome_rounded,
  LyricsAnimationStyle.slide => Icons.swipe_up_rounded,
  LyricsAnimationStyle.highlight => Icons.zoom_in_rounded,
};

class _LyricsAnimationPreview extends ConsumerStatefulWidget {
  const _LyricsAnimationPreview({
    required this.animationStyle,
    required this.alignment,
    required this.romanizationEnabled,
    required this.romanizationLanguages,
    required this.strings,
  });

  final LyricsAnimationStyle animationStyle;
  final LyricsTextAlignment alignment;
  final bool romanizationEnabled;
  final Set<LyricsRomanizationLanguage> romanizationLanguages;
  final AppStrings strings;

  @override
  ConsumerState<_LyricsAnimationPreview> createState() =>
      _LyricsAnimationPreviewState();
}

class _LyricsAnimationPreviewState
    extends ConsumerState<_LyricsAnimationPreview> {
  int _replayToken = 0;
  late List<String> _sourceLines;
  late Future<List<String>> _romanizedLines;

  @override
  void initState() {
    super.initState();
    _refreshDisplayLines();
  }

  @override
  void didUpdateWidget(covariant _LyricsAnimationPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animationStyle != widget.animationStyle ||
        oldWidget.alignment != widget.alignment ||
        oldWidget.romanizationEnabled != widget.romanizationEnabled ||
        oldWidget.romanizationLanguages != widget.romanizationLanguages ||
        oldWidget.strings.appLanguage != widget.strings.appLanguage) {
      _replayToken++;
    }
    if (oldWidget.romanizationEnabled != widget.romanizationEnabled ||
        oldWidget.romanizationLanguages != widget.romanizationLanguages ||
        oldWidget.strings.appLanguage != widget.strings.appLanguage) {
      _refreshDisplayLines();
    }
  }

  void _refreshDisplayLines() {
    _sourceLines = widget.romanizationEnabled
        ? _lyricsRomanizationPreviewLines(_previewLanguage())
        : [
            widget.strings.lyricsPreviewPreviousLine,
            widget.strings.lyricsPreviewActiveLine,
            widget.strings.lyricsPreviewNextLine,
          ];
    _romanizedLines = widget.romanizationEnabled
        ? ref
              .read(lyricsRomanizationServiceProvider)
              .romanizePreview(_sourceLines, widget.romanizationLanguages)
        : Future<List<String>>.value(const <String>[]);
  }

  LyricsRomanizationLanguage _previewLanguage() {
    return LyricsRomanizationLanguage.values.firstWhere(
      widget.romanizationLanguages.contains,
      orElse: () => LyricsRomanizationLanguage.korean,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    final centered = widget.alignment == LyricsTextAlignment.centered;
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    return FutureBuilder<List<String>>(
      key: ObjectKey(_romanizedLines),
      future: _romanizedLines,
      builder: (context, snapshot) {
        final romanizedLines = widget.romanizationEnabled
            ? snapshot.data
            : null;
        String? romanizedLineAt(int index) {
          if (romanizedLines == null || index >= romanizedLines.length) {
            return null;
          }
          return romanizedLines[index];
        }

        return Container(
          key: const ValueKey('lyrics-animation-preview'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF111715), Color(0xFF030504)],
            ),
            borderRadius: BorderRadius.circular(appCardRadius),
            border: Border.all(color: accent.withValues(alpha: 0.28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LyricsPreviewLine(
                slot: 'previous',
                original: _sourceLines[0],
                romanized: romanizedLineAt(0),
                textAlign: textAlign,
                originalStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.38),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
                romanizedStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.48),
                  fontSize: 12,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 13),
              LyricsAnimationPreviewTransition(
                key: ValueKey(
                  'lyrics-preview-${widget.animationStyle.code}-'
                  '${widget.alignment.name}-$_replayToken',
                ),
                style: widget.animationStyle,
                accent: accent,
                alignment: centered ? Alignment.center : Alignment.centerLeft,
                child: _LyricsPreviewLine(
                  slot: 'active',
                  original: _sourceLines[1],
                  romanized: romanizedLineAt(1),
                  textAlign: textAlign,
                  romanizationGap: 4,
                  originalStyle: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    height: 1.15,
                    fontWeight: FontWeight.w900,
                    shadows: [
                      Shadow(
                        color: accent.withValues(alpha: 0.30),
                        blurRadius: 10,
                      ),
                      Shadow(
                        color: accent.withValues(alpha: 0.14),
                        blurRadius: 24,
                      ),
                    ],
                  ),
                  romanizedStyle: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 13),
              _LyricsPreviewLine(
                slot: 'next',
                original: _sourceLines[2],
                romanized: romanizedLineAt(2),
                textAlign: textAlign,
                originalStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.38),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
                romanizedStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.48),
                  fontSize: 12,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: centered ? Alignment.center : Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('lyrics-preview-replay'),
                  onPressed: () => setState(() => _replayToken++),
                  style: TextButton.styleFrom(foregroundColor: accent),
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: Text(widget.strings.replayAnimation),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LyricsPreviewLine extends StatelessWidget {
  const _LyricsPreviewLine({
    required this.slot,
    required this.original,
    required this.romanized,
    required this.textAlign,
    required this.originalStyle,
    required this.romanizedStyle,
    this.romanizationGap = 2,
  });

  final String slot;
  final String original;
  final String? romanized;
  final TextAlign textAlign;
  final TextStyle originalStyle;
  final TextStyle romanizedStyle;
  final double romanizationGap;

  @override
  Widget build(BuildContext context) {
    final romanizedText = romanized?.trim();
    final showRomanization =
        romanizedText != null &&
        romanizedText.isNotEmpty &&
        romanizedText != original.trim();
    return Column(
      key: ValueKey('lyrics-preview-$slot-pair'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          original,
          key: ValueKey('lyrics-preview-$slot-line'),
          textAlign: textAlign,
          style: originalStyle,
        ),
        if (showRomanization) ...[
          SizedBox(height: romanizationGap),
          Text(
            romanizedText,
            key: ValueKey('lyrics-preview-$slot-romanized-line'),
            textAlign: textAlign,
            style: romanizedStyle,
          ),
        ],
      ],
    );
  }
}

List<String> _lyricsRomanizationPreviewLines(
  LyricsRomanizationLanguage language,
) => switch (language) {
  LyricsRomanizationLanguage.japanese => const [
    'よるが かがやきはじめる',
    'いっしょに このうたを うたう',
    'リズムが またはじまる',
  ],
  LyricsRomanizationLanguage.korean => const [
    '밤이 빛나기 시작해',
    '함께 이 노래를 불러',
    '리듬이 다시 시작돼',
  ],
  LyricsRomanizationLanguage.chinese => const ['夜空开始闪耀', '我们一起唱这首歌', '节奏再次开始'],
  LyricsRomanizationLanguage.cyrillic => const [
    'Ночь начинает сиять',
    'Мы вместе поём эту песню',
    'И ритм начинается снова',
  ],
  LyricsRomanizationLanguage.arabic => const [
    'يبدأ الليل في التألق',
    'نغني هذه الأغنية معًا',
    'ويبدأ الإيقاع من جديد',
  ],
  LyricsRomanizationLanguage.hebrew => const [
    'הלילה מתחיל לזהור',
    'אנחנו שרים יחד',
    'והקצב מתחיל שוב',
  ],
};

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.accent,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final AppAccent accent;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      key: ValueKey('accent-${accent.code}'),
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(appListCardIconRadius),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 48,
            height: 48,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [accent.seedColor, accent.darkColor],
              ),
              borderRadius: BorderRadius.circular(appListCardIconRadius),
              border: Border.all(
                color: selected ? scheme.onSurface : scheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: accent.seedColor.withValues(alpha: 0.38),
                        blurRadius: 10,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: selected
                ? Icon(
                    Icons.check_rounded,
                    color: accent.seedColor.computeLuminance() > 0.58
                        ? Colors.black
                        : Colors.white,
                    size: 22,
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

class _SleepTimerDurationDialog extends StatefulWidget {
  const _SleepTimerDurationDialog({
    required this.initialDuration,
    required this.strings,
  });

  final Duration initialDuration;
  final AppStrings strings;

  @override
  State<_SleepTimerDurationDialog> createState() =>
      _SleepTimerDurationDialogState();
}

class _SleepTimerDurationDialogState extends State<_SleepTimerDurationDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialDuration.inMinutes.toString(),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return AppAlertDialog(
      title: Text(strings.timerDuration),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: strings.timerMinutes(30),
          prefixIcon: const Icon(Icons.timer_outlined),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(strings.startTimer),
        ),
      ],
    );
  }
}

/// Reproducción (temporizador y silencios). Se muestra dentro del GhostLab.
class GhostPlaybackSettingsSection extends ConsumerStatefulWidget {
  const GhostPlaybackSettingsSection({super.key});

  @override
  ConsumerState<GhostPlaybackSettingsSection> createState() =>
      _GhostPlaybackSettingsSectionState();
}

class _GhostPlaybackSettingsSectionState
    extends ConsumerState<GhostPlaybackSettingsSection> {
  Future<void> _chooseSleepTimerDuration(SleepTimerState timer) async {
    final strings = ref.read(appStringsProvider);
    final entered = await showAppDialog<String>(
      context: context,
      builder: (_) => _SleepTimerDurationDialog(
        initialDuration: timer.selectedDuration,
        strings: strings,
      ),
    );
    if (!mounted || entered == null) {
      return;
    }
    final minutes = int.tryParse(entered.trim());
    if (minutes == null || minutes < 1 || minutes > 720) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(strings.invalidTimerDuration)));
      return;
    }
    ref
        .read(sleepTimerControllerProvider.notifier)
        .selectDuration(Duration(minutes: minutes));
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final skipSilence = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.skipSilenceEnabled ?? false,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SleepTimerSettingsScope(
          key: const ValueKey('settings-inline-timer'),
          strings: strings,
          onCustomDuration: _chooseSleepTimerDuration,
        ),
        if (ref.watch(skipSilenceSupportedProvider)) ...[
          const SizedBox(height: appCardGap),
          _SkipSilenceSettings(
            key: const ValueKey('settings-inline-skip-silence'),
            enabled: skipSilence,
            strings: strings,
            onEnabledChanged: ref
                .read(settingsControllerProvider.notifier)
                .setSkipSilenceEnabled,
          ),
        ],
      ],
    );
  }
}

class _SleepTimerSettingsScope extends ConsumerWidget {
  const _SleepTimerSettingsScope({
    required this.strings,
    required this.onCustomDuration,
    super.key,
  });

  final AppStrings strings;
  final ValueChanged<SleepTimerState> onCustomDuration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sleepTimerControllerProvider);
    final controller = ref.read(sleepTimerControllerProvider.notifier);
    return _SleepTimerSettings(
      state: state,
      strings: strings,
      onEnabledChanged: controller.setEnabled,
      onDurationSelected: controller.selectDuration,
      onCustomDuration: () => onCustomDuration(state),
    );
  }
}

class _SleepTimerSettings extends StatelessWidget {
  const _SleepTimerSettings({
    required this.state,
    required this.strings,
    required this.onEnabledChanged,
    required this.onDurationSelected,
    required this.onCustomDuration,
  });

  static const _presets = [
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 60),
  ];

  final SleepTimerState state;
  final AppStrings strings;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<Duration> onDurationSelected;
  final VoidCallback onCustomDuration;

  @override
  Widget build(BuildContext context) {
    final customSelected = !_presets.contains(state.selectedDuration);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: AppCardGradientBorder(
        solidInLiquidGlass: true,
        child: Material(
          color: AppColors.cardSurfaceFor(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(appCardRadius),
            side: BorderSide(
              color: AppColors.cardBorderFor(context, solidInLiquidGlass: true),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile.adaptive(
                value: state.isActive,
                onChanged: onEnabledChanged,
                secondary: const Icon(Icons.bedtime_rounded),
                title: Text(
                  strings.automaticShutdown,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  state.isActive
                      ? strings.sleepTimerRemaining(state.remaining)
                      : strings.sleepTimerOff,
                  style: appListCardSubtitleStyle(context),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: state.isActive
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                for (
                                  var index = 0;
                                  index < _presets.length;
                                  index++
                                ) ...[
                                  if (index > 0) const SizedBox(width: 8),
                                  Expanded(
                                    child: _PlaybackOptionButton(
                                      selected:
                                          state.selectedDuration ==
                                          _presets[index],
                                      inactiveIcon: Icons.schedule_rounded,
                                      label: strings.timerMinutes(
                                        _presets[index].inMinutes,
                                      ),
                                      onTap: () =>
                                          onDurationSelected(_presets[index]),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 10),
                            _PlaybackOptionButton(
                              selected: customSelected,
                              inactiveIcon: Icons.tune_rounded,
                              label: strings.customDuration,
                              onTap: onCustomDuration,
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ignore: unused_element
class _CrossfadeSettings extends StatelessWidget {
  const _CrossfadeSettings({
    required this.enabled,
    required this.duration,
    required this.strings,
    required this.onEnabledChanged,
    required this.onDurationSelected,
    super.key,
  });

  final bool enabled;
  final Duration duration;
  final AppStrings strings;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<Duration> onDurationSelected;

  @override
  Widget build(BuildContext context) {
    final desktopLayout =
        AppPlatform.isDesktop &&
        Theme.of(context).platform != TargetPlatform.android;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: desktopLayout ? double.infinity : 520,
      ),
      child: AppCardGradientBorder(
        solidInLiquidGlass: true,
        child: Material(
          color: AppColors.cardSurfaceFor(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(appCardRadius),
            side: BorderSide(
              color: AppColors.cardBorderFor(context, solidInLiquidGlass: true),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Reproducción automática (como Spotify).
              ValueListenableBuilder<bool>(
                valueListenable: GhostAutoplay.enabled,
                builder: (context, autoplay, _) {
                  unawaited(GhostAutoplay.load());
                  return SwitchListTile.adaptive(
                  key: const ValueKey('settings-autoplay-switch'),
                  value: autoplay,
                  onChanged: (value) => GhostAutoplay.set(value),
                  secondary: const Icon(Icons.all_inclusive_rounded),
                  title: const Text(
                    'Reproducción automática',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    'Cuando se acaba la canción o la lista, sigue con música parecida.',
                    style: appListCardSubtitleStyle(context),
                  ),
                );
                },
              ),
              if (AppPlatform.isMobile) ...[
                const Divider(height: 1),
                // Pantalla encendida (como el "Keep screen on" de BitChord).
                ValueListenableBuilder<bool>(
                  valueListenable: GhostScreenAwake.enabled,
                  builder: (context, keepOn, _) {
                    unawaited(GhostScreenAwake.load());
                    return SwitchListTile.adaptive(
                      key: const ValueKey('settings-keep-screen-on-switch'),
                      value: keepOn,
                      onChanged: (value) =>
                          unawaited(GhostScreenAwake.set(value)),
                      secondary: const Icon(Icons.light_mode_rounded),
                      title: const Text(
                        'Mantener pantalla encendida',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        'Con el reproductor abierto el celular no se apaga '
                        'solo. Con la letra abierta ya pasa siempre.',
                        style: appListCardSubtitleStyle(context),
                      ),
                    );
                  },
                ),
              ],
              const Divider(height: 1),
              ValueListenableBuilder<bool>(
                valueListenable: GhostScreenAwake.glassSongs,
                builder: (context, glass, _) {
                  unawaited(GhostScreenAwake.load());
                  return SwitchListTile.adaptive(
                    key: const ValueKey('settings-glass-songs-switch'),
                    value: glass,
                    onChanged: (value) =>
                        unawaited(GhostScreenAwake.setGlassSongs(value)),
                    secondary: const Icon(Icons.blur_on_rounded),
                    title: const Text(
                      'Efecto vidrio en las canciones',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      'Las canciones de las listas se ven como vidrio '
                      'transparente con brillo.',
                      style: appListCardSubtitleStyle(context),
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              ValueListenableBuilder<bool>(
                valueListenable: GhostScreenAwake.hideGrabber,
                builder: (context, hidden, _) {
                  unawaited(GhostScreenAwake.load());
                  return SwitchListTile.adaptive(
                    key: const ValueKey('settings-hide-grabber-switch'),
                    value: hidden,
                    onChanged: (value) =>
                        unawaited(GhostScreenAwake.setHideGrabber(value)),
                    secondary: const Icon(Icons.horizontal_rule_rounded),
                    title: const Text(
                      'Ocultar la rayita del reproductor',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      'Quita la barrita de arriba. Igual podés deslizar hacia '
                      'abajo para cerrarlo.',
                      style: appListCardSubtitleStyle(context),
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const ValueKey('settings-crossfade-switch'),
                value: enabled,
                onChanged: onEnabledChanged,
                secondary: const Icon(Icons.multitrack_audio_rounded),
                title: Text(
                  strings.crossfade,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  strings.crossfadeSummary,
                  style: appListCardSubtitleStyle(context),
                ),
              ),
              AnimatedSwitcher(
                key: const ValueKey('settings-crossfade-options-transition'),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                reverseDuration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 140),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => ClipRect(
                  child: SizeTransition(
                    sizeFactor: animation,
                    alignment: Alignment.topCenter,
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                ),
                child: enabled
                    ? Padding(
                        key: const ValueKey('settings-crossfade-options'),
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: _CrossfadeDurationSlider(
                          duration: duration,
                          strings: strings,
                          onDurationSelected: onDurationSelected,
                        ),
                      )
                    : const SizedBox.shrink(
                        key: ValueKey('settings-crossfade-options-hidden'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkipSilenceSettings extends StatelessWidget {
  const _SkipSilenceSettings({
    required this.enabled,
    required this.strings,
    required this.onEnabledChanged,
    super.key,
  });

  final bool enabled;
  final AppStrings strings;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) {
    final desktopLayout =
        AppPlatform.isDesktop &&
        Theme.of(context).platform != TargetPlatform.android;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: desktopLayout ? double.infinity : 520,
      ),
      child: AppCardGradientBorder(
        solidInLiquidGlass: true,
        child: Material(
          color: AppColors.cardSurfaceFor(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(appCardRadius),
            side: BorderSide(
              color: AppColors.cardBorderFor(context, solidInLiquidGlass: true),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile.adaptive(
            key: const ValueKey('settings-skip-silence-switch'),
            value: enabled,
            onChanged: onEnabledChanged,
            secondary: const Icon(Icons.fast_forward_rounded),
            title: Text(
              strings.skipSilence,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              strings.skipSilenceSummary,
              style: appListCardSubtitleStyle(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _CrossfadeDurationSlider extends StatefulWidget {
  const _CrossfadeDurationSlider({
    required this.duration,
    required this.strings,
    required this.onDurationSelected,
  });

  final Duration duration;
  final AppStrings strings;
  final ValueChanged<Duration> onDurationSelected;

  @override
  State<_CrossfadeDurationSlider> createState() =>
      _CrossfadeDurationSliderState();
}

class _CrossfadeDurationSliderState extends State<_CrossfadeDurationSlider> {
  static const _thumbDiameter = 18.0;
  static const _trackHeight = 3.0;
  static const _labelTargetWidth = 48.0;

  int? _dragPreviewIndex;
  bool _isDragging = false;

  @override
  Widget build(BuildContext context) {
    final durations = supportedCrossfadeDurations;
    const labeledSeconds = [1, 5, 10, 15];
    final committedIndex = durations
        .indexOf(widget.duration)
        .clamp(0, durations.length - 1);
    final selectedIndex = (_dragPreviewIndex ?? committedIndex).clamp(
      0,
      durations.length - 1,
    );
    final accent = AppColors.downloadAccentFor(context);
    final inactive = AppColors.menuInactiveSliderFor(context);
    final selected = durations[selectedIndex];
    final increasedIndex = (selectedIndex + 1).clamp(0, durations.length - 1);
    final decreasedIndex = (selectedIndex - 1).clamp(0, durations.length - 1);
    final motionDuration =
        MediaQuery.disableAnimationsOf(context) || _isDragging
        ? Duration.zero
        : const Duration(milliseconds: 150);

    void previewIndex(int index) {
      final nextIndex = index.clamp(0, durations.length - 1);
      if (_dragPreviewIndex != nextIndex) {
        setState(() => _dragPreviewIndex = nextIndex);
      }
    }

    void commitIndex(int index) {
      final next = durations[index.clamp(0, durations.length - 1)];
      if (_dragPreviewIndex != null) {
        setState(() => _dragPreviewIndex = null);
      }
      if (next != widget.duration) {
        widget.onDurationSelected(next);
      }
    }

    return Semantics(
      container: true,
      slider: true,
      label: widget.strings.crossfadeDuration,
      value: widget.strings.secondsShort(selected.inSeconds),
      increasedValue: widget.strings.secondsShort(
        durations[increasedIndex].inSeconds,
      ),
      decreasedValue: widget.strings.secondsShort(
        durations[decreasedIndex].inSeconds,
      ),
      onIncrease: selectedIndex < durations.length - 1
          ? () => commitIndex(selectedIndex + 1)
          : null,
      onDecrease: selectedIndex > 0
          ? () => commitIndex(selectedIndex - 1)
          : null,
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.strings.crossfadeDuration,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: AppColors.contentSubtitleFor(context),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                AnimatedSwitcher(
                  duration: motionDuration,
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: Text(
                    key: ValueKey(
                      'settings-crossfade-current-${selected.inSeconds}s',
                    ),
                    widget.strings.secondsShort(selected.inSeconds),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            SizedBox(
              key: const ValueKey('settings-crossfade-duration-slider'),
              height: 48,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final thumbRadius = _thumbDiameter / 2;
                  final usableWidth = (width - _thumbDiameter).clamp(
                    1.0,
                    double.infinity,
                  );
                  final selectedFraction =
                      selectedIndex / (durations.length - 1);
                  final thumbLeft = usableWidth * selectedFraction;
                  final trackTop = (constraints.maxHeight - _trackHeight) / 2;
                  final thumbTop = (constraints.maxHeight - _thumbDiameter) / 2;

                  int indexForPosition(double dx) {
                    final fraction = ((dx - thumbRadius) / usableWidth).clamp(
                      0.0,
                      1.0,
                    );
                    return (fraction * (durations.length - 1)).round();
                  }

                  KeyEventResult handleKeyEvent(
                    FocusNode node,
                    KeyEvent event,
                  ) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                        event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      commitIndex(selectedIndex - 1);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
                        event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      commitIndex(selectedIndex + 1);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.home) {
                      commitIndex(0);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.end) {
                      commitIndex(durations.length - 1);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  }

                  return Focus(
                    onKeyEvent: handleKeyEvent,
                    child: Builder(
                      builder: (focusContext) {
                        final focused = Focus.of(focusContext).hasFocus;
                        return AnimatedContainer(
                          duration: motionDuration,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: focused
                                  ? accent.withValues(alpha: 0.7)
                                  : Colors.transparent,
                            ),
                          ),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapDown: (_) {
                                Focus.of(focusContext).requestFocus();
                              },
                              onTapUp: (details) {
                                commitIndex(
                                  indexForPosition(details.localPosition.dx),
                                );
                              },
                              onHorizontalDragStart: (details) {
                                Focus.of(focusContext).requestFocus();
                                setState(() {
                                  _isDragging = true;
                                  _dragPreviewIndex = indexForPosition(
                                    details.localPosition.dx,
                                  );
                                });
                              },
                              onHorizontalDragUpdate: (details) => previewIndex(
                                indexForPosition(details.localPosition.dx),
                              ),
                              onHorizontalDragEnd: (_) {
                                final preview =
                                    _dragPreviewIndex ?? committedIndex;
                                setState(() => _isDragging = false);
                                commitIndex(preview);
                              },
                              onHorizontalDragCancel: () {
                                if (_isDragging || _dragPreviewIndex != null) {
                                  setState(() {
                                    _isDragging = false;
                                    _dragPreviewIndex = null;
                                  });
                                }
                              },
                              child: Stack(
                                children: [
                                  Positioned(
                                    left: thumbRadius,
                                    right: thumbRadius,
                                    top: trackTop,
                                    height: _trackHeight,
                                    child: DecoratedBox(
                                      key: const ValueKey(
                                        'settings-crossfade-duration-track',
                                      ),
                                      decoration: BoxDecoration(
                                        color: inactive,
                                        borderRadius: BorderRadius.circular(
                                          _trackHeight / 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  AnimatedPositioned(
                                    key: const ValueKey(
                                      'settings-crossfade-duration-fill',
                                    ),
                                    duration: motionDuration,
                                    curve: Curves.easeOutCubic,
                                    left: thumbRadius,
                                    top: trackTop,
                                    width: usableWidth * selectedFraction,
                                    height: _trackHeight,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: accent,
                                        borderRadius: BorderRadius.circular(
                                          _trackHeight / 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  for (
                                    var index = 0;
                                    index < durations.length;
                                    index++
                                  )
                                    Positioned(
                                      left:
                                          thumbRadius +
                                          usableWidth *
                                              (index / (durations.length - 1)) -
                                          3,
                                      top: (constraints.maxHeight - 6) / 2,
                                      width: 6,
                                      height: 6,
                                      child: DecoratedBox(
                                        key: ValueKey(
                                          'settings-crossfade-tick-'
                                          '${durations[index].inSeconds}s',
                                        ),
                                        decoration: BoxDecoration(
                                          color: index <= selectedIndex
                                              ? accent
                                              : inactive,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                  AnimatedPositioned(
                                    key: const ValueKey(
                                      'settings-crossfade-duration-thumb',
                                    ),
                                    duration: motionDuration,
                                    curve: Curves.easeOutCubic,
                                    left: thumbLeft,
                                    top: thumbTop,
                                    width: _thumbDiameter,
                                    height: _thumbDiameter,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: accent,
                                        shape: BoxShape.circle,
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0x30000000),
                                            blurRadius: 5,
                                            offset: Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
            SizedBox(
              height: 48,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final usableWidth = (width - _thumbDiameter).clamp(
                    1.0,
                    double.infinity,
                  );
                  final targetWidth = width < _labelTargetWidth
                      ? width
                      : _labelTargetWidth;
                  return Stack(
                    children: [
                      for (final seconds in labeledSeconds)
                        Builder(
                          builder: (context) {
                            final fraction =
                                (seconds - 1) / (durations.length - 1);
                            final markerCenter =
                                _thumbDiameter / 2 + usableWidth * fraction;
                            final left = (markerCenter - targetWidth / 2).clamp(
                              0.0,
                              width - targetWidth,
                            );
                            final translation =
                                markerCenter - (left + targetWidth / 2);
                            return Positioned(
                              left: left,
                              top: 0,
                              width: targetWidth,
                              height: 48,
                              child: InkWell(
                                key: ValueKey('settings-crossfade-${seconds}s'),
                                onTap: () => commitIndex(seconds - 1),
                                borderRadius: BorderRadius.circular(6),
                                child: Transform.translate(
                                  offset: Offset(translation, 0),
                                  child: Center(
                                    child: Text(
                                      widget.strings.secondsShort(seconds),
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: seconds == selected.inSeconds
                                                ? accent
                                                : AppColors.contentSubtitleFor(
                                                    context,
                                                  ),
                                            fontWeight:
                                                seconds == selected.inSeconds
                                                ? FontWeight.w900
                                                : FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackOptionButton extends StatelessWidget {
  const _PlaybackOptionButton({
    required this.selected,
    required this.inactiveIcon,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final IconData inactiveIcon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(appListCardIconRadius);
    return SizedBox(
      height: 52,
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(
                alpha: AppColors.cardSurfaceOpacityFor(context),
              )
            : AppColors.cardSurfaceFor(context),
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected ? Icons.check_rounded : inactiveIcon,
                  size: 19,
                  color: selected ? colors.onSurface : colors.primary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({
    this.titleKey,
    required this.title,
    required this.children,
  });

  final Key? titleKey;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: appSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal:
                  appTabTitleHorizontalPadding -
                  _settingsRootCardHorizontalPadding,
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 18,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Theme.of(context).colorScheme.primary,
                        Theme.of(context).colorScheme.secondary,
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    key: titleKey,
                    style: appSectionTitleStyle(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: appGroupHeadingGap),
          ...children,
        ],
      ),
    );
  }
}

class _StorageSettings extends StatelessWidget {
  const _StorageSettings({
    required this.strings,
    required this.canChangeDownloadDirectory,
    required this.downloadPathController,
    required this.downloadPathFocusNode,
    required this.busy,
    required this.onBrowse,
    required this.onImportBackup,
    required this.onImportCsv,
    required this.onExportBackup,
    required this.onExportCsv,
  });

  final AppStrings strings;
  final bool canChangeDownloadDirectory;
  final TextEditingController downloadPathController;
  final FocusNode downloadPathFocusNode;
  final bool busy;
  final VoidCallback onBrowse;
  final VoidCallback onImportBackup;
  final VoidCallback onImportCsv;
  final VoidCallback onExportBackup;
  final VoidCallback onExportCsv;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (canChangeDownloadDirectory) ...[
          Text(strings.downloads, style: appSectionTitleStyle(context)),
          const SizedBox(height: 8),
          _PathField(
            controller: downloadPathController,
            focusNode: downloadPathFocusNode,
            label: strings.folder,
            icon: Icons.folder_rounded,
            browseTooltip: strings.browseFolder,
            onBrowse: onBrowse,
          ),
          const SizedBox(height: appSectionGap),
        ],
        _StorageTransferSection(
          title: strings.importData,
          children: [
            _SettingsEntryCard(
              key: const ValueKey('storage-import-backup'),
              icon: Icons.settings_backup_restore_rounded,
              title: strings.importFromLocalBackup,
              subtitle: strings.importBackupSummary,
              onTap: busy ? null : onImportBackup,
            ),
            const SizedBox(height: appCardGap),
            _SettingsEntryCard(
              key: const ValueKey('storage-import-csv'),
              icon: Icons.upload_file_rounded,
              title: strings.importFromCsv,
              subtitle: strings.importCsvSummary,
              onTap: busy ? null : onImportCsv,
            ),
          ],
        ),
        const SizedBox(height: appSectionGap),
        _StorageTransferSection(
          title: strings.exportData,
          children: [
            _SettingsEntryCard(
              key: const ValueKey('storage-export-backup'),
              icon: Icons.inventory_2_rounded,
              title: strings.exportLocalBackup,
              subtitle: strings.exportBackupSummary,
              onTap: busy ? null : onExportBackup,
            ),
            const SizedBox(height: appCardGap),
            _SettingsEntryCard(
              key: const ValueKey('storage-export-csv'),
              icon: Icons.download_for_offline_rounded,
              title: strings.exportToCsv,
              subtitle: strings.exportCsvSummary,
              onTap: busy ? null : onExportCsv,
            ),
          ],
        ),
      ],
    );
  }
}

bool _sameLocalMusicFilters(
  Set<LocalMusicFilter> first,
  Set<LocalMusicFilter> second,
) {
  return first.length == second.length && first.containsAll(second);
}

class _LocalMusicFiltersDialog extends StatefulWidget {
  const _LocalMusicFiltersDialog({
    required this.filters,
    required this.strings,
  });

  final Set<LocalMusicFilter> filters;
  final AppStrings strings;

  @override
  State<_LocalMusicFiltersDialog> createState() =>
      _LocalMusicFiltersDialogState();
}

class _LocalMusicFiltersDialogState extends State<_LocalMusicFiltersDialog> {
  late final Set<LocalMusicFilter> _filters = widget.filters.toSet();

  void _setFilter(LocalMusicFilter filter, {required bool selected}) {
    setState(() {
      if (selected) {
        _filters.add(filter);
      } else {
        _filters.remove(filter);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return AppAlertDialog(
      key: const ValueKey('settings-local-music-filters-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.localMusicFilters),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-whatsapp'),
              selected: _filters.contains(LocalMusicFilter.hideWhatsAppAudio),
              icon: Icons.chat_rounded,
              title: strings.hideWhatsAppAudio,
              subtitle: strings.hideWhatsAppAudioSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideWhatsAppAudio,
                selected: selected,
              ),
            ),
            const SizedBox(height: 8),
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-telegram'),
              selected: _filters.contains(LocalMusicFilter.hideTelegramAudio),
              icon: Icons.send_rounded,
              title: strings.hideTelegramAudio,
              subtitle: strings.hideTelegramAudioSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideTelegramAudio,
                selected: selected,
              ),
            ),
            const SizedBox(height: 8),
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-recordings'),
              selected: _filters.contains(LocalMusicFilter.hideAudioRecordings),
              icon: Icons.mic_off_rounded,
              title: strings.hideAudioRecordings,
              subtitle: strings.hideAudioRecordingsSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideAudioRecordings,
                selected: selected,
              ),
            ),
            const SizedBox(height: 8),
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-short-tracks'),
              selected: _filters.contains(
                LocalMusicFilter.hideTracksUnder30Seconds,
              ),
              icon: Icons.timer_off_outlined,
              title: strings.hideTracksUnder30Seconds,
              subtitle: strings.hideTracksUnder30SecondsSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideTracksUnder30Seconds,
                selected: selected,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('local-music-filters-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          key: const ValueKey('local-music-filters-apply'),
          onPressed: () => Navigator.of(
            context,
          ).pop(Set<LocalMusicFilter>.unmodifiable(_filters)),
          child: Text(strings.apply),
        ),
      ],
    );
  }
}

class _LocalMusicFilterOption extends StatelessWidget {
  const _LocalMusicFilterOption({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onChanged,
    super.key,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? colors.primaryContainer.withValues(
              alpha: AppColors.cardSurfaceOpacityFor(context),
            )
          : AppColors.cardSurfaceFor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(appListCardIconRadius),
        side: BorderSide(
          color: selected ? colors.primary : colors.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: CheckboxListTile.adaptive(
        value: selected,
        onChanged: (value) => onChanged(value ?? false),
        secondary: Icon(
          icon,
          color: selected ? colors.primary : colors.onSurfaceVariant,
        ),
        title: Text(title),
        subtitle: Text(subtitle, style: appListCardSubtitleStyle(context)),
        controlAffinity: ListTileControlAffinity.trailing,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      ),
    );
  }
}

class _StorageTransferSection extends StatelessWidget {
  const _StorageTransferSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: appSectionTitleStyle(context)),
        const SizedBox(height: appGroupHeadingGap),
        ...children,
      ],
    );
  }
}

class _LiveRequestStorageCard extends StatelessWidget {
  const _LiveRequestStorageCard({
    required this.state,
    required this.strings,
    required this.onChanged,
  });

  final TikTokLiveState? state;
  final AppStrings strings;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final liveState = state;
    final savesToLibrary = liveState?.saveRequestsToLibrary ?? false;
    final hasQueuedRequests = liveState?.liveQueue.isNotEmpty ?? false;
    final canChange = liveState != null && !hasQueuedRequests;
    return _SettingsEntryCard(
      key: const ValueKey('settings-card-live-request-storage'),
      icon: savesToLibrary
          ? Icons.bookmark_added_rounded
          : Icons.bookmark_add_outlined,
      title: strings.saveLiveRequestsToLibrary,
      subtitle: hasQueuedRequests
          ? strings.saveLiveRequestsToLibraryLocked
          : savesToLibrary
          ? strings.saveLiveRequestsToLibraryEnabled
          : strings.saveLiveRequestsToLibraryDisabled,
      onTap: canChange ? () => onChanged(!savesToLibrary) : null,
      trailing: Switch.adaptive(
        key: const ValueKey('tiktok-live-save-requests-to-library'),
        value: savesToLibrary,
        onChanged: canChange ? onChanged : null,
      ),
    );
  }
}

class _TikTokLiveSettings extends StatelessWidget {
  const _TikTokLiveSettings({
    required this.controller,
    required this.focusNode,
    required this.state,
    required this.strings,
    required this.onConnect,
    required this.onDisconnect,
    required this.onCommandPermissionChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final TikTokLiveState state;
  final AppStrings strings;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;
  final _TikTokCommandPermissionChanged onCommandPermissionChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final bubble = dark ? const Color(0xFF1C1C1E) : theme.colorScheme.surfaceContainerHigh;
    final connected = state.isConnected;
    final busy = state.isBusy;
    final (heroA, heroB) = switch (state.status) {
      TikTokLiveStatus.connected => (const Color(0xFFFF4D8D), const Color(0xFF7C3AED)),
      TikTokLiveStatus.connecting => (const Color(0xFF4DD0E1), const Color(0xFF3949AB)),
      TikTokLiveStatus.error ||
      TikTokLiveStatus.liveEnded => (const Color(0xFFFF8A65), const Color(0xFFB71C1C)),
      _ => (const Color(0xFF455A64), const Color(0xFF1C1C24)),
    };

    Widget chip(IconData icon, String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 760),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Tarjeta de estado del Live.
          AnimatedContainer(
            key: const ValueKey('tiktok-live-session-details'),
            duration: const Duration(milliseconds: 300),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [heroA, heroB],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.2),
                      ),
                      child: Icon(
                        connected
                            ? Icons.sensors_rounded
                            : busy
                            ? Icons.wifi_tethering_rounded
                            : Icons.sensors_off_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            connected ? 'En vivo' : strings.tiktokLive,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            state.message,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(_statusIcon(state.status), color: Colors.white),
                  ],
                ),
                if ((state.roomId?.isNotEmpty ?? false) ||
                    state.pendingPlayCommands > 0 ||
                    state.lastCommand != null) ...[
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (state.roomId != null && state.roomId!.isNotEmpty)
                        chip(Icons.meeting_room_rounded, '${strings.roomId}: ${state.roomId}'),
                      if (state.pendingPlayCommands > 0)
                        chip(
                          Icons.queue_music_rounded,
                          '${strings.pendingRequests}: ${state.pendingPlayCommands}',
                        ),
                      if (state.lastCommand != null)
                        chip(
                          Icons.chat_bubble_rounded,
                          '${state.lastCommand!.text}'
                          '${_commandRoleSuffix(state.lastCommand!, strings)}',
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Usuario y botón.
          Container(
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
            decoration: BoxDecoration(
              color: bubble,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                Icon(Icons.alternate_email_rounded, color: onSurface.withValues(alpha: 0.6)),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const ValueKey('tiktok-live-user-field'),
                    controller: controller,
                    focusNode: focusNode,
                    enabled: !busy && !connected,
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: strings.tiktokLiveUser,
                    ),
                    onSubmitted: (_) {
                      if (!connected && !busy) onConnect();
                    },
                  ),
                ),
                connected || busy
                    ? FilledButton.tonalIcon(
                        key: const ValueKey('tiktok-live-disconnect'),
                        style: FilledButton.styleFrom(shape: const StadiumBorder()),
                        icon: Icon(busy ? Icons.close_rounded : Icons.stop_circle_rounded),
                        label: Text(strings.disconnect),
                        onPressed: onDisconnect,
                      )
                    : FilledButton.icon(
                        key: const ValueKey('tiktok-live-connect'),
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          backgroundColor: const Color(0xFFFF4D8D),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.bolt_rounded),
                        label: Text(strings.connect),
                        onPressed: onConnect,
                      ),
              ],
            ),
          ),
          const _LiveOverlayServerControl(),
          const SizedBox(height: 20),
          Text(
            strings.commandPermissions,
            style: TextStyle(
              color: onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          for (final (i, audience) in TikTokCommandAudience.values.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            _TikTokCommandAudienceSection(
              audience: audience,
              permissions: state.commandPermissions,
              strings: strings,
              onChanged: onCommandPermissionChanged,
            ),
          ],
        ],
      ),
    );
  }

  IconData _statusIcon(TikTokLiveStatus status) {
    return switch (status) {
      TikTokLiveStatus.connected => Icons.check_circle_rounded,
      TikTokLiveStatus.connecting => Icons.sync_rounded,
      TikTokLiveStatus.error => Icons.error_rounded,
      TikTokLiveStatus.liveEnded => Icons.stop_circle_rounded,
      _ => Icons.info_rounded,
    };
  }

  String _commandRoleSuffix(TikTokLiveChatCommand command, AppStrings strings) {
    final roles = <String>[
      if (command.isModerator) strings.moderator,
      if (command.isFollower) strings.follower,
      if (command.isSubscriber) strings.subscriber,
    ];
    return roles.isEmpty ? '' : ' - ${roles.join(', ')}';
  }
}

class _LiveOverlayServerControl extends ConsumerWidget {
  const _LiveOverlayServerControl();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final available = ref.watch(liveOverlayAvailableProvider);
    if (!available || Theme.of(context).platform != TargetPlatform.windows) {
      return const SizedBox.shrink();
    }

    final overlay = ref.watch(liveOverlayControllerProvider);
    final strings = ref.watch(appStringsProvider);
    final canStop = overlay.isActive;
    final canStart =
        !overlay.isBusy &&
        !overlay.isActive &&
        overlay.status != LiveOverlayStatus.unsupported;
    final canToggle = canStop || canStart;
    final subtitle = switch (overlay.status) {
      LiveOverlayStatus.inactive => strings.liveOverlayInactive,
      LiveOverlayStatus.starting => strings.liveOverlayStarting,
      LiveOverlayStatus.active =>
        overlay.error ??
            strings.liveOverlayActive(
              (overlay.url ?? Uri.parse(liveOverlayUrl)).toString(),
            ),
      LiveOverlayStatus.stopping => strings.liveOverlayStopping,
      LiveOverlayStatus.unsupported =>
        overlay.error ?? strings.liveOverlayUnsupported,
      LiveOverlayStatus.error => overlay.error ?? strings.liveOverlayError,
    };

    void toggle() {
      final controller = ref.read(liveOverlayControllerProvider.notifier);
      if (overlay.isActive) {
        unawaited(controller.stop());
      } else if (canStart) {
        unawaited(controller.start());
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: _SettingsEntryCard(
        key: const ValueKey('tiktok-live-overlay-card'),
        icon: overlay.isActive ? Icons.language_rounded : Icons.web_rounded,
        title: strings.liveOverlay,
        subtitle: subtitle,
        onTap: canToggle ? toggle : null,
        accent:
            overlay.status == LiveOverlayStatus.error ||
                overlay.status == LiveOverlayStatus.unsupported
            ? Theme.of(context).colorScheme.error
            : null,
        trailing: overlay.isBusy
            ? const SizedBox.square(
                key: ValueKey('tiktok-live-overlay-progress'),
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (overlay.isActive) ...[
                    IconButton(
                      key: const ValueKey('tiktok-live-overlay-copy-url'),
                      tooltip: strings.copyOverlayUrl,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(
                        Clipboard.setData(
                          ClipboardData(
                            text: (overlay.url ?? Uri.parse(liveOverlayUrl))
                                .toString(),
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.content_copy_rounded, size: 20),
                    ),
                    IconButton(
                      key: const ValueKey('tiktok-live-overlay-preview'),
                      tooltip: strings.openOverlayPreview,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(
                        launchUrl(
                          overlay.url ?? Uri.parse(liveOverlayUrl),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 20),
                    ),
                  ],
                  Switch.adaptive(
                    key: const ValueKey('tiktok-live-overlay-switch'),
                    value: overlay.isActive,
                    onChanged: canToggle ? (_) => toggle() : null,
                  ),
                ],
              ),
      ),
    );
  }
}

class _TikTokCommandAudienceSection extends StatelessWidget {
  const _TikTokCommandAudienceSection({
    required this.audience,
    required this.permissions,
    required this.strings,
    required this.onChanged,
  });

  final TikTokCommandAudience audience;
  final TikTokCommandPermissions permissions;
  final AppStrings strings;
  final _TikTokCommandPermissionChanged onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final (a, b) = switch (audience) {
      TikTokCommandAudience.everyone => (const Color(0xFF64B5F6), const Color(0xFF1565C0)),
      TikTokCommandAudience.followers => (const Color(0xFFFF8A80), const Color(0xFFC2185B)),
      TikTokCommandAudience.moderators => (const Color(0xFF81C784), const Color(0xFF2E7D32)),
      TikTokCommandAudience.subscribers => (const Color(0xFFFFD54F), const Color(0xFFF57F17)),
    };
    return Container(
      key: ValueKey('tiktok-command-section-${audience.name}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1C1C1E) : theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [a, b]),
                ),
                child: Icon(_icon, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      style: TextStyle(
                        color: onSurface,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      _hint,
                      style: TextStyle(
                        color: onSurface.withValues(alpha: 0.55),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final command in TikTokLiveCommand.values)
                _commandChip(context, command, a),
            ],
          ),
        ],
      ),
    );
  }

  Widget _commandChip(
    BuildContext context,
    TikTokLiveCommand command,
    Color color,
  ) {
    final inherited =
        audience != TikTokCommandAudience.everyone &&
        permissions.everyone.contains(command);
    final selected =
        inherited || permissions.isExplicitlyEnabled(audience, command);
    return Tooltip(
      message: inherited
          ? '${_commandDescription(command)} ${strings.commandAllowedForEveryone}'
          : _commandDescription(command),
      child: FilterChip(
        key: ValueKey('tiktok-command-${audience.name}-${command.name}'),
        shape: const StadiumBorder(),
        showCheckmark: false,
        selected: selected,
        selectedColor: color.withValues(alpha: 0.28),
        avatar: Icon(
          switch (command) {
            TikTokLiveCommand.play => Icons.play_arrow_rounded,
            TikTokLiveCommand.skip => Icons.skip_next_rounded,
            TikTokLiveCommand.revoke => Icons.undo_rounded,
            TikTokLiveCommand.stop => Icons.stop_rounded,
          },
          size: 18,
        ),
        label: Text(_commandLabel(command)),
        onSelected: inherited
            ? null
            : (value) => onChanged(audience, command, value),
      ),
    );
  }

  IconData get _icon => switch (audience) {
    TikTokCommandAudience.everyone => Icons.groups_rounded,
    TikTokCommandAudience.followers => Icons.person_add_alt_1_rounded,
    TikTokCommandAudience.moderators => Icons.shield_rounded,
    TikTokCommandAudience.subscribers => Icons.workspace_premium_rounded,
  };

  String get _title => switch (audience) {
    TikTokCommandAudience.everyone => strings.everyone,
    TikTokCommandAudience.followers => strings.followers,
    TikTokCommandAudience.moderators => strings.moderators,
    TikTokCommandAudience.subscribers => strings.subscribers,
  };

  String get _hint => switch (audience) {
    TikTokCommandAudience.everyone => strings.everyoneCommandPermissionsHint,
    TikTokCommandAudience.followers => strings.followerCommandPermissionsHint,
    TikTokCommandAudience.moderators => strings.moderatorCommandPermissionsHint,
    TikTokCommandAudience.subscribers =>
      strings.subscriberCommandPermissionsHint,
  };

  String _commandLabel(TikTokLiveCommand command) => switch (command) {
    TikTokLiveCommand.play => strings.livePlayCommand,
    TikTokLiveCommand.skip => strings.liveSkipCommand,
    TikTokLiveCommand.revoke => strings.liveRevokeCommand,
    TikTokLiveCommand.stop => strings.liveStopCommand,
  };

  String _commandDescription(TikTokLiveCommand command) => switch (command) {
    TikTokLiveCommand.play => strings.livePlayCommandDescription,
    TikTokLiveCommand.skip => strings.liveSkipCommandDescription,
    TikTokLiveCommand.revoke => strings.liveRevokeCommandDescription,
    TikTokLiveCommand.stop => strings.liveStopCommandDescription,
  };
}

class _PathField extends StatelessWidget {
  const _PathField({
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.icon,
    required this.browseTooltip,
    required this.onBrowse,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final IconData icon;
  final String browseTooltip;
  final VoidCallback? onBrowse;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 760),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('download-directory-field'),
              controller: controller,
              focusNode: focusNode,
              readOnly: true,
              decoration: InputDecoration(
                labelText: label,
                prefixIcon: Icon(icon),
              ),
            ),
          ),
          if (onBrowse != null) ...[
            const SizedBox(width: 10),
            IconButton.filledTonal(
              key: const ValueKey('download-directory-browse'),
              tooltip: browseTooltip,
              icon: const Icon(Icons.folder_open_rounded),
              onPressed: onBrowse,
            ),
          ],
        ],
      ),
    );
  }
}


/// Colores vivos para el cuadrito del ícono de cada opción de Ajustes.
(Color, Color) _ghostTileColors(IconData? icon) {
  const palette = <(Color, Color)>[
    (Color(0xFF8B6CFF), Color(0xFF4B2FD3)),
    (Color(0xFF1ED760), Color(0xFF0E7A37)),
    (Color(0xFFFF5E7E), Color(0xFFB0164A)),
    (Color(0xFF00C6FF), Color(0xFF0060B8)),
    (Color(0xFFFF9F1C), Color(0xFFB85C00)),
    (Color(0xFF9D4EDD), Color(0xFF5A189A)),
    (Color(0xFF2EC4B6), Color(0xFF0B6E66)),
    (Color(0xFFFF6B35), Color(0xFFA2310C)),
    (Color(0xFF6E7BFF), Color(0xFF26308F)),
    (Color(0xFFFF4D9D), Color(0xFF7A1FA2)),
  ];
  final code = icon?.codePoint ?? 0;
  return palette[code % palette.length];
}

/// Encabezado de Ajustes con tu ícono, tu tema y tu letra.
class _GhostSettingsHero extends ConsumerWidget {
  const _GhostSettingsHero({
    required this.font,
    required this.onPersonalize,
    required this.onChooseFont,
  });

  final PlayerFont font;
  final VoidCallback onPersonalize;
  final VoidCallback onChooseFont;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final theme = ref.watch(ghostVisualThemeProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colors.primary.withValues(alpha: 0.55),
              colors.secondary.withValues(alpha: 0.25),
              colors.surface.withValues(alpha: 0.10),
            ],
          ),
          border: Border.all(color: colors.primary.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: [
                        BoxShadow(
                          color: colors.primary.withValues(alpha: 0.5),
                          blurRadius: 18,
                        ),
                      ],
                    ),
                    child: GhostAvatar(size: 68, onTap: onPersonalize),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GhostMusic',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _GhostHeroChip(
                              icon: Icons.palette_rounded,
                              label: theme.label,
                            ),
                            _GhostHeroChip(
                              icon: Icons.text_fields_rounded,
                              label: font.label,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onPersonalize,
                      icon: const Icon(Icons.brush_rounded, size: 20),
                      label: const Text('Personalizar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onChooseFont,
                      icon: const Icon(Icons.text_fields_rounded, size: 20),
                      label: const Text('Letra'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GhostHeroChip extends StatelessWidget {
  const _GhostHeroChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: colors.onSurface.withValues(alpha: 0.10),
        border: Border.all(color: colors.onSurface.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: colors.onSurface),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

/// Fila para cambiar de tema con un toque.
class _GhostQuickThemes extends ConsumerWidget {
  const _GhostQuickThemes();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(ghostVisualThemeProvider);
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        itemCount: GhostVisualTheme.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final theme = GhostVisualTheme.values[index];
          final isSelected = theme == selected;
          return GestureDetector(
            onTap: () =>
                ref.read(ghostVisualThemeProvider.notifier).select(theme),
            child: SizedBox(
              width: 76,
              child: Column(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 64,
                    height: 64,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected ? colors.primary : Colors.transparent,
                        width: 3,
                      ),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: SweepGradient(
                          colors: [
                            theme.primary,
                            theme.secondary,
                            theme.base,
                            theme.primary,
                          ],
                        ),
                      ),
                      child: isSelected
                          ? const Icon(Icons.check_rounded, color: Colors.white)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    theme.label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.1,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Interruptores de animación del tema y movimiento suave.
class _GhostMotionToggles extends StatelessWidget {
  const _GhostMotionToggles();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: GhostVisualThemeNotifier.animations,
      builder: (context, animated, _) => ValueListenableBuilder<bool>(
        valueListenable: GhostVisualThemeNotifier.smooth,
        builder: (context, smooth, _) => Column(
          children: [
            _SettingsEntryCard(
              key: const ValueKey('settings-card-theme-animations'),
              icon: Icons.animation_rounded,
              title: 'Animaciones del tema',
              subtitle: animated
                  ? 'Nubes, chispas y monedas en movimiento'
                  : 'Fondo quieto (gasta menos)',
              onTap: () =>
                  GhostVisualThemeNotifier.setAnimations(!animated),
              trailing: Switch.adaptive(
                value: animated,
                onChanged: GhostVisualThemeNotifier.setAnimations,
              ),
            ),
            const SizedBox(height: appCardGap),
            _SettingsEntryCard(
              key: const ValueKey('settings-card-theme-smooth'),
              icon: Icons.speed_rounded,
              title: 'Movimiento suave',
              subtitle: smooth
                  ? '60 cuadros por segundo: todo se ve más fluido'
                  : '30 cuadros por segundo: ahorra batería',
              onTap: animated
                  ? () => GhostVisualThemeNotifier.setSmooth(!smooth)
                  : null,
              trailing: Switch.adaptive(
                value: smooth,
                onChanged: animated ? GhostVisualThemeNotifier.setSmooth : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GhostModernChoiceTile extends StatelessWidget {
  const _GhostModernChoiceTile({
    super.key,
    required this.selected,
    required this.icon,
    required this.label,
    required this.swatch,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String label;
  final Color swatch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = selected
        ? swatch.withValues(alpha: isDark ? 0.22 : 0.16)
        : (isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04));
    final borderColor = selected
        ? swatch.withValues(alpha: 0.85)
        : scheme.outline.withValues(alpha: 0.22);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: bgColor,
            border: Border.all(
              color: borderColor,
              width: selected ? 1.6 : 1.0,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: swatch.withValues(alpha: 0.24),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? swatch.withValues(alpha: 0.26)
                      : scheme.onSurface.withValues(alpha: 0.07),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 20,
                  color: selected ? swatch : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
