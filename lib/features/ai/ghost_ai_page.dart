import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../core/performance/performance_guard.dart';
import '../../services/player/player_service.dart';
import '../music/domain/entities/search_result.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import '../personalize/ghost_profile.dart';
import '../themes/ghost_themes.dart';
import 'ghost_ai_service.dart';
import 'ghost_dj.dart';
import 'ghost_voice.dart';

enum _OrbMode { idle, listening, thinking, searching, speaking }

// Colores de Ghost AI: cambian con el tema que eligió el usuario.
Color _lavender = const Color(0xFFBBA9FF);
Color _violet = const Color(0xFF7C5CFF);
Color _cyan = const Color(0xFF5CE1E6);
Color _pink = const Color(0xFFFF5C93);
Color _bg = const Color(0xFF05050B);

void _applyAiPalette(GhostVisualTheme theme) {
  final (lavender, violet, cyan, pink, bg) = switch (theme) {
    GhostVisualTheme.metal => (0xFFFFC14D, 0xFFFF7A1A, 0xFFFFD9A0, 0xFFFF3D1A, 0xFF0D0A08),
    GhostVisualTheme.comic => (0xFFFFE27A, 0xFFE23D3D, 0xFFFFCF3F, 0xFFFF6B6B, 0xFF1C1B19),
    GhostVisualTheme.emerald => (0xFFFFE3A0, 0xFF2FD99A, 0xFF7DFFC9, 0xFFFF6FB5, 0xFF05201C),
    GhostVisualTheme.crimson => (0xFFFFB3B8, 0xFFFF2D3D, 0xFFFF8088, 0xFFFF0040, 0xFF070304),
    GhostVisualTheme.neon => (0xFF7DFFAE, 0xFF2BFF7A, 0xFFB6FFD0, 0xFF00E5FF, 0xFF030705),
    GhostVisualTheme.pixel => (0xFFFFD54F, 0xFFE53935, 0xFF4FC3F7, 0xFF43A047, 0xFF1F4E8C),
    GhostVisualTheme.ghostBall => (0xFFFFD23F, 0xFFFF8A00, 0xFF7FD8FF, 0xFFFF5A1F, 0xFF0B1A3A),
    GhostVisualTheme.sunflower => (0xFFFFE08A, 0xFFF59E0B, 0xFF9BD27A, 0xFFFF8A3D, 0xFF2A1A0C),
    GhostVisualTheme.noir => (0xFFFFFFFF, 0xFFE6E6E6, 0xFF9A9A9A, 0xFFFF3B30, 0xFF000000),
    GhostVisualTheme.phantom => (0xFF9FFFD9, 0xFF64E8C0, 0xFFFF8C24, 0xFF39A896, 0xFF0A1416),
    GhostVisualTheme.none => (0xFFBBA9FF, 0xFF7C5CFF, 0xFF5CE1E6, 0xFFFF5C93, 0xFF05050B),
  };
  _lavender = Color(lavender);
  _violet = Color(violet);
  _cyan = Color(cyan);
  _pink = Color(pink);
  _bg = Color(bg);
}

/// Ghost AI con estilo de reproductor: pedís una canción por voz, Ghost la
/// pone y después presenta las siguientes como locutor de radio.
class GhostAiPage extends ConsumerStatefulWidget {
  const GhostAiPage({this.autoListen = false, super.key});

  /// Empieza a escuchar apenas se abre (botón de micrófono de Inicio).
  final bool autoListen;

  @override
  ConsumerState<GhostAiPage> createState() => _GhostAiPageState();
}

