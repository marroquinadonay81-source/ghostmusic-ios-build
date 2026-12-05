// Letras sincronizadas en GhostMusic aunque vengan sin tiempos.
//
// 1) Sincronía automática: si una canción solo trae la letra sin tiempos, se
//    reparte a lo largo de la canción según las sílabas de cada línea y las
//    pausas entre estrofas (aproximada).
// 2) Sincronizar tocando: tocás un botón justo cuando empieza cada línea y
//    la letra queda sincronizada exacta para esa canción (también corrige
//    letras que traen tiempos malos).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/lyrics.dart';
import '../music/presentation/providers/music_providers.dart';

class GhostLyricsSync extends ChangeNotifier {
  GhostLyricsSync._();

  static final GhostLyricsSync instance = GhostLyricsSync._();
  static const _prefsKey = 'ghost_lyrics_sync_v1';
  static const _settingsKey = 'ghost_lyrics_autosync_v1';
  static const autoTag = 'sincronía automática';
  static const manualTag = 'sincronizada por vos';

  bool autoSync = true;
  final Map<String, ({int hash, List<int> times})> _saved = {};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      autoSync = prefs.getBool(_settingsKey) ?? true;
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((key, value) {
          if (value is Map<String, dynamic>) {
            final times = [for (final t in (value['t'] as List? ?? const [])) (t as num).toInt()];
            _saved[key] = (hash: (value['h'] as num?)?.toInt() ?? 0, times: times);
          }
        });
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_settingsKey, autoSync);
      await prefs.setString(
        _prefsKey,
        jsonEncode({
          for (final e in _saved.entries) e.key: {'h': e.value.hash, 't': e.value.times},
        }),
      );
    } catch (_) {}
  }

  void setAutoSync(bool value) {
    autoSync = value;
    notifyListeners();
    unawaited(_save());
  }

  static String keyFor(LyricsLookup lookup) {
    final id = lookup.sourceId?.trim();
    if (id != null && id.isNotEmpty) return 's:$id';
    return 't:${lookup.title.trim().toLowerCase()}|${lookup.artist.trim().toLowerCase()}';
  }

  static int _hash(List<String> texts) {
    var h = 17;
    for (final t in texts) {
      h = (h * 31 + t.trim().toLowerCase().hashCode) & 0x3fffffff;
    }
    return h;
  }

  /// Las líneas de texto de una letra (sin las vacías).
  static List<String> textLines(LyricsDocument doc) {
    final plain = doc.plainLyrics?.trim() ?? '';
    if (plain.isNotEmpty) {
      return [
        for (final l in plain.split('\n'))
          if (l.trim().isNotEmpty) l.trim(),
      ];
    }
    return [
      for (final l in doc.lines)
        if (l.text.trim().isNotEmpty) l.text.trim(),
    ];
  }

  bool hasSaved(LyricsLookup lookup) => _saved.containsKey(keyFor(lookup));

  void saveTimes(LyricsLookup lookup, List<String> texts, List<int> times) {
    _saved[keyFor(lookup)] = (hash: _hash(texts), times: List<int>.of(times));
    notifyListeners();
    unawaited(_save());
  }

  void clearSaved(LyricsLookup lookup) {
    _saved.remove(keyFor(lookup));
    notifyListeners();
    unawaited(_save());
  }

  /// Le pone tiempos a la letra: los tuyos si los guardaste; si no trae
  /// tiempos, la sincronía automática.
  LyricsDocument apply(LyricsDocument doc, LyricsLookup lookup) {
    if (doc.instrumental) return doc;
    final texts = textLines(doc);
    if (texts.isEmpty) return doc;
    final saved = _saved[keyFor(lookup)];
    if (saved != null && saved.hash == _hash(texts) && saved.times.length == texts.length) {
      return _withLines(doc, texts, saved.times, manualTag);
    }
    if (doc.hasSyncedLyrics || !autoSync) return doc;
    final duration = lookup.duration ?? doc.duration;
    if (duration == null || duration < const Duration(seconds: 30)) return doc;
    final plain = doc.plainLyrics ?? '';
    return _withLines(doc, texts, estimate(plain, duration), autoTag);
  }

  static LyricsDocument _withLines(
    LyricsDocument doc,
    List<String> texts,
    List<int> times,
    String tag,
  ) {
    final lines = [
      for (var i = 0; i < texts.length; i++)
        LyricLine(timestamp: Duration(milliseconds: times[i]), text: texts[i]),
    ];
    String two(int v) => v.toString().padLeft(2, '0');
    final lrc = lines
        .map((l) {
          final ms = l.timestamp.inMilliseconds;
          return '[${two(ms ~/ 60000)}:${two((ms ~/ 1000) % 60)}.${two((ms % 1000) ~/ 10)}]${l.text}';
        })
        .join('\n');
    return LyricsDocument(
      provider: doc.provider.contains('·') ? doc.provider : '${doc.provider} · $tag',
      providerId: doc.providerId,
      trackName: doc.trackName,
      artistName: doc.artistName,
      albumName: doc.albumName,
      duration: doc.duration,
      plainLyrics: doc.plainLyrics ?? texts.join('\n'),
      syncedLyrics: lrc,
      lines: lines,
    );
  }

  static int _syllables(String text) {
    final lower = text.toLowerCase();
    final groups = RegExp(r'[aeiouyáéíóúüàèìòùâêîôûäëïö]+').allMatches(lower).length;
    return math.max(2, groups);
  }

  /// Reparte las líneas en la parte cantada de la canción.
  static List<int> estimate(String plain, Duration duration) {
    final total = duration.inMilliseconds.toDouble();
    final intro = (total * 0.06).clamp(5000.0, 20000.0);
    final outro = (total * 0.07).clamp(5000.0, 25000.0);
    final start = intro;
    final end = math.max(start + 10000, total - outro);
    final weights = <double>[];
    final gaps = <double>[];
    var pendingGap = 0.0;
    for (final raw in plain.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) {
        // Pausa entre estrofas.
        if (weights.isNotEmpty) pendingGap += 3;
        continue;
      }
      final header = RegExp(r'^[\[(].*[\])]$').hasMatch(line);
      gaps.add(pendingGap);
      pendingGap = 0;
      weights.add(header ? 1 : _syllables(line) + 1.0);
    }
    if (weights.isEmpty) return const [];
    final sum = weights.fold<double>(0, (a, b) => a + b) + gaps.fold<double>(0, (a, b) => a + b);
    final scale = (end - start) / sum;
    final times = <int>[];
    var t = start;
    for (var i = 0; i < weights.length; i++) {
      t += gaps[i] * scale;
      times.add(t.round());
      t += weights[i] * scale;
    }
    return times;
  }
}

