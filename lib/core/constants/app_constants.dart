class AppConstants {
  const AppConstants._();

  static const appName = 'GhostMusic';
  static const appVersion = '1.6.11';
  static const databaseName = 'ghost_music.db';
  /// Nombre del archivo de la biblioteca en versiones anteriores (para no
  /// perder las canciones al actualizar).
  static const legacyDatabaseName = 'bs' 'tream_music.db';
  static const databaseVersion = 9;
  static const fileExportChannel = 'ghost_music/file_export';
  static const androidFileExportChannel = fileExportChannel;
  static const androidScreenChannel = 'ghost_music/screen';
  static const androidSupportedLinksSettingsChannel =
      'ghost_music/supported_links_settings';
  static const androidExternalAudioChannel = 'ghost_music/external_audio';
  static const androidAppActivationChannel = 'ghost_music/app_activation';
  static const defaultSearchLimit = 20;
  static const supportDevelopmentUrl = 'https://ko-fi.com/soybryam06c/donate';
  static const githubRepositoryUrl =
      'https://github.com/BryamContreras/GhostMusic-Music';
  static const appDownloadUrl = 'https://ghostmusic.pages.dev/';
}
