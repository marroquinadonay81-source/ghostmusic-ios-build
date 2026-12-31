// Pantalla del Audio Lab (rediseño: tarjetas burbuja con color propio,
// íconos en círculos de degradado y dibujos de línea de fondo).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';
import '../music/presentation/widgets/settings_panel.dart'
    show GhostPlaybackSettingsSection;
import '../personalize/ghost_settings_kit.dart' show GhostSetSectionTitle;
import 'ghost_audio_lab.dart';
import 'ghost_audio_sources.dart';
import 'ghost_autoeq.dart';
import 'ghost_dj.dart';
import 'ghost_mix_it.dart';
import 'ghost_song_tuning.dart';
import 'ghost_usb_dac.dart';
import 'ghost_sound.dart';
import 'ghost_sound_widgets.dart' show GhostSoundSettingsSection;

/// Teléfono (iPhone o Android): ahí hay Wi-Fi y datos móviles.
bool get _isPhone =>
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.android;

/// iPhone: al escuchar suena en AAC (el Opus solo llega en las descargas).
bool get _isIPhone => defaultTargetPlatform == TargetPlatform.iOS;

const _bg = Color(0xFF07070A);
const _card = Color(0xFF16161D);
const _line = Color(0x33FFFFFF);

Future<void> openGhostAudioLab(BuildContext context) {
  unawaited(GhostAudioLab.instance.load());
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => const GhostAudioLabPage(),
      transitionsBuilder: (context, a, _, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: c,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(c),
            child: child,
          ),
        );
      },
    ),
  );
}

