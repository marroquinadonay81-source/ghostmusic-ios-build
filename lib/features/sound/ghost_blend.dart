// Blend (como en Spotify): vos y un amigo juntan sus gustos y GhostMusic arma
// una playlist mezclada con lo de los dos (primero lo que les gusta a ambos,
// después una de cada uno). No necesita cuenta: usa el mismo puente que las
// playlists compartidas. Cada vez que alguien abre la app se actualiza.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/playlist.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_bridge.dart';
import 'ghost_qr.dart';

class GhostBlendLink {
  GhostBlendLink({
    required this.code,
    required this.playlistId,
    required this.name,
    this.members = const <String>[],
    this.lastMix = const <String>[],
    this.lastSync,
  });

  final String code;
  final String playlistId;
  String name;
  List<String> members;
  List<String> lastMix;
  DateTime? lastSync;

  Map<String, Object?> toJson() => {
    'code': code,
    'pid': playlistId,
    'name': name,
    'members': members,
    'mix': lastMix,
    'last': lastSync?.millisecondsSinceEpoch,
  };

  static GhostBlendLink? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final code = raw['code'] as String?;
    final pid = raw['pid'] as String?;
    if (code == null || pid == null) return null;
    final last = (raw['last'] as num?)?.toInt();
    return GhostBlendLink(
      code: code,
      playlistId: pid,
      name: (raw['name'] as String?) ?? 'Blend',
      members: [
        for (final m in (raw['members'] as List? ?? const []))
          if (m is String) m,
      ],
      lastMix: [
        for (final m in (raw['mix'] as List? ?? const []))
          if (m is String) m,
      ],
      lastSync: last == null ? null : DateTime.fromMillisecondsSinceEpoch(last),
    );
  }
}

class GhostBlend extends ChangeNotifier {
  GhostBlend._();

  static final GhostBlend instance = GhostBlend._();
  static const _prefsKey = 'ghost_blends_v1';
  static const _meKey = 'ghost_blend_me_v1';
  static const _nameKey = 'ghost_blend_name_v1';
  static const _maxTaste = 50;
  static const _maxMix = 60;

  final List<GhostBlendLink> links = <GhostBlendLink>[];
  String myName = '';
  String _me = '';
  bool _loaded = false;
  bool _syncing = false;
  DateTime? _lastAutoSync;

