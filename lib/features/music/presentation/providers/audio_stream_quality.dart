/// Calidad de audio preferida para streaming y descargas.
///
/// El usuario elige la calidad desde Configuración. El selector de formato
/// InnerTube usa esta preferencia para limitar el bitrate máximo de los
/// streams de YouTube Music.
enum AudioStreamQuality {
  /// Máxima calidad disponible (AAC 256 kbps si existe, si no Opus 160 kbps).
  max,

  /// Alta calidad: Opus 160 kbps o la mejor disponible (por defecto).
  high,

  /// Equilibrada: ~128 kbps, buen balance entre calidad y datos.
  balanced,

  /// Ahorro de datos: ~48-64 kbps, calidad básica.
  dataSaver;

  String get code => name;

  /// Bitrate máximo en bits por segundo. `null` significa sin límite.
  int? get maxBitrateBps => switch (this) {
    AudioStreamQuality.max => null,
    AudioStreamQuality.high => null,
    AudioStreamQuality.balanced => 132000,
    AudioStreamQuality.dataSaver => 70000,
  };

  /// Etiqueta corta para mostrar en el reproductor (badge de calidad).
  String get badge => switch (this) {
    AudioStreamQuality.max => 'HiFi',
    AudioStreamQuality.high => 'HD',
    AudioStreamQuality.balanced => 'SD',
    AudioStreamQuality.dataSaver => 'Eco',
  };

  static AudioStreamQuality fromCode(String? code) => switch (code) {
    'max' => AudioStreamQuality.max,
    'high' => AudioStreamQuality.high,
    'balanced' => AudioStreamQuality.balanced,
    'dataSaver' => AudioStreamQuality.dataSaver,
    _ => AudioStreamQuality.max,
  };
}

const defaultAudioStreamQuality = AudioStreamQuality.max;
