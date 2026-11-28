import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Voces que el usuario puede elegir para Ghost.
enum GhostVoiceKind {
  mujerMexicana('Mujer · México', true, <String>['es-MX', 'es-US', 'es-419']),
  mujerEspanola('Mujer · España', true, <String>['es-ES']),
  hombreMexicano('Hombre · México', false, <String>['es-MX', 'es-US', 'es-419']),
  hombreEspanol('Hombre · España', false, <String>['es-ES']);

  const GhostVoiceKind(this.label, this.female, this.locales);

  final String label;
  final bool female;
  final List<String> locales;
}

/// Voz de Ghost (texto a voz del teléfono), compartida por toda la app.
class GhostVoice {
  GhostVoice._();

  static final GhostVoice instance = GhostVoice._();
  static const _prefsKey = 'ghost_ai_voice';

  // Voces conocidas de "Servicios de voz de Google".
  static const _knownFemale = <String>['sfb', 'esc', 'esf', 'eea', 'eec', 'female', 'mujer'];
  static const _knownMale = <String>['esd', 'eed', 'eef', 'male', 'hombre'];

  final FlutterTts _tts = FlutterTts();
  final ValueNotifier<GhostVoiceKind> kind = ValueNotifier<GhostVoiceKind>(
    GhostVoiceKind.hombreMexicano,
  );
  final ValueNotifier<bool> speaking = ValueNotifier<bool>(false);

  bool _ready = false;
  List<Map<String, String>> _voices = const [];

  Future<void> init() async {
    if (_ready) return;
    _ready = true;
    try {
      // Voz fija de Ghost: hombre mexicano joven.
      kind.value = GhostVoiceKind.hombreMexicano;
      await _tts.awaitSpeakCompletion(true);
      _tts.setStartHandler(() => speaking.value = true);
      _tts.setCompletionHandler(() => speaking.value = false);
      _tts.setCancelHandler(() => speaking.value = false);
      _tts.setErrorHandler((_) => speaking.value = false);
      final raw = await _tts.getVoices;
      if (raw is List) {
        _voices = raw
            .whereType<Map<Object?, Object?>>()
            .map(
              (v) => <String, String>{
                'name': '${v['name'] ?? ''}',
                'locale': '${v['locale'] ?? ''}',
              },
            )
            .toList();
      }
      await _apply(kind.value);
    } on Object catch (error) {
      debugPrint('GhostVoice init: $error');
    }
  }

  Future<void> select(GhostVoiceKind value) async {
    kind.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, value.name);
    } on Object {
      // sin persistencia
    }
    await _apply(value);
  }

  String _norm(String locale) => locale.replaceAll('_', '-').toLowerCase();

  bool _matches(String name, List<String> keys) {
    final n = name.toLowerCase();
    return keys.any(n.contains);
  }

  bool _isFemaleName(String name) {
    final n = name.toLowerCase();
    if (n.contains('female')) return true;
    if (n.contains('male')) return false;
    // Samsung: es-MX-SMTf00 / es-MX-SMTm00
    final samsung = RegExp(r'smt([fm])\d').firstMatch(n);
    if (samsung != null) return samsung.group(1) == 'f';
    return _matches(n, _knownFemale);
  }

  bool _isMaleName(String name) {
    final n = name.toLowerCase();
    if (n.contains('female')) return false;
    final samsung = RegExp(r'smt([fm])\d').firstMatch(n);
    if (samsung != null) return samsung.group(1) == 'm';
    return _matches(n, _knownMale);
  }

  Future<void> _apply(GhostVoiceKind value) async {
    Map<String, String>? chosen;
    var genderFound = false;
    for (final locale in value.locales) {
      final candidates = _voices
          .where((v) => _norm(v['locale']!).startsWith(locale.toLowerCase()))
          .toList();
      if (candidates.isEmpty) continue;
      candidates.sort((a, b) {
        int score(Map<String, String> v) {
          final n = v['name']!.toLowerCase();
          var s = 0;
          if (n.contains('network')) s -= 1; // la local responde más rápido
          if (n.contains('local')) s -= 2;
          return s;
        }

        return score(a).compareTo(score(b));
      });
      final byGender = candidates.where(
        (v) => value.female ? _isFemaleName(v['name']!) : _isMaleName(v['name']!),
      );
      if (byGender.isNotEmpty) {
        chosen = byGender.first;
        genderFound = true;
        break;
      }
      chosen ??= candidates.first;
    }
    try {
      if (chosen != null) {
        await _tts.setVoice(<String, String>{
          'name': chosen['name']!,
          'locale': chosen['locale']!,
        });
      } else {
        await _tts.setLanguage(value.locales.first);
      }
      // Tono joven; si el teléfono no tiene voz del género pedido se ajusta
      // el tono para acercarse.
      final pitch = value.female
          ? (genderFound ? 1.08 : 1.22)
          : (genderFound ? 1.04 : 0.84);
      await _tts.setPitch(pitch);
      // Ritmo ágil para que suene joven.
      await _tts.setSpeechRate(0.57);
      await _tts.setVolume(1.0);
    } on Object catch (error) {
      debugPrint('GhostVoice apply: $error');
    }
  }

  Future<void> speak(String text) async {
    await init();
    final clean = text.replaceAll(RegExp(r'[*_#"]'), '').trim();
    if (clean.isEmpty) return;
    speaking.value = true;
    try {
      await _tts.speak(clean);
    } on Object {
      // ignorar
    } finally {
      speaking.value = false;
    }
  }

  Future<void> stop() async {
    speaking.value = false;
    try {
      await _tts.stop();
    } on Object {
      // ignorar
    }
  }
}
