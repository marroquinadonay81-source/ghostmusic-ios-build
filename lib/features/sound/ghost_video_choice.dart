// Video de cada canción en GhostMusic.
//
// Por defecto sale el video oficial que YouTube Music liga a la canción (el
// del botón "Canción / Video"). Desde el menú del reproductor se puede elegir
// otro video de la lista o "Sin video", y queda guardado para esa canción.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../../services/visual_track_identity.dart';
import '../../services/youtube_music/innertube_search_service.dart';
import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/providers/spotify_canvas_provider.dart';

/// Valor guardado para "sin video".
const ghostNoVideo = 'none';

final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

class GhostVideoChoices extends ChangeNotifier {
  GhostVideoChoices._();

  static final GhostVideoChoices instance = GhostVideoChoices._();
  static const _prefsKey = 'ghost_video_choice_v1';
  static const _offsetKey = 'ghost_video_offset_v1';

  final Map<String, String> _choices = {};
  final Map<String, int> _offsets = {};
  final Map<String, String> _trackIds = {};
  bool _loaded = false;

  static String aliasFor(String title, String artist) =>
      't:${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}';

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((key, value) {
          if (value is String) _choices[key] = value;
        });
      }
      final rawOffsets = prefs.getString(_offsetKey);
      if (rawOffsets != null) {
        (jsonDecode(rawOffsets) as Map<String, dynamic>).forEach((key, value) {
          if (value is num) _offsets[key] = value.toInt();
        });
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(_choices));
      await prefs.setString(_offsetKey, jsonEncode(_offsets));
    } catch (_) {}
  }

  /// La canción que suena: se recuerda su ID de YouTube Music.
  void onTrack(PlayerSnapshot? snapshot) {
    if (snapshot == null) return;
    final title = snapshot.title ?? '';
    final artist = snapshot.artist ?? '';
    final id = (snapshot.trackId ?? '').trim();
    if (title.trim().isEmpty || !_videoIdPattern.hasMatch(id)) return;
    _trackIds[aliasFor(title, artist)] = id;
    if (_trackIds.length > 300) _trackIds.remove(_trackIds.keys.first);
  }

  /// ID de YouTube Music de la canción (si se conoce).
  String? trackIdFor(String title, String artist) => _trackIds[aliasFor(title, artist)];

  /// Video elegido: null = automático, [ghostNoVideo] = sin video, o un ID.
  String? choiceFor(String title, String artist) {
    final id = trackIdFor(title, artist);
    if (id != null && _choices.containsKey(id)) return _choices[id];
    return _choices[aliasFor(title, artist)];
  }

  /// Sincronía del video de esta canción en ms (+ = el video va adelante,
  /// sirve cuando el video oficial trae una intro).
  int offsetFor(String title, String artist) {
    final id = trackIdFor(title, artist);
    if (id != null && _offsets.containsKey(id)) return _offsets[id]!;
    return _offsets[aliasFor(title, artist)] ?? 0;
  }

  void setOffset(String title, String artist, int ms) {
    final value = ms.clamp(-60000, 120000);
    for (final key in [trackIdFor(title, artist), aliasFor(title, artist)]) {
      if (key == null) continue;
      if (value == 0) {
        _offsets.remove(key);
      } else {
        _offsets[key] = value;
      }
    }
    notifyListeners();
    unawaited(_save());
  }

  void setChoice(String title, String artist, String? value) {
    final keys = [trackIdFor(title, artist), aliasFor(title, artist)];
    for (final key in keys) {
      if (key == null) continue;
      if (value == null) {
        _choices.remove(key);
      } else {
        _choices[key] = value;
      }
    }
    notifyListeners();
    unawaited(_save());
  }
}

/// Mantiene al día el ID de la canción que suena (se escucha en main).
final ghostVideoChoiceProvider = Provider<GhostVideoChoices>((ref) {
  final choices = GhostVideoChoices.instance;
  unawaited(choices.load());
  ref.listen<AsyncValue<PlayerSnapshot>>(
    playerControllerProvider,
    (previous, next) => scheduleMicrotask(() => choices.onTrack(next.value)),
    fireImmediately: true,
  );
  return choices;
});

// ---------------------------------------------------------------------------
// Hoja "Video de esta canción"
// ---------------------------------------------------------------------------

Future<void> showGhostVideoChoiceSheet(
  BuildContext context, {
  required String title,
  required String artist,
}) {
  unawaited(GhostVideoChoices.instance.load());
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (_) => _VideoChoiceSheet(title: title, artist: artist),
  );
}

class _Candidate {
  const _Candidate(this.song, {this.official = false});

  final InnerTubeSong song;
  final bool official;
}

class _VideoChoiceSheet extends ConsumerStatefulWidget {
  const _VideoChoiceSheet({required this.title, required this.artist});

  final String title;
  final String artist;

  @override
  ConsumerState<_VideoChoiceSheet> createState() => _VideoChoiceSheetState();
}

