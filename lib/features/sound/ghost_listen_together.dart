// Escuchar juntos: uno crea una sala, comparte el código y los demás
// escuchan la misma canción en el mismo segundo (play, pausa, adelantar y
// cambio de canción se sincronizan).
//
// Usa ntfy.sh (servicio público de mensajes, sin cuenta) como puente. Solo se
// envía qué canción suena y en qué segundo; nada de tu cuenta.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/data/datasources/remote_music_datasource.dart'
    show trackInfoFromInnerTubeSong;
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_flac_resolver.dart';
import 'ghost_shared_playlists.dart';

enum GhostTogetherRole { none, host, guest }

class GhostListenTogether extends ChangeNotifier {
  GhostListenTogether._();

  static final GhostListenTogether instance = GhostListenTogether._();
  static const _server = 'https://ntfy.sh';

  GhostTogetherRole role = GhostTogetherRole.none;
  String? code;
  String status = '';
  String? remoteTitle;

  ProviderContainer? _container;
  ProviderSubscription<AsyncValue<PlayerSnapshot>>? _sub;
  Timer? _heartbeat;
  HttpClient? _client;
  StreamSubscription<String>? _stream;
  String? _lastVideo;
  bool? _lastPlaying;
  int _lastPosMs = 0;
  DateTime _lastSent = DateTime(2000);
  bool _applying = false;
  String? _appliedKey;

  String get _topic => 'ghostmusic-room-${code!.toLowerCase()}';

