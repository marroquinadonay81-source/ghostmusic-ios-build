// Foto propia para las playlists (y para Me gusta). La imagen se copia a la
// carpeta de la app y se guarda solo el nombre del archivo, así sigue
// funcionando aunque el iPhone cambie la ruta de la app al actualizar.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GhostPlaylistCovers extends ChangeNotifier {
  GhostPlaylistCovers._();

  static final GhostPlaylistCovers instance = GhostPlaylistCovers._();
  static const _key = 'ghost_playlist_covers_v1';

  final Map<String, String> _files = {};
  String? _dir;
  Future<void>? _loading;

  /// Ruta completa de la foto propia de [playlistId], o null.
  String? pathFor(String playlistId) {
    final dir = _dir;
    final name = _files[playlistId];
    if (dir == null || name == null) return null;
    return p.join(dir, name);
  }

  bool has(String playlistId) => pathFor(playlistId) != null;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, 'playlist_covers'));
      await dir.create(recursive: true);
      _dir = dir.path;
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final map = jsonDecode(raw);
        if (map is Map) {
          for (final entry in map.entries) {
            final name = entry.value;
            if (name is String &&
                File(p.join(dir.path, name)).existsSync()) {
              _files['${entry.key}'] = name;
            }
          }
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(_files));
    } catch (_) {}
  }

  /// Copia [source] como foto de la playlist. Un nombre nuevo cada vez, para
  /// que la imagen vieja no se quede pegada en la caché.
  Future<void> setFromFile(String playlistId, String source) async {
    await load();
    final dir = _dir;
    if (dir == null) throw const FileSystemException('Sin carpeta de fotos');
    final ext = p.extension(source).toLowerCase();
    final safeId = playlistId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final name =
        '${safeId}_${DateTime.now().millisecondsSinceEpoch}'
        '${ext.isEmpty ? '.jpg' : ext}';
    await File(source).copy(p.join(dir, name));
    final old = _files[playlistId];
    _files[playlistId] = name;
    await _save();
    if (old != null) {
      unawaited(
        File(p.join(dir, old)).delete().then((_) {}, onError: (Object _) {}),
      );
    }
    notifyListeners();
  }

  Future<void> remove(String playlistId) async {
    await load();
    final dir = _dir;
    final old = _files.remove(playlistId);
    await _save();
    if (dir != null && old != null) {
      unawaited(
        File(p.join(dir, old)).delete().then((_) {}, onError: (Object _) {}),
      );
    }
    notifyListeners();
  }
}

/// Elegir foto, quitarla o cancelar. Devuelve true si cambió algo.
Future<bool> showGhostPlaylistCoverMenu(
  BuildContext context,
  String playlistId,
) async {
  final covers = GhostPlaylistCovers.instance;
  await covers.load();
  if (!context.mounted) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_rounded),
            title: const Text('Elegir foto'),
            onTap: () => Navigator.of(sheetContext).pop('pick'),
          ),
          if (covers.has(playlistId))
            ListTile(
              leading: const Icon(Icons.hide_image_rounded),
              title: const Text('Quitar foto (usar las portadas)'),
              onTap: () => Navigator.of(sheetContext).pop('remove'),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (choice == 'remove') {
    await covers.remove(playlistId);
    return true;
  }
  if (choice != 'pick') return false;
  try {
    final files = await FilePicker.pickFiles(type: FileType.image);
    final path = files.isEmpty ? null : files.first.path;
    if (path == null || path.isEmpty) return false;
    await covers.setFromFile(playlistId, path);
    messenger?.showSnackBar(
      const SnackBar(content: Text('Listo, la playlist tiene foto nueva')),
    );
    return true;
  } catch (error) {
    debugPrint('Playlist cover failed: $error');
    messenger?.showSnackBar(
      const SnackBar(content: Text('No se pudo poner la foto')),
    );
    return false;
  }
}
