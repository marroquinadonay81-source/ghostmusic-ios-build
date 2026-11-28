enum PlayerStyle {
  ghostMusic,
  appleMusic,
  classicVinyl,
  prisma,
  lienzo,
  aether;

  String get code => switch (this) {
    PlayerStyle.ghostMusic => 'ghostMusic',
    PlayerStyle.appleMusic => 'appleMusic',
    PlayerStyle.classicVinyl => 'classicVinyl',
    PlayerStyle.prisma => 'prisma',
    PlayerStyle.lienzo => 'lienzo',
    PlayerStyle.aether => 'aether',
  };

  /// Diseño base de controles que usa cada estilo.
  PlayerStyle get baseLayout => this;

  /// Reproductores nuevos (Prisma y Lienzo): carátula que sube y deja ver la
  /// letra, botones editables y modo video a pantalla completa.
  bool get isFlowLayout =>
      this == PlayerStyle.prisma || this == PlayerStyle.lienzo;

  /// Ya no hay capas animadas de fondo (Onda, Aurora y Espectro se quitaron).
  bool get hasStyleLayer => false;

  static PlayerStyle fromCode(String? code) {
    return switch (code) {
      'ghostMusic' => PlayerStyle.ghostMusic,
      'appleMusic' => PlayerStyle.appleMusic,
      'classicVinyl' => PlayerStyle.classicVinyl,
      'prisma' => PlayerStyle.prisma,
      'lienzo' => PlayerStyle.lienzo,
      // Onda, Aurora y Espectro neón se quitaron: quien los tenía pasa a Prisma.
      'wave' || 'aurora' || 'spectrum' => PlayerStyle.prisma,
      'aether' => PlayerStyle.aether,
      _ => defaultPlayerStyle,
    };
  }
}

// Missing values belong to installations created before player styles were
// configurable, so they must retain Ghost's original player.
const defaultPlayerStyle = PlayerStyle.appleMusic;