  static String _topic(String code) =>
      'ghostmusic-blend-${code.toLowerCase()}';

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _me = prefs.getString(_meKey) ?? '';
      if (_me.isEmpty) {
        _me = GhostBridge.newCode(12);
        await prefs.setString(_meKey, _me);
      }
      myName = prefs.getString(_nameKey) ?? '';
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        for (final item in (jsonDecode(raw) as List? ?? const [])) {
          final link = GhostBlendLink.fromJson(item);
          if (link != null) links.add(link);
        }
      }
    } on Object catch (error) {
      debugPrint('[GhostBlend] no se pudo leer: $error');
    }
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode([for (final link in links) link.toJson()]),
      );
      await prefs.setString(_nameKey, myName);
    } on Object {
      // nada
    }
  }

  Future<void> setMyName(String name) async {
    await load();
    myName = name.trim();
    await _save();
    notifyListeners();
  }

  /// Tus gustos: tus "Me gusta" más nuevos y lo que más escuchaste.
  Future<List<TrackInfo>> _myTaste(ProviderContainer container) async {
    final taste = <TrackInfo>[];
    final seen = <String>{};
    void add(TrackInfo track) {
      if (taste.length >= _maxTaste) return;
      final key = track.id.isNotEmpty ? track.id : track.url;
      if (key.isNotEmpty && seen.add(key)) taste.add(track);
    }

    try {
      final catalog = await container
          .read(databaseServiceProvider)
          .getCatalogPlaylist(Playlist.favoritesId);
      final entries = (catalog?.entries ?? const [])
          .where((entry) => !entry.isDeleted)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      for (final entry in entries) {
        final id = entry.videoId?.trim();
        if (id == null || id.isEmpty) continue;
        final track = ghostTrackFromMap({
          'i': id,
          't': entry.track.title,
          'a': entry.track.artists.join(', '),
          'th': entry.track.thumbnailUrl,
          's': entry.track.duration?.inSeconds,
        });
        if (track != null) add(track);
      }
    } on Object {
      // Sin favoritos.
    }
    try {
      final history = await container.read(historyProvider.future);
      for (final local in history) {
        final id = local.sourceId?.trim();
        if (id == null || id.isEmpty) continue;
        final track = ghostTrackFromMap({
          'i': id,
          't': local.title,
          'a': local.artist,
          'th': local.thumbnailUrl,
          's': local.duration?.inSeconds,
        });
        if (track != null) add(track);
      }
    } on Object {
      // Sin historial.
    }
    return taste;
  }

  /// Tus gustos (público: lo usa también "Mezcla para vos" de Inicio).
  Future<List<TrackInfo>> tasteTracks(ProviderContainer container) =>
      _myTaste(container);

  Future<void> _publishMine(
    ProviderContainer container,
    String code,
    List<TrackInfo> taste,
  ) {
    return GhostBridge.publish(_topic(code), {
      'v': 1,
      'who': _me,
      'name': myName.isEmpty ? 'Alguien' : myName,
      'items': [for (final track in taste) ghostTrackToMap(track)],
    });
  }

  /// Crea un Blend nuevo. Devuelve el código para tu amigo.
  Future<String> create(ProviderContainer container) async {
    await load();
    final code = GhostBridge.newCode(6);
    final taste = await _myTaste(container);
    if (taste.isEmpty) {
      throw StateError(
        'Primero dale "Me gusta" a algunas canciones para que el Blend '
        'sepa qué te gusta.',
      );
    }
    await _publishMine(container, code, taste);
    final playlist = await container
        .read(playlistsControllerProvider.notifier)
        .create('🔀 Blend $code');
    if (playlist == null) throw StateError('No se pudo crear la playlist.');
    final link = GhostBlendLink(
      code: code,
      playlistId: playlist.id,
      name: playlist.name,
    );
    links.add(link);
    await _save();
    notifyListeners();
    await _syncLink(container, link, myTaste: taste, publish: false);
    return code;
  }

  /// Se une al Blend de un amigo. Devuelve un error o null si salió bien.
  Future<String?> join(ProviderContainer container, String rawCode) async {
    await load();
    final code = GhostBridge.normalizeCode(rawCode);
    if (code.length < 6) return 'El código está incompleto.';
    if (links.any((link) => link.code == code)) {
      return 'Ya estás en ese Blend.';
    }
    final messages = await GhostBridge.fetchAll(_topic(code));
    if (!messages.any((m) => m['who'] != _me)) {
      return 'No encontré ese Blend. Pedile a tu amigo que abra GhostMusic '
          'y probá otra vez (el código dura unas horas).';
    }
    final taste = await _myTaste(container);
    if (taste.isEmpty) {
      return 'Primero dale "Me gusta" a algunas canciones para que el Blend '
          'sepa qué te gusta.';
    }
    await _publishMine(container, code, taste);
    final playlist = await container
        .read(playlistsControllerProvider.notifier)
        .create('🔀 Blend $code');
    if (playlist == null) return 'No se pudo crear la playlist.';
    final link = GhostBlendLink(
      code: code,
      playlistId: playlist.id,
      name: playlist.name,
    );
    links.add(link);
    await _save();
    notifyListeners();
    await _syncLink(
      container,
      link,
      myTaste: taste,
      prefetched: messages,
      publish: false,
    );
    return null;
  }

  Future<void> leave(String code) async {
    links.removeWhere((link) => link.code == code);
    await _save();
    notifyListeners();
  }

  /// Actualiza todos (como mucho cada 10 minutos si es automático).
  Future<void> syncAll(ProviderContainer container, {bool force = false}) async {
    await load();
    if (_syncing || links.isEmpty) return;
    final last = _lastAutoSync;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return;
    }
    _syncing = true;
    _lastAutoSync = DateTime.now();
    try {
      final taste = await _myTaste(container);
      for (final link in List<GhostBlendLink>.of(links)) {
        await _syncLink(container, link, myTaste: taste);
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncLink(
    ProviderContainer container,
    GhostBlendLink link, {
    required List<TrackInfo> myTaste,
    List<Map<String, dynamic>>? prefetched,
    bool publish = true,
  }) async {
    try {
      final messages =
          prefetched ?? await GhostBridge.fetchAll(_topic(link.code));
      // El gusto más nuevo de cada persona (el tuyo, el de ahora).
      final tastes = <String, List<TrackInfo>>{_me: myTaste};
      final names = <String, String>{_me: myName.isEmpty ? 'Vos' : myName};
      Map<String, dynamic>? myLast;
      for (final message in messages) {
        final who = message['who'] as String?;
        if (who == null || who.isEmpty) continue;
        if (who == _me) {
          myLast = message;
          continue;
        }
        tastes[who] = [
          for (final raw in (message['items'] as List? ?? const []))
            if (ghostTrackFromMap(raw) case final track?) track,
        ];
        names[who] = (message['name'] as String?)?.trim().isNotEmpty == true
            ? (message['name'] as String).trim()
            : 'Amigo';
      }
      if (publish) {
        final mineIds = [for (final t in myTaste) t.id].join(',');
        final lastIds = [
          for (final raw in (myLast?['items'] as List? ?? const []))
            if (raw is Map) raw['i'],
        ].join(',');
        // Se vuelve a mandar si cambió o si el puente ya lo borró.
        if (myLast == null || mineIds != lastIds) {
          await _publishMine(container, link.code, myTaste);
        }
      }

      final mix = _mix(tastes.values.toList());
      final memberNames = [
        names[_me]!,
        for (final entry in names.entries)
          if (entry.key != _me) entry.value,
      ];
      link.members = memberNames;
      final mixIds = [for (final track in mix) track.id];
      final playlists = container.read(playlistsControllerProvider.notifier);
      final changed = mixIds.join(',') != link.lastMix.join(',');
      if (changed && mix.isNotEmpty) {
        final catalog = await container
            .read(databaseServiceProvider)
            .getCatalogPlaylist(link.playlistId);
        if (catalog == null) {
          // Borraron la playlist: se sale del Blend.
          links.remove(link);
          await _save();
          notifyListeners();
          return;
        }
        final oldEntries = [
          for (final entry in catalog.entries)
            if (!entry.isDeleted) entry.id,
        ];
        if (oldEntries.isNotEmpty) {
          await playlists.removeCatalogEntries(link.playlistId, oldEntries);
        }
        await playlists.addRemoteTracksToPlaylist(link.playlistId, mix);
        link.lastMix = mixIds;
      }
      final others = memberNames.skip(1).toList();
      if (others.isNotEmpty) {
        final wanted = '🔀 Blend · ${memberNames.join(' + ')}';
        if (link.name != wanted) {
          await playlists.renamePlaylist(link.playlistId, wanted);
          link.name = wanted;
        }
      }
      link.lastSync = DateTime.now();
      await _save();
      notifyListeners();
    } on Object catch (error) {
      debugPrint('[GhostBlend] ${link.code}: $error');
    }
  }

  /// Primero lo que está en los gustos de varios, después una de cada uno.
  static List<TrackInfo> _mix(List<List<TrackInfo>> tastes) {
    final count = <String, int>{};
    final byId = <String, TrackInfo>{};
    for (final taste in tastes) {
      final ids = <String>{};
      for (final track in taste) {
        if (ids.add(track.id)) {
          count[track.id] = (count[track.id] ?? 0) + 1;
          byId.putIfAbsent(track.id, () => track);
        }
      }
    }
    final result = <TrackInfo>[];
    final used = <String>{};
    for (final entry in count.entries) {
      if (entry.value > 1 && used.add(entry.key)) result.add(byId[entry.key]!);
    }
    var index = 0;
    var progressed = true;
    while (result.length < _maxMix && progressed) {
      progressed = false;
      for (final taste in tastes) {
        if (index < taste.length) {
          progressed = true;
          final track = taste[index];
          if (used.add(track.id)) result.add(track);
          if (result.length >= _maxMix) break;
        }
      }
      index++;
    }
    return result;
  }
}

/// Pantalla del Blend (desde la Biblioteca).
Future<void> showGhostBlend(BuildContext context, {String? joinCode}) {
  final container = ProviderScope.containerOf(context, listen: false);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF111116),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: _BlendSheet(container: container, joinCode: joinCode),
    ),
  );
}

