// Mis dispositivos: elegir en qué dispositivo suena (como Spotify Connect o
// la reproducción sincronizada de Monochrome), por internet, sin estar en el
// mismo Wi-Fi.
//
// Se arma un "grupo" con un código: lo creás en un equipo y lo escribís en
// los demás (iPhone, PC, Android). Desde ahí ves cuáles están prendidos y
// podés mandarle lo que suena a otro (sigue en el mismo segundo y el tuyo se
// pausa) o traerte lo que suena en otro.
//
// Usa ntfy.sh (servicio público de mensajes, sin cuenta), igual que Escuchar
// juntos. Solo viaja qué canción suena, en qué segundo y el nombre del
// equipo. Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../music/data/datasources/remote_music_datasource.dart'
    show trackInfoFromInnerTubeSong;
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_bridge.dart' show ghostTrackFromMap, ghostTrackToMap;

class GhostDevice {
  GhostDevice({
    required this.id,
    required this.name,
    required this.seen,
    this.nowPlaying,
    this.playing = false,
  });

  final String id;
  String name;
  DateTime seen;
  String? nowPlaying;
  bool playing;

  bool get online => DateTime.now().difference(seen) < const Duration(minutes: 2);
}

class GhostDevices extends ChangeNotifier {
  GhostDevices._();

  static final GhostDevices instance = GhostDevices._();
  static const _server = 'https://ntfy.sh';
  static const _codeKey = 'ghost_devices_code';
  static const _idKey = 'ghost_devices_id';
  static const _nameKey = 'ghost_devices_name';

  String? groupCode;
  String deviceId = '';
  String deviceName = '';
  String status = '';
  final Map<String, GhostDevice> _devices = <String, GhostDevice>{};

  ProviderContainer? _container;
  HttpClient? _client;
  StreamSubscription<String>? _stream;
  Timer? _hello;
  bool _loaded = false;
  bool _connecting = false;
  int _generation = 0;

  List<GhostDevice> get devices {
    final list = _devices.values.where((d) => d.online).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  String get _topic => 'ghostmusic-dev-${groupCode!.toLowerCase()}';

  static String _defaultName() {
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isWindows) return 'PC (Windows)';
    if (Platform.isMacOS) return 'Mac';
    return 'Linux';
  }

  static String _random(int length) {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = math.Random.secure();
    return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Se llama al abrir la app: si ya hay grupo, se conecta solo.
  Future<void> ensureStarted(ProviderContainer container) async {
    _container = container;
    await _load();
    if (groupCode != null && _stream == null) unawaited(_connect());
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      groupCode = prefs.getString(_codeKey);
      deviceId = prefs.getString(_idKey) ?? '';
      if (deviceId.isEmpty) {
        deviceId = _random(8);
        await prefs.setString(_idKey, deviceId);
      }
      deviceName = prefs.getString(_nameKey) ?? _defaultName();
    } catch (_) {
      deviceId = deviceId.isEmpty ? _random(8) : deviceId;
      deviceName = deviceName.isEmpty ? _defaultName() : deviceName;
    }
  }

