// Sonido por canción de GhostMusic: velocidad, tono y ecualizador que se
// guardan para una canción sola. Cuando vuelve a sonar se aplican solos;
// las demás canciones siguen con los ajustes generales del Audio Lab.
//
// Funciona en iPhone, Android y PC:
// - Android: velocidad y tono del reproductor + ecualizador del Audio Lab.
// - iPhone: velocidad del reproductor, tono y ecualizador en el tap nativo.
// - PC: velocidad y tono en mpv, ecualizador en mpv.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_audio_lab.dart';
import 'ghost_sound.dart';

/// Ajustes guardados de una canción. Un valor null = usa el general.
class GhostSongTune {
  const GhostSongTune({this.speed, this.pitch, this.eqPreset, this.eqGains});

  final double? speed;
  final double? pitch;
  final String? eqPreset;
  final List<double>? eqGains;

  bool get isEmpty =>
      (speed == null || speed == 1.0) &&
      (pitch == null || pitch == 1.0) &&
      eqGains == null;

  GhostSongTune copyWith({
    Object? speed = _keep,
    Object? pitch = _keep,
    Object? eqPreset = _keep,
    Object? eqGains = _keep,
  }) => GhostSongTune(
    speed: identical(speed, _keep) ? this.speed : speed as double?,
    pitch: identical(pitch, _keep) ? this.pitch : pitch as double?,
    eqPreset: identical(eqPreset, _keep) ? this.eqPreset : eqPreset as String?,
    eqGains: identical(eqGains, _keep)
        ? this.eqGains
        : eqGains as List<double>?,
  );

  Map<String, Object?> toJson() => {
    if (speed != null) 's': speed,
    if (pitch != null) 'p': pitch,
    if (eqPreset != null) 'e': eqPreset,
    if (eqGains != null) 'g': eqGains,
  };

  static GhostSongTune fromJson(Map<String, dynamic> json) {
    final gains = (json['g'] as List?)
        ?.map((v) => (v as num).toDouble())
        .toList();
    return GhostSongTune(
      speed: (json['s'] as num?)?.toDouble(),
      pitch: (json['p'] as num?)?.toDouble(),
      eqPreset: json['e'] as String?,
      eqGains: gains != null && gains.length == 10 ? gains : null,
    );
  }
}

const Object _keep = Object();

class GhostSongTuning extends ChangeNotifier {
  GhostSongTuning._();

  static final GhostSongTuning instance = GhostSongTuning._();
  static const _prefsKey = 'ghost_song_tuning_v1';

  final Map<String, GhostSongTune> _tunes = {};
  bool _loaded = false;
  String? _currentId;
  String? _currentAlias;
  String? currentTitle;
  String? currentArtist;

  /// Ajustes de la canción que está sonando (null = ninguno guardado).
  GhostSongTune? get active {
    final byId = _currentId == null ? null : _tunes[_currentId];
    if (byId != null) return byId;
    return _currentAlias == null ? null : _tunes[_currentAlias];
  }

  bool get hasCurrent => _currentId != null || _currentAlias != null;

  double? get speed => active?.speed;
  double? get pitch => active?.pitch;
  List<double>? get eqGains => active?.eqGains;

