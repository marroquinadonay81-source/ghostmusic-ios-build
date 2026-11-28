import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../performance/performance_guard.dart';

/// Protección contra cierres inesperados.
///
/// * Guarda los errores en un archivo para poder revisarlos y compartirlos.
/// * Detecta si la app se cerró sola mientras estaba en pantalla (la sesión
///   anterior no terminó bien). Si pasa, activa el modo ligero, que apaga los
///   efectos que más memoria y GPU consumen (Liquid Glass y desenfoques).
class CrashGuard with WidgetsBindingObserver {
  CrashGuard._();

  static final CrashGuard instance = CrashGuard._();

  static const _openKey = 'ghost_session_open_v1';
  static const _crashCountKey = 'ghost_unclean_exits_v1';
  static const _maxLogBytes = 64 * 1024;

  final ValueNotifier<int> uncleanExits = ValueNotifier<int>(0);
  bool _started = false;
  File? _logFile;
  Future<void> _writeChain = Future<void>.value();

  Future<void> init() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    try {
      final prefs = await SharedPreferences.getInstance();
      var count = prefs.getInt(_crashCountKey) ?? 0;
      if (prefs.getBool(_openKey) == true) {
        count += 1;
        await prefs.setInt(_crashCountKey, count);
        record(
          'La sesión anterior se cerró sola mientras estaba abierta.',
          null,
        );
        // Un cierre inesperado casi siempre es falta de memoria o de GPU.
        await PerformanceGuard.setLite(true);
      }
      uncleanExits.value = count;
      await prefs.setBool(_openKey, true);
    } on Object {
      // La protección es opcional.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_setOpen(true));
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        unawaited(_setOpen(false));
      case AppLifecycleState.inactive:
        break;
    }
  }

  Future<void> _setOpen(bool open) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_openKey, open);
    } on Object {
      // sin persistencia
    }
  }

  Future<void> resetCounter() async {
    uncleanExits.value = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_crashCountKey, 0);
    } on Object {
      // sin persistencia
    }
  }

  Future<File?> _file() async {
    if (_logFile != null) return _logFile;
    try {
      final directory = await getApplicationSupportDirectory();
      _logFile = File(p.join(directory.path, 'ghost_errores.log'));
    } on Object {
      return null;
    }
    return _logFile;
  }

  /// Registra un error. Nunca lanza excepciones.
  void record(Object error, StackTrace? stack) {
    final stamp = DateTime.now().toIso8601String();
    final trace = stack == null
        ? ''
        : stack.toString().split('\n').take(12).join('\n');
    final entry = '[$stamp] $error\n$trace\n\n';
    debugPrint('GhostMusic error: $error');
    _writeChain = _writeChain.then((_) async {
      try {
        final file = await _file();
        if (file == null) return;
        await file.writeAsString(entry, mode: FileMode.append, flush: true);
        final length = await file.length();
        if (length > _maxLogBytes) {
          final text = await file.readAsString();
          await file.writeAsString(
            text.substring(text.length - (_maxLogBytes ~/ 2)),
            flush: true,
          );
        }
      } on Object {
        // No se pudo escribir el registro.
      }
    });
  }

  Future<String> readLog() async {
    try {
      await _writeChain;
      final file = await _file();
      if (file == null || !await file.exists()) return '';
      return await file.readAsString();
    } on Object {
      return '';
    }
  }

  Future<void> clearLog() async {
    try {
      await _writeChain;
      final file = await _file();
      if (file != null && await file.exists()) await file.delete();
    } on Object {
      // nada que borrar
    }
  }
}
