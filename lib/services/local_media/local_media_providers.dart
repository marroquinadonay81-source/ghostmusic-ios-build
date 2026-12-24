import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/platform/app_platform.dart';
import 'android_device_audio_catalog.dart';
import 'desktop_device_audio_catalog.dart';
import 'device_audio_catalog.dart';
import 'device_audio_filter.dart';
import '../../features/music/domain/entities/device_audio_track.dart';

/// Carpeta para tus canciones en el iPhone. Se ve en Archivos →
/// En mi iPhone → GhostMusic → Música.
const ghostIosMusicFolderName = 'Música';

/// En el iPhone leemos la carpeta de GhostMusic en Archivos (todo lo que
/// pongas ahí, en cualquier subcarpeta). Las descargas de la app se excluyen
/// solas porque viven en su propia carpeta.
Future<List<Directory>> _iosMusicRoots() async {
  final docs = await getApplicationDocumentsDirectory();
  try {
    await Directory(p.join(docs.path, ghostIosMusicFolderName)).create(recursive: true);
  } catch (_) {}
  return <Directory>[docs];
}

class DeviceAudioQuery {
  const DeviceAudioQuery({
    this.options = const DeviceAudioFilterOptions(),
    this.ghostRoot,
  });

  final DeviceAudioFilterOptions options;
  final String? ghostRoot;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is DeviceAudioQuery &&
            options == other.options &&
            ghostRoot == other.ghostRoot;
  }

  @override
  int get hashCode => Object.hash(options, ghostRoot);
}

final deviceAudioCatalogProvider = Provider<DeviceAudioCatalog>((ref) {
  return switch (AppPlatform.current) {
    AppPlatformType.android => AndroidDeviceAudioCatalog(),
    // GhostMusic: antes pedía la Biblioteca de Música por un canal nativo que
    // no existía en el proyecto de iPhone y la lista fallaba siempre.
    AppPlatformType.ios => _IosFolderAudioCatalog(),
    AppPlatformType.windows ||
    AppPlatformType.linux ||
    AppPlatformType.macos => DesktopDeviceAudioCatalog(),
    AppPlatformType.unsupported => const UnsupportedDeviceAudioCatalog(),
  };
});

final deviceAudioCatalogResultProvider = FutureProvider.autoDispose
    .family<DeviceAudioCatalogResult, DeviceAudioQuery>((ref, query) {
      return ref
          .watch(deviceAudioCatalogProvider)
          .load(options: query.options, ghostRoot: query.ghostRoot);
    });

/// Música local del iPhone: lee la carpeta de GhostMusic en Archivos con el
/// mismo lector de la PC. Las descargas de la app siempre se excluyen con la
/// ruta actual (en el iPhone la ruta del contenedor cambia al reinstalar).
class _IosFolderAudioCatalog implements DeviceAudioCatalog {
  final DesktopDeviceAudioCatalog _inner = DesktopDeviceAudioCatalog(
    _iosMusicRoots,
  );

  Future<String> _downloadsRoot() async {
    final docs = await getApplicationDocumentsDirectory();
    return p.join(docs.path, 'GhostMusic-Music');
  }

  @override
  Future<DeviceAudioCatalogResult> load({
    DeviceAudioFilterOptions options = const DeviceAudioFilterOptions(),
    String? ghostRoot,
  }) async => _withoutRepeats(
    await _inner.load(options: options, ghostRoot: await _downloadsRoot()),
  );

  @override
  Future<DeviceAudioCatalogResult> refresh({
    DeviceAudioFilterOptions options = const DeviceAudioFilterOptions(),
    String? ghostRoot,
  }) async => _withoutRepeats(
    await _inner.refresh(options: options, ghostRoot: await _downloadsRoot()),
  );

  /// GhostMusic: la misma canción en dos archivos (por ejemplo "canción.flac"
  /// y "canción 2.flac") sale una sola vez. Se queda la FLAC si hay.
  DeviceAudioCatalogResult _withoutRepeats(DeviceAudioCatalogResult result) {
    final best = <String, DeviceAudioTrack>{};
    final order = <String>[];
    for (final track in result.tracks) {
      final key = ghostSongKey(track.title, track.artist, track.duration);
      final current = best[key];
      if (current == null) {
        best[key] = track;
        order.add(key);
      } else if (!_isFlac(current) && _isFlac(track)) {
        best[key] = track;
      }
    }
    return DeviceAudioCatalogResult(
      status: result.status,
      tracks: List<DeviceAudioTrack>.unmodifiable(order.map((k) => best[k]!)),
    );
  }

  bool _isFlac(DeviceAudioTrack track) =>
      (track.absolutePath ?? track.uri).toLowerCase().endsWith('.flac');

  @override
  Future<DeviceAudioCatalogResult> requestPermissionAndLoad({
    DeviceAudioFilterOptions options = const DeviceAudioFilterOptions(),
    String? ghostRoot,
  }) => load(options: options, ghostRoot: ghostRoot);
}


/// GhostMusic: llave para saber si dos archivos son la misma canción
/// (mismo nombre y artista, sin importar tildes ni mayúsculas, y duración
/// parecida).
String ghostSongKey(String title, String? artist, Duration? duration) {
  String clean(String? value) {
    const accents = {
      'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
      'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
      'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
      'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u', 'ñ': 'n',
    };
    final lower = (value ?? '').toLowerCase();
    final buffer = StringBuffer();
    for (final rune in lower.runes) {
      final ch = String.fromCharCode(rune);
      buffer.write(accents[ch] ?? ch);
    }
    return buffer
        .toString()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }

  final seconds = duration == null ? -1 : (duration.inSeconds / 3).round();
  return '${clean(title)}|${clean(artist)}|$seconds';
}
