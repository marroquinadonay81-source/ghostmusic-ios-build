// Reproducción automática (como en Spotify): cuando se acaba la canción o la
// lista, GhostMusic sigue sola con música parecida en vez de quedarse
// pausada. Se puede apagar en Ajustes.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GhostAutoplay {
  GhostAutoplay._();

  static const _prefsKey = 'ghost_autoplay_enabled_v1';

  /// Encendida de fábrica.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= () async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefsKey) ?? true;
    } on Object {
      // Se queda encendida.
    }
  }();

  static Future<void> set(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsKey, value);
    } on Object {
      // Solo en memoria.
    }
  }
}