class GhostAudioLabPage extends ConsumerWidget {
  const GhostAudioLabPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lab = GhostAudioLab.instance;
    final padding = MediaQuery.paddingOf(context);
    final settings = ref.watch(settingsControllerProvider).value;
    final crossfadeOn = settings?.crossfadeEnabled ?? false;
    final crossfadeSecs = settings?.crossfadeDuration.inSeconds ?? 5;
    return Scaffold(
      backgroundColor: _bg,
      body: ListenableBuilder(
        listenable: lab,
        builder: (context, _) {
          final effects = [
            if (lab.bass > 0.01) 'Bajos',
            if (lab.spatial > 0.01) '3D',
            if (lab.loudnessDb > 0.05) 'Volumen +',
            if (lab.normalize) 'Normalizar',
          ];
          final stage = ghostStagePresets.where((s) => s.id == lab.stage).firstOrNull;
          return ListView(
            padding: EdgeInsets.fromLTRB(16, padding.top + 8, 16, padding.bottom + 32),
            children: [
              Row(
                children: [
                  _CircleButton(
                    icon: Icons.chevron_left_rounded,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                  _CircleButton(
                    icon: Icons.restart_alt_rounded,
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      lab.resetAll();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _LabHeader(
                subtitle: !GhostAudioLab.fullEngine
                    ? 'Ecualizador de 10 bandas de GhostMusic'
                    : (lab.tenBands
                          ? 'Motor de 10 bandas reales'
                          : 'Ecualizador del sistema'),
              ),
              const SizedBox(height: 18),
              _MasterSwitch(
                value: lab.enabled,
                onChanged: lab.setEnabled,
              ),
              const SizedBox(height: 12),
              _LabCard(
                title: 'Ecualizador',
                icon: Icons.equalizer_rounded,
                colors: const [Color(0xFF00C6FF), Color(0xFF0072FF)],
                status: lab.eqEnabled ? 'ON · ${lab.eqPresetLabel}' : 'OFF',
                active: lab.eqEnabled && lab.enabled,
                art: const _EqArt(),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const _EqualizerPage()),
                ),
              ),
              _LabCard(
                title: 'AutoEQ',
                icon: Icons.headphones_rounded,
                colors: const [Color(0xFF4776E6), Color(0xFF38EF7D)],
                status: lab.autoEqModel == null
                    ? 'ELEGÍ TUS AUDÍFONOS'
                    : lab.autoEqModel!.toUpperCase(),
                active: lab.autoEqModel != null && lab.enabled,
                art: const _EqArt(),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const GhostAutoEqPage()),
                ),
              ),
              _LabCard(
                title: 'Efectos',
                icon: Icons.auto_awesome_rounded,
                colors: const [Color(0xFFFF6FD8), Color(0xFF8E54E9)],
                status: effects.isEmpty ? 'TODO OFF' : effects.join(' · '),
                active: effects.isNotEmpty && lab.enabled,
                art: const _FxArt(),
                onTap: () => _showEffects(context),
              ),
              _LabCard(
                title: 'Sala y 8D',
                icon: Icons.spatial_audio_off_rounded,
                colors: const [Color(0xFF6A11CB), Color(0xFF2575FC)],
                status: [
                  if (lab.roomPreset != null) lab.roomPreset!.label.toUpperCase(),
                  if (lab.orbit) '8D',
                ].join(' · ').ifEmptyOff,
                active: (lab.room != null || lab.orbit) && lab.enabled,
                art: const _StageArt(),
                onTap: () => _sheet(context, const _RoomSheet()),
              ),
              if (GhostAudioLab.supportsHaptics)
                _LabCard(
                  title: 'Vibración al ritmo',
                  icon: Icons.vibration_rounded,
                  colors: const [Color(0xFFFF416C), Color(0xFFFF4B2B)],
                  status: lab.hapticBeat
                      ? 'ON · FUERZA ${(lab.hapticStrength * 100).round()}%'
                      : 'OFF',
                  active: lab.hapticBeat,
                  art: const _WaveArt(),
                  onTap: () => _sheet(context, const _HapticSheet()),
                ),
              _LabCard(
                title: 'Escenario',
                icon: Icons.surround_sound_rounded,
                colors: const [Color(0xFFFF9A44), Color(0xFFFF4E7A)],
                status: stage?.label.toUpperCase() ?? 'NINGUNO',
                active: stage != null && lab.enabled,
                art: const _StageArt(),
                onTap: () => _showStages(context),
              ),
              _LabCard(
                title: 'Velocidad y tono',
                icon: Icons.speed_rounded,
                colors: const [Color(0xFF11998E), Color(0xFF38EF7D)],
                status:
                    '${lab.globalSpeed.toStringAsFixed(2)}x · tono ${lab.pitch == 1 ? 'normal' : lab.pitch.toStringAsFixed(2)}',
                active: (lab.globalSpeed != 1 || lab.pitch != 1) && lab.enabled,
                art: const _DialArt(),
                onTap: () => _showRate(context),
              ),
              ListenableBuilder(
                listenable: GhostSongTuning.instance,
                builder: (context, _) {
                  final tune = GhostSongTuning.instance.active;
                  final saved = tune != null && !tune.isEmpty;
                  return _LabCard(
                    title: 'Esta canción',
                    icon: Icons.tune_rounded,
                    colors: const [Color(0xFF8E54E9), Color(0xFF4776E6)],
                    status: saved ? 'AJUSTES GUARDADOS' : 'USA LOS GENERALES',
                    active: saved,
                    art: const _DialArt(),
                    onTap: () => showGhostSongTuningSheet(context),
                  );
                },
              ),
              ListenableBuilder(
                listenable: GhostDjMode.instance,
                builder: (context, _) {
                  final dj = GhostDjMode.instance;
                  return _LabCard(
                    title: 'Modo DJ',
                    icon: Icons.album_rounded,
                    colors: const [Color(0xFFFC466B), Color(0xFF3F5EFB)],
                    status: dj.enabled && crossfadeOn
                        ? 'ON · ${dj.currentStyle.label.toUpperCase()}'
                        : (dj.enabled ? 'PRENDÉ EL CROSSFADE' : 'OFF'),
                    active: dj.enabled && crossfadeOn,
                    art: const _FadeArt(),
                    onTap: () => _sheet(context, const _DjSheet()),
                  );
                },
              ),
              _LabCard(
                title: 'Transiciones',
                icon: Icons.swap_horiz_rounded,
                colors: const [Color(0xFFF7971E), Color(0xFFFFD200)],
                status: crossfadeOn ? 'CROSSFADE ${crossfadeSecs}s' : 'OFF',
                active: crossfadeOn,
                art: const _FadeArt(),
                onTap: () => _showTransitions(context, ref),
              ),
              const _LabSectionTitle('Sonido y calidad'),
              if (GhostUsbDac.available)
                ListenableBuilder(
                  listenable: Listenable.merge([GhostUsbDac.instance, GhostSoundSettings.instance]),
                  builder: (context, _) {
                    final dac = GhostUsbDac.instance;
                    final String status;
                    final bool on;
                    if (GhostUsbDac.isAndroid) {
                      on = dac.enabled && dac.active;
                      status = !dac.enabled
                          ? (dac.deviceName == null ? 'OFF' : 'DAC CONECTADO · OFF')
                          : (dac.active
                                ? 'ON · ${(dac.activeRate / 1000).toStringAsFixed(1)} kHz ${dac.activeBits}'
                                : (dac.deviceName == null ? 'ESPERANDO DAC' : 'NO DISPONIBLE'));
                    } else {
                      on = GhostSoundSettings.instance.bitPerfect;
                      status = on ? 'ON · EXCLUSIVO SIN FILTROS' : 'OFF';
                    }
                    return _LabCard(
                      title: 'DAC USB bit-perfect',
                      icon: Icons.usb_rounded,
                      colors: const [Color(0xFFF2994A), Color(0xFFF2C94C)],
                      status: status,
                      active: on,
                      art: const _WaveArt(),
                      compact: true,
                      onTap: () => _sheet(context, const _DacSheet()),
                    );
                  },
                ),
              _LabCard(
                title: 'Modo y calidad de audio',
                icon: Icons.graphic_eq_rounded,
                colors: const [Color(0xFF00E5A3), Color(0xFF00B4DB)],
                status: _isPhone
                    ? 'WI-FI: ${GhostSoundSettings.instance.hifiOnWifi ? 'HIFI' : 'OPUS'}'
                          ' · DATOS: ${GhostSoundSettings.instance.hifiOnData ? 'HIFI' : 'OPUS'}'
                    : (GhostSoundSettings.instance.hifiMultiSource
                          ? 'HIFI / FLAC PRIMERO'
                          : 'OPUS'),
                active: GhostSoundSettings.instance.hifiMultiSource,
                art: const _WaveArt(),
                compact: true,
                onTap: () => _showQuality(context, ref),
              ),
              const _LabDark(child: GhostSoundSettingsSection()),
              const _LabSectionTitle('Reproducción'),
              const _LabDark(child: GhostPlaybackSettingsSection()),
            ],
          );
        },
      ),
    );
  }

  void _sheet(BuildContext context, Widget child) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        // No se mete debajo de la hora (en iPhone el Modo DJ tapaba todo).
        useSafeArea: true,
        backgroundColor: const Color(0xFF101015),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (_) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: child,
          ),
        ),
      ),
    );
  }

  void _showEffects(BuildContext context) {
    final lab = GhostAudioLab.instance;
    _sheet(
      context,
      ListenableBuilder(
        listenable: lab,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Grabber(),
            const _SheetTitle('Efectos'),
            _SliderRow(
              icon: Icons.speaker_rounded,
              label: 'Bajos',
              value: lab.bass,
              display: '${(lab.bass * 100).round()}%',
              onChanged: lab.setBass,
            ),
            if (GhostAudioLab.supportsSpatial)
            _SliderRow(
              icon: Icons.surround_sound_rounded,
              label: 'Sonido 3D',
              value: lab.spatial,
              display: '${(lab.spatial * 100).round()}%',
              onChanged: lab.setSpatial,
            ),
            _SliderRow(
              icon: Icons.volume_up_rounded,
              label: 'Volumen extra',
              value: lab.loudnessDb / 10,
              display: '+${lab.loudnessDb.toStringAsFixed(1)} dB',
              onChanged: (v) => lab.setLoudness(v * 10),
            ),
            if (GhostAudioLab.fullEngine)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: lab.normalize,
              onChanged: lab.setNormalize,
              title: const Text('Normalizar volumen', style: TextStyle(color: Colors.white)),
              subtitle: Text(
                'Empareja canciones muy fuertes o muy bajitas y evita que distorsione',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showStages(BuildContext context) {
    final lab = GhostAudioLab.instance;
    _sheet(
      context,
      ListenableBuilder(
        listenable: lab,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Grabber(),
            const _SheetTitle('Escenario'),
            for (final s in ghostStagePresets)
              _ChoiceTile(
                title: s.label,
                subtitle: s.description,
                selected: lab.stage == s.id,
                onTap: () {
                  HapticFeedback.selectionClick();
                  lab.applyStage(s);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showRate(BuildContext context) {
    final lab = GhostAudioLab.instance;
    _sheet(
      context,
      ListenableBuilder(
        listenable: lab,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Grabber(),
            const _SheetTitle('Velocidad y tono'),
            _SliderRow(
              icon: Icons.speed_rounded,
              label: 'Velocidad',
              value: (lab.globalSpeed - 0.5) / 1.5,
              display: '${lab.globalSpeed.toStringAsFixed(2)}x',
              onChanged: (v) => lab.setSpeed(((0.5 + v * 1.5) * 20).round() / 20),
            ),
            _SliderRow(
              icon: Icons.graphic_eq_rounded,
              label: 'Tono',
              value: (lab.pitch - 0.5) / 1.5,
              display: lab.pitch == 1 ? 'Normal' : lab.pitch.toStringAsFixed(2),
              onChanged: (v) => lab.setPitch(((0.5 + v * 1.5) * 20).round() / 20),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final (label, s, p) in const [
                  ('Normal', 1.0, 1.0),
                  ('Nightcore', 1.25, 1.25),
                  ('Slowed', 0.85, 0.9),
                  ('Lo-fi', 0.95, 0.95),
                ])
                  ActionChip(
                    label: Text(label),
                    onPressed: () {
                      lab.setSpeed(s);
                      lab.setPitch(p);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showTransitions(BuildContext context, WidgetRef ref) {
    _sheet(
      context,
      Consumer(
        builder: (context, ref, _) {
          final settings = ref.watch(settingsControllerProvider).value;
          final on = settings?.crossfadeEnabled ?? false;
          final secs = settings?.crossfadeDuration.inSeconds ?? 5;
          final controller = ref.read(settingsControllerProvider.notifier);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Grabber(),
              const _SheetTitle('Transiciones'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: on,
                onChanged: (v) => unawaited(controller.setCrossfadeEnabled(v)),
                title: const Text('Crossfade', style: TextStyle(color: Colors.white)),
                subtitle: Text(
                  'Una canción se desvanece mientras entra la siguiente',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                ),
              ),
              _SliderRow(
                icon: Icons.timelapse_rounded,
                label: 'Duración',
                value: (secs - 1) / 14,
                display: '${secs}s',
                onChanged: (v) => unawaited(
                  controller.setCrossfadeDuration(Duration(seconds: 1 + (v * 14).round())),
                ),
              ),
              const SizedBox(height: 6),
              _ChoiceTile(
                title: 'Automix',
                subtitle:
                    'Mezcla tipo DJ: crossfade largo de 8 s y sin los silencios del final de cada canción',
                selected: on && secs == 8 && (settings?.skipSilenceEnabled ?? false),
                onTap: () {
                  HapticFeedback.mediumImpact();
                  unawaited(controller.setCrossfadeEnabled(true));
                  unawaited(controller.setCrossfadeDuration(const Duration(seconds: 8)));
                  unawaited(controller.setSkipSilenceEnabled(true));
                },
              ),
            ],
          );
        },
      ),
    );
  }

  void _showQuality(BuildContext context, WidgetRef ref) {
    final settings = GhostSoundSettings.instance;
    // Si cambiás la calidad de la conexión que estás usando, la canción que
    // suena se pasa a esa calidad ahí mismo, con un fundido suave.
    void apply({required bool wifi, required bool value}) {
      final before = settings.hifiMultiSource;
      settings.setHifiFor(wifi: wifi, value: value);
      if (settings.hifiMultiSource != before) {
        unawaited(
          ref.read(playerControllerProvider.notifier).ghostReloadCurrentStream(),
        );
      }
    }

    _sheet(
      context,
      ListenableBuilder(
        listenable: settings,
        // Se puede deslizar: con las opciones nuevas ya no cabía en la
        // pantalla y se quedaba trabado.
        builder: (context, _) => SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Grabber(),
            const _SheetTitle('Modo y calidad de audio'),
            // Calidad por conexión: Wi-Fi y datos móviles (las dos empiezan
            // en Opus). En PC no hay datos móviles: una sola fila.
            if (_isPhone)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  settings.onWifi
                      ? 'Ahora estás en Wi-Fi'
                      : 'Ahora estás con datos móviles',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12.5,
                  ),
                ),
              ),
            _NetworkQualityRow(
              icon: Icons.wifi_rounded,
              label: _isPhone ? 'Con Wi-Fi' : 'Calidad',
              hifi: settings.hifiOnWifi,
              current: settings.onWifi,
              onChanged: (value) => apply(wifi: true, value: value),
            ),
            if (_isPhone)
              _NetworkQualityRow(
                icon: Icons.signal_cellular_alt_rounded,
                label: 'Con datos móviles',
                hifi: settings.hifiOnData,
                current: !settings.onWifi,
                onChanged: (value) => apply(wifi: false, value: value),
              ),
            const SizedBox(height: 6),
            // Volumen parejo entre canciones (como Spotify / Apple Music).
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: settings.normalizeVolume,
              onChanged: settings.setNormalizeVolume,
              secondary: const Icon(Icons.equalizer_rounded, color: Color(0xFF00E5A3)),
              title: const Text(
                'Volumen parejo',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                'Todas las canciones suenan al mismo volumen: baja las que '
                'vienen grabadas muy fuertes.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 12),
              ),
            ),
            // Cuánto esperar al FLAC (como el "provider wait" de Mochy).
            _SliderRow(
              icon: Icons.hourglass_bottom_rounded,
              label: 'Esperar al HiFi',
              value: (settings.hifiWaitSeconds - 1) / 9,
              display: '${settings.hifiWaitSeconds.round()} s',
              onChanged: (v) =>
                  settings.setHifiWaitSeconds((1 + v * 9).roundToDouble()),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 6, left: 4, right: 4),
              child: Text(
                'Si el FLAC tarda más que esto, la canción arranca de una vez '
                'en Opus y se pasa sola a HiFi cuando llegue, con un fundido.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.extension_rounded, color: Color(0xFF00E5A3)),
              title: const Text(
                'Fuentes de audio',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                'Tu servidor, JioSaavn y las que agregues',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
              onTap: () => unawaited(openGhostAudioSources(context)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Text(
                _isIPhone ? 'Calidad normal (AAC)' : 'Calidad del Opus',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
              ),
            ),
            if (_isIPhone)
              Padding(
                padding: const EdgeInsets.only(bottom: 4, left: 4, right: 4),
                child: Text(
                  'En iPhone la música suena en AAC al escucharla (Apple no '
                  'reproduce Opus en vivo). El Opus llega cuando la descargás.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12,
                  ),
                ),
              ),
            for (final q in GhostAudioQuality.values)
              if (q != GhostAudioQuality.hifi)
                _ChoiceTile(
                  title: q.label,
                  subtitle: _isIPhone
                      ? q.description.replaceAll('Opus', 'AAC')
                      : q.description,
                  selected: settings.quality == q,
                  onTap: () => settings.setQuality(q),
                ),
            if (_isPhone) ...[
              // Como Mochy: otra calidad cuando estás con datos.
              const Padding(
                padding: EdgeInsets.only(top: 12, bottom: 4),
                child: Text(
                  'Con datos móviles',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                ),
              ),
              _ChoiceTile(
                title: 'Igual que en Wi-Fi',
                subtitle: 'No cambia nada al salir de casa',
                selected: settings.dataQuality == null,
                onTap: () => settings.setDataQuality(null),
              ),
              for (final q in const [GhostAudioQuality.normal, GhostAudioQuality.saver])
                _ChoiceTile(
                  title: q.label,
                  subtitle: 'Solo con datos: ${q.description}',
                  selected: settings.dataQuality == q,
                  onTap: () => settings.setDataQuality(q),
                ),
            ],
            // Como BitChord: descargas en M4A con portada y letra adentro.
            const Padding(
              padding: EdgeInsets.only(top: 12, bottom: 4),
              child: Text(
                'Formato de descarga',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
              ),
            ),
            _ChoiceTile(
              title: 'Opus',
              subtitle: 'Más liviano y suena muy bien (con HiFi: FLAC)',
              selected: !settings.downloadM4a,
              onTap: () => settings.setDownloadM4a(false),
            ),
            _ChoiceTile(
              title: 'M4A',
              subtitle: 'Se abre en cualquier reproductor y lleva la portada y '
                  'la letra adentro (con HiFi: FLAC, también con portada y letra)',
              selected: settings.downloadM4a,
              onTap: () => settings.setDownloadM4a(true),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Ecualizador con curva que se arrastra
// ---------------------------------------------------------------------------

class _EqualizerPage extends StatelessWidget {
  const _EqualizerPage();

  @override
  Widget build(BuildContext context) {
    final lab = GhostAudioLab.instance;
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: _bg,
      body: ListenableBuilder(
        listenable: lab,
        builder: (context, _) => ListView(
          padding: EdgeInsets.fromLTRB(16, padding.top + 8, 16, padding.bottom + 30),
          children: [
            Row(
              children: [
                _CircleButton(
                  icon: Icons.chevron_left_rounded,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const Spacer(),
                Switch(value: lab.eqEnabled, onChanged: lab.setEqEnabled),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Ecualizador',
              style: TextStyle(
                color: Colors.white,
                fontSize: 38,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
              ),
            ),
            Text(
              'Arrastrá los puntos hacia arriba o abajo',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
            ),
            const SizedBox(height: 18),
            AnimatedOpacity(
              opacity: lab.eqEnabled ? 1 : 0.4,
              duration: const Duration(milliseconds: 250),
              child: Container(
                height: 260,
                decoration: BoxDecoration(
                  color: _card,
                  borderRadius: BorderRadius.circular(28),
                ),
                padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
                child: _EqCurve(
                  gains: lab.eqGains,
                  accent: Theme.of(context).colorScheme.primary,
                  onChanged: lab.setBand,
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final p in ghostEqPresets)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(p.label),
                        selected: lab.eqPreset == p.id,
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          lab.applyEqPreset(p);
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _SliderRow(
              icon: Icons.tune_rounded,
              label: 'Preamp',
              value: (lab.preamp + 12) / 18,
              display: '${lab.preamp >= 0 ? '+' : ''}${lab.preamp.toStringAsFixed(1)} dB',
              onChanged: (v) => lab.setPreamp(v * 18 - 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _EqCurve extends StatefulWidget {
  const _EqCurve({required this.gains, required this.accent, required this.onChanged});

  final List<double> gains;
  final Color accent;
  final void Function(int index, double gain) onChanged;

  @override
  State<_EqCurve> createState() => _EqCurveState();
}

class _EqCurveState extends State<_EqCurve> {
  int? _dragging;

  void _handle(Offset local, Size size, {bool start = false}) {
    final n = widget.gains.length;
    final step = size.width / n;
    if (start || _dragging == null) {
      _dragging = (local.dx / step).floor().clamp(0, n - 1);
    }
    final h = size.height - 28;
    final gain = ((1 - (local.dy / h)) * 24 - 12).clamp(-12.0, 12.0);
    widget.onChanged(_dragging!, (gain * 2).round() / 2);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        return GestureDetector(
          onPanStart: (d) => _handle(d.localPosition, size, start: true),
          onPanUpdate: (d) => _handle(d.localPosition, size),
          onPanEnd: (_) => setState(() => _dragging = null),
          onTapDown: (d) => _handle(d.localPosition, size, start: true),
          onTapUp: (_) => setState(() => _dragging = null),
          child: CustomPaint(
            size: size,
            painter: _EqCurvePainter(widget.gains, widget.accent, _dragging),
          ),
        );
      },
    );
  }
}

class _EqCurvePainter extends CustomPainter {
  _EqCurvePainter(this.gains, this.accent, this.active);

  final List<double> gains;
  final Color accent;
  final int? active;

  @override
  void paint(Canvas canvas, Size size) {
    final n = gains.length;
    final step = size.width / n;
    final h = size.height - 28;
    double y(double g) => (1 - (g + 12) / 24) * h;
    final grid = Paint()
      ..color = _line
      ..strokeWidth = 1;
    for (final g in [-12.0, -6.0, 0.0, 6.0, 12.0]) {
      canvas.drawLine(Offset(0, y(g)), Offset(size.width, y(g)),
          grid..color = g == 0 ? const Color(0x55FFFFFF) : _line);
    }
    final points = [
      for (var i = 0; i < n; i++) Offset(step * (i + 0.5), y(gains[i])),
    ];
    final path = Path()..moveTo(0, points.first.dy);
    path.lineTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      final mid = (a.dx + b.dx) / 2;
      path.cubicTo(mid, a.dy, mid, b.dy, b.dx, b.dy);
    }
    path.lineTo(size.width, points.last.dy);
    final fill = Path.from(path)
      ..lineTo(size.width, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withValues(alpha: 0.35), accent.withValues(alpha: 0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, h)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = accent,
    );
    for (var i = 0; i < n; i++) {
      final p = points[i];
      canvas.drawCircle(p, i == active ? 10 : 6, Paint()..color = Colors.white);
      canvas.drawCircle(p, i == active ? 5 : 3, Paint()..color = accent);
      final hz = GhostAudioLab.bands[i];
      final label = TextPainter(
        text: TextSpan(
          text: hz >= 1000 ? '${hz ~/ 1000}k' : '$hz',
          style: const TextStyle(color: Colors.white54, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(p.dx - label.width / 2, size.height - 16));
      if (i == active) {
        final v = TextPainter(
          text: TextSpan(
            text: '${gains[i] >= 0 ? '+' : ''}${gains[i].toStringAsFixed(1)}',
            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        v.paint(canvas, Offset(p.dx - v.width / 2, math.max(0, p.dy - 26)));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter old) =>
      old.gains != gains || old.active != active || old.accent != accent;
}

// ---------------------------------------------------------------------------
// Piezas
// ---------------------------------------------------------------------------

class _CircleButton extends StatelessWidget {
  const _CircleButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: 0.08),
    shape: CircleBorder(
      side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: SizedBox.square(
        dimension: 42,
        child: Icon(icon, color: Colors.white),
      ),
    ),
  );
}

/// Círculo con degradado y un ícono blanco (identidad de cada sección).
class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.colors, this.size = 44});

  final IconData icon;
  final List<Color> colors;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
      ),
      boxShadow: [
        BoxShadow(
          color: colors.last.withValues(alpha: 0.4),
          blurRadius: 14,
          offset: const Offset(0, 5),
        ),
      ],
    ),
    child: Icon(icon, color: Colors.white, size: size * 0.5),
  );
}

/// El GhostLab siempre es oscuro, aunque la app esté en tema claro.
class _LabDark extends StatelessWidget {
  const _LabDark({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.brightness == Brightness.dark) return child;
    final scheme = ColorScheme.fromSeed(
      seedColor: theme.colorScheme.primary,
      brightness: Brightness.dark,
    );
    return Theme(
      data: theme.copyWith(
        brightness: Brightness.dark,
        colorScheme: scheme,
        iconTheme: theme.iconTheme.copyWith(color: scheme.onSurface),
        textTheme: theme.textTheme.apply(
          bodyColor: scheme.onSurface,
          displayColor: scheme.onSurface,
        ),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: scheme.onSurface),
        child: child,
      ),
    );
  }
}

class _LabSectionTitle extends StatelessWidget {
  const _LabSectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: _LabDark(child: GhostSetSectionTitle(title)),
  );
}

class _LabHeader extends StatelessWidget {
  const _LabHeader({required this.subtitle});

  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShaderMask(
            shaderCallback: (rect) => LinearGradient(
              colors: [Colors.white, Color.lerp(accent, Colors.white, 0.25)!],
            ).createShader(rect),
            child: const Text(
              'GhostLab',
              style: TextStyle(
                color: Colors.white,
                fontSize: 40,
                height: 1.0,
                fontWeight: FontWeight.w900,
                letterSpacing: -1.2,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent,
                    boxShadow: [
                      BoxShadow(color: accent.withValues(alpha: 0.8), blurRadius: 8),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.75),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MasterSwitch extends StatelessWidget {
  const _MasterSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: value
              ? [
                  Color.alphaBlend(accent.withValues(alpha: 0.45), _card),
                  _card,
                ]
              : [_card, _card],
        ),
        border: Border.all(
          color: value ? accent.withValues(alpha: 0.5) : Colors.white10,
        ),
      ),
      child: Row(
        children: [
          _Badge(
            icon: Icons.science_rounded,
            colors: value
                ? [Color.lerp(accent, Colors.white, 0.3)!, accent]
                : const [Color(0xFF3A3A44), Color(0xFF24242C)],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'GhostLab',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                Text(
                  value ? 'Activo: tus ajustes suenan' : 'Apagado: sonido original',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: accent,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _LabCard extends StatelessWidget {
  const _LabCard({
    required this.title,
    required this.icon,
    required this.colors,
    required this.status,
    required this.active,
    required this.art,
    required this.onTap,
    this.compact = false,
  });

  final String title;
  final IconData icon;
  final List<Color> colors;
  final String status;
  final bool active;
  final Widget art;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(
                colors.first.withValues(alpha: active ? 0.22 : 0.08),
                _card,
              ),
              _card,
            ],
          ),
          border: Border.all(
            color: active
                ? colors.last.withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.06),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(26),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: SizedBox(
              height: compact ? 92 : 112,
              child: Stack(
                children: [
                  Positioned(
                    right: -6,
                    top: 0,
                    bottom: 0,
                    width: compact ? 110 : 140,
                    child: Opacity(opacity: 0.7, child: art),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Row(
                      children: [
                        _Badge(icon: icon, colors: colors, size: compact ? 42 : 48),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: compact ? 19 : 22,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 250),
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: active ? colors.last : Colors.white30,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      status,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: active
                                            ? Colors.white.withValues(alpha: 0.85)
                                            : Colors.white.withValues(alpha: 0.5),
                                        fontSize: 11,
                                        letterSpacing: 0.8,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: Colors.white.withValues(alpha: 0.4),
                        ),
                      ],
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

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 38,
      height: 4,
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
    ),
  );
}

/// Una fila del Audio Lab: Opus o HiFi / FLAC para una conexión.
class _NetworkQualityRow extends StatelessWidget {
  const _NetworkQualityRow({
    required this.icon,
    required this.label,
    required this.hifi,
    required this.current,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final bool hifi;
  final bool current;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(bool value, String title, String subtitle) {
      final selected = hifi == value;
      return Expanded(
        child: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(value);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: selected
                  ? const Color(0xFF00E5A3).withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.06),
              border: Border.all(
                color: selected ? const Color(0xFF00E5A3) : Colors.transparent,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: current ? const Color(0xFF00E5A3) : Colors.white54),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              option(
                false,
                _isIPhone ? 'AAC' : 'Opus',
                _isIPhone ? 'Opus al descargar' : 'Rápido y liviano',
              ),
              const SizedBox(width: 8),
              option(
                true,
                'HiFi / FLAC',
                _isIPhone
                    ? 'FLAC primero; si no está, AAC'
                    : 'FLAC primero; si no está, Opus',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      children: [
        // Regresar (la hoja puede ocupar toda la pantalla).
        IconButton(
          tooltip: 'Regresar',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.4,
            ),
          ),
        ),
      ],
    ),
  );
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.display,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final double value;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: 0.18),
                ),
                child: Icon(icon, color: accent, size: 17),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  display,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 5,
              activeTrackColor: accent,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.12),
              thumbColor: Colors.white,
              overlayColor: accent.withValues(alpha: 0.15),
            ),
            child: Slider(value: value.clamp(0.0, 1.0), onChanged: onChanged),
          ),
        ],
      ),
    );
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: selected
                ? LinearGradient(
                    colors: [
                      accent.withValues(alpha: 0.22),
                      accent.withValues(alpha: 0.06),
                    ],
                  )
                : null,
            color: selected ? null : Colors.white.withValues(alpha: 0.05),
            border: Border.all(
              color: selected ? accent : Colors.white.withValues(alpha: 0.08),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? accent : Colors.transparent,
                  border: Border.all(
                    color: selected ? accent : Colors.white38,
                    width: 2,
                  ),
                ),
                child: selected
                    ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Dibujos de línea de cada tarjeta.

class _EqArt extends StatelessWidget {
  const _EqArt();
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ArtPainter(0));
}

class _FxArt extends StatelessWidget {
  const _FxArt();
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ArtPainter(1));
}

class _StageArt extends StatelessWidget {
  const _StageArt();
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ArtPainter(2));
}

class _DialArt extends StatelessWidget {
  const _DialArt();
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ArtPainter(3));
}

class _FadeArt extends StatelessWidget {
  const _FadeArt();
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ArtPainter(4));
}

class _WaveArt extends StatelessWidget {
  const _WaveArt();
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ArtPainter(5));
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.kind);
  final int kind;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x40FFFFFF);
    final w = size.width;
    final h = size.height;
    switch (kind) {
      case 0: // sliders del ecualizador
        for (var i = 0; i < 4; i++) {
          final x = w * (0.2 + i * 0.2);
          canvas.drawLine(Offset(x, h * 0.15), Offset(x, h * 0.85), p);
          final ky = h * (0.3 + 0.4 * ((i * 37 % 10) / 10));
          canvas.drawCircle(Offset(x, ky), 9, p);
        }
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.08, w * 0.84, h * 0.84),
              const Radius.circular(16)),
          p,
        );
      case 1: // FX
        final tp = TextPainter(
          text: TextSpan(
            text: 'FX',
            style: TextStyle(
              fontSize: h * 0.85,
              fontStyle: FontStyle.italic,
              fontWeight: FontWeight.w200,
              foreground: p,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(w * 0.1, h * 0.05));
        canvas.drawLine(Offset(w * 0.05, h * 0.95), Offset(w * 0.95, h * 0.05), p);
      case 2: // escenario
        for (var i = 1; i <= 4; i++) {
          canvas.drawArc(
            Rect.fromCenter(center: Offset(w * 0.55, h * 0.95), width: w * 0.3 * i, height: h * 0.45 * i),
            math.pi,
            math.pi,
            false,
            p,
          );
        }
      case 3: // dial
        final c = Offset(w * 0.55, h * 0.55);
        canvas.drawCircle(c, h * 0.36, p);
        for (var i = 0; i < 12; i++) {
          final a = i / 12 * math.pi * 2;
          canvas.drawLine(c + Offset(math.cos(a), math.sin(a)) * h * 0.4,
              c + Offset(math.cos(a), math.sin(a)) * h * 0.46, p);
        }
        canvas.drawLine(c, c + Offset(math.cos(-0.8), math.sin(-0.8)) * h * 0.3, p);
      case 4: // curvas que se cruzan
        final a = Path()
          ..moveTo(w * 0.05, h * 0.2)
          ..cubicTo(w * 0.5, h * 0.2, w * 0.5, h * 0.8, w * 0.95, h * 0.8);
        final b = Path()
          ..moveTo(w * 0.05, h * 0.8)
          ..cubicTo(w * 0.5, h * 0.8, w * 0.5, h * 0.2, w * 0.95, h * 0.2);
        canvas.drawPath(a, p);
        canvas.drawPath(b, p);
      default: // onda
        for (var i = 0; i < 22; i++) {
          final x = w * (0.05 + i * 0.043);
          final amp = h * 0.35 * (0.3 + 0.7 * ((math.sin(i * 1.7) + 1) / 2));
          canvas.drawLine(Offset(x, h / 2 - amp), Offset(x, h / 2 + amp), p);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _ArtPainter old) => old.kind != kind;
}


extension on String {
  String get ifEmptyOff => isEmpty ? 'OFF' : this;
}

/// Hoja de Sala (reverb) y sonido 8D.
class _RoomSheet extends StatelessWidget {
  const _RoomSheet();

  static const _icons = <String, IconData>{
    'room': Icons.bed_rounded,
    'studio': Icons.mic_external_on_rounded,
    'hall': Icons.theater_comedy_rounded,
    'church': Icons.church_rounded,
    'arena': Icons.stadium_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final lab = GhostAudioLab.instance;
    return ListenableBuilder(
      listenable: lab,
      builder: (context, _) {
        final room = lab.roomPreset;
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Grabber(),
              const _SheetTitle('Sala y 8D'),
              Center(
                child: _OrbitView(
                  spinning: lab.orbit && lab.enabled,
                  speed: lab.orbitSpeed,
                  roomSize: room == null ? 0 : room.size * (0.4 + lab.roomMix * 0.6),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'SALA',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 88,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _RoomChip(
                      icon: Icons.block_rounded,
                      label: 'Nada',
                      selected: room == null,
                      onTap: () => lab.setRoom(null),
                    ),
                    for (final r in ghostRoomPresets)
                      _RoomChip(
                        icon: _icons[r.id] ?? Icons.meeting_room_rounded,
                        label: r.label,
                        selected: room?.id == r.id,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          lab.setRoom(r.id);
                        },
                      ),
                  ],
                ),
              ),
              if (room != null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
                  child: Text(
                    room.description,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 12.5,
                    ),
                  ),
                ),
                _SliderRow(
                  icon: Icons.blur_on_rounded,
                  label: 'Cantidad de sala',
                  value: lab.roomMix,
                  display: '${(lab.roomMix * 100).round()}%',
                  onChanged: lab.setRoomMix,
                ),
              ],
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: lab.orbit,
                onChanged: (v) {
                  HapticFeedback.mediumImpact();
                  lab.setOrbit(v);
                },
                title: const Text(
                  'Sonido 8D',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  'La música da vueltas alrededor de tu cabeza (mejor con audífonos)',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                  ),
                ),
              ),
              if (lab.orbit)
                _SliderRow(
                  icon: Icons.threesixty_rounded,
                  label: 'Rapidez del giro',
                  value: (lab.orbitSpeed - 0.04) / 0.56,
                  display: '${(1 / lab.orbitSpeed).toStringAsFixed(1)} s por vuelta',
                  onChanged: (v) => lab.setOrbitSpeed(0.04 + v * 0.56),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  GhostAudioLab.fullEngine
                      ? 'En Android la sala usa el reverb del teléfono: algunos modelos no lo traen.'
                      : (GhostAudioLab.supportsSpatial
                            ? 'Funciona con la música normal y descargada.'
                            : 'En PC el audio se corta un instante al cambiar la sala.'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.4),
                    fontSize: 11.5,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RoomChip extends StatelessWidget {
  const _RoomChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: 76,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: selected
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF6A11CB), Color(0xFF2575FC)],
                  )
                : null,
            color: selected ? null : Colors.white.withValues(alpha: 0.06),
            border: Border.all(
              color: Colors.white.withValues(alpha: selected ? 0.3 : 0.08),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 26),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dibujito: tu cabeza en el centro, ondas de la sala y la música dando
/// vueltas (cuando el 8D está prendido).
class _OrbitView extends StatefulWidget {
  const _OrbitView({
    required this.spinning,
    required this.speed,
    required this.roomSize,
  });

  final bool spinning;
  final double speed;
  final double roomSize;

  @override
  State<_OrbitView> createState() => _OrbitViewState();
}

class _OrbitViewState extends State<_OrbitView> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 190,
      height: 190,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final seconds = (_c.lastElapsedDuration?.inMicroseconds ?? 0) / 1e6;
          return CustomPaint(
            painter: _OrbitPainter(
              phase: widget.spinning ? (seconds * widget.speed) % 1.0 : 0.0,
              pulse: _c.value,
              spinning: widget.spinning,
              roomSize: widget.roomSize,
            ),
          );
        },
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter({
    required this.phase,
    required this.pulse,
    required this.spinning,
    required this.roomSize,
  });

  final double phase;
  final double pulse;
  final bool spinning;
  final double roomSize;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 12;
    // Ondas de la sala (más grandes y lentas cuanto más grande la sala).
    if (roomSize > 0) {
      for (var i = 0; i < 3; i++) {
        final t = (pulse + i / 3) % 1.0;
        final r = 26 + t * (radius - 26) * (0.5 + roomSize * 0.5);
        canvas.drawCircle(
          center,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = const Color(0xFF8E9BFF).withValues(alpha: (1 - t) * 0.45),
        );
      }
    }
    // Órbita.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: spinning ? 0.18 : 0.08),
    );
    // Cabeza con audífonos.
    canvas.drawCircle(center, 20, Paint()..color = const Color(0xFF1E1E2A));
    canvas.drawCircle(
      center,
      20,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white24,
    );
    final band = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = Colors.white70;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 24),
      math.pi * 1.1,
      math.pi * 0.8,
      false,
      band,
    );
    canvas.drawCircle(center + const Offset(-23, 2), 4.5, Paint()..color = Colors.white70);
    canvas.drawCircle(center + const Offset(23, 2), 4.5, Paint()..color = Colors.white70);
    if (!spinning) return;
    // La música: un punto con estela que da vueltas (arriba = adelante).
    for (var i = 8; i >= 0; i--) {
      final a = (phase - i * 0.012) * 2 * math.pi - math.pi / 2;
      final p = center + Offset(math.cos(a), math.sin(a)) * radius;
      canvas.drawCircle(
        p,
        i == 0 ? 9 : 7 - i * 0.6,
        Paint()
          ..color = Color.lerp(
            const Color(0xFF38EF7D),
            const Color(0xFF2575FC),
            i / 8,
          )!.withValues(alpha: i == 0 ? 1 : 0.5 - i * 0.05),
      );
    }
    final a = phase * 2 * math.pi - math.pi / 2;
    final p = center + Offset(math.cos(a), math.sin(a)) * radius;
    final icon = TextPainter(
      text: const TextSpan(text: '♪', style: TextStyle(fontSize: 11, color: Colors.black)),
      textDirection: TextDirection.ltr,
    )..layout();
    icon.paint(canvas, p - Offset(icon.width / 2, icon.height / 2));
  }

  @override
  bool shouldRepaint(_OrbitPainter old) => true;
}