  static String _newCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = math.Random.secure();
    return List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static String? videoIdOf(PlayerSnapshot? s) {
    if (s == null) return null;
    final url = s.sourceUrl ?? '';
    final m = RegExp(r'[?&]v=([A-Za-z0-9_-]{11})').firstMatch(url) ??
        RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})').firstMatch(url);
    if (m != null) return m.group(1);
    final id = s.trackId ?? '';
    return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id) ? id : null;
  }

  /// Id de la canción en HiFi/FLAC ("hifi:123"), si es una de esas.
  static String? hifiIdOf(PlayerSnapshot? s) {
    final id = (s?.trackId ?? '').trim();
    return id.startsWith(GhostFlacResolver.hifiIdPrefix) ? id : null;
  }

  /// Identifica la canción aunque no sea de YouTube (antes, con el modo HiFi
  /// casi ninguna canción tenía id de YouTube y la sala nunca recibía nada).
  static String? trackKeyOf(PlayerSnapshot? s) {
    if (s == null) return null;
    final video = videoIdOf(s);
    if (video != null) return 'yt:$video';
    final hifi = hifiIdOf(s);
    if (hifi != null) return hifi;
    final title = (s.title ?? '').trim().toLowerCase();
    final artist = (s.artist ?? '').trim().toLowerCase();
    if (title.isEmpty) return null;
    return 'txt:$title|$artist';
  }

  // ---------------------------------------------------------------- Anfitrión

  void startHosting(ProviderContainer container) {
    stop();
    _container = container;
    code = _newCode();
    role = GhostTogetherRole.host;
    status = 'Sala creada. Compartí el código.';
    notifyListeners();
    _sub = container.listen<AsyncValue<PlayerSnapshot>>(
      playerControllerProvider,
      (_, next) => _onHostSnapshot(next.value),
      fireImmediately: true,
    );
    _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
      _onHostSnapshot(container.read(playerControllerProvider).value, force: true);
    });
  }

  void _onHostSnapshot(PlayerSnapshot? s, {bool force = false}) {
    if (role != GhostTogetherRole.host || s == null) return;
    final video = trackKeyOf(s);
    if (video == null) return;
    final playing = s.status == PlayerStatus.playing || s.status == PlayerStatus.loading;
    final pos = s.position.inMilliseconds;
    final elapsed = DateTime.now().difference(_lastSent).inMilliseconds;
    final expected = _lastPosMs + (_lastPlaying == true ? elapsed : 0);
    final jumped = (pos - expected).abs() > 4000;
    final changed = video != _lastVideo || playing != _lastPlaying;
    if (!force && !changed && !jumped) return;
    if (!changed && elapsed < 1500 && !force) return;
    _lastVideo = video;
    _lastPlaying = playing;
    _lastPosMs = pos;
    _lastSent = DateTime.now();
    final payload = jsonEncode({
      'v': 2,
      'key': video,
      'id': videoIdOf(s),
      'hifi': hifiIdOf(s),
      't': s.title ?? '',
      'a': s.artist ?? '',
      'img': s.thumbnailUrl,
      'pos': pos,
      'play': playing,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    unawaited(_publish(payload));
  }

  Future<void> _publish(String body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(Uri.parse('$_server/$_topic'));
      req.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
      req.write(body);
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      if (res.statusCode >= 400) {
        status = 'El puente está ocupado, reintentando…';
        notifyListeners();
      }
    } catch (_) {
      status = 'Sin conexión con la sala';
      notifyListeners();
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------- Invitado

  Future<void> join(ProviderContainer container, String roomCode) async {
    stop();
    _container = container;
    code = roomCode.trim().toUpperCase();
    role = GhostTogetherRole.guest;
    status = 'Conectando a la sala $code…';
    notifyListeners();
    await _listen(since: '2m');
  }

  Future<void> _listen({String since = 'all'}) async {
    if (role != GhostTogetherRole.guest) return;
    _client?.close(force: true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    _client = client;
    try {
      final req = await client.getUrl(Uri.parse('$_server/$_topic/json?since=$since'));
      final res = await req.close();
      status = 'Conectado. Esperando a que suene algo…';
      notifyListeners();
      String? last;
      _stream = res
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              try {
                final event = jsonDecode(line) as Map<String, dynamic>;
                if (event['event'] != 'message') return;
                last = event['message'] as String?;
                if (last != null) unawaited(_apply(last!));
              } catch (_) {}
            },
            onDone: () => _retry(),
            onError: (_) => _retry(),
            cancelOnError: true,
          );
    } catch (_) {
      _retry();
    }
  }

  void _retry() {
    if (role != GhostTogetherRole.guest) return;
    status = 'Reconectando…';
    notifyListeners();
    Future<void>.delayed(const Duration(seconds: 3), () => _listen(since: '30s'));
  }

  Future<void> _apply(String raw) async {
    final container = _container;
    if (container == null || _applying) return;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final video = data['id'] as String?;
    final hifi = data['hifi'] as String?;
    final key = (data['key'] as String?) ?? (video == null ? null : 'yt:$video');
    if (key == null) return;
    final ts = (data['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    final playing = data['play'] == true;
    final drift = DateTime.now().millisecondsSinceEpoch - ts;
    final target = (data['pos'] as num? ?? 0).toInt() + (playing ? drift.clamp(0, 60000) : 0);
    final controller = container.read(playerControllerProvider.notifier);
    final current = container.read(playerControllerProvider).value;
    remoteTitle = '${data['t']} · ${data['a']}';
    status = 'Escuchando juntos';
    notifyListeners();
    _applying = true;
    try {
      final sameTrack = _appliedKey == key || trackKeyOf(current) == key;
      if (!sameTrack) {
        final title = (data['t'] as String?) ?? '';
        final artist = (data['a'] as String?) ?? '';
        TrackInfo? track;
        if (video != null) {
          track = TrackInfo(
            id: video,
            title: title,
            artist: artist,
            url: 'https://music.youtube.com/watch?v=$video',
            thumbnailUrl: data['img'] as String?,
            metadataSource: TrackMetadataSource.youtubeMusic,
          );
        } else if (hifi != null) {
          final raw = hifi.substring(GhostFlacResolver.hifiIdPrefix.length);
          track = TrackInfo(
            id: hifi,
            title: title,
            artist: artist,
            url: '${GhostFlacResolver.monochromeBaseUrl}/track/$raw',
            thumbnailUrl: data['img'] as String?,
            metadataSource: TrackMetadataSource.youtubeMusic,
          );
        } else if (title.isNotEmpty) {
          // Canción local o de otra fuente: se busca por nombre.
          status = 'Buscando "$title"…';
          notifyListeners();
          final songs = await container
              .read(youtubeMusicSearchProvider)
              .searchSongs('$title $artist', limit: 3);
          if (songs.isNotEmpty) track = trackInfoFromInnerTubeSong(songs.first);
        }
        if (track == null) {
          status = 'No encontré "$title" para ponerla';
          notifyListeners();
          return;
        }
        _appliedKey = key;
        await controller.playRemote(track);
        // Espera a que la canción arranque antes de ir al mismo segundo.
        for (var i = 0; i < 40; i++) {
          final snap = container.read(playerControllerProvider).value;
          if (snap?.status == PlayerStatus.playing &&
              (snap?.position ?? Duration.zero) > Duration.zero) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        final waited = DateTime.now().millisecondsSinceEpoch - ts;
        final seekTo = (data['pos'] as num? ?? 0).toInt() +
            (playing ? waited.clamp(0, 120000) : 0);
        await controller.seek(Duration(milliseconds: seekTo));
      } else {
        final pos = current?.position.inMilliseconds ?? 0;
        if ((pos - target).abs() > 3000) {
          await controller.seek(Duration(milliseconds: target));
        }
      }
      final now = container.read(playerControllerProvider).value;
      final isPlaying = now?.status == PlayerStatus.playing;
      if (isPlaying != playing) await controller.togglePlayPause();
    } catch (_) {
    } finally {
      _applying = false;
    }
  }

  void stop() {
    _sub?.close();
    _sub = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    unawaited(_stream?.cancel());
    _stream = null;
    _client?.close(force: true);
    _client = null;
    role = GhostTogetherRole.none;
    code = null;
    remoteTitle = null;
    _appliedKey = null;
    _lastVideo = null;
    _lastPlaying = null;
    status = '';
    notifyListeners();
  }
}

Future<void> showGhostListenTogether(BuildContext context) {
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
      child: _TogetherSheet(container: container),
    ),
  );
}

class _TogetherSheet extends StatefulWidget {
  const _TogetherSheet({required this.container});
  final ProviderContainer container;

  @override
  State<_TogetherSheet> createState() => _TogetherSheetState();
}

class _TogetherSheetState extends State<_TogetherSheet> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = GhostListenTogether.instance;
    final accent = Theme.of(context).colorScheme.primary;
    return SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: t,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.groups_rounded, color: accent, size: 28),
                  const SizedBox(width: 10),
                  const Text(
                    'Escuchar juntos',
                    style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Creá una sala y pasale el código a tus amigos: todos escuchan la misma canción al mismo tiempo.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
              ),
              const SizedBox(height: 12),
              // Playlists para los dos (parejas, amigos).
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                  shape: const StadiumBorder(),
                ),
                onPressed: () => unawaited(showGhostSharedPlaylists(context)),
                icon: const Icon(Icons.favorite_rounded),
                label: const Text('Playlists compartidas'),
              ),
              const SizedBox(height: 14),
              if (t.role == GhostTogetherRole.none) ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
                  onPressed: () => t.startHosting(widget.container),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Crear sala'),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _code,
                        textCapitalization: TextCapitalization.characters,
                        style: const TextStyle(color: Colors.white, letterSpacing: 4, fontWeight: FontWeight.w800),
                        decoration: const InputDecoration(
                          hintText: 'CÓDIGO',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.tonal(
                      onPressed: () {
                        if (_code.text.trim().length >= 4) {
                          unawaited(t.join(widget.container, _code.text));
                        }
                      },
                      child: const Text('Unirme'),
                    ),
                  ],
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    color: accent.withValues(alpha: 0.12),
                    border: Border.all(color: accent.withValues(alpha: 0.4)),
                  ),
                  child: Column(
                    children: [
                      Text(
                        t.role == GhostTogetherRole.host ? 'Tu sala' : 'Sala',
                        style: const TextStyle(color: Colors.white70),
                      ),
                      Text(
                        t.code ?? '',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 38,
                          letterSpacing: 8,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      if (t.remoteTitle != null && t.role == GhostTogetherRole.guest)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(t.remoteTitle!, style: const TextStyle(color: Colors.white70)),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(t.status, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
                const SizedBox(height: 12),
                if (t.role == GhostTogetherRole.host)
                  OutlinedButton.icon(
                    onPressed: () {
                      unawaited(Clipboard.setData(ClipboardData(
                        text: 'Escuchá conmigo en GhostMusic 👻 Código de sala: ${t.code}',
                      )));
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(content: Text('Invitación copiada')),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Copiar invitación'),
                  ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: t.stop,
                  child: const Text('Salir de la sala', style: TextStyle(color: Color(0xFFFF6B6B))),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
