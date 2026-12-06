// Estudio del reproductor de GhostMusic: armá tu reproductor a tu gusto.
// - Fila de atajos (hasta 5) debajo de los controles, en el orden que quieras.
// - Atajos con nombre o solo íconos.
// - Esconder la etiqueta de calidad (usa el ajuste que ya existía) y la barra
//   de volumen.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/presentation/providers/music_providers.dart';
import 'ghost_audio_lab.dart';
import 'ghost_audio_lab_page.dart';
import 'ghost_autoeq.dart';
import 'ghost_dj.dart';
import 'ghost_link.dart';
import 'ghost_mix_it.dart';
import 'ghost_sleep_timer.dart';
import 'ghost_song_tuning.dart';
import 'ghost_video_choice.dart';

class GhostShortcut {
  const GhostShortcut(this.id, this.label, this.icon, this.color);

  final String id;
  final String label;
  final IconData icon;
  final Color color;
}

List<GhostShortcut> ghostShortcutsCatalog() => [
  const GhostShortcut('translate', 'Traducir', Icons.translate_rounded, Color(0xFF00C9FF)),
  const GhostShortcut('lab', 'Audio Lab', Icons.science_rounded, Color(0xFF9C7BFF)),
  const GhostShortcut('tuning', 'Esta canción', Icons.tune_rounded, Color(0xFF4776E6)),
  const GhostShortcut('timer', 'Temporizador', Icons.bedtime_rounded, Color(0xFF64B5F6)),
  const GhostShortcut('video', 'Video', Icons.smart_display_rounded, Color(0xFFFF3D77)),
  const GhostShortcut('dj', 'Modo DJ', Icons.album_rounded, Color(0xFFFC466B)),
  const GhostShortcut('mixit', 'Mix It', Icons.multitrack_audio_rounded, Color(0xFF3F5EFB)),
  const GhostShortcut('autoeq', 'AutoEQ', Icons.headphones_rounded, Color(0xFF38EF7D)),
  const GhostShortcut('link', 'Conectar', Icons.devices_rounded, Color(0xFF11998E)),
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
    const GhostShortcut('haptic', 'Vibración', Icons.vibration_rounded, Color(0xFFFF4B2B)),
];

class GhostPlayerStudio extends ChangeNotifier {
  GhostPlayerStudio._();

  static final GhostPlayerStudio instance = GhostPlayerStudio._();
  static const _key = 'ghost_player_studio_v1';
  static const maxShortcuts = 5;

  List<String> shortcuts = const [];
  bool showLabels = true;
  bool hideVolume = false;
  bool _loaded = false;

  /// La traducción se agregó a todos los reproductores (una sola vez; si
  /// después la quitás del Estudio, no vuelve a aparecer).
  bool _translateAdded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final d = jsonDecode(raw) as Map<String, dynamic>;
        final known = ghostShortcutsCatalog().map((s) => s.id).toSet();
        shortcuts = [
          for (final v in (d['shortcuts'] as List? ?? const []))
            if (known.contains('$v')) '$v',
        ];
        showLabels = d['showLabels'] as bool? ?? true;
        hideVolume = d['hideVolume'] == true;
        _translateAdded = d['translateAdded'] == true;
      }
      if (!_translateAdded) {
        _translateAdded = true;
        if (!shortcuts.contains('translate') && shortcuts.length < maxShortcuts) {
          shortcuts = ['translate', ...shortcuts];
        }
        unawaited(_save());
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'shortcuts': shortcuts,
          'showLabels': showLabels,
          'hideVolume': hideVolume,
          'translateAdded': _translateAdded,
        }),
      );
    } catch (_) {}
  }

  void _changed() {
    notifyListeners();
    unawaited(_save());
  }

  void toggleShortcut(String id) {
    final list = List<String>.of(shortcuts);
    if (list.contains(id)) {
      list.remove(id);
    } else if (list.length < maxShortcuts) {
      list.add(id);
    }
    shortcuts = list;
    _changed();
  }

  void reorder(int oldIndex, int newIndex) {
    final list = List<String>.of(shortcuts);
    if (newIndex > oldIndex) newIndex -= 1;
    list.insert(newIndex, list.removeAt(oldIndex));
    shortcuts = list;
    _changed();
  }

  void setShowLabels(bool v) {
    showLabels = v;
    _changed();
  }

  void setHideVolume(bool v) {
    hideVolume = v;
    _changed();
  }

  void reset() {
    shortcuts = const [];
    showLabels = true;
    hideVolume = false;
    _changed();
  }
}

/// ¿Está "prendido" el atajo? (para los que son interruptores).
bool _shortcutActive(String id, {bool translate = false}) => switch (id) {
  'translate' => translate,
  'dj' => GhostDjMode.instance.enabled,
  'haptic' => GhostAudioLab.instance.hapticBeat,
  _ => false,
};

