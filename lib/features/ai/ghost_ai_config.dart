/// Configuración de Ghost AI.
///
/// La llave NO va en el código (la app es pública y se podría sacar del
/// APK). Se pasa al compilar con --dart-define=GHOST_AI_KEY=...; sin llave,
/// Ghost AI se esconde de la app.
const String ghostAiApiKey = String.fromEnvironment('GHOST_AI_KEY');

/// Ghost AI solo aparece si la app se compiló con llave.
const bool ghostAiEnabled = ghostAiApiKey != '';

/// Modelos de Google AI Studio que se prueban en orden.
/// (Probados el 13/11/2026: los primeros responden en 1-2 segundos.
/// gemini-3.8-flash a veces dice "mucha demanda", por eso va al final.)
const List<String> ghostAiModels = <String>[
  'gemini-3-flash-preview',
  'gemini-3.5-flash',
  'gemini-3.5-flash-lite',
  'gemini-flash-lite-latest',
  'gemini-3.8-flash',
];

/// Modelos rápidos para los comentarios del locutor (entre canciones).
const List<String> ghostAiFastModels = <String>[
  'gemini-3.5-flash-lite',
  'gemini-3-flash-preview',
  'gemini-flash-lite-latest',
];
