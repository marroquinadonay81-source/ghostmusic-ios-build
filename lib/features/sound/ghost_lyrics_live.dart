// Letra fuera de la app en Android: ventanita flotante y "Letra en vivo"
// (notificación que en Android 16 sale en la barra de arriba y en la
// pantalla de bloqueo). La parte nativa está en GhostLyricsLivePlugin.kt.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/media_session/audio_service_desktop_media_session.dart';
import '../../services/player/player_service.dart';
import '../music/domain/entities/lyrics.dart';
import '../music/presentation/providers/music_providers.dart';

class GhostLyricsLive with WidgetsBindingObserver {
  GhostLyricsLive._();

  static final GhostLyricsLive instance = GhostLyricsLive._();
  static const _channel = MethodChannel('ghost_music/lyrics_live');
  static const _activity = MethodChannel('ghost_music/live_activity');
  static const _key = 'ghost_lyrics_live_v1';

  /// Android: ventanita y notificación propias. iPhone (1.6.68): la línea
  /// va en la pantalla de bloqueo y la isla dinámica, en lugar del artista.
  static bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  static bool get iosMode => !kIsWeb && Platform.isIOS;

  /// Cambia cuando se prende o apaga algo (el proveedor se rearma).
  final ValueNotifier<int> settings = ValueNotifier<int>(0);

  bool floating = false;
  bool notification = false;
  bool liveSupported = false;

  /// iPhone (iOS 18 o más nuevo): la letra va en su propia tarjeta en vivo.
  bool _iosActivity = false;
  bool _wantsFloatingAfterPermission = false;

  bool _loaded = false;
  bool _appVisible = true;
  List<LyricLine> _lines = const [];
  Duration _offset = Duration.zero;
  String _song = '';
  bool _playing = false;
  int _index = -2;
  bool _overlayShown = false;
  bool _notified = false;

