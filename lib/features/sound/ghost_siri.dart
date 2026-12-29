// Siri en el iPhone: "Oye Siri, pon mis favoritos en GhostMusic".
// La parte de iOS (GhostSiri.swift) guarda lo que pediste y abre la app; aquí
// se busca y se reproduce con lo mismo que usa Android Auto.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';
import 'ghost_android_auto.dart';

const MethodChannel _siri = MethodChannel('ghost_music/siri');

/// Se mantiene vivo desde main.dart.
final ghostSiriProvider = Provider<void>((ref) {
  if (kIsWeb || !Platform.isIOS) return;
  final bridge = _GhostSiriBridge(ref);
  bridge.start();
  ref.onDispose(bridge.dispose);
});

class _GhostSiriBridge {
  _GhostSiriBridge(this.ref);

  final Ref ref;
  Timer? _catalogTimer;
  String _lastCatalog = '';
  bool _running = false;
  bool _disposed = false;

  void start() {
    _siri.setMethodCallHandler((call) async {
      if (call.method == 'run') unawaited(_run());
      return null;
    });
    // Nombres que Siri entiende de un solo: tus playlists, artistas y
    // canciones favoritas. Se le pasan con calma, después de abrir.
    ref.listen(
      playlistsControllerProvider,
      (_, _) => _scheduleCatalog(const Duration(seconds: 8)),
    );
    _scheduleCatalog(const Duration(seconds: 12));
    // Si Siri abrió la app, el pedido ya estaba esperando.
    unawaited(_run());
  }

  void dispose() {
    _disposed = true;
    _catalogTimer?.cancel();
    _siri.setMethodCallHandler(null);
  }

  void _scheduleCatalog(Duration delay) {
    if (_disposed) return;
    _catalogTimer?.cancel();
    _catalogTimer = Timer(delay, () => unawaited(_sendCatalog()));
  }

  Future<void> _sendCatalog() async {
    try {
      final items = await GhostAuto.voiceCatalog();
      if (_disposed) return;
      final encoded = jsonEncode(items);
      if (encoded == _lastCatalog) return;
      await _siri.invokeMethod<void>('catalog', items);
      _lastCatalog = encoded;
    } on Object catch (error) {
      debugPrint('GhostSiri catálogo: $error');
    }
  }

  Future<void> _run() async {
    if (_running || _disposed) return;
    _running = true;
    try {
      while (!_disposed) {
        final order = await _siri.invokeMapMethod<String, Object?>('take');
        if (order == null) return;
        await _waitForSiriToClose();
        if (_disposed) return;
        await _play(order);
      }
    } on Object catch (error) {
      debugPrint('GhostSiri: $error');
    } finally {
      _running = false;
    }
  }

  /// Mientras Siri está en pantalla tiene el sonido del iPhone.
  Future<void> _waitForSiriToClose() async {
    for (var i = 0; i < 40; i++) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  Future<void> _play(Map<String, Object?> order) async {
    switch (order['action']) {
      case 'resume':
        final snapshot = ref.read(playerControllerProvider).value;
        if (snapshot?.status.name == 'playing') return;
        if ((snapshot?.title ?? '').isNotEmpty) {
          await ref.read(playerControllerProvider.notifier).togglePlayPause();
        } else {
          await GhostAuto.playFromSearch('');
        }
      case 'favorites':
        await GhostAuto.playVoiceFavorites();
      case 'play':
        await GhostAuto.playVoice(
          '${order['id'] ?? ''}',
          '${order['name'] ?? ''}',
        );
    }
  }
}
