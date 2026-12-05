import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/platform/app_platform.dart';
import 'android_device_audio_catalog.dart';
import 'desktop_device_audio_catalog.dart';
import 'device_audio_catalog.dart';
import 'device_audio_filter.dart';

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
  }) async =>
      _inner.load(options: options, ghostRoot: await _downloadsRoot());

  @override
  Future<DeviceAudioCatalogResult> refresh({
    DeviceAudioFilterOptions options = const DeviceAudioFilterOptions(),
    String? ghostRoot,
  }) async =>
      _inner.refresh(options: options, ghostRoot: await _downloadsRoot());

  @override
  Future<DeviceAudioCatalogResult> requestPermissionAndLoad({
    DeviceAudioFilterOptions options = const DeviceAudioFilterOptions(),
    String? ghostRoot,
  }) => load(options: options, ghostRoot: ghostRoot);
}
