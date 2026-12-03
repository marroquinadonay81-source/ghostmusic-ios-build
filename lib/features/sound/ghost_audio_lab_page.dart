// Pantalla del Audio Lab (rediseño: tarjetas burbuja con color propio,
// íconos en círculos de degradado y dibujos de línea de fondo).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';
import 'ghost_audio_lab.dart';
import 'ghost_sound.dart';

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
                title: 'Efectos',
                icon: Icons.auto_awesome_rounded,
                colors: const [Color(0xFFFF6FD8), Color(0xFF8E54E9)],
                status: effects.isEmpty ? 'TODO OFF' : effects.join(' · '),
                active: effects.isNotEmpty && lab.enabled,
                art: const _FxArt(),
                onTap: () => _showEffects(context),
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
              if (GhostAudioLab.fullEngine)
              _LabCard(
                title: 'Velocidad y tono',
                icon: Icons.speed_rounded,
                colors: const [Color(0xFF11998E), Color(0xFF38EF7D)],
                status:
                    '${lab.speed.toStringAsFixed(2)}x · tono ${lab.pitch == 1 ? 'normal' : lab.pitch.toStringAsFixed(2)}',
                active: (lab.speed != 1 || lab.pitch != 1) && lab.enabled,
                art: const _DialArt(),
                onTap: () => _showRate(context),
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
              _LabCard(
                title: 'Calidad de audio',
                icon: Icons.graphic_eq_rounded,
                colors: const [Color(0xFF00E5A3), Color(0xFF00B4DB)],
                status: GhostSoundSettings.instance.hifiMultiSource
                    ? 'HIFI / FLAC PRIMERO'
                    : GhostSoundSettings.instance.quality.label.toUpperCase(),
                active: GhostSoundSettings.instance.hifiMultiSource,
                art: const _WaveArt(),
                compact: true,
                onTap: () => _showQuality(context),
              ),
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
              value: (lab.speed - 0.5) / 1.5,
              display: '${lab.speed.toStringAsFixed(2)}x',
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

  void _showQuality(BuildContext context) {
    final settings = GhostSoundSettings.instance;
    _sheet(
      context,
      ListenableBuilder(
        listenable: settings,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Grabber(),
            const _SheetTitle('Calidad de audio'),
            for (final q in GhostAudioQuality.values)
              _ChoiceTile(
                title: q.label,
                subtitle: q.description,
                selected: settings.quality == q,
                onTap: () {
                  // HiFi aquí también activa el modo HiFi (FLAC primero).
                  settings.setQuality(q);
                  settings.setHifiMultiSource(q == GhostAudioQuality.hifi);
                },
              ),
          ],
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
              'Audio Lab',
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
                  'Audio Lab',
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

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 24,
        fontWeight: FontWeight.w900,
        letterSpacing: -0.4,
      ),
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
