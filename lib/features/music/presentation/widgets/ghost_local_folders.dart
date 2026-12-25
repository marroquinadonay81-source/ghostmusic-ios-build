// Carpetas de Música local: elegí cuáles se muestran (o todas).
// Se pregunta al dar el permiso y se puede cambiar cuando querás con el
// botón de carpeta en Local. Funciona en Android, iPhone y PC.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/device_audio_track.dart';

class GhostLocalFolders extends ChangeNotifier {
  GhostLocalFolders._();

  static final GhostLocalFolders instance = GhostLocalFolders._();
  static const _key = 'ghost_local_folders_v1';

  bool showAll = true;
  Set<String> selected = <String>{};

  /// Ya eligió alguna vez (para no volver a preguntar solo).
  bool asked = false;
  bool _loaded = false;
  Future<void>? _loading;

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final d = jsonDecode(raw) as Map<String, dynamic>;
        showAll = d['showAll'] != false;
        selected = {for (final v in (d['selected'] as List? ?? const [])) '$v'};
        asked = d['asked'] == true;
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'showAll': showAll,
          'selected': selected.toList(),
          'asked': asked,
        }),
      );
    } catch (_) {}
  }

  void apply({required bool all, required Set<String> folders}) {
    showAll = all || folders.isEmpty;
    selected = Set<String>.of(folders);
    asked = true;
    notifyListeners();
    unawaited(_save());
  }

  bool get isFiltering => _loaded && !showAll && selected.isNotEmpty;

  /// En el iPhone la carpeta de la app cambia de dirección con cada
  /// actualización: se compara solo lo que va después de Documents.
  static String _stable(String id) {
    final at = id.indexOf('/Documents');
    return at < 0 ? id : id.substring(at);
  }

  bool _isSelected(String id, Set<String> stable) =>
      selected.contains(id) || stable.contains(_stable(id));

  Set<String> get _stableSelected => selected.map(_stable).toSet();

  bool isSelected(String id) => _isSelected(id, _stableSelected);

  List<DeviceAudioTrack> filterTracks(List<DeviceAudioTrack> tracks) {
    if (!isFiltering) return tracks;
    final stable = _stableSelected;
    return tracks
        .where((t) => _isSelected(t.folderId, stable))
        .toList(growable: false);
  }

  List<DeviceAudioFolder> filterFolders(List<DeviceAudioFolder> folders) {
    if (!isFiltering) return folders;
    final stable = _stableSelected;
    return folders
        .where((f) => _isSelected(f.id, stable))
        .toList(growable: false);
  }
}

/// Hoja para elegir las carpetas que se ven en Local.
Future<void> showGhostLocalFolderPicker(
  BuildContext context,
  List<DeviceAudioFolder> folders,
) async {
  await GhostLocalFolders.instance.ensureLoaded();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _FolderPickerSheet(folders: folders),
  );
}

class _FolderPickerSheet extends StatefulWidget {
  const _FolderPickerSheet({required this.folders});

  final List<DeviceAudioFolder> folders;

  @override
  State<_FolderPickerSheet> createState() => _FolderPickerSheetState();
}

class _FolderPickerSheetState extends State<_FolderPickerSheet> {
  late bool _all;
  late Set<String> _picked;

  @override
  void initState() {
    super.initState();
    final store = GhostLocalFolders.instance;
    _all = store.showAll;
    final known = widget.folders.map((f) => f.id).toSet();
    _picked = known.where(store.isSelected).toSet();
    if (_picked.isEmpty) _picked = Set<String>.of(known);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final folders = List<DeviceAudioFolder>.of(widget.folders)
      ..sort((a, b) => b.songCount.compareTo(a.songCount));
    final maxHeight = MediaQuery.sizeOf(context).height * 0.8;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                '¿Qué carpetas querés ver?',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Solo esas carpetas salen en Local y en tu biblioteca. Lo podés '
                'cambiar cuando querás con el botón de carpeta.',
                style: TextStyle(
                  color: scheme.onSurface.withValues(alpha: 0.65),
                  height: 1.3,
                ),
              ),
            ),
            SwitchListTile(
              value: _all,
              onChanged: (v) {
                HapticFeedback.selectionClick();
                setState(() => _all = v);
              },
              secondary: const Icon(Icons.select_all_rounded),
              title: const Text(
                'Mostrar todas las carpetas',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text('${folders.length} carpetas encontradas'),
            ),
            const Divider(height: 1),
            Flexible(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: _all ? 0.45 : 1,
                child: IgnorePointer(
                  ignoring: _all,
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                        child: Row(
                          children: [
                            TextButton(
                              onPressed: () => setState(
                                () => _picked = folders.map((f) => f.id).toSet(),
                              ),
                              child: const Text('Marcar todas'),
                            ),
                            TextButton(
                              onPressed: () => setState(() => _picked = <String>{}),
                              child: const Text('Ninguna'),
                            ),
                          ],
                        ),
                      ),
                      for (final folder in folders)
                        CheckboxListTile(
                          value: _picked.contains(folder.id),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _picked.add(folder.id);
                            } else {
                              _picked.remove(folder.id);
                            }
                          }),
                          secondary: Icon(Icons.folder_rounded, color: scheme.primary),
                          title: Text(
                            folder.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            folder.songCount == 1
                                ? '1 canción'
                                : '${folder.songCount} canciones',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: FilledButton(
                onPressed: !_all && _picked.isEmpty
                    ? null
                    : () {
                        GhostLocalFolders.instance.apply(
                          all: _all,
                          folders: _picked,
                        );
                        Navigator.of(context).pop();
                      },
                child: Text(
                  _all
                      ? 'Mostrar todo'
                      : _picked.length == 1
                      ? 'Mostrar 1 carpeta'
                      : 'Mostrar ${_picked.length} carpetas',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
