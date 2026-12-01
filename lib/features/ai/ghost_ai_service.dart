import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ghost_ai_config.dart';

/// Qué quiere hacer el usuario según la IA.
enum GhostAiAction { play, search, favorite, pause, resume, next, playlist, none }

class GhostAiReply {
  const GhostAiReply({
    required this.reply,
    required this.action,
    this.query,
    this.followUp,
    this.playlistName,
    this.queries = const <String>[],
  });

  final String reply;
  final GhostAiAction action;
  final String? query;
  final String? followUp;

  /// Para "playlist": nombre y canciones ("artista - canción").
  final String? playlistName;
  final List<String> queries;
}

class GhostAiException implements Exception {
  GhostAiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Cliente de Gemini (Google AI Studio) sin dependencias extra.
class GhostAiService {
  GhostAiService({String? apiKey}) : _apiKey = apiKey ?? ghostAiApiKey;

  static final GhostAiService instance = GhostAiService();

  final String _apiKey;
  final List<Map<String, Object?>> _history = <Map<String, Object?>>[];
  final Map<String, bool> _thinkingSupported = <String, bool>{};
  String? _workingModel;

  static const String _systemPrompt = '''
Sos "Ghost", el DJ con inteligencia artificial de la app GhostMusic.
Hablás en español, con tono joven, amigable y con buena onda, como locutor de radio.
Respondés SIEMPRE con un único objeto JSON, sin texto extra, con estas claves:
  "reply": lo que vas a decir en voz alta (1 o 2 frases cortas, natural, sin emojis).
  "action": una de "play", "search", "favorite", "pause", "resume", "next", "playlist", "none".
  "query": búsqueda para YouTube Music (artista y canción concretos). Vacío si no aplica.
  "followUp": pregunta corta opcional para después. Vacío si no aplica.
  "name": solo para "playlist": nombre corto y con onda para la playlist.
  "songs": solo para "playlist": lista de 15 a 25 textos "Artista - Canción" reales y variados.
Reglas:
- Si pide escuchar/poner/reproducir algo, usa "play" y en "reply" decí algo como "¡Claro! Empecemos a escuchar <canción> de <artista>." En "followUp" preguntá si la agregás a favoritos.
- Si pide música por estado de ánimo o actividad, elegí vos una canción concreta y popular que encaje y usa "play".
- Si quiere ver opciones, usa "search".
- Si confirma que quiere guardar la canción, usa "favorite".
- "pause", "resume" y "next" controlan la reproducción actual.
- Si pide que le armes/crees/hagas una playlist o lista (por ánimo, género, época, actividad o artista), usa "playlist": elegí canciones reales que existan, sin repetir, y en "reply" decí algo como "¡Va! Te armé la playlist <nombre>."
- Si solo conversa o pregunta de música, respondé corto y usa "none".
''';

  void reset() => _history.clear();

  Future<GhostAiReply> ask(String userText) async {
    _history.add(_turn('user', userText));
    while (_history.length > 12) {
      _history.removeAt(0);
    }
    while (_history.isNotEmpty && _history.first['role'] != 'user') {
      _history.removeAt(0);
    }
    final String raw;
    try {
      raw = await _generate(
        models: ghostAiModels,
        system: _systemPrompt,
        contents: List<Map<String, Object?>>.of(_history),
        json: true,
        timeout: const Duration(seconds: 40),
      );
    } on Object {
      // Se quita la pregunta que falló para que la conversación no quede
      // con dos mensajes seguidos del usuario (Gemini los rechaza).
      if (_history.isNotEmpty && _history.last['role'] == 'user') {
        _history.removeLast();
      }
      rethrow;
    }
    _history.add(_turn('model', raw));
    return _parse(raw);
  }

  /// Frase de locutor para presentar la siguiente canción.
  Future<String?> announce({
    required String title,
    required String artist,
    String? previousTitle,
    String? previousArtist,
  }) async {
    final prompt = StringBuffer()
      ..writeln('Ahora empieza a sonar "$title" de $artist.');
    if (previousTitle != null) {
      prompt.writeln(
        'La canción anterior fue "$previousTitle" de ${previousArtist ?? 'un artista'}.',
      );
    }
    prompt.writeln(
      'Como locutor de radio joven y con onda, presentá la nueva canción en '
      'una o dos frases cortas (máximo 30 palabras). Adaptá el comentario al '
      'género y al sentimiento de la canción (si es triste: "bueno, ya te '
      'divertiste, ahora vamos a llorar con..."; si es de fiesta: "¡súbele que '
      'esto se prende!"; si es romántica, algo para dedicar). Mencioná siempre '
      'el nombre de la canción y del artista. Solo el texto, sin comillas ni emojis.',
    );
    try {
      final raw = await _generate(
        models: ghostAiFastModels,
        system: 'Sos Ghost, locutor de radio de la app GhostMusic. Hablás en español.',
        contents: <Map<String, Object?>>[_turn('user', prompt.toString())],
        json: false,
        timeout: const Duration(seconds: 12),
      );
      final text = raw.replaceAll('"', '').replaceAll('*', '').trim();
      return text.isEmpty ? null : text;
    } on Object {
      return null;
    }
  }

