// Motores de traducción de la letra: Google (gratis, sin llave), DeepL y
// modelos de IA (OpenAI, Gemini, Claude, Groq, DeepSeek, Mistral,
// OpenRouter, Ollama o un servidor propio compatible con OpenAI).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/bounded_byte_stream.dart';
import 'lyrics_translation_service.dart';

enum GhostTranslateApi { google, deepl, openai, gemini, claude }

class GhostTranslateEngineInfo {
  const GhostTranslateEngineInfo({
    required this.id,
    required this.label,
    required this.api,
    this.baseUrl = '',
    this.defaultModel = '',
    this.needsKey = true,
    this.keyHint = '',
    this.note = '',
  });

  final String id;
  final String label;
  final GhostTranslateApi api;
  final String baseUrl;
  final String defaultModel;
  final bool needsKey;
  final String keyHint;
  final String note;

  bool get isAi =>
      api == GhostTranslateApi.openai ||
      api == GhostTranslateApi.gemini ||
      api == GhostTranslateApi.claude;
}

const ghostTranslateEngines = <GhostTranslateEngineInfo>[
  GhostTranslateEngineInfo(
    id: 'google',
    label: 'Google (gratis)',
    api: GhostTranslateApi.google,
    needsKey: false,
    note: 'El de siempre. No necesita llave.',
  ),
  GhostTranslateEngineInfo(
    id: 'deepl',
    label: 'DeepL',
    api: GhostTranslateApi.deepl,
    keyHint: 'Llave de DeepL (la gratis termina en :fx)',
    note: 'Muy natural. Tiene plan gratis de 500 000 letras al mes.',
  ),
  GhostTranslateEngineInfo(
    id: 'openai',
    label: 'OpenAI (ChatGPT)',
    api: GhostTranslateApi.openai,
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
    keyHint: 'sk-…',
  ),
  GhostTranslateEngineInfo(
    id: 'gemini',
    label: 'Google Gemini',
    api: GhostTranslateApi.gemini,
    defaultModel: 'gemini-2.5-flash',
    keyHint: 'Llave de Google AI Studio',
    note: 'Tiene uso gratis con llave de AI Studio.',
  ),
  GhostTranslateEngineInfo(
    id: 'claude',
    label: 'Claude',
    api: GhostTranslateApi.claude,
    defaultModel: 'claude-haiku-5-5',
    keyHint: 'sk-ant-…',
  ),
  GhostTranslateEngineInfo(
    id: 'groq',
    label: 'Groq',
    api: GhostTranslateApi.openai,
    baseUrl: 'https://api.groq.com/openai/v1',
    defaultModel: 'llama-3.3-70b-versatile',
    keyHint: 'gsk_…',
    note: 'Rapidísimo y con uso gratis.',
  ),
  GhostTranslateEngineInfo(
    id: 'deepseek',
    label: 'DeepSeek',
    api: GhostTranslateApi.openai,
    baseUrl: 'https://api.deepseek.com/v1',
    defaultModel: 'deepseek-chat',
  ),
  GhostTranslateEngineInfo(
    id: 'mistral',
    label: 'Mistral',
    api: GhostTranslateApi.openai,
    baseUrl: 'https://api.mistral.ai/v1',
    defaultModel: 'mistral-small-latest',
  ),
  GhostTranslateEngineInfo(
    id: 'openrouter',
    label: 'OpenRouter',
    api: GhostTranslateApi.openai,
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultModel: 'openai/gpt-4o-mini',
    keyHint: 'sk-or-…',
    note: 'Una sola llave para muchos modelos.',
  ),
  GhostTranslateEngineInfo(
    id: 'ollama',
    label: 'Ollama (en tu PC)',
    api: GhostTranslateApi.openai,
    baseUrl: 'http://localhost:11434/v1',
    defaultModel: 'llama3.1',
    needsKey: false,
    note: 'IA corriendo en tu propia computadora. Desde el celular poné la IP '
        'de la PC, por ejemplo http://192.168.1.10:11434/v1',
  ),
  GhostTranslateEngineInfo(
    id: 'custom',
    label: 'Servidor propio',
    api: GhostTranslateApi.openai,
    needsKey: false,
    note: 'Cualquier servidor compatible con OpenAI (/chat/completions).',
  ),
];

enum GhostTranslateMode { natural, literal }