  Future<void> _saveCode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (groupCode == null) {
        await prefs.remove(_codeKey);
      } else {
        await prefs.setString(_codeKey, groupCode!);
      }
    } catch (_) {}
  }

  Future<void> createGroup() async {
    await _load();
    groupCode = '${_random(4)}-${_random(4)}';
    await _saveCode();
    await _connect();
  }

  Future<bool> joinGroup(String code) async {
    await _load();
    final clean = code.trim().toUpperCase().replaceAll(' ', '');
    if (clean.length < 6) return false;
    groupCode = clean;
    await _saveCode();
    await _connect();
    return true;
  }

  Future<void> leaveGroup() async {
    _disconnect();
    groupCode = null;
    _devices.clear();
    status = '';
    await _saveCode();
    notifyListeners();
  }

  Future<void> rename(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    deviceName = clean.length > 30 ? clean.substring(0, 30) : clean;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_nameKey, deviceName);
    } catch (_) {}
    notifyListeners();
    unawaited(_sayHello());
  }

  // ------------------------------------------------------------ Conexión

  void _disconnect() {
    _generation++;
    _hello?.cancel();
    _hello = null;
    unawaited(_stream?.cancel());
    _stream = null;
    _client?.close(force: true);
    _client = null;
  }

  Future<void> _connect() async {
    if (groupCode == null || _connecting) return;
    _connecting = true;
    _disconnect();
    final generation = _generation;
    status = 'Conectando…';
    notifyListeners();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    _client = client;
    try {
      final req = await client.getUrl(Uri.parse('$_server/$_topic/json?since=30s'));
      final res = await req.close();
      if (generation != _generation) return;
      status = 'Conectado';
      notifyListeners();
      _stream = res
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              try {
                final event = jsonDecode(line) as Map<String, dynamic>;
                if (event['event'] != 'message') return;
                final message = event['message'] as String?;
                if (message != null) unawaited(_onMessage(message));
              } catch (_) {}
            },
            onDone: () => _retry(generation),
            onError: (Object _) => _retry(generation),
            cancelOnError: true,
          );
      _hello = Timer.periodic(
        const Duration(seconds: 45),
        (_) => unawaited(_sayHello()),
      );
      unawaited(_publish({'k': 'who'}));
      unawaited(_sayHello());
    } catch (_) {
      _retry(generation);
    } finally {
      _connecting = false;
    }
  }

  void _retry(int generation) {
    if (generation != _generation || groupCode == null) return;
    status = 'Reconectando…';
    notifyListeners();
    Future<void>.delayed(const Duration(seconds: 5), () {
      if (generation == _generation) unawaited(_connect());
    });
  }

  /// Vuelve a preguntar quién está prendido.
  void refresh() {
    if (groupCode == null) return;
    unawaited(_publish({'k': 'who'}));
  }

  Future<void> _publish(Map<String, Object?> body) async {
    if (groupCode == null) return;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(Uri.parse('$_server/$_topic'));
      req.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
      req.write(jsonEncode({...body, 'from': deviceId}));
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
    } catch (_) {
      status = 'Sin conexión';
      notifyListeners();
    } finally {
      client.close(force: true);
    }
  }

  PlayerSnapshot? get _snapshot =>
      _container?.read(playerControllerProvider).value;

  Future<void> _sayHello() async {
    final s = _snapshot;
    final title = (s?.title ?? '').trim();
    await _publish({
      'k': 'hello',
      'name': deviceName,
      'np': title.isEmpty ? null : '$title · ${s?.artist ?? ''}',
      'play': s?.status == PlayerStatus.playing,
    });
  }

  Future<void> _onMessage(String raw) async {
    final data = jsonDecode(raw);
    if (data is! Map) return;
    final from = data['from'] as String?;
    if (from == null || from == deviceId) return;
    switch (data['k']) {
      case 'hello':
        final device = _devices[from];
        final name = (data['name'] as String?)?.trim();
        if (device == null) {
          _devices[from] = GhostDevice(
            id: from,
            name: name == null || name.isEmpty ? 'Equipo' : name,
            seen: DateTime.now(),
            nowPlaying: data['np'] as String?,
            playing: data['play'] == true,
          );
        } else {
          device
            ..seen = DateTime.now()
            ..nowPlaying = data['np'] as String?
            ..playing = data['play'] == true;
          if (name != null && name.isNotEmpty) device.name = name;
        }
        notifyListeners();
      case 'who':
        unawaited(_sayHello());
      case 'play':
        if (data['to'] == deviceId) await _applyPlay(data);
      case 'pull':
        // Otro equipo quiere lo que suena aquí: se lo mando.
        if (data['to'] == deviceId) await sendTo(from);
    }
  }

  // ------------------------------------------------------------ Mandar y traer

  /// Manda lo que suena aquí al equipo [targetId] (sigue en el mismo segundo)
  /// y aquí se pausa.
  Future<bool> sendTo(String targetId) async {
    final container = _container;
    final s = _snapshot;
    if (container == null || s == null) return false;
    final title = (s.title ?? '').trim();
    if (title.isEmpty) return false;
    final controller = container.read(playerControllerProvider.notifier);
    final source = s.sourceUrl ?? '';
    final remote = source.isEmpty ? null : controller.currentRemoteTrackFor(source);
    final playing = s.status == PlayerStatus.playing;
    await _publish({
      'k': 'play',
      'to': targetId,
      'track': remote == null ? null : ghostTrackToMap(remote),
      't': title,
      'a': s.artist ?? '',
      'img': s.thumbnailUrl,
      'pos': s.position.inMilliseconds,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    if (playing) {
      try {
        await controller.pause();
      } catch (_) {}
    }
    return true;
  }

  /// Le pide al equipo [sourceId] que mande aquí lo que está sonando.
  Future<void> pullFrom(String sourceId) => _publish({'k': 'pull', 'to': sourceId});

  bool _applying = false;

  Future<void> _applyPlay(Map<dynamic, dynamic> data) async {
    final container = _container;
    if (container == null || _applying) return;
    _applying = true;
    status = 'Recibiendo música…';
    notifyListeners();
    try {
      final controller = container.read(playerControllerProvider.notifier);
      var track = ghostTrackFromMap(data['track']);
      final title = (data['t'] as String?) ?? '';
      final artist = (data['a'] as String?) ?? '';
      if (track == null && title.isNotEmpty) {
        // Canción descargada en el otro equipo: se busca por nombre.
        final songs = await container
            .read(youtubeMusicSearchProvider)
            .searchSongs('$title $artist', limit: 3);
        if (songs.isNotEmpty) track = trackInfoFromInnerTubeSong(songs.first);
      }
      if (track == null) {
        status = 'No encontré "$title"';
        notifyListeners();
        return;
      }
      final ts = (data['ts'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      await controller.playRemote(track);
      for (var i = 0; i < 40; i++) {
        final snap = container.read(playerControllerProvider).value;
        if (snap?.status == PlayerStatus.playing &&
            (snap?.position ?? Duration.zero) > Duration.zero) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      final waited = DateTime.now().millisecondsSinceEpoch - ts;
      final seekTo = (data['pos'] as num? ?? 0).toInt() + waited.clamp(0, 120000);
      if (seekTo > 1500) await controller.seek(Duration(milliseconds: seekTo));
      status = 'Conectado';
      notifyListeners();
      unawaited(_sayHello());
    } catch (_) {
      status = 'No se pudo poner la canción';
      notifyListeners();
    } finally {
      _applying = false;
    }
  }
}

// ---------------------------------------------------------------------- UI

Future<void> showGhostDevices(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  unawaited(GhostDevices.instance.ensureStarted(container));
  GhostDevices.instance.refresh();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: const Color(0xFF14141B),
    builder: (_) => const _DevicesSheet(),
  );
}

class _DevicesSheet extends StatefulWidget {
  const _DevicesSheet();

  @override
  State<_DevicesSheet> createState() => _DevicesSheetState();
}

class _DevicesSheetState extends State<_DevicesSheet> {
  final _codeController = TextEditingController();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Para que los equipos que se apagan desaparezcan de la lista.
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _codeController.dispose();
    super.dispose();
  }

  void _snack(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _rename(GhostDevices store) async {
    final controller = TextEditingController(text: store.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Nombre de este equipo'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 30,
          decoration: const InputDecoration(hintText: 'Ej. iPhone de Rey'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null) await store.rename(name);
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF38EF7D);
    final muted = TextStyle(color: Colors.white.withValues(alpha: 0.62), height: 1.35);
    return ListenableBuilder(
      listenable: GhostDevices.instance,
      builder: (context, _) {
        final store = GhostDevices.instance;
        final code = store.groupCode;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Escuchar en…',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                if (code == null) ...[
                  Text(
                    'Uní tus equipos (iPhone, PC, Android) con un código y '
                    'elegí en cuál suena la música, aunque no estén en el mismo '
                    'Wi-Fi. Creá el grupo en uno y escribí el código en los demás.',
                    style: muted,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () => unawaited(store.createGroup()),
                    icon: const Icon(Icons.add_link_rounded),
                    label: const Text('Crear grupo de mis equipos'),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _codeController,
                    textCapitalization: TextCapitalization.characters,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Código (ej. ABCD-EFGH)',
                      hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4)),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.06),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () async {
                      final ok = await store.joinGroup(_codeController.text);
                      if (!ok) _snack('Ese código está muy corto');
                    },
                    child: const Text('Unirme con un código'),
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Código del grupo: $code',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copiar código',
                        onPressed: () {
                          unawaited(Clipboard.setData(ClipboardData(text: code)));
                          _snack('Código copiado');
                        },
                        icon: const Icon(Icons.copy_rounded, color: Colors.white70),
                      ),
                    ],
                  ),
                  Text(
                    'Escribí este código en tus otros equipos (Ajustes › '
                    'General › Mis dispositivos). ${store.status}',
                    style: muted,
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.smartphone_rounded, color: accent),
                    title: Text(
                      '${store.deviceName} (este)',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text('Tocá para cambiarle el nombre', style: muted),
                    onTap: () => unawaited(_rename(store)),
                  ),
                  const Divider(color: Colors.white12),
                  if (store.devices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        'No hay otros equipos prendidos. Abrí GhostMusic en el '
                        'otro equipo (con el mismo código) y tocá actualizar.',
                        style: muted,
                      ),
                    ),
                  for (final device in store.devices)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            device.playing
                                ? Icons.graphic_eq_rounded
                                : Icons.devices_other_rounded,
                            color: device.playing ? accent : Colors.white70,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  device.name,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  device.nowPlaying ?? 'Sin música',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: muted.copyWith(fontSize: 12.5),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              final ok = await store.sendTo(device.id);
                              _snack(
                                ok
                                    ? 'Sonando en ${device.name}'
                                    : 'No hay nada sonando aquí para mandar',
                              );
                            },
                            child: const Text('Mandar'),
                          ),
                          if (device.nowPlaying != null)
                            TextButton(
                              onPressed: () {
                                unawaited(store.pullFrom(device.id));
                                _snack('Trayendo la música de ${device.name}…');
                              },
                              child: const Text('Traer'),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: store.refresh,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Actualizar'),
                        ),
                      ),
                      TextButton(
                        onPressed: () => unawaited(store.leaveGroup()),
                        child: Text(
                          'Salir del grupo',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
