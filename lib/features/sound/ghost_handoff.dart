import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../../services/youtube_music/account/youtube_music_account_gateway.dart';
import '../../services/youtube_music/account/youtube_music_account_models.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/providers/youtube_music_auth_controller.dart';
import 'ghost_devices.dart';
import 'ghost_license.dart';

/// Nombre de la playlist privada (en tu cuenta de YouTube Music) donde
/// GhostMusic guarda qué estás escuchando y en qué segundo. La sincronización
/// de playlists la ignora: no aparece en tu biblioteca de GhostMusic.
const String ghostHandoffPlaylistPrefix = 'GhostMusic · Sesión';

bool isGhostHandoffPlaylistTitle(String? title) =>
    title != null && title.trim().startsWith(ghostHandoffPlaylistPrefix);

class _RemoteSession {
  const _RemoteSession({
    required this.videoId,
    required this.position,
    required this.timestamp,
    required this.device,
    required this.playing,
    required this.title,
    required this.artist,
    this.thumbnailUrl,
    this.duration,
    this.album,
  });

  final String videoId;
  final Duration position;
  final int timestamp; // segundos desde 1970
  final String device;
  final bool playing;
  final String title;
  final String artist;
  final String? thumbnailUrl;
  final Duration? duration;
  final String? album;

  int get ageSeconds =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000 - timestamp;

  /// Segundo estimado ahora (si seguía sonando, sigue avanzando).
  Duration get estimatedPosition {
    if (!playing) return position;
    var estimate = position + Duration(seconds: ageSeconds.clamp(0, 3600));
    final total = duration;
    if (total != null && estimate > total) estimate = total;
    return estimate;
  }

  TrackInfo toTrack() => TrackInfo(
    id: videoId,
    title: title,
    artist: artist,
    url: 'https://music.youtube.com/watch?v=$videoId',
    thumbnailUrl: thumbnailUrl,
    duration: duration,
    album: album,
    artists: artist.isEmpty ? const <String>[] : artist.split(', '),
  );
}