/// Hoja de "Vibración al ritmo": un corazón que late con cada golpe.
class _HapticSheet extends StatelessWidget {
  const _HapticSheet();

  @override
  Widget build(BuildContext context) {
    final lab = GhostAudioLab.instance;
    return ListenableBuilder(
      listenable: lab,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Grabber(),
          const _SheetTitle('Vibración al ritmo'),
          Center(child: _BeatHeart(on: lab.hapticBeat)),
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: lab.hapticBeat,
            onChanged: (v) async {
              HapticFeedback.mediumImpact();
              final ok = await lab.setHapticBeat(v);
              if (!ok && context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Para vibrar al ritmo, Android necesita el permiso de '
                      'micrófono (solo escucha la música que suena, no graba nada).',
                    ),
                  ),
                );
              }
            },
            title: const Text(
              'Vibrar con los bajos',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'El celular vibra con cada golpe de la canción',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
            ),
          ),
          if (lab.hapticBeat) ...[
            _SliderRow(
              icon: Icons.bolt_rounded,
              label: 'Fuerza',
              value: lab.hapticStrength,
              display: '${(lab.hapticStrength * 100).round()}%',
              onChanged: lab.setHapticStrength,
            ),
            _SliderRow(
              icon: Icons.hearing_rounded,
              label: 'Sensibilidad',
              value: lab.hapticSensitivity,
              display: lab.hapticSensitivity < 0.34
                  ? 'Solo golpes fuertes'
                  : (lab.hapticSensitivity < 0.67 ? 'Normal' : 'Muchos golpes'),
              onChanged: lab.setHapticSensitivity,
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              defaultTargetPlatform == TargetPlatform.iOS
                  ? 'En iPhone vibra con la app abierta (iOS no deja vibrar en '
                        'el fondo). Va sincronizado aunque uses AirPods.'
                  : 'En Android sigue vibrando aunque salgas de la app.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _BeatHeart extends StatefulWidget {
  const _BeatHeart({required this.on});

  final bool on;

  @override
  State<_BeatHeart> createState() => _BeatHeartState();
}

class _BeatHeartState extends State<_BeatHeart> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  double _level = 0;

  @override
  void initState() {
    super.initState();
    GhostAudioLab.instance.beat.addListener(_onBeat);
  }

  void _onBeat() {
    if (!mounted || !widget.on) return;
    _level = GhostAudioLab.instance.beat.value;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    GhostAudioLab.instance.beat.removeListener(_onBeat);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 170,
      height: 150,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = Curves.easeOut.transform(_c.value);
          final kick = (1 - t) * (_c.isAnimating ? 1 : 0);
          final scale = 1 + kick * (0.12 + _level * 0.22);
          return Stack(
            alignment: Alignment.center,
            children: [
              for (var i = 0; i < 2; i++)
                Opacity(
                  opacity: _c.isAnimating ? (1 - t) * (0.5 - i * 0.2) : 0,
                  child: Container(
                    width: 80 + t * (60 + i * 30),
                    height: 80 + t * (60 + i * 30),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFFFF416C), width: 2),
                    ),
                  ),
                ),
              Transform.scale(
                scale: scale,
                child: ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    colors: [Color(0xFFFF416C), Color(0xFFFF4B2B)],
                  ).createShader(r),
                  child: Icon(
                    Icons.favorite_rounded,
                    size: 84,
                    color: widget.on ? Colors.white : Colors.white24,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}


/// Hoja del Modo DJ: estilo del cambio y su dibujito.
class _DjSheet extends ConsumerWidget {
  const _DjSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dj = GhostDjMode.instance;
    final settings = ref.watch(settingsControllerProvider).value;
    final crossfadeOn = settings?.crossfadeEnabled ?? false;
    final secs = settings?.crossfadeDuration.inSeconds ?? 5;
    final controller = ref.read(settingsControllerProvider.notifier);
    return ListenableBuilder(
      listenable: dj,
      builder: (context, _) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Grabber(),
            const _SheetTitle('Modo DJ'),
            Container(
              height: 150,
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                color: Colors.white.withValues(alpha: 0.04),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(
                children: [
                  Expanded(child: CustomPaint(painter: _DjCurvePainter(dj.style), size: Size.infinite)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const _DjLegend(color: Color(0xFFFC466B), text: 'La que se va'),
                      const SizedBox(width: 14),
                      const _DjLegend(color: Color(0xFF3FC5FB), text: 'La que entra'),
                      const Spacer(),
                      Text(
                        '— volumen   ··· bajos',
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: dj.enabled,
              onChanged: (v) async {
                HapticFeedback.mediumImpact();
                if (v && defaultTargetPlatform == TargetPlatform.android) {
                  // Para medir el ritmo, Android pide el permiso de micrófono.
                  final ok = await GhostAudioLab.instance.ensureRecordPermission();
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Sin el permiso de micrófono el Modo DJ igual mezcla, '
                          'pero no puede medir el ritmo ni el final de la canción.',
                        ),
                      ),
                    );
                  }
                }
                dj.setEnabled(v);
                if (v && !crossfadeOn) {
                  // El Modo DJ vive dentro del crossfade: se prende con 8 s.
                  unawaited(controller.setCrossfadeEnabled(true));
                  unawaited(controller.setCrossfadeDuration(const Duration(seconds: 8)));
                }
              },
              title: const Text(
                'Mezclar como DJ',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                crossfadeOn
                    ? 'Cambios de ${secs}s entre canciones (lo cambiás en Transiciones)'
                    : 'Al prenderlo se activa el crossfade de 8 s',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
              ),
            ),
            if (dj.enabled) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFFFC466B).withValues(alpha: 0.16),
                      const Color(0xFF3F5EFB).withValues(alpha: 0.16),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.graphic_eq_rounded, color: Colors.white),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        !GhostDjMode.canDetectTempo
                            ? 'En PC no se mide el ritmo; sí el final de la canción'
                            : (dj.bpm == null
                                  ? 'Escuchando el ritmo de esta canción…'
                                  : 'Ritmo de esta canción'),
                        style: const TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ),
                    if (dj.bpm != null)
                      Text(
                        '${dj.bpm!.round()} BPM',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    if (dj.outroDetected) ...[
                      const SizedBox(width: 8),
                      const Icon(Icons.trending_down_rounded, color: Color(0xFF3FC5FB)),
                    ],
                  ],
                ),
              ),
              if (GhostDjMode.canDetectTempo)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: dj.smartLength,
                  onChanged: dj.setSmartLength,
                  title: const Text('Largo según el ritmo', style: TextStyle(color: Colors.white)),
                  subtitle: Text(
                    dj.bpm == null
                        ? 'El cambio dura 8 compases de la canción'
                        : 'El cambio dura 8 compases: '
                              '${(8 * 4 * 60 / dj.bpm!).clamp(6, 20).toStringAsFixed(0)} s a este ritmo',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                  ),
                ),
              if (GhostDjMode.canDetectTempo)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: dj.beatMatch,
                  onChanged: dj.setBeatMatch,
                  title: const Text('Igualar el ritmo', style: TextStyle(color: Colors.white)),
                  subtitle: Text(
                    'Al mezclar, la que se va se pone al ritmo de la que entra y '
                    'sus golpes caen juntos (sin cambiar el tono)',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: dj.outroStart,
                onChanged: dj.setOutroStart,
                title: const Text('Mezclar desde el final', style: TextStyle(color: Colors.white)),
                subtitle: Text(
                  'Si la canción se apaga sola al final, la siguiente entra ahí',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                ),
              ),
            ],
            for (final style in ghostDjStyles)
              _ChoiceTile(
                title: style.label,
                subtitle: style.description,
                selected: dj.style == style.id,
                onTap: () {
                  HapticFeedback.selectionClick();
                  dj.setStyle(style.id);
                },
              ),
            const SizedBox(height: 6),
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  final nav = Navigator.of(context);
                  nav.pop();
                  unawaited(openGhostMixIt(nav.context));
                },
                child: Ink(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFC466B), Color(0xFF3F5EFB)],
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.tune_rounded, color: Colors.white),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Mix It: elegí dónde entra y sale esta canción',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Tip: con 8–12 s de crossfade se luce más el cambio de bajos.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DjLegend extends StatelessWidget {
  const _DjLegend({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
      ],
    );
  }
}