// ---------------------------------------------------------------------------
// Sincronizar tocando
// ---------------------------------------------------------------------------

Future<void> openGhostLyricsTapSync(BuildContext context, LyricsDocument document) {
  unawaited(GhostLyricsSync.instance.load());
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => GhostLyricsTapSyncPage(document: document)),
  );
}

class GhostLyricsTapSyncPage extends ConsumerStatefulWidget {
  const GhostLyricsTapSyncPage({required this.document, super.key});

  final LyricsDocument document;

  @override
  ConsumerState<GhostLyricsTapSyncPage> createState() => _TapSyncState();
}

class _TapSyncState extends ConsumerState<GhostLyricsTapSyncPage> {
  late final List<String> _texts = GhostLyricsSync.textLines(widget.document);
  final List<int> _times = [];
  Duration? _lastPos;
  DateTime _lastAt = DateTime.now();

  /// Reacción humana: se toca un poquito tarde.
  static const _reactionMs = 180;

  int _nowMs() {
    final snap = ref.read(playerControllerProvider).value;
    final pos = snap?.position ?? Duration.zero;
    final now = DateTime.now();
    if (pos != _lastPos) {
      _lastPos = pos;
      _lastAt = now;
      return pos.inMilliseconds;
    }
    final playing = snap?.wantsToPlay ?? false;
    final extra = playing ? math.min(1500, now.difference(_lastAt).inMilliseconds) : 0;
    return pos.inMilliseconds + extra;
  }

