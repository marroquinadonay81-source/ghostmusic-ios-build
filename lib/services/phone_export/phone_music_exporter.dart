import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Copia las canciones descargadas al almacenamiento del teléfono
/// (carpeta Música/GhostMusic) para que se vean en el administrador de
/// archivos y en otros reproductores.
///
/// En Android 11 o superior no hace falta pedir permisos: una app puede
/// crear archivos de audio en Música/ con rutas normales. Si esa carpeta no
/// se puede usar, se intenta Descargas/GhostMusic y luego la carpeta externa
/// de la app.
class PhoneMusicExporter {
  PhoneMusicExporter._();

  static final PhoneMusicExporter instance = PhoneMusicExporter._();

  // v2: desde 1.6.10 viene apagado para todos; solo se copia al teléfono si
  // el usuario lo enciende en Personalizar.
  static const _enabledKey = 'ghost_export_phone_v2';
  static const musicFolder = '/storage/emulated/0/Music/GhostMusic';
  static const downloadFolder = '/storage/emulated/0/Download/GhostMusic';

  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  final ValueNotifier<String?> lastMessage = ValueNotifier<String?>(null);

  bool _loaded = false;

  // GhostMusic 1.6.95: vuelve en iPhone la opción de guardar también una
  // copia en Música (la elige el usuario). La lista local ya no la repite.
  bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// iPhone: carpeta "Música › Guardadas de GhostMusic" de GhostMusic en
  /// la app Archivos (En mi iPhone → GhostMusic).
  static const iosFolderName = 'Guardadas de GhostMusic';

  /// Dónde quedan las canciones, para mostrarlo en Ajustes.
  String get friendlyFolder => !kIsWeb && Platform.isIOS
      ? 'Archivos › En mi iPhone › GhostMusic › Música › $iosFolderName'
      : 'Música › GhostMusic';

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_enabledKey) ?? false;
    } on Object {
      // Se queda con el valor por defecto.
    }
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledKey, value);
    } on Object {
      // sin persistencia
    }
  }

  /// Llamado al terminar cada descarga. Nunca lanza errores.
  Future<String?> exportIfEnabled({
    required String sourcePath,
    required String title,
    String? artist,
  }) async {
    try {
      if (!supported) return null;
      await load();
      if (!enabled.value) return null;
      return await exportFile(
        sourcePath: sourcePath,
        title: title,
        artist: artist,
      );
    } on Object catch (error) {
      debugPrint('GhostMusic: no se pudo copiar al teléfono: $error');
      return null;
    }
  }

  /// Devuelve la ruta final en el teléfono, o null si no se pudo.
  Future<String?> exportFile({
    required String sourcePath,
    required String title,
    String? artist,
  }) async {
    if (!supported) return null;
    final source = File(sourcePath);
    if (!await source.exists()) return null;
    if (Platform.isAndroid && _isAlreadyShared(sourcePath)) return sourcePath;

    var extension = p.extension(sourcePath).toLowerCase();
    if (extension.isEmpty) extension = '.m4a';
    final artistPart = (artist ?? '').trim();
    final baseName = _safeName(
      artistPart.isEmpty ? title : '$artistPart - $title',
    );
    final sourceLength = await source.length();

    final targets = <({String folder, String extension})>[];
    if (Platform.isIOS) {
      // iPhone: queda en la app Archivos, dentro de la carpeta Música de
      // GhostMusic (también aparece en Música local).
      final documents = await getApplicationDocumentsDirectory();
      targets.add((
        folder: p.join(documents.path, 'Música', iosFolderName),
        extension: extension,
      ));
    } else {
      // Música solo acepta formatos de audio; webm se guarda como weba.
      targets
        ..add((
          folder: musicFolder,
          extension: extension == '.webm' ? '.weba' : extension,
        ))
        ..add((folder: downloadFolder, extension: extension));
      try {
        final external = await getExternalStorageDirectory();
        if (external != null) {
          targets.add((
            folder: p.join(external.path, 'GhostMusic'),
            extension: extension,
          ));
        }
      } on Object {
        // No hay almacenamiento externo de la app.
      }
    }

    for (final target in targets) {
      try {
        final directory = Directory(target.folder);
        if (!await directory.exists()) {
          await directory.create(recursive: true);
        }
        final destination = File(
          p.join(target.folder, '$baseName${target.extension}'),
        );
        if (await destination.exists() &&
            await destination.length() == sourceLength) {
          lastMessage.value = 'Guardada en ${_friendly(target.folder)}';
          return destination.path;
        }
        await source.copy(destination.path);
        lastMessage.value = 'Guardada en ${_friendly(target.folder)}';
        return destination.path;
      } on Object catch (error) {
        debugPrint('GhostMusic: ${target.folder} no disponible: $error');
      }
    }
    lastMessage.value =
        'No se pudo guardar en el teléfono. Revisa el espacio disponible.';
    return null;
  }

  /// Copia una lista de canciones ya descargadas. Devuelve cuántas quedaron.
  Future<int> exportAll(
    List<({String path, String title, String artist})> tracks, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (!supported) return 0;
    var saved = 0;
    for (var index = 0; index < tracks.length; index += 1) {
      final track = tracks[index];
      try {
        final result = await exportFile(
          sourcePath: track.path,
          title: track.title,
          artist: track.artist,
        );
        if (result != null) saved += 1;
      } on Object {
        // Sigue con la siguiente canción.
      }
      onProgress?.call(index + 1, tracks.length);
    }
    return saved;
  }

  /// Archivos que ya están en el almacenamiento compartido (por ejemplo,
  /// música del propio teléfono) no se vuelven a copiar.
  bool _isAlreadyShared(String path) {
    final normalized = path.replaceAll('\\', '/');
    if (!normalized.startsWith('/storage/')) return false;
    return !normalized.contains('/Android/data/');
  }

  static String _friendly(String folder) {
    if (folder.endsWith(iosFolderName)) return 'Archivos › GhostMusic › Música';
    if (folder == musicFolder) return 'Música › GhostMusic';
    if (folder == downloadFolder) return 'Descargas › GhostMusic';
    return folder;
  }

  static String _safeName(String raw) {
    var name = raw.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.isEmpty) name = 'GhostMusic';
    if (name.length > 120) name = name.substring(0, 120).trim();
    return name;
  }
}