Future<void> _runShortcut(BuildContext context, WidgetRef ref, String id) async {
  HapticFeedback.selectionClick();
  final snap = ref.read(playerControllerProvider).value;
  switch (id) {
    case 'translate':
      final on = !(ref.read(settingsControllerProvider).value?.lyricsTranslationEnabled ?? false);
      await ref.read(settingsControllerProvider.notifier).setLyricsTranslationEnabled(on);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(on ? 'Traducción de la letra activada' : 'Traducción desactivada'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    case 'lab':
      await openGhostAudioLab(context);
    case 'tuning':
      await showGhostSongTuningSheet(context);
    case 'timer':
      await showGhostSleepTimer(context);
    case 'video':
      await showGhostVideoChoiceSheet(
        context,
        title: snap?.title ?? '',
        artist: snap?.artist ?? '',
      );
    case 'dj':
      await GhostDjMode.instance.load();
      final on = !GhostDjMode.instance.enabled;
      GhostDjMode.instance.setEnabled(on);
      if (on) {
        final settings = ref.read(settingsControllerProvider).value;
        if (settings?.crossfadeEnabled != true) {
          final controller = ref.read(settingsControllerProvider.notifier);
          unawaited(controller.setCrossfadeEnabled(true));
          unawaited(controller.setCrossfadeDuration(const Duration(seconds: 8)));
        }
      }
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(on ? 'Modo DJ prendido 🎧' : 'Modo DJ apagado')),
        );
      }
    case 'mixit':
      await openGhostMixIt(context);
    case 'autoeq':
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const GhostAutoEqPage()),
      );
    case 'link':
      await openGhostLink(context);
    case 'haptic':
      final lab = GhostAudioLab.instance;
      await lab.load();
      final ok = await lab.setHapticBeat(!lab.hapticBeat);
      if (context.mounted && ok) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(lab.hapticBeat ? 'Vibración al ritmo prendida' : 'Vibración apagada')),
        );
      }
  }
}

/// Fila de atajos que va debajo de los controles del reproductor.
class GhostPlayerQuickRow extends ConsumerWidget {
  const GhostPlayerQuickRow({this.foreground, super.key});

  final Color? foreground;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studio = GhostPlayerStudio.instance;
    unawaited(studio.load());
    final translateOn = ref.watch(
      settingsControllerProvider.select(
        (s) => s.value?.lyricsTranslationEnabled ?? false,
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([studio, GhostDjMode.instance, GhostAudioLab.instance]),
      builder: (context, _) {
        final ids = studio.shortcuts;
        if (ids.isEmpty) return const SizedBox.shrink();
        final catalog = {for (final s in ghostShortcutsCatalog()) s.id: s};
        final items = [for (final id in ids) catalog[id]].whereType<GhostShortcut>().toList();
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: _QuickRowBody(
            items: items,
            translateOn: translateOn,
            labels: studio.showLabels,
            foreground: foreground ?? Colors.white,
            onTap: (s) => unawaited(_runShortcut(context, ref, s.id)),
          ),
        );
      },
    );
  }
}

class _QuickRowBody extends StatelessWidget {
  const _QuickRowBody({
    required this.items,
    this.translateOn = false,
    required this.labels,
    required this.foreground,
    required this.onTap,
  });

  final List<GhostShortcut> items;
  final bool translateOn;
  final bool labels;
  final Color foreground;
  final ValueChanged<GhostShortcut> onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (final s in items)
          Flexible(
            child: _QuickButton(
              shortcut: s,
              label: labels,
              active: _shortcutActive(s.id, translate: translateOn),
              foreground: foreground,
              onTap: () => onTap(s),
            ),
          ),
      ],
    );
  }
}

class _QuickButton extends StatelessWidget {
  const _QuickButton({
    required this.shortcut,
    required this.label,
    required this.active,
    required this.foreground,
    required this.onTap,
  });

  final GhostShortcut shortcut;
  final bool label;
  final bool active;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: shortcut.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? shortcut.color.withValues(alpha: 0.85)
                      : foreground.withValues(alpha: 0.10),
                  border: Border.all(color: shortcut.color.withValues(alpha: active ? 1 : 0.35)),
                ),
                child: Icon(
                  shortcut.icon,
                  size: 21,
                  color: active ? Colors.white : foreground.withValues(alpha: 0.9),
                ),
              ),
              if (label) ...[
                const SizedBox(height: 4),
                Text(
                  shortcut.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground.withValues(alpha: 0.75),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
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

// ---------------------------------------------------------------------------
// Editor
// ---------------------------------------------------------------------------

Future<void> openGhostPlayerStudio(BuildContext context) {
  unawaited(GhostPlayerStudio.instance.load());
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostPlayerStudioPage()),
  );
}