  static String? _aliasFor(String? title, String? artist) {
    final t = (title ?? '').trim().toLowerCase();
    if (t.isEmpty) return null;
    return 't:$t|${(artist ?? '').trim().toLowerCase()}';
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        data.forEach((key, value) {
          if (value is Map<String, dynamic>) {
            _tunes[key] = GhostSongTune.fromJson(value);
          }
        });
      }
    } catch (_) {}
    notifyListeners();
    _apply();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode({
          for (final entry in _tunes.entries) entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {}
  }

  /// La canción cambió: aplica sus ajustes o vuelve a los generales.
  void onTrack(PlayerSnapshot? snapshot) {
    if (snapshot == null) return;
    final id = snapshot.trackId ?? snapshot.sourceUrl;
    final alias = _aliasFor(snapshot.title, snapshot.artist);
    if (id == _currentId && alias == _currentAlias) return;
    final before = active;
    _currentId = id;
    _currentAlias = alias;
    currentTitle = snapshot.title;
    currentArtist = snapshot.artist;
    final after = active;
    notifyListeners();
    if (!identical(before, after)) _apply();
  }

  /// Cambia algo de la canción actual (se guarda al instante).
  void update(GhostSongTune Function(GhostSongTune current) change) {
    if (!hasCurrent) return;
    final next = change(active ?? const GhostSongTune());
    for (final key in [_currentId, _currentAlias]) {
      if (key == null) continue;
      if (next.isEmpty) {
        _tunes.remove(key);
      } else {
        _tunes[key] = next;
      }
    }
    notifyListeners();
    _apply();
    unawaited(_save());
  }

  void clearCurrent() => update((_) => const GhostSongTune());

  int get savedCount => _tunes.keys.where((k) => !k.startsWith('t:')).length;

  void _apply() {
    GhostAudioLab.instance.refreshSongTuning();
  }
}

/// Mantiene vivo el "sonido por canción" (se escucha en main.dart).
final ghostSongTuningProvider = Provider<GhostSongTuning>((ref) {
  final tuning = GhostSongTuning.instance;
  unawaited(tuning.load());
  ref.listen<AsyncValue<PlayerSnapshot>>(
    playerControllerProvider,
    // Fuera del build: avisar a los widgets mientras se dibujan da error.
    (previous, next) => scheduleMicrotask(() => tuning.onTrack(next.value)),
    fireImmediately: true,
  );
  return tuning;
});

// ---------------------------------------------------------------------------
// Hoja "Sonido de esta canción"
// ---------------------------------------------------------------------------

/// Semitonos ↔ relación de tono (2^(st/12)).
double _ratioFromSemitones(double st) => math.pow(2, st / 12).toDouble();
double _semitonesFromRatio(double ratio) =>
    12 * math.log(ratio) / math.ln2;

Future<void> showGhostSongTuningSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (_) => const _SongTuningSheet(),
  );
}

class _SongTuningSheet extends StatelessWidget {
  const _SongTuningSheet();

