// Pantalla encendida: mientras ves la letra (siempre) o el reproductor (si
// activás la opción), el celular no se apaga solo. Como el "Keep screen on"
// de BitChord. Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../platform_channels/android_screen_channel.dart';

class GhostScreenAwake {
  GhostScreenAwake._();

  static const _prefsKey = 'ghost_keep_screen_on_player';
  static const _ios = MethodChannel('ghost_music/lock_artwork');
  static const _android = AndroidScreenChannel();

  /// Opción de Ajustes: mantener la pantalla encendida en el reproductor.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  static bool _loaded = false;
  static bool _playerVisible = false;
  static int _lyricsOpen = 0;
  static bool? _applied;

  static bool get _isPhone =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefsKey) ?? false;
    } catch (_) {}
    _apply();
  }

  static Future<void> set(bool value) async {
    enabled.value = value;
    _apply();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsKey, value);
    } catch (_) {}
  }

  static void setPlayerVisible(bool visible) {
    if (_playerVisible == visible) return;
    _playerVisible = visible;
    unawaited(load());
    _apply();
  }

  static void lyricsOpened() {
    _lyricsOpen++;
    _apply();
  }

  static void lyricsClosed() {
    if (_lyricsOpen > 0) _lyricsOpen--;
    _apply();
  }

  static void _apply() {
    if (!_isPhone) return;
    final on = _lyricsOpen > 0 || (enabled.value && _playerVisible);
    if (_applied == on) return;
    _applied = on;
    if (Platform.isAndroid) {
      unawaited(_android.setKeepScreenOn(on));
    } else {
      unawaited(
        _ios
            .invokeMethod<void>('setKeepScreenOn', {'enabled': on})
            .catchError((Object _) {}),
      );
    }
  }
}
