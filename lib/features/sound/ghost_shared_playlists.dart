// Playlists compartidas (por ejemplo para parejas): dos o más personas tienen
// la misma playlist; lo que uno agrega o quita le aparece al otro.
//
// Igual que "Escuchar juntos", usa ntfy.sh (servicio público de mensajes, sin
// cuenta) como puente. Cada teléfono guarda su copia y, cada vez que se abre
// la app o cambia la playlist, manda la lista completa con la hora de cada
// cambio; al juntar dos listas gana el cambio más nuevo de cada canción.
// El puente guarda los mensajes unas horas, así que si nadie abre la app en
// mucho tiempo, los cambios se pasan la próxima vez que los dos la abran.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/playlist.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_blend.dart';

class GhostSharedLink {
  GhostSharedLink({
    required this.code,
    required this.playlistId,
    required this.name,
    this.lastSync,
  });

  final String code;
  final String playlistId;
  String name;
  DateTime? lastSync;

  Map<String, Object?> toJson() => {
    'code': code,
    'pid': playlistId,
    'name': name,
    'last': lastSync?.millisecondsSinceEpoch,
  };

  static GhostSharedLink? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final code = raw['code'] as String?;
    final pid = raw['pid'] as String?;
    if (code == null || pid == null) return null;
    final last = (raw['last'] as num?)?.toInt();
    return GhostSharedLink(
      code: code,
      playlistId: pid,
      name: (raw['name'] as String?) ?? 'Playlist compartida',
      lastSync: last == null ? null : DateTime.fromMillisecondsSinceEpoch(last),
    );
  }
}

/// Una canción en la lista compartida (con la hora del último cambio).
class _SharedItem {
  _SharedItem({
    required this.id,
    required this.title,
    required this.artist,
    required this.ts,
    this.deleted = false,
    this.thumb,
    this.seconds,
  });

  final String id;
  final String title;
  final String artist;
  final int ts;
  final bool deleted;
  final String? thumb;
  final int? seconds;

  Map<String, Object?> toJson() => {
    'i': id,
    't': title,
    'a': artist,
    's': ts,
    if (deleted) 'x': 1,
    if (thumb != null && !thumb!.contains('i.ytimg.com')) 'p': thumb,
    if (seconds != null) 'd': seconds,
  };

  static _SharedItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['i'] as String?;
    if (id == null || id.isEmpty) return null;
    return _SharedItem(
      id: id,
      title: (raw['t'] as String?) ?? '',
      artist: (raw['a'] as String?) ?? '',
      ts: (raw['s'] as num?)?.toInt() ?? 0,
      deleted: raw['x'] == 1,
      thumb: raw['p'] as String?,
      seconds: (raw['d'] as num?)?.toInt(),
    );
  }

  _SharedItem asDeleted(int now) => _SharedItem(
    id: id,
    title: title,
    artist: artist,
    ts: now,
    deleted: true,
  );
}

class GhostSharedPlaylists extends ChangeNotifier {
  GhostSharedPlaylists._();

  static final GhostSharedPlaylists instance = GhostSharedPlaylists._();
  static const _server = 'https://ntfy.sh';
  static const _prefsKey = 'ghost_shared_playlists_v1';
  static const _payloadPrefix = 'GMPL1:';

  final List<GhostSharedLink> links = <GhostSharedLink>[];
  final Map<String, Map<String, _SharedItem>> _known =
      <String, Map<String, _SharedItem>>{};
  bool _loaded = false;
  bool _syncing = false;
  String status = '';

  static String _topic(String code) =>
      'ghostmusic-pl-${code.toLowerCase().trim()}';