class _BlendSheet extends StatefulWidget {
  const _BlendSheet({required this.container, this.joinCode});

  final ProviderContainer container;
  final String? joinCode;

  @override
  State<_BlendSheet> createState() => _BlendSheetState();
}

class _BlendSheetState extends State<_BlendSheet> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  String? _message;
  String? _createdCode;

  GhostBlend get _blend => GhostBlend.instance;

  @override
  void initState() {
    super.initState();
    _blend.addListener(_refresh);
    unawaited(() async {
      await _blend.load();
      if (!mounted) return;
      _name.text = _blend.myName;
      final join = widget.joinCode;
      if (join != null && join.isNotEmpty) {
        _code.text = join;
        await _join();
      } else {
        unawaited(_blend.syncAll(widget.container, force: true));
      }
    }());
  }

  @override
  void dispose() {
    _blend.removeListener(_refresh);
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _saveName() async {
    if (_name.text.trim() != _blend.myName) {
      await _blend.setMyName(_name.text);
    }
  }

  Future<void> _create() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _saveName();
      final code = await _blend.create(widget.container);
      if (!mounted) return;
      setState(() => _createdCode = code);
    } on StateError catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on Object {
      if (mounted) {
        setState(() => _message = 'No se pudo crear. Revisá tu internet.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _saveName();
      final error = await _blend.join(widget.container, _code.text);
      if (!mounted) return;
      setState(() {
        _message = error ?? '¡Listo! Tu Blend ya está en la Biblioteca.';
        if (error == null) _code.clear();
      });
    } on Object {
      if (mounted) setState(() => _message = 'No se pudo unir. Revisá tu internet.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF8B7CFF);
    final created = _createdCode;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.join_inner_rounded, color: accent, size: 28),
                SizedBox(width: 10),
                Text(
                  'Blend',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Juntá tus gustos con un amigo: GhostMusic arma una playlist '
              'con lo de los dos y se actualiza sola.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              style: const TextStyle(color: Colors.white),
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Tu nombre (lo ve tu amigo)',
                prefixIcon: Icon(Icons.person_rounded),
              ),
              onSubmitted: (_) => unawaited(_saveName()),
            ),
            const SizedBox(height: 14),
            if (created != null) ...[
              Center(
                child: GhostQrView(
                  data: ghostBlendQrData(created),
                  size: 200,
                ),
              ),
              const SizedBox(height: 10),
              Center(
                child: SelectableText(
                  created,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    letterSpacing: 6,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Que tu amigo escanee el QR o escriba el código en '
                'Biblioteca › Blend.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70),
              ),
              TextButton.icon(
                onPressed: () {
                  unawaited(Clipboard.setData(ClipboardData(text: created)));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(content: Text('Código copiado')),
                  );
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copiar código'),
              ),
              const SizedBox(height: 8),
            ] else
              FilledButton.icon(
                onPressed: _busy ? null : () => unawaited(_create()),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Crear un Blend'),
              ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _code,
                    style: const TextStyle(color: Colors.white),
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Código de tu amigo',
                      prefixIcon: Icon(Icons.vpn_key_rounded),
                    ),
                    onSubmitted: (_) => unawaited(_join()),
                  ),
                ),
                const SizedBox(width: 8),
                if (ghostQrScannerAvailable)
                  IconButton.filledTonal(
                    tooltip: 'Escanear QR',
                    onPressed: _busy
                        ? null
                        : () async {
                            final data = await scanGhostQr(context);
                            final code = data == null
                                ? null
                                : ghostBlendCodeFromQr(data);
                            if (code == null || !mounted) return;
                            _code.text = code;
                            await _join();
                          },
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                  ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: _busy ? null : () => unawaited(_join()),
                  child: const Text('Unirme'),
                ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 14),
              const LinearProgressIndicator(),
            ],
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(_message!, style: const TextStyle(color: Colors.white)),
            ],
            if (_blend.links.isNotEmpty) ...[
              const SizedBox(height: 20),
              const Text(
                'Tus Blends',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              for (final link in _blend.links)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.join_inner_rounded, color: accent),
                  title: Text(
                    link.name,
                    style: const TextStyle(color: Colors.white),
                  ),
                  subtitle: Text(
                    link.members.length > 1
                        ? 'Código ${link.code} · ${link.members.length} personas'
                        : 'Código ${link.code} · esperando a tu amigo',
                    style: const TextStyle(color: Colors.white60),
                  ),
                  trailing: IconButton(
                    tooltip: 'Salir del Blend',
                    icon: const Icon(
                      Icons.link_off_rounded,
                      color: Colors.white60,
                    ),
                    onPressed: () => unawaited(_blend.leave(link.code)),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