/// Lo que eligió la persona: motor, llaves, modelo, modo y deseo propio.
class GhostTranslationEngines extends ChangeNotifier {
  GhostTranslationEngines._();

  static final GhostTranslationEngines instance = GhostTranslationEngines._();
  static const _prefix = 'ghost_translate_engine_v1';

  String engineId = 'google';
  GhostTranslateMode mode = GhostTranslateMode.natural;
  String wish = '';
  final Map<String, String> _keys = {};
  final Map<String, String> _models = {};
  final Map<String, String> _urls = {};
  bool _loaded = false;

  GhostTranslateEngineInfo get engine =>
      ghostTranslateEngines.where((e) => e.id == engineId).firstOrNull ??
      ghostTranslateEngines.first;

  String keyFor(String id) => _keys[id] ?? '';
  String modelFor(GhostTranslateEngineInfo e) {
    final m = _models[e.id]?.trim() ?? '';
    return m.isEmpty ? e.defaultModel : m;
  }

  String urlFor(GhostTranslateEngineInfo e) {
    final u = _urls[e.id]?.trim() ?? '';
    return u.isEmpty ? e.baseUrl : u;
  }

  /// ¿El motor elegido está listo para usarse?
  bool get ready {
    final e = engine;
    if (e.needsKey && keyFor(e.id).trim().isEmpty) return false;
    if (e.api == GhostTranslateApi.openai && urlFor(e).isEmpty) return false;
    return true;
  }

  /// Cambia si cambia algo que afecta la traducción (para el caché).
  String get signature => [
    engineId,
    modelFor(engine),
    mode.name,
    wish.trim(),
  ].join('|');

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      engineId = prefs.getString('$_prefix.engine') ?? 'google';
      mode = prefs.getString('$_prefix.mode') == 'literal'
          ? GhostTranslateMode.literal
          : GhostTranslateMode.natural;
      wish = prefs.getString('$_prefix.wish') ?? '';
      for (final e in ghostTranslateEngines) {
        final k = prefs.getString('$_prefix.key.${e.id}');
        if (k != null) _keys[e.id] = k;
        final m = prefs.getString('$_prefix.model.${e.id}');
        if (m != null) _models[e.id] = m;
        final u = prefs.getString('$_prefix.url.${e.id}');
        if (u != null) _urls[e.id] = u;
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _put(String key, String value) async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value.isEmpty) {
        await prefs.remove('$_prefix.$key');
      } else {
        await prefs.setString('$_prefix.$key', value);
      }
    } catch (_) {}
  }

  Future<void> setEngine(String id) {
    engineId = id;
    return _put('engine', id);
  }

  Future<void> setMode(GhostTranslateMode value) {
    mode = value;
    return _put('mode', value.name);
  }

  Future<void> setWish(String value) {
    wish = value;
    return _put('wish', value.trim());
  }

  Future<void> setKey(String id, String value) {
    _keys[id] = value.trim();
    return _put('key.$id', value.trim());
  }

  Future<void> setModel(String id, String value) {
    _models[id] = value.trim();
    return _put('model.$id', value.trim());
  }

  Future<void> setUrl(String id, String value) {
    _urls[id] = value.trim();
    return _put('url.$id', value.trim());
  }
}

/// La sesión que usa el traductor de letras según el motor elegido.
LyricsTranslationSession createGhostTranslationSession() {
  final settings = GhostTranslationEngines.instance;
  if (settings.engine.api == GhostTranslateApi.google || !settings.ready) {
    return GoogleLyricsTranslationSession();
  }
  return GhostEngineTranslationSession(
    engine: settings.engine,
    apiKey: settings.keyFor(settings.engine.id),
    model: settings.modelFor(settings.engine),
    baseUrl: settings.urlFor(settings.engine),
    mode: settings.mode,
    wish: settings.wish,
  );
}

const _languageNames = <String, String>{
  'es': 'Spanish',
  'en': 'English',
  'pt': 'Portuguese',
  'fr': 'French',
  'it': 'Italian',
  'de': 'German',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Simplified Chinese',
  'ru': 'Russian',
  'ar': 'Arabic',
  'hi': 'Hindi',
  'tr': 'Turkish',
  'nl': 'Dutch',
  'pl': 'Polish',
  'id': 'Indonesian',
  'tl': 'Filipino',
  'vi': 'Vietnamese',
  'th': 'Thai',
};

