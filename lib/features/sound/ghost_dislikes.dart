// "No me gusta": canciones que no querés escuchar. Si una de esas viene en
// la cola, GhostMusic se la salta. Se guarda en el teléfono.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GhostDislikes extends ChangeNotifier {
  GhostDislikes._();

  static final GhostDislikes instance = GhostDislikes._();
  static const _prefsKey = 'ghost_dislikes_v1';

  final Set<String> _keys = <String>{};
  bool _loaded = false;
  Future<void>? _loading;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _keys.addAll(prefs.getStringList(_prefsKey) ?? const <String>[]);
    } on Object {
      // Sin lista.
    }
    _loaded = true;
    notifyListeners();
  }

  static String _norm(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  static List<String> _keysFor({
    String? id,
    String? title,
    String? artist,
  }) {
    final keys = <String>[];
    final cleanId = id?.trim();
    if (cleanId != null && cleanId.isNotEmpty) keys.add('id:$cleanId');
    final cleanTitle = title == null ? '' : _norm(title);
    if (cleanTitle.isNotEmpty) {
      keys.add('ta:$cleanTitle|${artist == null ? '' : _norm(artist)}');
    }
    return keys;
  }

  /// true si la canción está marcada con "No me gusta".
  bool isDisliked({String? id, String? title, String? artist}) {
    if (!_loaded) unawaited(load());
    if (_keys.isEmpty) return false;
    return _keysFor(id: id, title: title, artist: artist).any(_keys.contains);
  }

  /// Marca o desmarca. Devuelve true si quedó marcada.
  Future<bool> toggle({String? id, String? title, String? artist}) async {
    await load();
    final keys = _keysFor(id: id, title: title, artist: artist);
    if (keys.isEmpty) return false;
    final disliked = keys.any(_keys.contains);
    if (disliked) {
      _keys.removeAll(keys);
    } else {
      _keys.addAll(keys);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, _keys.toList());
    } on Object {
      // Solo en memoria.
    }
    return !disliked;
  }

  int get count => _keys.where((key) => key.startsWith('ta:')).length;

  Future<void> clear() async {
    _keys.clear();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } on Object {
      // nada
    }
  }
}