  Future<void> load() async {
    if (_loaded || !supported) return;
    _loaded = true;
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _appVisible = state == null || state == AppLifecycleState.resumed;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'overlayClosed') {
        _overlayShown = false;
        await setFloating(false);
      }
      return null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final d = jsonDecode(raw) as Map<String, dynamic>;
        floating = d['floating'] == true;
        notification = d['notification'] == true;
      }
      if (iosMode) {
        _iosActivity =
            await _activity.invokeMethod<bool>('supported') ?? false;
        // Con la tarjeta propia sale prendida de una vez.
        if (raw == null && _iosActivity) notification = true;
      }
      liveSupported = await _channel.invokeMethod<bool>('liveSupported') ?? false;
      if (floating && !(await canOverlay())) floating = false;
    } catch (_) {}
    settings.value++;
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode({'floating': floating, 'notification': notification}));
    } catch (_) {}
  }

  Future<bool> canOverlay() async {
    try {
      return await _channel.invokeMethod<bool>('canOverlay') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Prende la letra flotante. Si falta el permiso abre Ajustes y la prende
  /// sola al volver (si lo diste). Devuelve true si quedó prendida.
  Future<bool> setFloating(bool value) async {
    if (!supported) return false;
    if (value && !(await canOverlay())) {
      _wantsFloatingAfterPermission = true;
      try {
        await _channel.invokeMethod<void>('requestOverlay');
      } catch (_) {}
      return false;
    }
    floating = value;
    if (!value) await _hideOverlay();
    unawaited(_save());
    settings.value++;
    _push(force: true);
    return true;
  }

  Future<void> setNotification(bool value) async {
    if (!supported) return;
    notification = value;
    if (!value) await _cancel();
    unawaited(_save());
    settings.value++;
    _push(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible && _wantsFloatingAfterPermission) {
      _wantsFloatingAfterPermission = false;
      unawaited(() async {
        if (await canOverlay()) await setFloating(true);
      }());
    }
    if (visible == _appVisible) return;
    _appVisible = visible;
    _push(force: true);
  }

  void onLyrics(LyricsDocument? doc) {
    final lines = doc == null || doc.instrumental ? const <LyricLine>[] : doc.lines;
    if (identical(lines, _lines)) return;
    _lines = lines;
    _index = -2;
    _push(force: true);
  }

  void onOffset(Duration offset) {
    _offset = offset;
    _push();
  }

  String _title = '';
  String _artist = '';
  Duration _duration = Duration.zero;
  String? _trackId;
  Set<String> _favorites = const {};
  Duration _sentPosition = Duration.zero;
  DateTime _sentAt = DateTime.fromMillisecondsSinceEpoch(0);

  void onFavorites(Set<String> favorites) {
    final before = _favorites.contains(_trackId);
    _favorites = favorites;
    if (_iosActivity && before != favorites.contains(_trackId)) {
      _push(force: true);
    }
  }

  /// La barra de la tarjeta avanza sola: solo se manda de nuevo si saltaste.
  bool _jumped(Duration position) {
    if (!_iosActivity) return false;
    final expected = _playing
        ? _sentPosition + DateTime.now().difference(_sentAt)
        : _sentPosition;
    return (position - expected).abs() > const Duration(milliseconds: 2500);
  }

  void onSnapshot(PlayerSnapshot? snapshot) {
    if (snapshot == null) return;
    _title = snapshot.title?.trim() ?? '';
    _artist = snapshot.artist?.trim() ?? '';
    _trackId = snapshot.trackId;
    final duration = snapshot.duration ?? Duration.zero;
    final newDuration = duration != _duration;
    _duration = duration;
    final song = [snapshot.title, snapshot.artist]
        .where((s) => (s ?? '').trim().isNotEmpty)
        .join(' · ');
    final playing = snapshot.status == PlayerStatus.playing;
    final changed =
        song != _song ||
        playing != _playing ||
        (_iosActivity && newDuration) ||
        _jumped(snapshot.position);
    _song = song;
    _playing = playing;
    _position = snapshot.position;
    _push(force: changed);
  }

  Duration _position = Duration.zero;

  int _currentIndex() {
    if (_lines.isEmpty) return -1;
    final t = _position + _offset;
    var lo = 0;
    var hi = _lines.length - 1;
    var found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_lines[mid].timestamp <= t) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return found;
  }

  String _textAt(int i) {
    if (i < 0 || i >= _lines.length) return '';
    return _lines[i].text.trim();
  }

  void _push({bool force = false}) {
    if (!supported || !_loaded) return;
    final hasLyrics = _lines.isNotEmpty;
    final index = _currentIndex();
    if (!force && index == _index) return;
    _index = index;
    var line = _textAt(index);
    if (line.isEmpty && hasLyrics) {
      // Antes de la primera línea o en un silencio: la que viene.
      line = index < 0 ? '♪ ${_textAt(0)}' : '♪';
    }
    final next = _textAt(index + 1);

    // Ventanita: solo cuando estás fuera de la app.
    final wantOverlay = floating && hasLyrics && !_appVisible;
    if (wantOverlay) {
      if (!_overlayShown) {
        _overlayShown = true;
        unawaited(_channel.invokeMethod<bool>('overlayShow').then((ok) {
          if (ok != true) _overlayShown = false;
          _channel.invokeMethod<void>('overlayUpdate', {'line': line, 'next': next});
        }).catchError((Object _) {}));
      } else {
        unawaited(
          _channel
              .invokeMethod<void>('overlayUpdate', {'line': line, 'next': next})
              .catchError((Object _) {}),
        );
      }
    } else if (_overlayShown) {
      unawaited(_hideOverlay());
    }

    if (_iosActivity) {
      if (notification && _title.isNotEmpty) {
        _notified = true;
        _sentPosition = _position;
        _sentAt = DateTime.now();
        unawaited(
          _activity
              .invokeMethod<void>('update', {
                'title': _title,
                'artist': _artist,
                'line': line == '♪' ? '' : line.replaceFirst('♪ ', ''),
                'next': next,
                'playing': _playing,
                'favorite': _favorites.contains(_trackId),
                'positionMs': _position.inMilliseconds,
                'durationMs': _duration.inMilliseconds,
              })
              .catchError((Object _) {}),
        );
      } else if (_notified) {
        unawaited(_cancel());
      }
      return;
    }

    // Notificación.
    if (notification && hasLyrics && _song.isNotEmpty && iosMode) {
      _notified = true;
      ghostPublishLyricLine(line == '♪' ? null : line.replaceFirst('♪ ', ''));
    } else if (notification && hasLyrics && _song.isNotEmpty) {
      _notified = true;
      unawaited(
        _channel
            .invokeMethod<void>('notify', {
              'line': line,
              'next': next,
              'song': _song,
              'playing': _playing,
            })
            .catchError((Object _) {}),
      );
    } else if (_notified) {
      unawaited(_cancel());
    }
  }

  Future<void> _hideOverlay() async {
    _overlayShown = false;
    try {
      await _channel.invokeMethod<void>('overlayHide');
    } catch (_) {}
  }

  Future<void> _cancel() async {
    _notified = false;
    if (_iosActivity) {
      try {
        await _activity.invokeMethod<void>('end');
      } catch (_) {}
      return;
    }
    if (iosMode) {
      ghostPublishLyricLine(null);
      return;
    }
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  /// Todo apagado: no se escucha nada (ni se buscan letras de más).
  void stopAll() {
    if (_overlayShown) unawaited(_hideOverlay());
    if (_notified) unawaited(_cancel());
    _lines = const [];
    _index = -2;
  }
}

/// Se escucha en main.dart. Solo sigue la letra si algo está prendido.
final ghostLyricsLiveProvider = Provider<GhostLyricsLive>((ref) {
  final live = GhostLyricsLive.instance;
  if (!GhostLyricsLive.supported) return live;
  unawaited(live.load());
  void rebuild() => ref.invalidateSelf();
  live.settings.addListener(rebuild);
  ref.onDispose(() => live.settings.removeListener(rebuild));
  if (!live.floating && !live.notification) {
    live.stopAll();
    return live;
  }
  ref.listen<LyricsDocument?>(
    currentLyricsDocumentProvider,
    (previous, next) => live.onLyrics(next),
    fireImmediately: true,
  );
  ref.listen<Duration>(
    lyricsOffsetControllerProvider,
    (previous, next) => live.onOffset(next),
    fireImmediately: true,
  );
  ref.listen<Set<String>>(
    favoriteTrackIdsProvider,
    (previous, next) => live.onFavorites(next),
    fireImmediately: true,
  );
  ref.listen<AsyncValue<PlayerSnapshot>>(
    playerControllerProvider,
    (previous, next) => live.onSnapshot(next.value),
    fireImmediately: true,
  );
  return live;
});