/// Continuar escuchando entre equipos (iPhone ↔ PC ↔ Android) con la misma
/// cuenta de YouTube Music.
class GhostHandoff extends ConsumerStatefulWidget {
  const GhostHandoff({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<GhostHandoff> createState() => _GhostHandoffState();
}

class _GhostHandoffState extends ConsumerState<GhostHandoff> {
  static const _playlistKey = 'ghost_handoff_playlist_v1';
  static const _localTsKey = 'ghost_handoff_local_ts_v1';
  static const _appliedTsKey = 'ghost_handoff_applied_ts_v1';

  Timer? _poll;
  Timer? _cloudTimer;
  Timer? _pushTimer;
  AppLifecycleListener? _lifecycle;
  String? _playlistId;
  String? _remoteVideoId;
  List<RemotePlaylistEntry> _remoteEntries = const [];
  int _localTs = 0;
  int _appliedTs = 0;
  DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSongsPush = DateTime.fromMillisecondsSinceEpoch(0);
  String? _boundAccountId;
  String? _dismissedCloudKey;
  DateTime _suppressCloudUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _pushing = false;
  bool _pulling = false;
  bool _applying = false;
  _RemoteSession? _banner;
  Timer? _bannerTimer;

  static String get _device => Platform.isIOS
      ? 'iPhone'
      : Platform.isAndroid
      ? 'Android'
      : 'PC';

  bool get _enabled => !kIsWeb;

  @override
  void initState() {
    super.initState();
    if (!_enabled) return;
    // Mis dispositivos: si ya hay grupo, se conecta solo al abrir la app.
    unawaited(
      GhostDevices.instance.ensureStarted(
        ProviderScope.containerOf(context, listen: false),
      ),
    );
    unawaited(_load());
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_pull()),
      onHide: () => unawaited(_push(force: true)),
      onPause: () => unawaited(_push(force: true)),
    );
    Future<void>.delayed(const Duration(seconds: 6), () {
      if (mounted) unawaited(_pull());
    });
    _poll = Timer.periodic(const Duration(seconds: 45), (_) {
      final snapshot = ref.read(playerControllerProvider).value;
      if (snapshot?.status == PlayerStatus.playing) {
        // Mientras suena, se guarda el segundo cada ~90 s.
        if (DateTime.now().difference(_lastPush) >
            const Duration(seconds: 90)) {
          unawaited(_push());
        }
      } else {
        unawaited(_pull());
      }
    });
    _cloudTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      unawaited(_syncCloudState());
    });
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (mounted) unawaited(_syncCloudState(forceSongs: true));
    });
  }

  Future<void> _syncCloudState({bool forceSongs = false}) async {
    if (!mounted) return;
    final auth = ref.read(youtubeMusicAuthControllerProvider);
    final channelId = auth.profile?.channelId;
    final currentBound = GhostLicenseService.instance.accountKey;
    if (channelId != _boundAccountId ||
        ((channelId == null || channelId.isEmpty) &&
            currentBound != null &&
            currentBound.isNotEmpty)) {
      _boundAccountId = channelId;
      await GhostLicenseService.instance.bindAccount(channelId);
    }
    if (channelId == null || channelId.isEmpty) return;

    final snapshot = ref.read(playerControllerProvider).value;
    if (snapshot != null &&
        snapshot.status == PlayerStatus.playing &&
        (snapshot.title ?? '').trim().isNotEmpty) {
      await GhostLicenseService.instance.pushNowPlaying(
        title: snapshot.title!,
        artist: snapshot.artist ?? '',
        album: snapshot.album,
        trackId: snapshot.trackId,
        url: snapshot.sourceUrl ?? '',
        thumbnailUrl: snapshot.thumbnailUrl,
        positionSec: snapshot.position.inSeconds,
        playing: true,
      );
    } else {
      await GhostLicenseService.instance.pullNowPlaying();
    }

    if (forceSongs ||
        DateTime.now().difference(_lastSongsPush) > const Duration(minutes: 2)) {
      _lastSongsPush = DateTime.now();
      final tracks = ref.read(libraryTracksProvider).value;
      if (tracks != null && tracks.isNotEmpty) {
        final cloudList = <GhostCloudSong>[];
        for (final t in tracks.take(150)) {
          final url = (t.sourceUrl ?? '').trim();
          if (url.isEmpty) continue;
          cloudList.add(
            GhostCloudSong(
              key: t.id.isNotEmpty ? t.id : '${t.title}_${t.artist}',
              title: t.title,
              artist: t.artist,
              url: url,
              thumbnailUrl: t.thumbnailUrl,
              durationMs: t.duration?.inMilliseconds ?? 0,
              sourceDevice: GhostLicenseService.currentDeviceName,
            ),
          );
        }
        if (cloudList.isNotEmpty) {
          await GhostLicenseService.instance.pushLibrarySongs(cloudList);
        }
      }
    }
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _playlistId = prefs.getString(_playlistKey);
      _localTs = prefs.getInt(_localTsKey) ?? 0;
      _appliedTs = prefs.getInt(_appliedTsKey) ?? 0;
    } catch (_) {}
  }

  @override
  void dispose() {
    _poll?.cancel();
    _cloudTimer?.cancel();
    _pushTimer?.cancel();
    _bannerTimer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  YouTubeMusicAccountGateway? get _gateway {
    try {
      return ref.read(youtubeMusicAuthenticatedAccountGatewayProvider);
    } catch (_) {
      return null;
    }
  }

  void _onSnapshot(PlayerSnapshot? previous, PlayerSnapshot next) {
    final changedTrack =
        previous?.trackId != next.trackId || previous?.title != next.title;
    final changedStatus = previous?.status != next.status;
    if (!changedTrack && !changedStatus) return;
    if (next.status == PlayerStatus.loading) return;
    if (next.status == PlayerStatus.playing && _banner != null) {
      _hideBanner();
    }
    _pushTimer?.cancel();
    _pushTimer = Timer(
      Duration(seconds: next.status == PlayerStatus.paused ? 1 : 4),
      () => unawaited(_push()),
    );
  }

  // ------------------------------------------------------------------ push

  static String? _videoIdFromUrl(String? url) {
    final text = url?.trim();
    if (text == null || text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    final v = uri?.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    if (uri != null &&
        uri.host.contains('youtu.be') &&
        uri.pathSegments.isNotEmpty) {
      return uri.pathSegments.first;
    }
    return null;
  }

  static final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

  Future<String?> _videoIdFor(PlayerSnapshot snapshot) async {
    final fromUrl = _videoIdFromUrl(snapshot.sourceUrl);
    if (fromUrl != null) return fromUrl;
    final id = snapshot.trackId?.trim();
    if (snapshot.isRemote && id != null && _videoIdPattern.hasMatch(id)) {
      return id;
    }
    try {
      final library = await ref
          .read(libraryTracksProvider.future)
          .timeout(const Duration(seconds: 3));
      for (final local in library) {
        if (local.id != id) continue;
        final sourceId = local.sourceId?.trim();
        if (sourceId != null && _videoIdPattern.hasMatch(sourceId)) {
          return sourceId;
        }
        return _videoIdFromUrl(local.sourceUrl);
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _findPlaylist(YouTubeMusicAccountGateway gateway) async {
    final known = _playlistId;
    if (known != null) return known;
    final saved = await gateway.getSavedPlaylists();
    for (final playlist in saved.playlists) {
      if (isGhostHandoffPlaylistTitle(playlist.title)) {
        await _rememberPlaylist(playlist.playlistId);
        return playlist.playlistId;
      }
    }
    return null;
  }

  Future<void> _rememberPlaylist(String? id) async {
    _playlistId = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id == null) {
        await prefs.remove(_playlistKey);
      } else {
        await prefs.setString(_playlistKey, id);
      }
    } catch (_) {}
  }

  Future<void> _push({bool force = false}) async {
    if (!_enabled || _pushing || _applying) return;
    final gateway = _gateway;
    if (gateway == null) return;
    final snapshot = ref.read(playerControllerProvider).value;
    if (snapshot == null) return;
    final hasTrack =
        (snapshot.title?.isNotEmpty ?? false) ||
        (snapshot.trackId?.isNotEmpty ?? false);
    if (!hasTrack) return;
    if (!force &&
        DateTime.now().difference(_lastPush) < const Duration(seconds: 2)) {
      return;
    }
    _pushing = true;
    try {
      final videoId = await _videoIdFor(snapshot);
      if (videoId == null) return;
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final playing = snapshot.status == PlayerStatus.playing;
      final title =
          '$ghostHandoffPlaylistPrefix '
          '[${snapshot.position.inSeconds}|$ts|$_device|${playing ? 1 : 0}]';
      var playlistId = await _findPlaylist(gateway);
      if (playlistId == null) {
        final created = await gateway.createPlaylist(
          title,
          initialVideoIds: <String>[videoId],
        );
        if (created is YouTubeMusicMutationSuccess<RemotePlaylistCreated>) {
          await _rememberPlaylist(created.value.playlistId);
          _remoteVideoId = videoId;
        }
      } else {
        if (_remoteVideoId != videoId) {
          final added = await gateway.addPlaylistEntry(
            playlistId: playlistId,
            videoId: videoId,
          );
          if (added is YouTubeMusicMutationFailure) {
            // La playlist ya no existe: se crea otra la próxima vez.
            await _rememberPlaylist(null);
            return;
          }
          final fresh = await gateway.getPlaylist(playlistId);
          for (final entry in fresh.entries) {
            if (entry.videoId == videoId) continue;
            final setVideoId = entry.setVideoId;
            if (entry.videoId == null || setVideoId == null) continue;
            await gateway.removePlaylistEntry(
              playlistId: playlistId,
              entry: entry,
            );
          }
          _remoteVideoId = videoId;
        }
        final renamed = await gateway.renamePlaylist(
          playlistId: playlistId,
          title: title,
        );
        if (renamed is YouTubeMusicMutationFailure) {
          await _rememberPlaylist(null);
          return;
        }
      }
      _lastPush = DateTime.now();
      _localTs = ts;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_localTsKey, ts);
    } catch (error) {
      debugPrint('[GhostHandoff] guardar: $error');
    } finally {
      _pushing = false;
    }
  }

  // ------------------------------------------------------------------ pull

  static final RegExp _titleData = RegExp(
    r'\[(\d+)\|(\d+)\|([^|\]]+)\|([01])\]',
  );

  Future<_RemoteSession?> _readRemote(YouTubeMusicAccountGateway gateway) async {
    final playlistId = await _findPlaylist(gateway);
    if (playlistId == null) return null;
    final snapshot = await gateway.getPlaylist(playlistId);
    _remoteEntries = snapshot.entries;
    final title = snapshot.summary?.title;
    final match = title == null ? null : _titleData.firstMatch(title);
    RemotePlaylistEntry? entry;
    for (final candidate in snapshot.entries) {
      if (candidate.videoId != null && candidate.isAvailable) {
        entry = candidate;
        break;
      }
    }
    _remoteVideoId = entry?.videoId;
    if (match == null || entry == null) return null;
    return _RemoteSession(
      videoId: entry.videoId!,
      position: Duration(seconds: int.parse(match.group(1)!)),
      timestamp: int.parse(match.group(2)!),
      device: match.group(3)!,
      playing: match.group(4) == '1',
      title: entry.title,
      artist: entry.artist,
      thumbnailUrl: entry.thumbnailUrl,
      duration: entry.duration,
      album: entry.album,
    );
  }

  Future<void> _pull() async {
    if (!_enabled || _pulling || _pushing) return;
    final gateway = _gateway;
    if (gateway == null) return;
    _pulling = true;
    try {
      final remote = await _readRemote(gateway);
      if (remote == null || !mounted) return;
      if (remote.device == _device) return;
      if (remote.timestamp <= _localTs || remote.timestamp <= _appliedTs) {
        return;
      }
      if (remote.ageSeconds > const Duration(days: 7).inSeconds) return;
      final local = ref.read(playerControllerProvider).value;
      final localPlaying = local?.status == PlayerStatus.playing;
      if (localPlaying) return;
      if (remote.playing && remote.ageSeconds < 240) {
        // Está sonando ahora en el otro equipo: se avisa y se ofrece seguir.
        _showBanner(remote);
        return;
      }
      await _apply(remote, play: false);
    } catch (error) {
      debugPrint('[GhostHandoff] leer: $error');
    } finally {
      _pulling = false;
    }
  }

  Future<void> _apply(_RemoteSession remote, {required bool play}) async {
    _applying = true;
    try {
      _hideBanner();
      _appliedTs = remote.timestamp;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_appliedTsKey, remote.timestamp);
      await ref
          .read(playerControllerProvider.notifier)
          .ghostContinueFrom(
            remote.toTrack(),
            remote.estimatedPosition,
            play: play,
          );
    } catch (error) {
      debugPrint('[GhostHandoff] continuar: $error');
    } finally {
      _applying = false;
    }
  }

  void _showBanner(_RemoteSession remote) {
    if (!mounted) return;
    setState(() => _banner = remote);
    _bannerTimer?.cancel();
    _bannerTimer = Timer(const Duration(minutes: 3), _hideBanner);
  }

  void _hideBanner() {
    _bannerTimer?.cancel();
    _bannerTimer = null;
    if (mounted && _banner != null) setState(() => _banner = null);
  }

  @override
  Widget build(BuildContext context) {
    if (_enabled) {
      ref.listen<AsyncValue<PlayerSnapshot>>(playerControllerProvider, (
        previous,
        next,
      ) {
        final snapshot = next.asData?.value;
        if (snapshot != null) _onSnapshot(previous?.asData?.value, snapshot);
      });
    }
    final banner = _banner;
    final playingLocally = ref.watch(
      playerControllerProvider.select(
        (s) => s.asData?.value.status == PlayerStatus.playing,
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (banner != null && !playingLocally)
          Positioned(
            left: 16,
            right: 16,
            top: MediaQuery.paddingOf(context).top + 10,
            height: 64,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480, maxHeight: 64),
                child: _HandoffBanner(
                  session: banner,
                  onContinue: () {
                    _hideBanner();
                    unawaited(_apply(banner, play: true));
                  },
                  onClose: () {
                    _appliedTs = banner.timestamp;
                    unawaited(
                      SharedPreferences.getInstance().then(
                        (prefs) => prefs.setInt(_appliedTsKey, banner.timestamp),
                      ),
                    );
                    _hideBanner();
                  },
                ),
              ),
            ),
          )
        else if (!playingLocally)
          ValueListenableBuilder<GhostRemoteNowPlaying?>(
            valueListenable: GhostLicenseService.instance.remoteNowPlaying,
            builder: (context, cloud, _) {
              if (cloud == null || !cloud.playing || cloud.url.isEmpty) {
                return const SizedBox.shrink();
              }
              final cloudKey = '${cloud.deviceId}|${cloud.title}|${cloud.artist}';
              if (_dismissedCloudKey == cloudKey ||
                  DateTime.now().isBefore(_suppressCloudUntil)) {
                return const SizedBox.shrink();
              }
              final cloudSession = _RemoteSession(
                videoId: cloud.trackId ?? cloud.url,
                title: cloud.title,
                artist: cloud.artist,
                thumbnailUrl: cloud.thumbnailUrl,
                position: Duration(seconds: cloud.positionSec),
                timestamp: cloud.updatedAtMs ~/ 1000,
                device: cloud.device,
                playing: cloud.playing,
              );
              return Positioned(
                left: 16,
                right: 16,
                top: MediaQuery.paddingOf(context).top + 10,
                height: 64,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 480,
                      maxHeight: 64,
                    ),
                    child: _HandoffBanner(
                      session: cloudSession,
                      onContinue: () {
                        setState(() {
                          _dismissedCloudKey = cloudKey;
                          _suppressCloudUntil = DateTime.now().add(
                            const Duration(minutes: 2),
                          );
                        });
                        GhostLicenseService.instance.remoteNowPlaying.value =
                            null;
                        unawaited(
                          GhostLicenseService.instance.pushNowPlaying(
                            title: cloud.title,
                            artist: cloud.artist,
                            album: cloud.album,
                            trackId: cloud.trackId,
                            url: cloud.url,
                            thumbnailUrl: cloud.thumbnailUrl,
                            positionSec: cloud.positionSec,
                            playing: true,
                          ),
                        );
                        unawaited(
                          ref
                              .read(playerControllerProvider.notifier)
                              .playRemote(
                                TrackInfo(
                                  id: cloud.trackId ?? cloud.url,
                                  title: cloud.title,
                                  artist: cloud.artist.isEmpty
                                      ? 'Desconocido'
                                      : cloud.artist,
                                  album: cloud.album,
                                  url: cloud.url,
                                  thumbnailUrl: cloud.thumbnailUrl,
                                ),
                              ),
                        );
                      },
                      onClose: () {
                        setState(() {
                          _dismissedCloudKey = cloudKey;
                        });
                        GhostLicenseService.instance.remoteNowPlaying.value =
                            null;
                      },
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _HandoffBanner extends StatelessWidget {
  const _HandoffBanner({
    required this.session,
    required this.onContinue,
    required this.onClose,
  });

  final _RemoteSession session;
  final VoidCallback onContinue;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = session.device == 'iPhone'
        ? Icons.phone_iphone_rounded
        : session.device == 'Android'
        ? Icons.phone_android_rounded
        : Icons.computer_rounded;
    // En PC el desenfoque de fondo se dibujaba mal al pasar el mouse (un
    // parche gris tapaba el texto). Ahí la tarjeta va sólida, sin blur.
    final desktop = !kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: BackdropFilter(
        enabled: !desktop,
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: desktop
                  ? const [Color(0xFF2B3439), Color(0xFF121A1E), Color(0xFF1C2428)]
                  : [
                      Colors.white.withValues(alpha: 0.20),
                      const Color(0xFF0E1B20).withValues(alpha: 0.62),
                      Colors.white.withValues(alpha: 0.08),
                    ],
              stops: const [0.0, 0.55, 1.0],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.30),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.34),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.26),
                      ),
                    ),
                    child: Icon(icon, size: 18, color: scheme.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sonando en tu ${session.device}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                        Text(
                          '${session.title} — ${session.artist}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: onContinue,
                    style: TextButton.styleFrom(
                      foregroundColor: scheme.primary,
                      backgroundColor: Colors.white.withValues(alpha: 0.12),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    child: const Text(
                      'Continuar',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  // Sin tooltip: en PC el globito "Cerrar" salía como un
                  // parche gris encima del texto (por el desenfoque).
                  Semantics(
                    button: true,
                    label: 'Cerrar',
                    child: IconButton(
                      color: Colors.white.withValues(alpha: 0.78),
                      hoverColor: Colors.white.withValues(alpha: 0.14),
                      highlightColor: Colors.white.withValues(alpha: 0.18),
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
