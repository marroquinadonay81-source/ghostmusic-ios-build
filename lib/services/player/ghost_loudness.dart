// Volumen parejo entre canciones (como "Normalizar volumen" de Spotify).
// YouTube dice qué tan fuerte viene grabada cada canción (loudnessDb: cuántos
// dB está por encima de su nivel de referencia). Si viene muy fuerte, se le
// baja eso mismo para que todas suenen parecido. Código propio de GhostMusic.

import 'dart:math' as math;

class GhostLoudness {
  GhostLoudness._();

  /// Opción del Audio Lab (viene apagada).
  static bool enabled = false;

  static final Map<String, double> _db = <String, double>{};

  /// Lo llama el lector de respuestas de YouTube al pedir cada canción.
  static void remember(String videoId, double loudnessDb) {
    _db[videoId] = loudnessDb;
    if (_db.length > 600) _db.remove(_db.keys.first);
  }

  /// Multiplicador de volumen para la canción [id] (1 = sin cambio). Solo
  /// baja (el volumen no puede pasar del máximo), hasta 10 dB.
  static double gainFor(String? id) {
    if (!enabled || id == null) return 1;
    final db = _db[id];
    if (db == null || db <= 0) return 1;
    final cut = db.clamp(0.0, 10.0);
    return math.pow(10, -cut / 20).toDouble();
  }
}