  static String _newCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = math.Random.secure();
    return List.generate(8, (_) => chars[r.nextInt(chars.length)]).join();
  }

  GhostSharedLink? linkFor(String playlistId) {
    for (final link in links) {
      if (link.playlistId == playlistId) return link;
    }
    return null;
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      for (final item in (data['links'] as List? ?? const [])) {
        final link = GhostSharedLink.fromJson(item);
        if (link != null) links.add(link);
      }
      final known = data['known'];
      if (known is Map) {
        for (final entry in known.entries) {
          final items = <String, _SharedItem>{};
          for (final raw in (entry.value as List? ?? const [])) {
            final item = _SharedItem.fromJson(raw);
            if (item != null) items[item.id] = item;
          }
          _known['${entry.key}'] = items;
        }
      }
    } on Object catch (error) {
      debugPrint('[GhostShared] no se pudo leer: $error');
    }
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode({
          'links': [for (final link in links) link.toJson()],
          'known': {
            for (final entry in _known.entries)
              entry.key: [for (final item in entry.value.values) item.toJson()],
          },
        }),
      );
    } on Object catch (error) {
      debugPrint('[GhostShared] no se pudo guardar: $error');
    }
  }

  /// Comparte una playlist tuya. Devuelve el código para tu pareja.
  Future<String> share(ProviderContainer container, Playlist playlist) async {
    await load();
    final existing = linkFor(playlist.id);
    if (existing != null) {
      unawaited(syncAll(container));
      return existing.code;
    }
    final link = GhostSharedLink(
      code: _newCode(),
      playlistId: playlist.id,
      name: playlist.name,
    );
    links.add(link);
    await _save();
    notifyListeners();
    await _syncLink(container, link);
    return link.code;
  }

  /// Se une a la playlist de otra persona con su código. Devuelve un mensaje
  /// de error o null si salió bien.
  Future<String?> join(ProviderContainer container, String rawCode) async {
    await load();
    final code = rawCode.trim().toUpperCase().replaceAll(' ', '');
    if (code.length < 6) return 'El código está incompleto.';
    for (final link in links) {
      if (link.code == code) return 'Ya tenés esa playlist compartida.';
    }
    final remote = await _fetch(code);
    if (remote == null) {
      return 'No encontré esa playlist. Pedile a la otra persona que abra '
          'GhostMusic (así se vuelve a mandar) y probá otra vez.';
    }
    final name = (remote['n'] as String?)?.trim();
    final playlist = await container
        .read(playlistsControllerProvider.notifier)
        .create(name == null || name.isEmpty ? 'Playlist compartida' : name);
    if (playlist == null) return 'No se pudo crear la playlist.';
    final link = GhostSharedLink(
      code: code,
      playlistId: playlist.id,
      name: playlist.name,
    );
    links.add(link);
    await _save();
    notifyListeners();
    await _syncLink(container, link, prefetched: remote);
    return null;
  }

  Future<void> unlink(String code) async {
    links.removeWhere((link) => link.code == code);
    _known.remove(code);
    await _save();
    notifyListeners();
  }

  Future<void> syncAll(ProviderContainer container) async {
    await load();
    if (_syncing || links.isEmpty) return;
    _syncing = true;
    try {
      for (final link in List<GhostSharedLink>.of(links)) {
        await _syncLink(container, link);
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncLink(
    ProviderContainer container,
    GhostSharedLink link, {
    Map<String, dynamic>? prefetched,
  }) async {
    try {
      final database = container.read(databaseServiceProvider);
      final catalog = await database.getCatalogPlaylist(link.playlistId);
      if (catalog == null) return;
      link.name = catalog.playlist.name;

      // Lo que hay ahora en tu teléfono.
      final local = <String, String>{}; // videoId -> id de la entrada
      final localInfo = <String, _SharedItem>{};
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final entry in catalog.entries) {
        if (entry.isDeleted) continue;
        final videoId = entry.videoId?.trim();
        if (videoId == null || videoId.isEmpty) continue;
        local[videoId] = entry.id;
        localInfo[videoId] = _SharedItem(
          id: videoId,
          title: entry.track.title,
          artist: entry.track.artists.join(', '),
          ts: now,
          thumb: entry.track.thumbnailUrl,
          seconds: entry.track.duration?.inSeconds,
        );
      }

      // 1. Tus cambios desde la última vez.
      final known = _known[link.code] ?? <String, _SharedItem>{};
      final state = Map<String, _SharedItem>.of(known);
      for (final id in local.keys) {
        final before = state[id];
        if (before == null || before.deleted) state[id] = localInfo[id]!;
      }
      for (final item in known.values) {
        if (!item.deleted && !local.containsKey(item.id)) {
          state[item.id] = item.asDeleted(now);
        }
      }

      // 2. Los cambios de la otra persona (gana el más nuevo).
      final remote = prefetched ?? await _fetch(link.code);
      final remoteItems = <String, _SharedItem>{};
      for (final raw in (remote?['items'] as List? ?? const [])) {
        final item = _SharedItem.fromJson(raw);
        if (item != null) remoteItems[item.id] = item;
      }
      final merged = Map<String, _SharedItem>.of(state);
      for (final item in remoteItems.values) {
        final mine = merged[item.id];
        if (mine == null || item.ts > mine.ts) merged[item.id] = item;
      }

      // 3. Aplicar en tu teléfono.
      final toAdd = <TrackInfo>[];
      final toRemove = <String>[];
      for (final item in merged.values) {
        if (!item.deleted && !local.containsKey(item.id)) {
          toAdd.add(
            TrackInfo(
              id: item.id,
              title: item.title,
              artist: item.artist,
              url: 'https://music.youtube.com/watch?v=${item.id}',
              thumbnailUrl:
                  item.thumb ?? 'https://i.ytimg.com/vi/${item.id}/hqdefault.jpg',
              duration: item.seconds == null
                  ? null
                  : Duration(seconds: item.seconds!),
              artists: item.artist.isEmpty
                  ? const <String>[]
                  : item.artist.split(', '),
              metadataSource: TrackMetadataSource.youtubeMusic,
            ),
          );
        } else if (item.deleted && local.containsKey(item.id)) {
          toRemove.add(local[item.id]!);
        }
      }
      final playlists = container.read(playlistsControllerProvider.notifier);
      if (toAdd.isNotEmpty) {
        await playlists.addRemoteTracksToPlaylist(link.playlistId, toAdd);
      }
      if (toRemove.isNotEmpty) {
        await playlists.removeCatalogEntries(link.playlistId, toRemove);
      }

      _known[link.code] = merged;
      link.lastSync = DateTime.now();
      await _save();

      // 4. Mandar la lista si la otra persona no la tiene igual.
      if (remote == null || !_sameItems(remoteItems, merged)) {
        await _publish(link, merged);
      }
      status = toAdd.isEmpty && toRemove.isEmpty
          ? 'Al día'
          : 'Se actualizaron ${toAdd.length + toRemove.length} canciones';
      notifyListeners();
    } on Object catch (error) {
      debugPrint('[GhostShared] ${link.code}: $error');
      status = 'Sin conexión con la playlist compartida';
      notifyListeners();
    }
  }

  static bool _sameItems(
    Map<String, _SharedItem> a,
    Map<String, _SharedItem> b,
  ) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final other = b[entry.key];
      if (other == null ||
          other.ts != entry.value.ts ||
          other.deleted != entry.value.deleted) {
        return false;
      }
    }
    return true;
  }

  Future<void> _publish(
    GhostSharedLink link,
    Map<String, _SharedItem> items,
  ) async {
    final json = jsonEncode({
      'v': 1,
      'n': link.name,
      'items': [for (final item in items.values) item.toJson()],
    });
    final body =
        '$_payloadPrefix${base64Encode(gzip.encode(utf8.encode(json)))}';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(
        Uri.parse('$_server/${_topic(link.code)}'),
      );
      request.headers.contentType = ContentType(
        'text',
        'plain',
        charset: 'utf-8',
      );
      // Si pasa de 4 KB el puente lo guarda como archivo adjunto.
      if (body.length > 3900) request.headers.set('Filename', 'playlist.txt');
      request.write(body);
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      await response.drain<void>();
    } finally {
      client.close(force: true);
    }
  }

  /// La lista más reciente que mandó cualquiera de los dos.
  Future<Map<String, dynamic>?> _fetch(String code) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(
        Uri.parse('$_server/${_topic(code)}/json?poll=1&since=all'),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final text = await response.transform(utf8.decoder).join();
      Map<String, dynamic>? latest;
      for (final line in const LineSplitter().convert(text)) {
        if (line.trim().isEmpty) continue;
        try {
          final event = jsonDecode(line) as Map<String, dynamic>;
          if (event['event'] == 'message') latest = event;
        } on Object {
          // línea rota
        }
      }
      if (latest == null) return null;
      var payload = latest['message'] as String? ?? '';
      final attachment = latest['attachment'];
      if (!payload.startsWith(_payloadPrefix) && attachment is Map) {
        final url = attachment['url'] as String?;
        if (url != null) {
          final fileRequest = await client.getUrl(Uri.parse(url));
          final fileResponse = await fileRequest.close().timeout(
            const Duration(seconds: 15),
          );
          payload = await fileResponse.transform(utf8.decoder).join();
        }
      }
      if (!payload.startsWith(_payloadPrefix)) return null;
      final bytes = gzip.decode(
        base64Decode(payload.substring(_payloadPrefix.length).trim()),
      );
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } on Object catch (error) {
      debugPrint('[GhostShared] no se pudo leer $code: $error');
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Mantiene al día las playlists compartidas: al abrir la app, cada 2
/// minutos y cuando cambia alguna playlist.
class GhostSharedPlaylistSync extends ConsumerStatefulWidget {
  const GhostSharedPlaylistSync({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<GhostSharedPlaylistSync> createState() =>
      _GhostSharedPlaylistSyncState();
}

class _GhostSharedPlaylistSyncState
    extends ConsumerState<GhostSharedPlaylistSync>
    with WidgetsBindingObserver {
  Timer? _timer;
  Timer? _debounce;

  ProviderContainer get _container =>
      ProviderScope.containerOf(context, listen: false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future<void>.delayed(const Duration(seconds: 6), _sync);
    _timer = Timer.periodic(const Duration(minutes: 2), (_) => _sync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  void _sync() {
    if (!mounted) return;
    unawaited(GhostSharedPlaylists.instance.syncAll(_container));
    // Los Blend se actualizan como mucho cada 10 minutos.
    unawaited(GhostBlend.instance.syncAll(_container));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(playlistsControllerProvider, (_, _) {
      if (GhostSharedPlaylists.instance.links.isEmpty) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 4), _sync);
    });
    return widget.child;
  }
}

/// Pantalla de playlists compartidas (desde "Escuchar juntos").
Future<void> showGhostSharedPlaylists(BuildContext context) {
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
      child: _SharedSheet(container: container),
    ),
  );
}

class _SharedSheet extends StatefulWidget {
  const _SharedSheet({required this.container});
  final ProviderContainer container;

  @override
  State<_SharedSheet> createState() => _SharedSheetState();
}

class _SharedSheetState extends State<_SharedSheet> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(GhostSharedPlaylists.instance.load());
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _shareOne() async {
    final playlists =
        (widget.container.read(playlistsControllerProvider).value ??
                const <Playlist>[])
            .where((p) => !p.isFavorites && p.deletedAt == null)
            .toList(growable: false);
    if (playlists.isEmpty) {
      setState(() => _message = 'Primero creá una playlist en tu biblioteca.');
      return;
    }
    final picked = await showModalBottomSheet<Playlist>(
      context: context,
      backgroundColor: const Color(0xFF17171D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Text(
                '¿Cuál playlist querés compartir?',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            for (final playlist in playlists)
              ListTile(
                leading: const Icon(
                  Icons.queue_music_rounded,
                  color: Colors.white70,
                ),
                title: Text(
                  playlist.name,
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () => Navigator.of(context).pop(playlist),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final code = await GhostSharedPlaylists.instance.share(
        widget.container,
        picked,
      );
      await Clipboard.setData(
        ClipboardData(
          text:
              'Compartamos la playlist "${picked.name}" en GhostMusic 👻\n'
              'Abrí Escuchar juntos > Playlists compartidas y poné este '
              'código: $code',
        ),
      );
      if (mounted) {
        setState(() => _message = 'Código $code copiado. Mandáselo a tu pareja.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() async {
    if (_code.text.trim().length < 6) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final error = await GhostSharedPlaylists.instance.join(
      widget.container,
      _code.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = error ?? 'Listo, la playlist ya está en tu biblioteca.';
      if (error == null) _code.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final shared = GhostSharedPlaylists.instance;
    final accent = Theme.of(context).colorScheme.primary;
    return SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: shared,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.favorite_rounded, color: accent, size: 26),
                  const SizedBox(width: 10),
                  const Text(
                    'Playlists compartidas',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Una playlist para los dos: lo que uno agrega o quita le '
                'aparece al otro. Se actualiza cuando abren GhostMusic.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(),
                ),
                onPressed: _busy ? null : _shareOne,
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Compartir una playlist mía'),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      style: const TextStyle(
                        color: Colors.white,
                        letterSpacing: 3,
                        fontWeight: FontWeight.w800,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'CÓDIGO DE TU PAREJA',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonal(
                    onPressed: _busy ? null : _join,
                    child: const Text('Unirme'),
                  ),
                ],
              ),
              if (_busy) ...[
                const SizedBox(height: 14),
                const Center(child: CircularProgressIndicator()),
              ],
              if (_message != null) ...[
                const SizedBox(height: 12),
                Text(
                  _message!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
              if (shared.links.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  'Compartidas',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                for (final link in shared.links)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.queue_music_rounded,
                      color: Colors.white70,
                    ),
                    title: Text(
                      link.name,
                      style: const TextStyle(color: Colors.white),
                    ),
                    subtitle: Text(
                      'Código ${link.code}'
                      '${link.lastSync == null ? '' : ' · al día'}',
                      style: const TextStyle(color: Colors.white54),
                    ),
                    trailing: PopupMenuButton<String>(
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        color: Colors.white70,
                      ),
                      onSelected: (value) async {
                        if (value == 'sync') {
                          await shared.syncAll(widget.container);
                        } else if (value == 'copy') {
                          await Clipboard.setData(
                            ClipboardData(text: link.code),
                          );
                        } else if (value == 'stop') {
                          await shared.unlink(link.code);
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'sync',
                          child: Text('Actualizar ahora'),
                        ),
                        PopupMenuItem(
                          value: 'copy',
                          child: Text('Copiar código'),
                        ),
                        PopupMenuItem(
                          value: 'stop',
                          child: Text('Dejar de compartir'),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