/// Volumen (línea) y bajos (puntitos) de cada canción a lo largo del cambio.
class _DjCurvePainter extends CustomPainter {
  _DjCurvePainter(this.style);

  final String style;

  @override
  void paint(Canvas canvas, Size size) {
    const outColor = Color(0xFFFC466B);
    const inColor = Color(0xFF3FC5FB);
    final w = size.width;
    final h = size.height;
    double yFor(double level) => h - level.clamp(0.0, 1.0) * (h - 4) - 2;

    Path line(double Function(double p) f) {
      final path = Path();
      for (var i = 0; i <= 60; i++) {
        final p = i / 60;
        final pt = Offset(w * p, yFor(f(p)));
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      return path;
    }

    void dotted(double Function(double p) f, Color color) {
      final paint = Paint()..color = color.withValues(alpha: 0.85);
      for (var i = 0; i <= 40; i++) {
        final p = i / 40;
        canvas.drawCircle(Offset(w * p, yFor(f(p))), 1.8, paint);
      }
    }

    // Volumen: curva de potencia constante del crossfade.
    double outVol(double p) => math.sqrt(1 - p);
    double inVol(double p) => math.sqrt(p);
    // Bajos: 0 dB = arriba del volumen, -14 dB = abajo.
    double bassLevel(double vol, double db) => vol * (1 + db / 14).clamp(0.0, 1.0);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(line(outVol), stroke..color = outColor);
    canvas.drawPath(line(inVol), stroke..color = inColor);
    if (style != 'smooth') {
      dotted((p) => bassLevel(outVol(p), ghostDjTrimsFor(style, p).outLow), outColor);
      dotted((p) => bassLevel(inVol(p), ghostDjTrimsFor(style, p).inLow), inColor);
    }
    // Línea de la mitad.
    canvas.drawLine(
      Offset(w / 2, 0),
      Offset(w / 2, h),
      Paint()
        ..color = Colors.white12
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_DjCurvePainter old) => old.style != style;
}


/// Hoja del DAC USB bit-perfect.
class _DacSheet extends StatelessWidget {
  const _DacSheet();

  @override
  Widget build(BuildContext context) {
    final dac = GhostUsbDac.instance;
    final settings = GhostSoundSettings.instance;
    final muted = TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12);
    return ListenableBuilder(
      listenable: Listenable.merge([dac, settings]),
      builder: (context, _) {
        final android = GhostUsbDac.isAndroid;
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Grabber(),
              const _SheetTitle('DAC USB bit-perfect'),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFFF2994A).withValues(alpha: 0.18),
                      const Color(0xFFF2C94C).withValues(alpha: 0.10),
                    ],
                  ),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.usb_rounded, color: Color(0xFFF2C94C), size: 30),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            android
                                ? (dac.deviceName ?? 'Conectá tu DAC USB')
                                : (settings.outputDeviceName.isNotEmpty
                                      ? settings.outputDeviceName
                                      : 'Elegí tu DAC más abajo, en Salida de audio'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            android
                                ? (dac.active
                                      ? 'Sale directo: ${(dac.activeRate / 1000).toStringAsFixed(1)} kHz · ${dac.activeBits}'
                                            '${dac.exact ? '' : ' (lo más cercano)'}'
                                      : (dac.deviceName == null
                                            ? 'Android 14+ con un DAC por USB-C'
                                            : 'Formatos directos: ${dac.bitPerfectFormats.isEmpty ? 'ninguno' : dac.bitPerfectFormats.take(4).join(', ')}'))
                                : (settings.bitPerfect
                                      ? 'Modo exclusivo, sin ecualizador ni efectos'
                                      : 'Windows mezcla y remuestrea el audio'),
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: android ? dac.enabled : settings.bitPerfect,
                onChanged: (v) {
                  HapticFeedback.mediumImpact();
                  if (android) {
                    unawaited(dac.setEnabled(v));
                  } else {
                    settings.setBitPerfect(v);
                    // Era el "Modo exclusivo" de Sonido y calidad: ahora es
                    // uno solo aquí.
                    if (!v && settings.exclusive) settings.setExclusive(false);
                    if (v) {
                      // En exclusivo solo un reproductor usa el DAC: el
                      // crossfade (dos a la vez) lo hace distorsionar.
                      unawaited(
                        ProviderScope.containerOf(context, listen: false)
                            .read(settingsControllerProvider.notifier)
                            .setCrossfadeEnabled(false),
                      );
                    }
                  }
                },
                title: const Text(
                  'Bit-perfect',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  android
                      ? 'El DAC recibe cada canción en su frecuencia exacta, sin que Android la mezcle'
                      : 'Usa el DAC en exclusiva, sin filtros ni remuestreo',
                  style: muted,
                ),
              ),
              if (android && dac.enabled)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Esta canción: ${(dac.songRate / 1000).toStringAsFixed(1)} kHz',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
              if (dac.problem != null && android)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    dac.problem!,
                    style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 12.5),
                  ),
                ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: const Color(0xFFFF4B2B).withValues(alpha: 0.10),
                ),
                child: Text(
                  android
                      ? '⚠️ Bajá el volumen antes de prenderlo: en bit-perfect muchos DAC '
                            'suenan al máximo y el volumen se controla en el DAC.\n'
                            '• El ecualizador, la sala y los efectos del GhostLab no se '
                            'aplican (el audio va sin tocar).\n'
                            '• Sale a 16 bits (lo que entrega el reproductor).\n'
                            '• Se aplica desde la siguiente canción.\n'
                            '• Mientras está activo, otras apps pueden quedar en silencio.'
                      : '⚠️ Bajá el volumen antes de prenderlo.\n'
                            '• Nada más GhostMusic suena por el DAC (modo exclusivo).\n'
                            '• Se apagan el ecualizador, la sala, el Modo DJ y la velocidad.\n'
                            '• Elegí tu DAC más abajo, en Salida de audio.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.75),
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