class GhostPlayerStudioPage extends ConsumerWidget {
  const GhostPlayerStudioPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studio = GhostPlayerStudio.instance;
    final showQuality = ref.watch(
      settingsControllerProvider.select((s) => s.value?.showAudioQuality ?? true),
    );
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      body: ListenableBuilder(
        listenable: studio,
        builder: (context, _) {
          final catalog = ghostShortcutsCatalog();
          final byId = {for (final s in catalog) s.id: s};
          final chosen = [for (final id in studio.shortcuts) byId[id]].whereType<GhostShortcut>().toList();
          return ListView(
            padding: EdgeInsets.fromLTRB(16, padding.top + 8, 16, padding.bottom + 30),
            children: [
              Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      studio.reset();
                      unawaited(ref.read(settingsControllerProvider.notifier).setShowAudioQuality(true));
                    },
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: const Text('Como venía'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ShaderMask(
                shaderCallback: (r) => const LinearGradient(
                  colors: [Color(0xFFFFB547), Color(0xFFFF4E9B), Color(0xFF9C7BFF)],
                ).createShader(r),
                child: const Text(
                  'Estudio del\nreproductor',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 40,
                    height: 1,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Armalo a tu gusto. Los cambios se ven al momento en todos los reproductores.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
              ),
              const SizedBox(height: 18),
              _Preview(studio: studio, chosen: chosen, showQuality: showQuality),
              const SizedBox(height: 20),
              _Title('ATAJOS (${chosen.length}/${GhostPlayerStudio.maxShortcuts})'),
              if (chosen.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Tocá los de abajo para agregarlos. Mantené presionado y arrastrá para ordenarlos.',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12.5),
                  ),
                )
              else
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  onReorder: studio.reorder,
                  children: [
                    for (var i = 0; i < chosen.length; i++)
                      Container(
                        key: ValueKey(chosen[i].id),
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF15151B),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: ListTile(
                          leading: Icon(chosen[i].icon, color: chosen[i].color),
                          title: Text(chosen[i].label, style: const TextStyle(color: Colors.white)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                onPressed: () => studio.toggleShortcut(chosen[i].id),
                                icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white54),
                              ),
                              ReorderableDragStartListener(
                                index: i,
                                child: const Icon(Icons.drag_indicator_rounded, color: Colors.white54),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in catalog)
                    if (!studio.shortcuts.contains(s.id))
                      ActionChip(
                        avatar: Icon(s.icon, size: 18, color: s.color),
                        label: Text(s.label),
                        onPressed: studio.shortcuts.length >= GhostPlayerStudio.maxShortcuts
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                studio.toggleShortcut(s.id);
                              },
                      ),
                ],
              ),
              const SizedBox(height: 20),
              const _Title('APARIENCIA'),
              _Switch(
                icon: Icons.label_rounded,
                title: 'Nombre debajo de los atajos',
                value: studio.showLabels,
                onChanged: studio.setShowLabels,
              ),
              _Switch(
                icon: Icons.high_quality_rounded,
                title: 'Esconder la etiqueta de calidad',
                value: !showQuality,
                onChanged: (v) => unawaited(
                  ref.read(settingsControllerProvider.notifier).setShowAudioQuality(!v),
                ),
              ),
              _Switch(
                icon: Icons.volume_off_rounded,
                title: 'Esconder la barra de volumen',
                subtitle: 'En el reproductor estilo Apple Music',
                value: studio.hideVolume,
                onChanged: studio.setHideVolume,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.5),
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.2,
      ),
    ),
  );
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(color: const Color(0xFF15151B), borderRadius: BorderRadius.circular(16)),
      child: SwitchListTile(
        value: value,
        onChanged: onChanged,
        secondary: Icon(icon, color: Colors.white70),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12)),
      ),
    );
  }
}

/// Vista previa del reproductor con tus cambios.
class _Preview extends StatelessWidget {
  const _Preview({required this.studio, required this.chosen, required this.showQuality});

  final GhostPlayerStudio studio;
  final List<GhostShortcut> chosen;
  final bool showQuality;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2B1F4F), Color(0xFF101828)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(colors: [Color(0xFFFF4E9B), Color(0xFF9C7BFF)]),
                ),
                child: const Icon(Icons.music_note_rounded, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'Tu canción',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17),
                          ),
                        ),
                        if (showQuality) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.white12,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text('HD', style: TextStyle(color: Colors.white70, fontSize: 10)),
                          ),
                        ],
                      ],
                    ),
                    Text('Artista', style: TextStyle(color: Colors.white.withValues(alpha: 0.6))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: const LinearProgressIndicator(
              value: 0.38,
              minHeight: 4,
              color: Colors.white,
              backgroundColor: Colors.white24,
            ),
          ),
          const SizedBox(height: 8),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Icon(Icons.skip_previous_rounded, color: Colors.white, size: 34),
              Icon(Icons.pause_circle_filled_rounded, color: Colors.white, size: 54),
              Icon(Icons.skip_next_rounded, color: Colors.white, size: 34),
            ],
          ),
          if (!studio.hideVolume)
            const Row(
              children: [
                Icon(Icons.volume_down_rounded, color: Colors.white54, size: 18),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: LinearProgressIndicator(
                      value: 0.7,
                      minHeight: 3,
                      color: Colors.white70,
                      backgroundColor: Colors.white24,
                    ),
                  ),
                ),
                Icon(Icons.volume_up_rounded, color: Colors.white54, size: 18),
              ],
            ),
          if (chosen.isNotEmpty) ...[
            const SizedBox(height: 6),
            _QuickRowBody(
              items: chosen,
              labels: studio.showLabels,
              foreground: Colors.white,
              onTap: (_) {},
            ),
          ],
        ],
      ),
    );
  }
}