/// DeepL o IA. La detección del idioma se le pide a Google (rápido y
/// gratis); si Google no contesta, se traduce igual.
class GhostEngineTranslationSession implements LyricsTranslationSession {
  GhostEngineTranslationSession({
    required this.engine,
    required this.apiKey,
    required this.model,
    required this.baseUrl,
    required this.mode,
    required this.wish,
  }) {
    _client.connectionTimeout = const Duration(seconds: 10);
  }

  final GhostTranslateEngineInfo engine;
  final String apiKey;
  final String model;
  final String baseUrl;
  final GhostTranslateMode mode;
  final String wish;
  final HttpClient _client = HttpClient();
  GoogleLyricsTranslationSession? _detector;
  bool _closed = false;

  /// Las IA traducen mejor con más letra junta.
  bool get prefersBigBatches => engine.isAi;

  @override
  Future<Map<String, dynamic>> request(
    String text,
    String targetLanguage, {
    bool detectOnly = false,
  }) async {
    if (_closed) throw const LyricsTranslationCancelled();
    if (detectOnly) {
      try {
        final detector = _detector ??= GoogleLyricsTranslationSession();
        return await detector.request(text, targetLanguage, detectOnly: true);
      } on LyricsTranslationCancelled {
        rethrow;
      } catch (_) {
        // Sin Google: se asume otro idioma y se traduce.
        return const {'src': 'auto'};
      }
    }
    final translated = switch (engine.api) {
      GhostTranslateApi.deepl => await _deepl(text, targetLanguage),
      GhostTranslateApi.gemini => await _gemini(text, targetLanguage),
      GhostTranslateApi.claude => await _claude(text, targetLanguage),
      _ => await _openAi(text, targetLanguage),
    };
    if (_closed) throw const LyricsTranslationCancelled();
    return {
      'sentences': [
        {'trans': translated},
      ],
    };
  }

  String _language(String code) {
    final base = code.split('-').first.toLowerCase();
    return _languageNames[base] ?? code;
  }

  String _prompt(String targetLanguage) {
    final style = mode == GhostTranslateMode.literal
        ? 'Translate as literally as possible, keeping the original meaning '
              'word by word.'
        : 'Translate naturally, like a fan who knows both languages would: '
              'keep the feeling, slang and rhythm.';
    final extra = wish.trim().isEmpty
        ? ''
        : '\nExtra request from the listener: ${wish.trim()}';
    return 'You translate song lyrics into ${_language(targetLanguage)}. '
        '$style Return exactly the same number of lines, one translated line '
        'per original line, in the same order. Do not add quotes, numbers, '
        'notes or explanations. If a line is already in '
        '${_language(targetLanguage)} or is just a sound (like "oh oh"), '
        'copy it as is.$extra';
  }

