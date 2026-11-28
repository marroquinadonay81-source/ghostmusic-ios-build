import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Detecta teléfonos lentos y activa un "modo ligero" que apaga los efectos
/// más pesados (Liquid Glass, desenfoques y animaciones de fondo).
///
/// Se decide midiendo cuánto tarda realmente cada cuadro en dibujarse, así
/// se adapta a cualquier modelo sin listas de teléfonos.
class PerformanceGuard {
  PerformanceGuard._();

  static const _prefsKey = 'ghost_perf_lite_v1';
  static final ValueNotifier<bool> lite = ValueNotifier<bool>(false);

  static bool _started = false;
  static int _sampled = 0;
  static int _slow = 0;
  static DateTime _startedAt = DateTime.now();

  static Future<void> init() async {
    if (_started) return;
    _started = true;
    _startedAt = DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_prefsKey);
      if (saved == true) {
        lite.value = true;
        return;
      }
      if (saved == false) {
        // El usuario eligió los efectos completos.
        return;
      }
      // Pocos núcleos casi siempre significa un teléfono de gama baja.
      // Pocos núcleos (o muy poca RAM típica de gama baja): modo ligero.
      if (!kIsWeb && Platform.isAndroid && Platform.numberOfProcessors <= 4) {
        await _enable();
        return;
      }
      // En el iPhone los efectos de cristal y fondos animados calientan el
      // teléfono y gastan batería aunque se vean fluidos: arranca ligero
      // (se pueden volver a encender en Personalizar).
      if (!kIsWeb && Platform.isIOS) {
        await _enable();
        return;
      }
      // En computadora las ventanas son enormes y el cristal con desenfoque
      // cuesta mucho a esa resolución: arranca ligero (el usuario puede
      // volver a encender los efectos en Personalizar).
      if (!kIsWeb &&
          (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
        lite.value = true;
        return;
      }
    } on Object {
      // Si no hay preferencias, medimos igual.
    }
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static void _onTimings(List<FrameTiming> timings) {
    // Ignorar el arranque, que siempre es más pesado.
    if (DateTime.now().difference(_startedAt) < const Duration(seconds: 6)) {
      return;
    }
    // El presupuesto de cada cuadro depende de la pantalla: 16.6 ms a 60 Hz,
    // 11 ms a 90 Hz, 8.3 ms a 120 Hz. Un cuadro "lento" es el que se pasa
    // claramente de ese presupuesto (así también se detectan los tirones en
    // pantallas rápidas, no solo en teléfonos viejos).
    var hz = 60.0;
    try {
      final views = PlatformDispatcher.instance.views;
      if (views.isNotEmpty) hz = views.first.display.refreshRate;
    } on Object {
      // 60 Hz por defecto.
    }
    final budget = (1e6 / hz.clamp(30.0, 144.0) * 1.35).round();
    for (final timing in timings) {
      _sampled++;
      final build = timing.buildDuration.inMicroseconds;
      final raster = timing.rasterDuration.inMicroseconds;
      if (build > budget || raster > budget) _slow++;
    }
    if (_sampled >= 240) {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
      if (_slow / _sampled > 0.22) {
        _enable();
      }
    }
  }

  /// Permite al usuario (o a la protección de cierres) forzar el modo ligero.
  static Future<void> setLite(bool value) async {
    lite.value = value;
    if (value) {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      // false explícito = el usuario lo apagó; no se vuelve a activar solo.
      await prefs.setBool(_prefsKey, value);
    } on Object {
      // sin persistencia
    }
  }

  static Future<void> _enable() async {
    lite.value = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsKey, true);
    } on Object {
      // sin persistencia
    }
  }
}

/// Expone el modo ligero a Riverpod para reconstruir el tema al activarse.
final performanceLiteProvider =
    NotifierProvider<PerformanceLiteNotifier, bool>(PerformanceLiteNotifier.new);

class PerformanceLiteNotifier extends Notifier<bool> {
  @override
  bool build() {
    void sync() => state = PerformanceGuard.lite.value;
    PerformanceGuard.lite.addListener(sync);
    ref.onDispose(() => PerformanceGuard.lite.removeListener(sync));
    return PerformanceGuard.lite.value;
  }
}
