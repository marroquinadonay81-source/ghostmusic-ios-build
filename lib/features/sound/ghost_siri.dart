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

import '../../core/utils/cached_artwork_image_provider.dart';
import '../../core/utils/image_source.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_android_auto.dart';
import 'ghost_artwork_file.dart';

const MethodChannel _siri = MethodChannel('ghost_music/siri');
const MethodChannel _widgets = MethodChannel('ghost_music/home_widget');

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
  String _lastWidgets = '';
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
    // Lo último que escuchaste también sale en los widgets.
    ref.listen(
      playerControllerProvider.select((value) => value.value?.trackId),
      (_, _) => _scheduleCatalog(const Duration(seconds: 10)),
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
    _catalogTimer = Timer(delay, () async {
      await _sendCatalog();
      await _sendWidgets();
    });
  }

  /// Tu música para los widgets, con sus portadas ya en el teléfono.
  Future<void> _sendWidgets() async {
    try {
      final tiles = await GhostAuto.widgetLibrary();
      if (_disposed || tiles.isEmpty) return;
      final identity = jsonEncode([
        for (final tile in tiles) [tile.id, tile.name, tile.subtitle, tile.art],
      ]);
      if (identity == _lastWidgets) return;
      final items = <Map<String, String?>>[];
      for (final tile in tiles) {
        items.add({
          'id': tile.id,
          'name': tile.name,
          'subtitle': tile.subtitle,
          'kind': tile.kind,
          'path': await _artPath(tile),
        });
        if (_disposed) return;
      }
      await _widgets.invokeMethod<void>('library', {'items': items});
      _lastWidgets = identity;
    } on Object catch (error) {
      debugPrint('GhostSiri widgets: $error');
    }
  }

  Future<String?> _artPath(GhostWidgetTile tile) async {
    try {
      final usable = await ghostUsableArtwork(
        tile.art,
        title: tile.title,
        artist: tile.artist,
      ).timeout(const Duration(seconds: 12));
      if (usable == null || !isNetworkImageSource(usable)) return usable;
      final file = await GhostArtworkCacheManager()
          .getSingleFile(usable)
          .timeout(const Duration(seconds: 12));
      return file.path;
    } on Object {
      return null;
    }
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
      if (state != AppLifecycleState.inactive) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  Future<void> _play(Map<String, Object?> order) async {
    final id = '${order['id'] ?? ''}';
    final name = '${order['name'] ?? ''}';
    switch (order['action']) {
      case 'resume':
        await GhostAuto.resume();
      case 'next':
        await GhostAuto.queueVoice(id, name, next: true);
      case 'tail':
        await GhostAuto.queueVoice(id, name, next: false);
      case 'like':
        await GhostAuto.likeVoice(id, name, like: true);
      case 'unlike':
        await GhostAuto.likeVoice(id, name, like: false);
      case 'add':
        await GhostAuto.addVoiceToPlaylist(
          id,
          name,
          '${order['playlist'] ?? ''}',
        );
      case 'favorites':
        await GhostAuto.playVoiceFavorites();
      case 'play':
        await GhostAuto.playVoice(id, name);
    }
  }
}