  Future<Map<String, dynamic>> _post(
    Uri uri,
    Map<String, String> headers,
    Object body, {
    bool form = false,
  }) async {
    HttpClientRequest? active;
    try {
      return await (() async {
        final request = await _client.postUrl(uri);
        active = request;
        headers.forEach(request.headers.set);
        if (form) {
          request.headers.contentType = ContentType(
            'application',
            'x-www-form-urlencoded',
            charset: 'utf-8',
          );
          request.write(body as String);
        } else {
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode(body)));
        }
        final response = await request.close();
        final bytes = await collectBoundedByteStream(
          response,
          maximumBytes: 1024 * 1024,
          declaredLength: response.contentLength < 0
              ? null
              : response.contentLength,
          idleTimeout: const Duration(seconds: 30),
          totalTimeout: const Duration(seconds: 60),
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw GhostTranslateEngineException(
            response.statusCode == 401 || response.statusCode == 403
                ? 'La llave no es válida'
                : response.statusCode == 429
                ? 'Se acabó el límite de uso por ahora'
                : 'El servidor contestó ${response.statusCode}',
          );
        }
        final value = jsonDecode(utf8.decode(bytes));
        if (value is! Map<String, dynamic>) {
          throw const GhostTranslateEngineException('Respuesta rara');
        }
        return value;
      })().timeout(const Duration(seconds: 70));
    } on TimeoutException catch (error) {
      active?.abort(error);
      rethrow;
    }
  }

  Future<String> _deepl(String text, String targetLanguage) async {
    final free = apiKey.endsWith(':fx');
    final host = free ? 'api-free.deepl.com' : 'api.deepl.com';
    var target = targetLanguage.toUpperCase();
    if (target == 'EN') target = 'EN-US';
    if (target == 'PT') target = 'PT-BR';
    if (target.startsWith('ZH')) target = 'ZH';
    final body = [
      'text=${Uri.encodeQueryComponent(text)}',
      'target_lang=${Uri.encodeQueryComponent(target)}',
      'split_sentences=nonewlines',
      'preserve_formatting=1',
    ].join('&');
    final json = await _post(
      Uri.https(host, '/v2/translate'),
      {'Authorization': 'DeepL-Auth-Key $apiKey'},
      body,
      form: true,
    );
    final list = json['translations'];
    if (list is List && list.isNotEmpty && list.first is Map) {
      final t = (list.first as Map)['text'];
      if (t is String && t.trim().isNotEmpty) return t.trim();
    }
    throw const GhostTranslateEngineException('DeepL no devolvió nada');
  }

  Future<String> _openAi(String text, String targetLanguage) async {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final json = await _post(
      Uri.parse('$base/chat/completions'),
      {
        if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
        if (engine.id == 'openrouter') 'X-Title': 'GhostMusic',
      },
      {
        'model': model,
        'temperature': 0.2,
        'messages': [
          {'role': 'system', 'content': _prompt(targetLanguage)},
          {'role': 'user', 'content': text},
        ],
      },
    );
    final choices = json['choices'];
    if (choices is List && choices.isNotEmpty && choices.first is Map) {
      final message = (choices.first as Map)['message'];
      if (message is Map && message['content'] is String) {
        return _clean(message['content'] as String);
      }
    }
    throw const GhostTranslateEngineException('La IA no devolvió nada');
  }

  Future<String> _gemini(String text, String targetLanguage) async {
    final json = await _post(
      Uri.https(
        'generativelanguage.googleapis.com',
        '/v1beta/models/$model:generateContent',
      ),
      {'x-goog-api-key': apiKey},
      {
        'systemInstruction': {
          'parts': [
            {'text': _prompt(targetLanguage)},
          ],
        },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': text},
            ],
          },
        ],
        'generationConfig': {'temperature': 0.2},
      },
    );
    final candidates = json['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final content = (candidates.first as Map)['content'];
      final parts = content is Map ? content['parts'] : null;
      if (parts is List) {
        final out = parts
            .whereType<Map>()
            .map((p) => p['text'])
            .whereType<String>()
            .join();
        if (out.trim().isNotEmpty) return _clean(out);
      }
    }
    throw const GhostTranslateEngineException('Gemini no devolvió nada');
  }

  Future<String> _claude(String text, String targetLanguage) async {
    final json = await _post(
      Uri.https('api.anthropic.com', '/v1/messages'),
      {'x-api-key': apiKey, 'anthropic-version': '2023-06-01'},
      {
        'model': model,
        'max_tokens': 4096,
        'temperature': 0.2,
        'system': _prompt(targetLanguage),
        'messages': [
          {'role': 'user', 'content': text},
        ],
      },
    );
    final content = json['content'];
    if (content is List) {
      final out = content
          .whereType<Map>()
          .map((c) => c['text'])
          .whereType<String>()
          .join();
      if (out.trim().isNotEmpty) return _clean(out);
    }
    throw const GhostTranslateEngineException('Claude no devolvió nada');
  }

  /// Quita ``` y comillas que a veces agregan las IA.
  String _clean(String value) {
    var text = value.replaceAll('\r\n', '\n').trim();
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\n?'), '');
      text = text.replaceFirst(RegExp(r'\n?```$'), '');
    }
    return text.trim();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _detector?.close();
    _client.close(force: true);
  }
}

class GhostTranslateEngineException implements Exception {
  const GhostTranslateEngineException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Prueba rápida del motor elegido (para el botón "Probar").
Future<String> ghostTestTranslationEngine() async {
  final session = createGhostTranslationSession();
  try {
    final result = await session.request(
      'I want to dance all night\nUnder the moonlight',
      'es',
    );
    final sentences = result['sentences'];
    if (sentences is List && sentences.isNotEmpty) {
      final t = (sentences.first as Map)['trans'];
      if (t is String) return t;
    }
    return '';
  } finally {
    session.close();
  }
}
