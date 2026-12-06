class AppConstants {
  const AppConstants._();

  static const appName = 'GhostMusic';
  static const appVersion = '1.6.66';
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
  /// Repositorio de GitHub donde se publica GhostMusic, como
  /// 'usuario/repositorio'. Mientras esté vacío la app no busca
  /// actualizaciones. Cuando lo tengás, es cambiar solo esta línea.
  static const githubRepository = 'GhostMusicApp/GhostMusic';
  static const githubRepositoryUrl = githubRepository == ''
      ? ''
      : 'https://github.com/$githubRepository';

  /// Página para bajar la versión nueva (el último Release del repo).
  static const appDownloadUrl = githubRepository == ''
      ? ''
      : 'https://github.com/$githubRepository/releases/latest';

  /// Enlace de donación (Ko-fi).
  static const supportDevelopmentUrl = 'https://ko-fi.com/ghostmusic';

  /// Versión para la App Store (se compila con
  /// --dart-define=GHOST_APP_STORE=true). Apple no deja botones de donación
  /// hacia afuera, así que ahí se esconde.
  static const appStoreEdition = bool.fromEnvironment('GHOST_APP_STORE');
}
