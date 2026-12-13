/// Providers are tried in declaration order, regardless of selection order.
enum LyricsProvider {
  betterLyrics,
  youLyPlus,
  lrclib,
  // GhostMusic: respaldos cuando los de arriba no la tienen.
  netEase,
  genius;

  String get code => name;

  String get label => switch (this) {
    LyricsProvider.lrclib => 'LRCLIB',
    // Keep the persisted code for compatibility; the queried backend is
    // LyricsPlus, while YouLy+ is the browser extension that uses it.
    LyricsProvider.youLyPlus => 'LyricsPlus',
    LyricsProvider.betterLyrics => 'Better Lyrics',
    LyricsProvider.netEase => 'NetEase',
    LyricsProvider.genius => 'Genius',
  };

  /// Marca guardada con la lista: sin ella, la lista es de antes de que
  /// existieran NetEase y Genius, y esos se prenden solos.
  static const listVersionMarker = 'list:v2';

  static Set<LyricsProvider> fromCodes(Iterable<String>? codes) {
    if (codes == null) {
      return defaultLyricsProviders;
    }
    final storedCodes = codes.toSet();
    // Listas guardadas antes de NetEase y Genius: esos dos entran prendidos.
    if (!storedCodes.contains(listVersionMarker)) {
      storedCodes
        ..add(LyricsProvider.netEase.code)
        ..add(LyricsProvider.genius.code);
    }
    // An explicit empty choice means no network lyrics providers. Unknown
    // codes from another app version must not silently enable other services.
    return Set<LyricsProvider>.unmodifiable(
      values.where((provider) => storedCodes.contains(provider.code)),
    );
  }
}

const defaultLyricsProviders = <LyricsProvider>{
  LyricsProvider.betterLyrics,
  LyricsProvider.youLyPlus,
  LyricsProvider.lrclib,
  LyricsProvider.netEase,
  LyricsProvider.genius,
};