  @override
  Widget build(BuildContext context) {
    final tuning = GhostSongTuning.instance;
    final lab = GhostAudioLab.instance;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          padding: EdgeInsets.fromLTRB(20, 10, 20, 18 + bottom),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF1C1530).withValues(alpha: 0.92),
                const Color(0xFF0E1A1F).withValues(alpha: 0.94),
              ],
            ),
            border: Border(
              top: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
            ),
          ),
          child: ListenableBuilder(
            listenable: Listenable.merge([tuning, lab]),
            builder: (context, _) {
              final tune = tuning.active;
              final globalSpeed = lab.globalSpeed;
              final speed = tune?.speed ?? globalSpeed;
              final pitch = tune?.pitch ?? lab.pitch;
              final semis = _semitonesFromRatio(pitch);
              final eqId = tune?.eqPreset;
              final saved = tune != null && !tune.isEmpty;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 5,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            colors: [Color(0xFF8E54E9), Color(0xFF38EF7D)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF8E54E9).withValues(
                                alpha: 0.45,
                              ),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.tune_rounded,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Sonido de esta canción',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              [
                                tuning.currentTitle,
                                tuning.currentArtist,
                              ].whereType<String>().join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          color: saved
                              ? const Color(0xFF38EF7D).withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.06),
                          border: Border.all(
                            color: saved
                                ? const Color(0xFF38EF7D).withValues(
                                    alpha: 0.6,
                                  )
                                : Colors.white24,
                          ),
                        ),
                        child: Text(
                          saved ? '👻 Guardado' : 'General',
                          style: TextStyle(
                            color: saved
                                ? const Color(0xFF8CF7B5)
                                : Colors.white60,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Lo que cambies aquí se guarda solo para esta canción y '
                    'se aplica cada vez que suene.',
                    style: TextStyle(color: Colors.white54, fontSize: 12.5),
                  ),
                  const SizedBox(height: 16),
                  _TuneDial(
                    icon: Icons.speed_rounded,
                    label: 'Velocidad',
                    value: speed,
                    display: '${speed.toStringAsFixed(2)}x',
                    min: 0.5,
                    max: 2.0,
                    divisions: 30,
                    accent: const Color(0xFF38EF7D),
                    onChanged: (v) => tuning.update(
                      (t) => t.copyWith(speed: (v * 20).round() / 20),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _TuneDial(
                    icon: Icons.graphic_eq_rounded,
                    label: 'Tono',
                    value: semis.clamp(-6.0, 6.0).toDouble(),
                    display: semis.abs() < 0.05
                        ? 'Normal'
                        : '${semis > 0 ? '+' : ''}${semis.round()} semitonos',
                    min: -6,
                    max: 6,
                    divisions: 12,
                    accent: const Color(0xFFB794F6),
                    onChanged: (v) => tuning.update(
                      (t) => t.copyWith(
                        pitch: v.round() == 0
                            ? null
                            : _ratioFromSemitones(v.roundToDouble()),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Ecualizador',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _EqChip(
                          label: 'El general',
                          selected: eqId == null,
                          onTap: () => tuning.update(
                            (t) => t.copyWith(eqPreset: null, eqGains: null),
                          ),
                        ),
                        _EqChip(
                          label: 'Mi ecualizador',
                          selected: eqId == 'mine',
                          onTap: () => tuning.update(
                            (t) => t.copyWith(
                              eqPreset: 'mine',
                              eqGains: List<double>.of(lab.eqGains),
                            ),
                          ),
                        ),
                        for (final preset in ghostEqPresets)
                          _EqChip(
                            label: preset.label,
                            selected: eqId == preset.id,
                            onTap: () => tuning.update(
                              (t) => t.copyWith(
                                eqPreset: preset.id,
                                eqGains: List<double>.of(preset.gains),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _EqPreview(gains: tune?.eqGains ?? lab.liteGains),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: saved ? tuning.clearCurrent : null,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white24),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          icon: const Icon(Icons.restart_alt_rounded),
                          label: const Text('Volver al general'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => Navigator.of(context).pop(),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF8E54E9),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('Listo'),
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TuneDial extends StatelessWidget {
  const _TuneDial({
    required this.icon,
    required this.label,
    required this.value,
    required this.display,
    required this.min,
    required this.max,
    required this.divisions,
    required this.accent,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final double value;
  final String display;
  final double min;
  final double max;
  final int divisions;
  final Color accent;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 20),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                display,
                style: TextStyle(
                  color: accent,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: accent,
              inactiveTrackColor: Colors.white12,
              thumbColor: Colors.white,
              overlayColor: accent.withValues(alpha: 0.15),
              trackHeight: 5,
            ),
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _EqChip extends StatelessWidget {
  const _EqChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: selected
                ? const LinearGradient(
                    colors: [Color(0xFF8E54E9), Color(0xFF4776E6)],
                  )
                : null,
            color: selected ? null : Colors.white.withValues(alpha: 0.06),
            border: Border.all(
              color: selected ? Colors.transparent : Colors.white24,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white70,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }
}

/// Mini dibujo de las 10 bandas (solo para ver la forma del ecualizador).
class _EqPreview extends StatelessWidget {
  const _EqPreview({required this.gains});

  final List<double> gains;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 54,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < gains.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  height: 8 + ((gains[i] + 12) / 24).clamp(0.0, 1.0) * 46,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    gradient: const LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Color(0xFF4776E6), Color(0xFF38EF7D)],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