class _GhostAiPageState extends ConsumerState<GhostAiPage>
    with TickerProviderStateMixin {
  final GhostAiService _ai = GhostAiService.instance;
  final GhostVoice _voice = GhostVoice.instance;
  final SpeechToText _speech = SpeechToText();
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  // Mantiene el mismo cuadro de texto aunque cambie el diseño al abrir
  // el teclado (así no se pierde lo escrito ni se cierra el teclado).
  final GlobalKey _inputKey = GlobalKey(debugLabel: 'ghost-ai-input');
  late final GhostDj _dj;

  late final AnimationController _orbController;
  _OrbMode _mode = _OrbMode.idle;
  double _soundLevel = 0;
  bool _speechReady = false;
  bool _showKeyboard = false;
  bool _busy = false;
  String _heard = '';
  String _caption = 'Hola, soy Ghost. Tocá el micrófono y pedime la canción que querás.';
  List<TrackInfo> _results = const [];
  TrackInfo? _pendingFavorite;

  bool get _lite => PerformanceGuard.lite.value;

  @override
  void initState() {
    super.initState();
    _orbController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
    if (!_lite) _orbController.repeat();
    unawaited(_voice.init());
    _voice.speaking.addListener(_onSpeakingChanged);
    _dj = ref.read(ghostDjProvider);
    _dj.lastLine.addListener(_onDjLine);
    if (widget.autoListen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_toggleListening());
      });
    }
  }

  void _onSpeakingChanged() {
    if (!mounted) return;
    setState(() {
      if (_voice.speaking.value) {
        _mode = _OrbMode.speaking;
      } else if (_mode == _OrbMode.speaking) {
        _mode = _OrbMode.idle;
      }
    });
    _syncAnimation();
  }

  void _onDjLine() {
    final line = _dj.lastLine.value;
    if (line != null && mounted) setState(() => _caption = line);
  }

  void _syncAnimation() {
    final shouldAnimate = !_lite || _mode != _OrbMode.idle;
    if (shouldAnimate && !_orbController.isAnimating) {
      _orbController.repeat();
    } else if (!shouldAnimate && _orbController.isAnimating) {
      _orbController.stop();
    }
  }

  void _setMode(_OrbMode mode) {
    if (!mounted) return;
    setState(() => _mode = mode);
    _syncAnimation();
  }

  @override
  void dispose() {
    _voice.speaking.removeListener(_onSpeakingChanged);
    _dj.lastLine.removeListener(_onDjLine);
    _orbController.dispose();
    unawaited(_speech.cancel());
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------- voz

  Future<bool> _ensureSpeech() async {
    if (_speechReady) return true;
    try {
      _speechReady = await _speech.initialize(
        onStatus: (status) {
          if ((status == 'done' || status == 'notListening') &&
              _mode == _OrbMode.listening) {
            _setMode(_OrbMode.idle);
          }
        },
        onError: (_) => _setMode(_OrbMode.idle),
      );
    } on Object {
      _speechReady = false;
    }
    return _speechReady;
  }

  Future<void> _toggleListening() async {
    if (_mode == _OrbMode.listening) {
      await _speech.stop();
      _setMode(_OrbMode.idle);
      return;
    }
    if (_busy) return;
    await _voice.stop();
    if (!await _ensureSpeech()) {
      setState(() => _caption =
          'No puedo usar el micrófono. Activá el permiso de micrófono de GhostMusic en Ajustes.');
      return;
    }
    setState(() => _heard = '');
    _setMode(_OrbMode.listening);
    await _speech.listen(
      onResult: _onSpeechResult,
      onSoundLevelChange: (level) {
        if (!mounted || _lite) return;
        setState(() => _soundLevel = ((level + 2) / 12).clamp(0.0, 1.0));
      },
      listenFor: const Duration(seconds: 20),
      pauseFor: const Duration(seconds: 3),
    );
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    if (!mounted) return;
    setState(() => _heard = result.recognizedWords);
    if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
      _setMode(_OrbMode.idle);
      unawaited(_send(result.recognizedWords));
    }
  }

  Future<void> _say(String text) async {
    if (!mounted) return;
    setState(() => _caption = text);
    await _voice.speak(text);
  }

  // ------------------------------------------------------------ lógica

  static final RegExp _yes = RegExp(
    r'^(s[ií]|claro|dale|ok|okey|va|por favor|agr[eé]gala|gu[aá]rdala)\b',
    caseSensitive: false,
  );
  static final RegExp _no = RegExp(
    r'^(no|nel|despu[eé]s|ahorita no)\b',
    caseSensitive: false,
  );

  Future<void> _send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _busy) return;
    _input.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _heard = trimmed;
      _results = const [];
    });

    final pending = _pendingFavorite;
    if (pending != null && _yes.hasMatch(trimmed)) {
      await _addFavorite(pending);
      return;
    }
    if (pending != null && _no.hasMatch(trimmed)) {
      setState(() => _pendingFavorite = null);
      await _say('Perfecto, la dejamos así. ¡A disfrutar!');
      return;
    }

    _busy = true;
    _setMode(_OrbMode.thinking);
    try {
      final GhostAiReply reply;
      try {
        reply = await _ai.ask(trimmed);
      } on Object catch (error) {
        debugPrint('Ghost AI: $error');
        await _say(
          error is GhostAiException && error.message.contains('sin internet')
              ? 'Parece que no tenés internet. Conectate y probamos otra vez.'
              : 'Uy, la IA está muy ocupada ahorita. Intentá de nuevo en un momento.',
        );
        return;
      }
      try {
        await _handle(reply);
      } on Object catch (error) {
        debugPrint('Ghost AI (música): $error');
        await _say(
          'Entendí lo que querés, pero no pude cargar la música. '
          'Intentá otra vez.',
        );
      }
    } finally {
      _busy = false;
      if (_mode == _OrbMode.thinking || _mode == _OrbMode.searching) {
        _setMode(_OrbMode.idle);
      }
    }
  }

  Future<List<TrackInfo>> _search(String query) async {
    _setMode(_OrbMode.searching);
    final page = await ref
        .read(remoteMusicDataSourceProvider)
        .searchCategory(query, SearchCategory.songs)
        .timeout(const Duration(seconds: 20));
    return page.tracks;
  }

  Future<void> _handle(GhostAiReply reply) async {
    final player = ref.read(playerControllerProvider.notifier);
    switch (reply.action) {
      case GhostAiAction.play:
        {
          final query = reply.query;
          if (query == null) {
            await _say(reply.reply);
            return;
          }
          final tracks = await _search(query);
          if (tracks.isEmpty) {
            await _say('No encontré "$query". ¿Probamos con otra?');
            return;
          }
          await _play(tracks.first, tracks, intro: reply.reply);
          final follow =
              reply.followUp ?? '¿Querés que la agregue a tus favoritos?';
          setState(() => _caption = follow);
        }
      case GhostAiAction.search:
        {
          final query = reply.query;
          if (query == null) {
            await _say(reply.reply);
            return;
          }
          final tracks = await _search(query);
          setState(() => _results = tracks.take(10).toList());
          await _say(
            tracks.isEmpty ? 'No encontré resultados para "$query".' : reply.reply,
          );
        }
      case GhostAiAction.favorite:
        {
          final target = _pendingFavorite;
          if (target != null) {
            await _addFavorite(target);
          } else {
            await player.toggleCurrentFavorite();
            await _say(reply.reply);
          }
        }
      case GhostAiAction.pause:
        await player.pause();
        await _say(reply.reply);
      case GhostAiAction.resume:
        await _say(reply.reply);
        await player.resume();
      case GhostAiAction.next:
        await player.playNext();
      case GhostAiAction.playlist:
        await _createAiPlaylist(reply);
      case GhostAiAction.none:
        await _say(reply.reply);
    }
  }

  /// Playlist armada por Ghost AI: busca cada canción, la guarda en tu
  /// Biblioteca y empieza a sonar.
  Future<void> _createAiPlaylist(GhostAiReply reply) async {
    final queries = reply.queries.isNotEmpty
        ? reply.queries
        : [if (reply.query != null) reply.query!];
    if (queries.isEmpty) {
      await _say(reply.reply);
      return;
    }
    _setMode(_OrbMode.searching);
    setState(() => _caption = 'Armando tu playlist…');
    final source = ref.read(remoteMusicDataSourceProvider);
    final found = <TrackInfo>[];
    final seen = <String>{};
    // De a 4 búsquedas a la vez para no tardar mucho.
    for (var i = 0; i < queries.length; i += 4) {
      final batch = queries.skip(i).take(4);
      final results = await Future.wait(
        batch.map((query) async {
          try {
            final page = await source
                .searchCategory(query, SearchCategory.songs)
                .timeout(const Duration(seconds: 15));
            return page.tracks.isEmpty ? null : page.tracks.first;
          } on Object {
            return null;
          }
        }),
      );
      for (final track in results) {
        if (track == null) continue;
        final key = track.id.isNotEmpty ? track.id : track.url;
        if (seen.add(key)) found.add(track);
      }
      if (!mounted) return;
    }
    if (found.isEmpty) {
      await _say('No pude encontrar las canciones. ¿Probamos con otra idea?');
      return;
    }
    final name = reply.playlistName ?? 'Playlist de Ghost AI';
    final playlists = ref.read(playlistsControllerProvider.notifier);
    final playlist = await playlists.create('✨ $name');
    if (playlist != null) {
      await playlists.addRemoteTracksToPlaylist(playlist.id, found);
    }
    if (!mounted) return;
    await _say(
      playlist == null
          ? reply.reply
          : '${reply.reply} Tiene ${found.length} canciones y ya está en tu Biblioteca.',
    );
    _dj.startSession(found.first);
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playRemote(found.first, queue: found),
    );
    if (mounted) setState(() => _results = const []);
  }

  Future<void> _play(
    TrackInfo track,
    List<TrackInfo> queue, {
    String? intro,
  }) async {
    final text = intro ??
        '¡Claro! Empecemos a escuchar ${track.title} de ${track.artist}.';
    await _say(text);
    _dj.startSession(track);
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playRemote(track, queue: queue.take(25).toList()),
    );
    if (mounted) {
      setState(() {
        _pendingFavorite = track;
        _results = const [];
      });
    }
  }

  Future<void> _addFavorite(TrackInfo track) async {
    setState(() => _pendingFavorite = null);
    try {
      final added = await ref
          .read(playlistsControllerProvider.notifier)
          .toggleFavoriteRemote(track);
      await _say(
        added
            ? '¡Listo! ${track.title} ya está en tus favoritos y se descarga para escucharla sin internet.'
            : 'Esa ya estaba en favoritos, así que la quité. Si la querés de vuelta, decime.',
      );
    } on Object {
      await _say('No pude guardarla en favoritos, intentá de nuevo.');
    }
  }

  // ----------------------------------------------------------------- UI

  String get _status => switch (_mode) {
    _OrbMode.listening => 'Te escucho…',
    _OrbMode.thinking => 'Pensando…',
    _OrbMode.searching => 'Buscando tu música…',
    _OrbMode.speaking => 'Ghost al aire',
    _OrbMode.idle => 'Listo para tu próxima canción',
  };

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(playerControllerProvider).value;
    final dj = ref.watch(ghostDjProvider);
    final aiTheme = ref.watch(ghostVisualThemeProvider);
    _applyAiPalette(aiTheme);
    final size = MediaQuery.sizeOf(context);
    // Con el teclado abierto se esconde la esfera y se deja el cuadro de
    // texto justo encima del teclado, para que siempre se vea lo que escribís.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 80;
    final orbSize = math.min(240.0, size.height * 0.28);
    return Scaffold(
      backgroundColor: _bg,
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          Positioned.fill(
            child: aiTheme.isActive
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      GhostThemeBackdrop(theme: aiTheme),
                      // Velo oscuro para que el texto blanco se lea bien.
                      ColoredBox(color: Colors.black.withValues(alpha: 0.38)),
                    ],
                  )
                : _lite
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color.lerp(_violet, _bg, 0.78)!, _bg],
                      ),
                    ),
                  )
                : RepaintBoundary(
                    child: _AnimatedBackdrop(animation: _orbController),
                  ),
          ),
          SafeArea(
            child: keyboardOpen
                ? Column(
                    children: [
                      _topBar(dj),
                      Expanded(
                        child: SingleChildScrollView(
                          reverse: true,
                          padding: const EdgeInsets.only(top: 12),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  GhostAppLogo(size: 44),
                                  const SizedBox(width: 10),
                                  _statusChip(),
                                ],
                              ),
                              const SizedBox(height: 12),
                              _captionArea(),
                            ],
                          ),
                        ),
                      ),
                      _textField(),
                      const SizedBox(height: 10),
                    ],
                  )
                : Column(
                    children: [
                      _topBar(dj),
                      const Spacer(),
                      RepaintBoundary(
                        child: _GhostOrb(
                          animation: _orbController,
                          mode: _mode,
                          level: _soundLevel,
                          size: orbSize,
                          lite: _lite,
                        ),
                      ),
                      const SizedBox(height: 18),
                      _statusChip(),
                      const SizedBox(height: 14),
                      _captionArea(),
                      const Spacer(),
                      if (_results.isNotEmpty) _resultsCarousel(),
                      if (_pendingFavorite != null) _favoritePrompt(),
                      if (snapshot != null && (snapshot.title ?? '').isNotEmpty)
                        _nowPlaying(snapshot, dj),
                      if (_showKeyboard) _textField(),
                      _bottomControls(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(GhostDj dj) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
            color: Colors.white,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          const Expanded(
            child: Text(
              'GHOST AI',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 13,
                letterSpacing: 3,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Modo locutor',
            icon: const Icon(Icons.tune_rounded),
            color: Colors.white,
            onPressed: () => _openVoiceSheet(dj),
          ),
        ],
      ),
    );
  }

  Widget _statusChip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.white.withValues(alpha: 0.08),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: switch (_mode) {
                _OrbMode.listening => _pink,
                _OrbMode.speaking => _cyan,
                _OrbMode.idle => Colors.white38,
                _ => _lavender,
              },
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _status,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _captionArea() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        children: [
          if (_heard.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '“$_heard”',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 15,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: Text(
              _caption,
              key: ValueKey(_caption),
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 21,
                height: 1.3,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _glass({
    required Widget child,
    double radius = 22,
    EdgeInsets padding = const EdgeInsets.all(12),
  }) {
    final decorated = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: _lite ? 0.12 : 0.14),
            Colors.white.withValues(alpha: 0.04),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: child,
    );
    if (_lite) return decorated;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: decorated,
      ),
    );
  }

  Widget _art(String? url, double size) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.18),
      child: SizedBox.square(
        dimension: size,
        child: url == null
            ? Container(
                color: _violet.withValues(alpha: 0.4),
                child: const Icon(Icons.music_note_rounded, color: Colors.white),
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round(),
                errorBuilder: (_, _, _) =>
                    Container(color: _violet.withValues(alpha: 0.4)),
              ),
      ),
    );
  }

  Widget _resultsCarousel() {
    return SizedBox(
      height: 170,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _results.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final track = _results[i];
          return GestureDetector(
            onTap: () => unawaited(_play(track, _results)),
            child: SizedBox(
              width: 116,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _art(track.thumbnailUrl ?? track.catalogThumbnailUrl, 116),
                  const SizedBox(height: 6),
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _favoritePrompt() {
    final track = _pendingFavorite!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _violet,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(23),
                ),
              ),
              onPressed: () => unawaited(_addFavorite(track)),
              icon: const Icon(Icons.favorite_rounded),
              label: const Text('Agregar a favoritos'),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => setState(() => _pendingFavorite = null),
            child: const Text(
              'Ahora no',
              style: TextStyle(color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nowPlaying(PlayerSnapshot snapshot, GhostDj dj) {
    final player = ref.read(playerControllerProvider.notifier);
    final playing = snapshot.wantsToPlay;
    final loading = snapshot.status == PlayerStatus.loading;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: _glass(
        padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
        child: Row(
          children: [
            _art(snapshot.thumbnailUrl, 54),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: dj.sessionActive,
                    builder: (context, active, _) => Text(
                      active ? 'EN VIVO CON GHOST' : 'SONANDO AHORA',
                      style: TextStyle(
                        color: active ? _pink : Colors.white54,
                        fontSize: 10,
                        letterSpacing: 1.6,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    snapshot.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  Text(
                    snapshot.artist ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 13),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.skip_previous_rounded),
              color: Colors.white,
              onPressed: () => unawaited(player.playPrevious()),
            ),
            IconButton(
              iconSize: 34,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 26,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: Colors.white,
                      ),
                    )
                  : Icon(
                      playing
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_fill_rounded,
                    ),
              color: Colors.white,
              onPressed: () => unawaited(player.togglePlayPause()),
            ),
            IconButton(
              icon: const Icon(Icons.skip_next_rounded),
              color: Colors.white,
              onPressed: () => unawaited(player.playNext()),
            ),
          ],
        ),
      ),
    );
  }

  bool get _desktopInput {
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.windows ||
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.linux;
  }

  Widget _textField() {
    return Padding(
      key: _inputKey,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: _glass(
        radius: 26,
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                focusNode: _inputFocus,
                autofocus: true,
                minLines: 1,
                // En computadora Enter envía; en el teléfono se puede
                // escribir en varias líneas.
                maxLines: _desktopInput ? 1 : 3,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                cursorColor: _lavender,
                textInputAction: TextInputAction.send,
                textCapitalization: TextCapitalization.sentences,
                scrollPadding: const EdgeInsets.only(bottom: 120),
                onSubmitted: (value) => unawaited(_send(value)),
                decoration: const InputDecoration(
                  hintText: '¿Qué querés escuchar?',
                  hintStyle: TextStyle(color: Colors.white54),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Enviar',
              icon: Icon(Icons.send_rounded, color: _lavender),
              onPressed: () => unawaited(_send(_input.text)),
            ),
            IconButton(
              tooltip: 'Cerrar teclado',
              icon: const Icon(
                Icons.keyboard_hide_rounded,
                color: Colors.white70,
              ),
              onPressed: () {
                FocusManager.instance.primaryFocus?.unfocus();
                setState(() => _showKeyboard = false);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomControls() {
    final listening = _mode == _OrbMode.listening;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _roundButton(
            icon: _showKeyboard ? Icons.keyboard_hide_rounded : Icons.keyboard_rounded,
            onTap: () => setState(() => _showKeyboard = !_showKeyboard),
          ),
          GestureDetector(
            onTap: () => unawaited(_toggleListening()),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: listening ? [_pink, _violet] : [_violet, _cyan],
                ),
                boxShadow: _lite
                    ? null
                    : [
                        BoxShadow(
                          color: (listening ? _pink : _violet).withValues(alpha: 0.55),
                          blurRadius: listening ? 30 : 18,
                        ),
                      ],
              ),
              child: Icon(
                listening ? Icons.stop_rounded : Icons.mic_rounded,
                color: Colors.white,
                size: 38,
              ),
            ),
          ),
          _roundButton(
            icon: Icons.auto_awesome_rounded,
            onTap: () => _openSuggestions(),
          ),
        ],
      ),
    );
  }

  Widget _roundButton({required IconData icon, required VoidCallback onTap}) {
    return InkResponse(
      onTap: onTap,
      radius: 30,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.08),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Icon(icon, color: Colors.white),
      ),
    );
  }

  void _openSuggestions() {
    const items = <String>[
      'Poneme algo para relajarme',
      'Quiero escuchar Bad Bunny',
      'Música para entrenar',
      'Reggaetón viejito',
      'Algo para llorar',
      'Rock en español',
      'Armame una playlist para el gym',
      'Haceme una playlist de baladas de los 2000',
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Color.lerp(_bg, Colors.white, 0.06),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final item in items)
                ActionChip(
                  label: Text(item),
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_send(item));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openVoiceSheet(GhostDj dj) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Color.lerp(_bg, Colors.white, 0.06),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Ghost AI',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              ValueListenableBuilder<bool>(
                valueListenable: dj.enabled,
                builder: (context, on, _) => SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: _lavender,
                  title: const Text(
                    'Modo locutor',
                    style: TextStyle(color: Colors.white),
                  ),
                  subtitle: const Text(
                    'Ghost presenta cada canción nueva cuando empezaste a escuchar con la IA',
                    style: TextStyle(color: Colors.white54),
                  ),
                  value: on,
                  onChanged: (value) => dj.enabled.value = value,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fondo con manchas de color que se mueven suavemente (sin blur costoso).
class _AnimatedBackdrop extends StatelessWidget {
  const _AnimatedBackdrop({required this.animation});
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = animation.value * 2 * math.pi;
        return Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: _bg)),
            _blob(Alignment(-0.8 + 0.3 * math.sin(t), -0.6), _violet, 1.2),
            _blob(Alignment(0.9, -0.1 + 0.3 * math.cos(t)), _cyan, 0.9),
            _blob(Alignment(-0.2 + 0.4 * math.cos(t * 0.7), 0.95), _pink, 1.0),
          ],
        );
      },
    );
  }

  Widget _blob(Alignment alignment, Color color, double scale) {
    return Positioned.fill(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: alignment,
            radius: 0.75 * scale,
            colors: [color.withValues(alpha: 0.32), color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}

/// Orbe animado de la IA: respira en reposo, late con la voz, gira mientras
/// piensa o busca música.
class _GhostOrb extends StatelessWidget {
  const _GhostOrb({
    required this.animation,
    required this.mode,
    required this.level,
    required this.size,
    required this.lite,
  });

  final Animation<double> animation;
  final _OrbMode mode;
  final double level;
  final double size;
  final bool lite;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = animation.value;
        final breathe = 0.5 + 0.5 * math.sin(t * 2 * math.pi * 3);
        final busy = mode == _OrbMode.thinking || mode == _OrbMode.searching;
        final scale = switch (mode) {
          _OrbMode.listening => 1.0 + 0.16 * level,
          _OrbMode.speaking => 1.0 + 0.05 * math.sin(t * 2 * math.pi * 16).abs(),
          _ => 0.97 + 0.03 * breathe,
        };
        final core = size * 0.74;
        return SizedBox.square(
          dimension: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (!lite)
                Container(
                  width: core * 1.05,
                  height: core * 1.05,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: _violet.withValues(alpha: busy ? 0.75 : 0.5),
                        blurRadius: size * 0.3,
                        spreadRadius: size * 0.02,
                      ),
                    ],
                  ),
                ),
              if (busy)
                Transform.rotate(
                  angle: t * 2 * math.pi * 6,
                  child: Container(
                    width: core * 1.12,
                    height: core * 1.12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: SweepGradient(
                        colors: [_violet.withValues(alpha: 0), _cyan, _pink, _violet.withValues(alpha: 0)],
                      ),
                    ),
                  ),
                ),
              Transform.scale(
                scale: scale,
                child: Transform.rotate(
                  angle: t * 2 * math.pi,
                  child: Container(
                    width: core,
                    height: core,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: SweepGradient(
                        colors: [_violet, _cyan, _lavender, _pink, _violet],
                      ),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.35),
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
              Transform.scale(
                scale: scale,
                child: Container(
                  width: core,
                  height: core,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      center: const Alignment(-0.35, -0.45),
                      radius: 0.95,
                      colors: [
                        Colors.white.withValues(alpha: 0.55),
                        Colors.white.withValues(alpha: 0.10),
                        const Color(0x55050510),
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                  alignment: Alignment.center,
                  child: GhostAppLogo(size: core * 0.58),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