class _VideoChoiceSheetState extends ConsumerState<_VideoChoiceSheet> {
  List<_Candidate>? _candidates;
  String? _officialId;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final search = ref.read(youtubeMusicSearchProvider);
    try {
      final trackId = GhostVideoChoices.instance.trackIdFor(widget.title, widget.artist);
      String? official;
      if (trackId != null && search is InnerTubeSearchService) {
        try {
          official = await search.officialVideoIdFor(trackId);
        } catch (_) {}
      }
      final list = <_Candidate>[];
      if (search is YouTubeMusicCatalogSearch) {
        final catalog = search as YouTubeMusicCatalogSearch;
        final title = cleanVisualTrackTitle(widget.title);
        final artist = primaryVisualArtist(widget.artist);
        final videos = await catalog.searchVideos('$artist $title', limit: 15);
        var officialInList = false;
        for (final v in videos) {
          final isOfficial = v.videoId == official;
          officialInList |= isOfficial;
          list.add(_Candidate(v, official: isOfficial));
        }
        if (official != null && !officialInList) {
          list.insert(
            0,
            _Candidate(
              InnerTubeSong(
                videoId: official,
                title: '${widget.title} (video oficial)',
                artists: [widget.artist],
                thumbnailUrl: 'https://i.ytimg.com/vi/$official/hqdefault.jpg',
              ),
              official: true,
            ),
          );
        } else {
          list.sort((a, b) => (b.official ? 1 : 0) - (a.official ? 1 : 0));
        }
      }
      if (!mounted) return;
      setState(() {
        _officialId = official;
        _candidates = list;
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  void _choose(String? value) {
    HapticFeedback.selectionClick();
    GhostVideoChoices.instance.setChoice(widget.title, widget.artist, value);
    ref.read(youtubeClipCanvasResolverProvider).forget(widget.title, widget.artist);
    ref.invalidate(spotifyCanvasUrlProvider);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final height = MediaQuery.sizeOf(context).height * 0.78;
    final current = GhostVideoChoices.instance.choiceFor(widget.title, widget.artist);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          height: height,
          padding: EdgeInsets.fromLTRB(16, 10, 16, 12 + bottom),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF2A1022).withValues(alpha: 0.93),
                const Color(0xFF0D1220).withValues(alpha: 0.95),
              ],
            ),
            border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Video de esta canción',
                style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
              ),
              Text(
                '${widget.title} · ${widget.artist}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _BigOption(
                      icon: Icons.auto_awesome_rounded,
                      label: 'Automático',
                      sub: _officialId == null ? 'El mejor que encuentre' : 'El video oficial',
                      selected: current == null,
                      onTap: () => _choose(null),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _BigOption(
                      icon: Icons.videocam_off_rounded,
                      label: 'Sin video',
                      sub: 'Solo la carátula',
                      selected: current == ghostNoVideo,
                      onTap: () => _choose(ghostNoVideo),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ListenableBuilder(
                listenable: GhostVideoChoices.instance,
                builder: (context, _) => _SyncRow(
                  offsetMs: GhostVideoChoices.instance.offsetFor(widget.title, widget.artist),
                  onChanged: (ms) => GhostVideoChoices.instance.setOffset(
                    widget.title,
                    widget.artist,
                    ms,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'O ELEGÍ UNO',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: _error != null
                    ? Center(
                        child: Text(
                          'No se pudieron buscar videos.\n$_error',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white60),
                        ),
                      )
                    : _candidates == null
                    ? const Center(child: CircularProgressIndicator())
                    : _candidates!.isEmpty
                    ? const Center(
                        child: Text('No encontré videos', style: TextStyle(color: Colors.white60)),
                      )
                    : ListView.builder(
                        itemCount: _candidates!.length,
                        itemBuilder: (context, index) {
                          final c = _candidates![index];
                          return _VideoTile(
                            candidate: c,
                            selected: current == c.song.videoId,
                            onTap: () => _choose(c.song.videoId),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sincronía del video: adelantar o atrasar el video respecto al audio.
class _SyncRow extends StatelessWidget {
  const _SyncRow({required this.offsetMs, required this.onChanged});

  final int offsetMs;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final seconds = offsetMs / 1000;
    final label = offsetMs == 0
        ? 'Sincronizado'
        : '${seconds > 0 ? '+' : ''}${seconds.toStringAsFixed(1)} s';
    Widget step(String text, int delta) => GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(offsetMs + delta);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: Colors.white.withValues(alpha: 0.05),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sync_rounded, color: Colors.white70, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Sincronía del video',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                label,
                style: const TextStyle(color: Color(0xFFFF3D77), fontWeight: FontWeight.w900),
              ),
              if (offsetMs != 0)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onChanged(0),
                  icon: const Icon(Icons.restart_alt_rounded, color: Colors.white54, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              step('−5 s', -5000),
              step('−1 s', -1000),
              step('−0.1', -100),
              step('+0.1', 100),
              step('+1 s', 1000),
              step('+5 s', 5000),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Si el video oficial trae una intro, subilo (+) hasta que la boca '
            'vaya con la voz. Solo para el modo video completo.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _BigOption extends StatelessWidget {
  const _BigOption({
    required this.icon,
    required this.label,
    required this.sub,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String sub;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: selected
              ? const LinearGradient(colors: [Color(0xFFFF3D77), Color(0xFF7B2FF7)])
              : null,
          color: selected ? null : Colors.white.withValues(alpha: 0.06),
        ),
        child: Row(
          children: [
            Icon(icon, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({required this.candidate, required this.selected, required this.onTap});

  final _Candidate candidate;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final song = candidate.song;
    final d = song.duration;
    final thumb = song.thumbnailUrl ?? 'https://i.ytimg.com/vi/${song.videoId}/hqdefault.jpg';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: selected ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 112,
                    height: 63,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.network(
                          thumb,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(color: Colors.white10),
                        ),
                        if (d != null)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              color: Colors.black87,
                              child: Text(
                                '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}',
                                style: const TextStyle(color: Colors.white, fontSize: 10),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (candidate.official)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFF3D77),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'OFICIAL',
                                style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w900),
                              ),
                            ),
                          Expanded(
                            child: Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (selected) const Icon(Icons.check_circle_rounded, color: Color(0xFFFF3D77)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
