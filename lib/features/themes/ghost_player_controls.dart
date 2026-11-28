// Botones editables del reproductor: qué va en los dos espacios laterales
// (en lugar de "Me encanta" se puede poner Descargar, Agregar a playlist,
// Compartir, Letra...) y el diseño de los botones de anterior / pausa /
// siguiente.
//
// Código propio de GhostMusic.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum GhostSlotAction {
  favorite('Me encanta', Icons.favorite_border_rounded, Icons.favorite_rounded),
  download('Descargar', Icons.download_rounded, Icons.download_done_rounded),
  playlist('Agregar a playlist', Icons.playlist_add_rounded, Icons.playlist_add_check_rounded),
  share('Compartir', Icons.ios_share_rounded, Icons.ios_share_rounded),
  lyrics('Letra', Icons.lyrics_outlined, Icons.lyrics_rounded),
  queue('Cola', Icons.queue_music_rounded, Icons.queue_music_rounded),
  shuffle('Aleatorio', Icons.shuffle_rounded, Icons.shuffle_on_rounded),
  repeat('Repetir', Icons.repeat_rounded, Icons.repeat_on_rounded),
  sleep('Temporizador', Icons.bedtime_outlined, Icons.bedtime_rounded),
  together('Escuchar juntos', Icons.groups_outlined, Icons.groups_rounded),
  none('Nada', Icons.block_rounded, Icons.block_rounded);

  const GhostSlotAction(this.label, this.icon, this.activeIcon);
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

enum GhostTransportStyle {
  classic('Clásico', 'Íconos limpios, pausa grande'),
  arrows('Flechas dobles', 'Retroceder ⏪ y adelantar ⏩ grandes, sin círculo'),
  filled('Círculo', 'Pausa dentro de un círculo blanco'),
  outline('Contorno', 'Anillo fino alrededor de la pausa'),
  glass('Vidrio', 'Botones de cristal esmerilado'),
  square('Cuadrado', 'Pausa en un cuadro redondeado'),
  minimal('Mínimo', 'Todo pequeño y discreto');

  const GhostTransportStyle(this.label, this.description);
  final String label;
  final String description;
}

class GhostPlayerControlsPrefs {
  GhostPlayerControlsPrefs._();

  static final ValueNotifier<GhostSlotAction> leftSlot =
      ValueNotifier(GhostSlotAction.shuffle);
  static final ValueNotifier<GhostSlotAction> rightSlot =
      ValueNotifier(GhostSlotAction.favorite);
  static final ValueNotifier<GhostTransportStyle> transport =
      ValueNotifier(GhostTransportStyle.classic);

  static Listenable get all => Listenable.merge([leftSlot, rightSlot, transport]);

  static const _leftKey = 'ghost_controls_left_v1';
  static const _rightKey = 'ghost_controls_right_v1';
  static const _transportKey = 'ghost_controls_transport_v1';
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      leftSlot.value = _slot(prefs.getString(_leftKey), GhostSlotAction.shuffle);
      rightSlot.value = _slot(prefs.getString(_rightKey), GhostSlotAction.favorite);
      final t = prefs.getString(_transportKey);
      transport.value = GhostTransportStyle.values.firstWhere(
        (e) => e.name == t,
        orElse: () => GhostTransportStyle.classic,
      );
    } catch (_) {}
  }

  static GhostSlotAction _slot(String? name, GhostSlotAction fallback) =>
      GhostSlotAction.values.firstWhere(
        (e) => e.name == name,
        orElse: () => fallback,
      );

  static Future<void> _save(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {}
  }

  static void setLeft(GhostSlotAction value) {
    leftSlot.value = value;
    unawaited(_save(_leftKey, value.name));
  }

  static void setRight(GhostSlotAction value) {
    rightSlot.value = value;
    unawaited(_save(_rightKey, value.name));
  }

  static void setTransport(GhostTransportStyle value) {
    transport.value = value;
    unawaited(_save(_transportKey, value.name));
  }
}

/// Fila anterior / pausa / siguiente con el diseño elegido.
class GhostTransportRow extends StatelessWidget {
  const GhostTransportRow({
    required this.isPlaying,
    required this.enabled,
    required this.onPrevious,
    required this.onPlayPause,
    required this.onNext,
    this.color = Colors.white,
    this.scale = 1,
    this.loading = false,
    this.style,
    super.key,
  });

  final bool isPlaying;
  final bool enabled;
  final bool loading;
  final VoidCallback onPrevious;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;
  final Color color;
  final double scale;

  /// Fuerza un diseño (para las vistas previas del editor).
  final GhostTransportStyle? style;

  @override
  Widget build(BuildContext context) {
    if (style != null) return _build(context, style!);
    return ValueListenableBuilder<GhostTransportStyle>(
      valueListenable: GhostPlayerControlsPrefs.transport,
      builder: (context, value, _) => _build(context, value),
    );
  }