  Map<String, Object?> _turn(String role, String text) => <String, Object?>{
    'role': role,
    'parts': <Object?>[
      <String, Object?>{'text': text},
    ],
  };

  Future<String> _generate({
    required List<String> models,
    required String system,
    required List<Map<String, Object?>> contents,
    required bool json,
    required Duration timeout,
  }) async {
    final ordered = <String>[
      if (_workingModel != null && models.contains(_workingModel)) _workingModel!,
      ...models.where((m) => m != _workingModel),
    ];
    final deadline = DateTime.now().add(timeout);
    Object? lastError;
    for (final model in ordered) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      for (final withThinking in <bool>[
        if (_thinkingSupported[model] != false) true,
        false,
      ]) {
        final config = <String, Object?>{
          'temperature': json ? 0.8 : 1.0,
          if (json) 'responseMimeType': 'application/json',
          if (withThinking)
            'thinkingConfig': <String, Object?>{'thinkingLevel': 'low'},
        };
        final body = jsonEncode(<String, Object?>{
          'systemInstruction': <String, Object?>{
            'parts': <Object?>[
              <String, Object?>{'text': system},
            ],
          },
          'contents': contents,
          'generationConfig': config,
        });
        // Cada modelo tiene máximo 14 s; si se tarda, se prueba el siguiente.
        var attempt = deadline.difference(DateTime.now());
        if (attempt <= Duration.zero) break;
        if (attempt > const Duration(seconds: 14)) {
          attempt = const Duration(seconds: 14);
        }
        try {
          final result = await _post(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$_apiKey',
            body,
          ).timeout(attempt);
          if (result.status == 400 && withThinking) {
            _thinkingSupported[model] = false;
            continue;
          }
          if (result.status != 200) {
            lastError = 'HTTP ${result.status} en $model';
            if (_workingModel == model) _workingModel = null;
            break;
          }
          final text = _extractText(result.body);
          if (text == null || text.trim().isEmpty) {
            lastError = 'respuesta vacía';
            break;
          }
          if (withThinking) _thinkingSupported[model] = true;
          _workingModel = model;
          return text;
        } on TimeoutException {
          lastError = 'tiempo de espera agotado';
          break;
        } on SocketException {
          lastError = 'sin internet';
          break;
        } on Object catch (error) {
          lastError = error;
          break;
        }
      }
    }
    throw GhostAiException('No pude conectarme con la IA ($lastError).');
  }

  Future<({int status, String body})> _post(String url, String body) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 5);
    try {
      final request = await client.postUrl(Uri.parse(url));
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(body));
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return (status: response.statusCode, body: text);
    } finally {
      client.close(force: true);
    }
  }

  String? _extractText(String body) {
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final candidates = decoded['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;
    final content =
        (candidates.first as Map<String, dynamic>)['content']
            as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    if (parts == null) return null;
    final buffer = StringBuffer();
    for (final part in parts) {
      final map = part as Map<String, dynamic>;
      if (map['thought'] == true) continue;
      final text = map['text'];
      if (text is String) buffer.write(text);
    }
    return buffer.toString();
  }

  GhostAiReply _parse(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      text = text.replaceAll(RegExp(r'^```(json)?', multiLine: true), '');
      text = text.replaceAll('```', '').trim();
    }
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) text = text.substring(start, end + 1);
    try {
      final map = jsonDecode(text) as Map<String, dynamic>;
      final actionName =
          (map['action'] as String? ?? 'none').trim().toLowerCase();
      final action = GhostAiAction.values.firstWhere(
        (a) => a.name == actionName,
        orElse: () => GhostAiAction.none,
      );
      String? clean(Object? v) {
        final s = (v is String ? v : '').trim();
        return s.isEmpty ? null : s;
      }

      final songs = <String>[
        for (final item in (map['songs'] is List ? map['songs'] as List : const []))
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ];
      return GhostAiReply(
        reply: clean(map['reply']) ?? '¡Listo!',
        action: action,
        query: clean(map['query']),
        followUp: clean(map['followUp']),
        playlistName: clean(map['name']),
        queries: songs.take(30).toList(growable: false),
      );
    } on Object {
      return GhostAiReply(reply: raw.trim(), action: GhostAiAction.none);
    }
  }
}
