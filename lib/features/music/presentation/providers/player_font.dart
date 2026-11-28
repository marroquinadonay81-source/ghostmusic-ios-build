/// Estilos de letra de GhostMusic (se aplican a toda la app).
enum PlayerFont {
  current,
  nunito,
  lora,
  spaceMono,
  fredoka,
  poppins,
  caladea,
  montserrat,
  oswald,
  bebasNeue,
  playfair,
  comfortaa,
  righteous,
  orbitron,
  pressStart,
  bangers,
  permanentMarker,
  caveat,
  dancingScript,
  pacifico,
  lobster;

  String get code => switch (this) {
    PlayerFont.current => 'current',
    PlayerFont.nunito => 'nunito',
    PlayerFont.lora => 'lora',
    PlayerFont.spaceMono => 'spaceMono',
    PlayerFont.fredoka => 'fredoka',
    _ => name,
  };

  String? get fontFamily => switch (this) {
    PlayerFont.current => null,
    PlayerFont.nunito => 'Nunito',
    PlayerFont.lora => 'Lora',
    PlayerFont.spaceMono => 'Space Mono',
    PlayerFont.fredoka => 'Fredoka',
    PlayerFont.poppins => 'Poppins',
    PlayerFont.caladea => 'Caladea',
    PlayerFont.montserrat => 'Montserrat',
    PlayerFont.oswald => 'Oswald',
    PlayerFont.bebasNeue => 'Bebas Neue',
    PlayerFont.playfair => 'Playfair Display',
    PlayerFont.comfortaa => 'Comfortaa',
    PlayerFont.righteous => 'Righteous',
    PlayerFont.orbitron => 'Orbitron',
    PlayerFont.pressStart => 'Press Start 2P',
    PlayerFont.bangers => 'Bangers',
    PlayerFont.permanentMarker => 'Permanent Marker',
    PlayerFont.caveat => 'Caveat',
    PlayerFont.dancingScript => 'Dancing Script',
    PlayerFont.pacifico => 'Pacifico',
    PlayerFont.lobster => 'Lobster',
  };

  /// Nombre que se muestra en Ajustes.
  String get label => switch (this) {
    PlayerFont.current => 'Del sistema',
    _ => fontFamily!,
  };

  /// Categoría para agrupar en el selector.
  String get category => switch (this) {
    PlayerFont.current ||
    PlayerFont.nunito ||
    PlayerFont.poppins ||
    PlayerFont.montserrat ||
    PlayerFont.comfortaa => 'Limpias',
    PlayerFont.lora || PlayerFont.caladea || PlayerFont.playfair => 'Elegantes',
    PlayerFont.oswald ||
    PlayerFont.bebasNeue ||
    PlayerFont.righteous ||
    PlayerFont.bangers => 'Con fuerza',
    PlayerFont.spaceMono ||
    PlayerFont.orbitron ||
    PlayerFont.pressStart => 'Tech y gamer',
    PlayerFont.fredoka ||
    PlayerFont.permanentMarker ||
    PlayerFont.caveat ||
    PlayerFont.dancingScript ||
    PlayerFont.pacifico ||
    PlayerFont.lobster => 'Divertidas y a mano',
  };

  String get description => switch (this) {
    PlayerFont.current => 'La letra normal de tu teléfono',
    PlayerFont.nunito => 'Redondita y suave',
    PlayerFont.lora => 'Clásica, como de libro',
    PlayerFont.spaceMono => 'Estilo máquina de escribir',
    PlayerFont.fredoka => 'Gordita y alegre',
    PlayerFont.poppins => 'Moderna y limpia',
    PlayerFont.caladea => 'Seria y elegante',
    PlayerFont.montserrat => 'Moderna de afiche',
    PlayerFont.oswald => 'Alta y con carácter',
    PlayerFont.bebasNeue => 'TODO EN MAYÚSCULAS, tipo póster',
    PlayerFont.playfair => 'Elegante de revista',
    PlayerFont.comfortaa => 'Redonda y relajada',
    PlayerFont.righteous => 'Retro de los 80',
    PlayerFont.orbitron => 'Futurista, de nave espacial',
    PlayerFont.pressStart => 'Pixelada de videojuego',
    PlayerFont.bangers => '¡Estilo cómic!',
    PlayerFont.permanentMarker => 'Escrita con plumón',
    PlayerFont.caveat => 'Escrita a mano',
    PlayerFont.dancingScript => 'Cursiva bonita',
    PlayerFont.pacifico => 'Playera y surfera',
    PlayerFont.lobster => 'Cursiva gruesa con estilo',
  };

  /// Las letras muy anchas se ven mejor un poquito más pequeñas.
  double get previewScale => switch (this) {
    PlayerFont.pressStart => 0.62,
    PlayerFont.orbitron => 0.82,
    PlayerFont.bebasNeue || PlayerFont.caveat => 1.12,
    _ => 1.0,
  };

  static PlayerFont fromCode(String? code) {
    switch (code) {
      case 'nunito':
        return PlayerFont.nunito;
      case 'lora':
        return PlayerFont.lora;
      case 'spaceMono':
        return PlayerFont.spaceMono;
      // Keep existing installations on the replacement font they selected.
      case 'mochiyPopOne':
      case 'fredoka':
        return PlayerFont.fredoka;
    }
    for (final font in PlayerFont.values) {
      if (font.name == code) return font;
    }
    return defaultPlayerFont;
  }
}

// Existing installations keep their platform's current typography.
const defaultPlayerFont = PlayerFont.current;