  void _tap() {
    if (_times.length >= _texts.length) return;
    HapticFeedback.lightImpact();
    var ms = math.max(0, _nowMs() - _reactionMs);
    if (_times.isNotEmpty && ms <= _times.last) ms = _times.last + 50;
    setState(() => _times.add(ms));
  }

  void _undo() {
    if (_times.isEmpty) return;
    HapticFeedback.selectionClick();
    final removed = _times.removeLast();
    setState(() {});
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .seek(Duration(milliseconds: math.max(0, removed - 3000))),
    );
  }

  void _restart() {
    HapticFeedback.mediumImpact();
    setState(_times.clear);
    unawaited(ref.read(playerControllerProvider.notifier).seek(Duration.zero));
  }

  void _save() {
    final lookup = ref.read(currentLyricsLookupProvider);
    if (lookup == null || _times.isEmpty) return;
    final times = List<int>.of(_times);
    // Las líneas que faltan se reparten hasta el final de la canción.
    if (times.length < _texts.length) {
      final total = (lookup.duration ?? Duration.zero).inMilliseconds;
      final last = times.last;
      final remaining = _texts.length - times.length;
      final end = math.max(last + remaining * 2500, total - 8000);
      final step = (end - last) / (remaining + 1);
      for (var i = 1; i <= remaining; i++) {
        times.add((last + step * i).round());
      }
    }
    GhostLyricsSync.instance.saveTimes(lookup, _texts, times);
    ref.invalidate(lyricsProvider);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Letra sincronizada y guardada ✨')),
    );
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(playerControllerProvider).value;
    final playing = snap?.wantsToPlay ?? false;
    final lookup = ref.watch(currentLyricsLookupProvider);
    final index = _times.length;
    final done = index >= _texts.length;
    final padding = MediaQuery.paddingOf(context);
    final pos = snap?.position ?? Duration.zero;
    String fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    return Scaffold(
      backgroundColor: const Color(0xFF07070C),
      body: Padding(
        padding: EdgeInsets.fromLTRB(18, padding.top + 6, 18, padding.bottom + 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                ),
                const Spacer(),
                if (lookup != null && GhostLyricsSync.instance.hasSaved(lookup))
                  TextButton(
                    onPressed: () {
                      GhostLyricsSync.instance.clearSaved(lookup);
                      ref.invalidate(lyricsProvider);
                      Navigator.of(context).maybePop();
                    },
                    child: const Text('Borrar mi sincronía'),
                  ),
              ],
            ),
            const Text(
              'Sincronizar tocando',
              style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              'Tocá el botón justo cuando empieza cada línea. Si te equivocás, '
              'Deshacer regresa un poquito la canción.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '${fmt(pos)}  ·  $index de ${_texts.length}',
                  style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _restart,
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: const Text('Desde el inicio'),
                ),
                IconButton(
                  onPressed: () => unawaited(
                    ref.read(playerControllerProvider.notifier).togglePlayPause(),
                  ),
                  icon: Icon(
                    playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                    color: Colors.white,
                    size: 34,
                  ),
                ),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _texts.isEmpty ? 0 : index / _texts.length,
                minHeight: 5,
                backgroundColor: Colors.white10,
                color: const Color(0xFFB06CFF),
              ),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _tap,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (index > 0)
                      Text(
                        _texts[index - 1],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 18),
                      ),
                    const SizedBox(height: 14),
                    Text(
                      done ? '¡Listo! Ya marcaste todas las líneas.' : _texts[index],
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.w900,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 14),
                    for (var i = index + 1; i < math.min(_texts.length, index + 3); i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          _texts[i],
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: i == index + 1 ? 0.55 : 0.3),
                            fontSize: 18,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _times.isEmpty ? null : _undo,
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('Deshacer'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: done ? null : _tap,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      height: 74,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(37),
                        gradient: done
                            ? null
                            : const LinearGradient(colors: [Color(0xFFB06CFF), Color(0xFFFF4E9B)]),
                        color: done ? Colors.white10 : null,
                      ),
                      child: Text(
                        done ? 'Todo marcado' : 'TOCÁ AQUÍ',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _times.isEmpty ? null : _save,
                child: Text(done ? 'Guardar' : 'Guardar (el resto se reparte solo)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