  Widget _build(BuildContext context, GhostTransportStyle style) {
    final minimal = style == GhostTransportStyle.minimal;
    final side = (minimal ? 34.0 : 44.0) * scale;
    final play = (minimal ? 52.0 : 74.0) * scale;
    final gap = (minimal ? 26.0 : 30.0) * scale;
    final dim = enabled ? 1.0 : 0.4;

    Widget sideButton(IconData icon, VoidCallback onTap) {
      final glass = style == GhostTransportStyle.glass;
      return _PressScale(
        onTap: enabled ? onTap : null,
        child: Container(
          width: glass ? side * 1.35 : side * 1.2,
          height: glass ? side * 1.35 : side * 1.2,
          alignment: Alignment.center,
          decoration: glass
              ? BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.12),
                  border: Border.all(color: color.withValues(alpha: 0.18)),
                )
              : null,
          child: Icon(icon, size: side, color: color.withValues(alpha: dim)),
        ),
      );
    }

    final icon = AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
      child: loading
          ? SizedBox(
              key: const ValueKey('loading'),
              width: play * 0.36,
              height: play * 0.36,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: _playIconColor(style),
              ),
            )
          : Icon(
              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              key: ValueKey(isPlaying),
              size: play *
                  (style == GhostTransportStyle.classic ||
                          style == GhostTransportStyle.arrows
                      ? 0.9
                      : 0.56),
              color: _playIconColor(style).withValues(alpha: dim),
            ),
    );

    final BoxDecoration? decoration = switch (style) {
      GhostTransportStyle.filled => BoxDecoration(shape: BoxShape.circle, color: color),
      GhostTransportStyle.outline => BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color.withValues(alpha: 0.85), width: 2),
      ),
      GhostTransportStyle.glass => BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.18),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      GhostTransportStyle.square => BoxDecoration(
        borderRadius: BorderRadius.circular(play * 0.3),
        color: color,
      ),
      GhostTransportStyle.minimal => BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.1),
      ),
      GhostTransportStyle.classic || GhostTransportStyle.arrows => null,
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        sideButton(
          style == GhostTransportStyle.arrows
              ? Icons.fast_rewind_rounded
              : Icons.skip_previous_rounded,
          onPrevious,
        ),
        SizedBox(width: gap),
        _PressScale(
          onTap: enabled ? onPlayPause : null,
          child: Container(
            width: play,
            height: play,
            alignment: Alignment.center,
            decoration: decoration,
            child: icon,
          ),
        ),
        SizedBox(width: gap),
        sideButton(
          style == GhostTransportStyle.arrows
              ? Icons.fast_forward_rounded
              : Icons.skip_next_rounded,
          onNext,
        ),
      ],
    );
  }

  Color _playIconColor(GhostTransportStyle style) => switch (style) {
    GhostTransportStyle.filled || GhostTransportStyle.square =>
      ThemeData.estimateBrightnessForColor(color) == Brightness.light
          ? Colors.black
          : Colors.white,
    _ => color,
  };
}

/// Encoge un poco el botón al tocarlo (se siente más vivo).
class _PressScale extends StatefulWidget {
  const _PressScale({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              widget.onTap!();
            },
      child: AnimatedScale(
        scale: _down ? 0.88 : 1,
        duration: const Duration(milliseconds: 110),
        child: widget.child,
      ),
    );
  }
}

/// Hoja para editar los botones del reproductor.
Future<void> showGhostControlsEditor(BuildContext context) {
  unawaited(GhostPlayerControlsPrefs.load());
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF111116),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (context) => const _ControlsEditor(),
  );
}

class _ControlsEditor extends StatelessWidget {
  const _ControlsEditor();

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ListenableBuilder(
      listenable: GhostPlayerControlsPrefs.all,
      builder: (context, _) {
        final left = GhostPlayerControlsPrefs.leftSlot.value;
        final right = GhostPlayerControlsPrefs.rightSlot.value;
        final transport = GhostPlayerControlsPrefs.transport.value;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          maxChildSize: 0.94,
          minChildSize: 0.4,
          builder: (context, scroll) => ListView(
            controller: scroll,
            padding: EdgeInsets.fromLTRB(20, 10, 20, 24 + bottom),
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Botones del reproductor',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Los botones laterales se usan en Prisma y Lienzo; el diseño de pausa también en Vinilo.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
              ),
              const SizedBox(height: 18),
              // Vista previa en vivo.
              Container(
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF2A2140), Color(0xFF14141C)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Icon(left.icon, color: Colors.white70, size: 24),
                    Flexible(
                      child: FittedBox(
                        child: GhostTransportRow(
                          isPlaying: true,
                          enabled: true,
                          onPrevious: () {},
                          onPlayPause: () {},
                          onNext: () {},
                          style: transport,
                          scale: 0.85,
                        ),
                      ),
                    ),
                    Icon(right.icon, color: Colors.white70, size: 24),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const _SectionTitle('Botón de la izquierda'),
              _SlotPicker(
                selected: left,
                onSelected: GhostPlayerControlsPrefs.setLeft,
              ),
              const SizedBox(height: 18),
              const _SectionTitle('Botón de la derecha (antes "Me encanta")'),
              _SlotPicker(
                selected: right,
                onSelected: GhostPlayerControlsPrefs.setRight,
              ),
              const SizedBox(height: 18),
              const _SectionTitle('Diseño de anterior / pausa / siguiente'),
              const SizedBox(height: 4),
              for (final s in GhostTransportStyle.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _TransportOption(
                    style: s,
                    selected: s == transport,
                    onTap: () => GhostPlayerControlsPrefs.setTransport(s),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w700,
        fontSize: 14,
      ),
    ),
  );
}

class _SlotPicker extends StatelessWidget {
  const _SlotPicker({required this.selected, required this.onSelected});

  final GhostSlotAction selected;
  final ValueChanged<GhostSlotAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final a in GhostSlotAction.values)
          GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              onSelected(a);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: a == selected
                    ? accent.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.06),
                border: Border.all(
                  color: a == selected ? accent : Colors.white12,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(a.icon, size: 16, color: Colors.white),
                  const SizedBox(width: 6),
                  Text(
                    a.label,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _TransportOption extends StatelessWidget {
  const _TransportOption({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final GhostTransportStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: Colors.white.withValues(alpha: selected ? 0.1 : 0.04),
          border: Border.all(color: selected ? accent : Colors.white10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    style.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    style.description,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            IgnorePointer(
              child: GhostTransportRow(
                isPlaying: false,
                enabled: true,
                onPrevious: () {},
                onPlayPause: () {},
                onNext: () {},
                style: style,
                scale: 0.55,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
