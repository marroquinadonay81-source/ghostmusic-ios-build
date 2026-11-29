// Selectores nuevos de Ajustes con vista previa en vivo: arriba se ve cómo
// queda y abajo se elige. Diseño propio de GhostMusic.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Una opción del selector.
class GhostPickerOption<T> {
  const GhostPickerOption({
    required this.value,
    required this.label,
    required this.icon,
    this.description,
    this.colors = const (Color(0xFF8E7CFF), Color(0xFF4B3BC9)),
  });

  final T value;
  final String label;
  final IconData icon;
  final String? description;
  final (Color, Color) colors;
}

/// Hoja con vista previa: tocás una opción, la vista previa cambia y con
/// "Usar este" se guarda.
Future<T?> showGhostPreviewPicker<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required List<GhostPickerOption<T>> options,
  required T selected,
  required Widget Function(BuildContext context, T value) previewBuilder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _GhostPreviewPickerSheet<T>(
      title: title,
      subtitle: subtitle,
      options: options,
      selected: selected,
      previewBuilder: previewBuilder,
    ),
  );
}

class _GhostPreviewPickerSheet<T> extends StatefulWidget {
  const _GhostPreviewPickerSheet({
    required this.title,
    required this.subtitle,
    required this.options,
    required this.selected,
    required this.previewBuilder,
  });

  final String title;
  final String? subtitle;
  final List<GhostPickerOption<T>> options;
  final T selected;
  final Widget Function(BuildContext context, T value) previewBuilder;

  @override
  State<_GhostPreviewPickerSheet<T>> createState() =>
      _GhostPreviewPickerSheetState<T>();
}

class _GhostPreviewPickerSheetState<T>
    extends State<_GhostPreviewPickerSheet<T>> {
  late T _current = widget.selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final sheetColor = dark ? const Color(0xFF121216) : theme.colorScheme.surface;
    final current = widget.options.firstWhere(
      (o) => o.value == _current,
      orElse: () => widget.options.first,
    );
    return Container(
      decoration: BoxDecoration(
        color: sheetColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
      ),
      padding: EdgeInsets.fromLTRB(
        18,
        10,
        18,
        18 + MediaQuery.paddingOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: onSurface.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              widget.title,
              style: TextStyle(
                color: onSurface,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
            if (widget.subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                widget.subtitle!,
                style: TextStyle(
                  color: onSurface.withValues(alpha: 0.6),
                  fontSize: 13.5,
                ),
              ),
            ],
            const SizedBox(height: 16),
            // Vista previa.
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: SizedBox(
                height: 230,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween(begin: 0.97, end: 1.0).animate(animation),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(_current),
                    child: widget.previewBuilder(context, _current),
                  ),
                ),
              ),
            ),
            if (current.description != null) ...[
              const SizedBox(height: 10),
              Text(
                current.description!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: onSurface.withValues(alpha: 0.65),
                  fontSize: 13,
                ),
              ),
            ],
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, box) {
                final columns = widget.options.length <= 2
                    ? widget.options.length
                    : box.maxWidth >= 420
                    ? 4
                    : 2;
                final width = (box.maxWidth - (columns - 1) * 10) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final option in widget.options)
                      SizedBox(
                        width: width,
                        child: _OptionTile<T>(
                          option: option,
                          selected: option.value == _current,
                          onTap: () => setState(() => _current = option.value),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 18),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                shape: const StadiumBorder(),
              ),
              onPressed: () => Navigator.of(context).pop(_current),
              child: Text(
                'Usar "${current.label}"',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionTile<T> extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final GhostPickerOption<T> option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final (a, b) = option.colors;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1E1E24) : theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: selected ? a : Colors.transparent,
          width: 2,
        ),
        boxShadow: selected
            ? [BoxShadow(color: a.withValues(alpha: 0.35), blurRadius: 16)]
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [a, b],
                    ),
                  ),
                  child: Icon(option.icon, color: Colors.white, size: 19),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    option.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: onSurface,
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle_rounded, color: a, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Fondo común de las vistas previas: un "teléfono" con degradado.

class _PreviewStage extends StatelessWidget {
  const _PreviewStage({required this.child, this.colors});

  final Widget child;
  final List<Color>? colors;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors ??
              [
                Color.lerp(accent, Colors.black, 0.35)!,
                const Color(0xFF0E0E14),
              ],
        ),
      ),
      child: child,
    );
  }
}

/// Portada de ejemplo (degradado con una nota) para las vistas previas.
class GhostSampleCover extends StatelessWidget {
  const GhostSampleCover({this.radius = 14, super.key});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              const Color(0xFFFF8A65),
              Color.lerp(accent, const Color(0xFF7C4DFF), 0.5)!,
              const Color(0xFF1A237E),
            ],
          ),
        ),
        child: const Center(
          child: Icon(Icons.music_note_rounded, color: Colors.white70),
        ),
      ),
    );
  }
}

Widget _bar(double width, {double height = 8, double alpha = 0.85}) =>
    Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(height),
      ),
    );

// ---------------------------------------------------------------------------
// Estilo de portada del reproductor.

class GhostArtworkStylePreview extends StatelessWidget {
  const GhostArtworkStylePreview({required this.expanded, super.key});

  final bool expanded;

  @override
  Widget build(BuildContext context) {
    return _PreviewStage(
      child: Center(
        child: AspectRatio(
          aspectRatio: 9 / 15,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF0B0B10),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white24, width: 2),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (expanded)
                  const AspectRatio(
                    aspectRatio: 1,
                    child: GhostSampleCover(radius: 0),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.fromLTRB(14, 18, 14, 0),
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: GhostSampleCover(radius: 12),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _bar(70, height: 7),
                      const SizedBox(height: 5),
                      _bar(44, height: 5, alpha: 0.5),
                      const SizedBox(height: 10),
                      _bar(double.infinity, height: 3, alpha: 0.35),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          for (final size in const [8.0, 16.0, 8.0])
                            Container(
                              width: size,
                              height: size,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Mini reproductor (estilo y fondo).

enum GhostMiniPreviewShape { bar, capsule, floating }

enum GhostMiniPreviewFill { accent, artwork, transparent, glass }

class GhostMiniPlayerPreview extends StatelessWidget {
  const GhostMiniPlayerPreview({
    required this.shape,
    required this.fill,
    super.key,
  });

  final GhostMiniPreviewShape shape;
  final GhostMiniPreviewFill fill;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final margin = switch (shape) {
      GhostMiniPreviewShape.bar => EdgeInsets.zero,
      GhostMiniPreviewShape.capsule => const EdgeInsets.fromLTRB(8, 0, 8, 8),
      GhostMiniPreviewShape.floating => const EdgeInsets.fromLTRB(20, 0, 20, 16),
    };
    final radius = switch (shape) {
      GhostMiniPreviewShape.bar => 0.0,
      GhostMiniPreviewShape.capsule => 30.0,
      GhostMiniPreviewShape.floating => 18.0,
    };
    final Decoration decoration = switch (fill) {
      GhostMiniPreviewFill.accent => BoxDecoration(
        color: Color.lerp(accent, Colors.black, 0.45),
        borderRadius: BorderRadius.circular(radius),
      ),
      GhostMiniPreviewFill.artwork => BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          colors: [Color(0xFFB4503A), Color(0xFF3D2C8D)],
        ),
      ),
      GhostMiniPreviewFill.transparent => BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(radius),
      ),
      GhostMiniPreviewFill.glass => BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
      ),
    };
    final circleArt = shape == GhostMiniPreviewShape.capsule;
    Widget bar = Container(
      height: 62,
      margin: margin,
      decoration: decoration,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 44,
            child: circleArt
                ? const ClipOval(child: GhostSampleCover(radius: 0))
                : const GhostSampleCover(radius: 10),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bar(96, height: 7),
                const SizedBox(height: 6),
                _bar(60, height: 5, alpha: 0.55),
              ],
            ),
          ),
          const Icon(Icons.pause_rounded, color: Colors.white),
          const SizedBox(width: 6),
          const Icon(Icons.skip_next_rounded, color: Colors.white70),
        ],
      ),
    );
    if (fill == GhostMiniPreviewFill.glass ||
        fill == GhostMiniPreviewFill.transparent) {
      bar = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: bar,
        ),
      );
      bar = Padding(padding: EdgeInsets.zero, child: bar);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // Contenido de la app detrás (para que se note la transparencia).
        _PreviewStage(
          colors: const [Color(0xFF2B1E5C), Color(0xFF0D0D12)],
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bar(120, height: 10),
                const SizedBox(height: 14),
                Row(
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      const Expanded(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: GhostSampleCover(radius: 12),
                        ),
                      ),
                      if (i < 2) const SizedBox(width: 10),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: shape == GhostMiniPreviewShape.bar ? 0 : 6,
          child: bar,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Efecto de la app (tarjetas con color, transparentes o de vidrio).

enum GhostSurfacePreviewKind { solid, transparent, glass }

class GhostSurfaceEffectPreview extends StatelessWidget {
  const GhostSurfaceEffectPreview({required this.kind, super.key});

  final GhostSurfacePreviewKind kind;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget card(int i) {
      final child = Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 34,
              child: GhostSampleCover(radius: 9),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _bar(80.0 + i * 14, height: 6),
                  const SizedBox(height: 5),
                  _bar(50, height: 4, alpha: 0.5),
                ],
              ),
            ),
          ],
        ),
      );
      return switch (kind) {
        GhostSurfacePreviewKind.solid => Container(
          decoration: BoxDecoration(
            color: Color.lerp(accent, const Color(0xFF15151C), 0.72),
            borderRadius: BorderRadius.circular(16),
          ),
          child: child,
        ),
        GhostSurfacePreviewKind.transparent => Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
          ),
          child: child,
        ),
        GhostSurfacePreviewKind.glass => ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: 0.22),
                    Colors.white.withValues(alpha: 0.06),
                  ],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
              ),
              child: child,
            ),
          ),
        ),
      };
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        const _PreviewStage(
          colors: [Color(0xFF0F0F16), Color(0xFF0F0F16)],
          child: SizedBox.expand(),
        ),
        // Manchas de color detrás para que se note el efecto.
        Positioned(
          left: -30,
          top: -20,
          child: _Blob(color: accent, size: 160),
        ),
        const Positioned(
          right: -20,
          bottom: -30,
          child: _Blob(color: Color(0xFFFF6E9C), size: 150),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 3; i++) ...[
                card(i),
                if (i < 2) const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Blob extends StatelessWidget {
  const _Blob({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color.withValues(alpha: 0.85), color.withValues(alpha: 0)],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Mostrar códec y calidad.

class GhostQualityTagPreview extends StatelessWidget {
  const GhostQualityTagPreview({required this.show, super.key});

  final bool show;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          colors: [Color(0xFF2A1F4F), Color(0xFF111118)],
        ),
      ),
      child: Row(
        children: [
          const SizedBox.square(
            dimension: 46,
            child: GhostSampleCover(radius: 10),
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
                        'Luna de Neón',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: show
                          ? Container(
                              key: const ValueKey('tag'),
                              margin: const EdgeInsets.only(left: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: const Color(0xFFFFC94D),
                                ),
                              ),
                              child: const Text(
                                'HI-RES',
                                style: TextStyle(
                                  color: Color(0xFFFFC94D),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(key: ValueKey('none')),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  show ? 'Ghost Waves · FLAC 24-bit' : 'Ghost Waves',
                  style: const TextStyle(color: Colors.white60, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Color de la app: gotas de dos tonos en vez de cuadritos.

class GhostAppColorPicker extends StatelessWidget {
  const GhostAppColorPicker({
    required this.colors,
    required this.selectedIndex,
    required this.labels,
    required this.onSelected,
    super.key,
  });

  /// Para cada color: (claro, oscuro).
  final List<(Color, Color)> colors;
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final selected = colors[selectedIndex.clamp(0, colors.length - 1)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Vista previa con el color elegido.
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          height: 92,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(selected.$1, Colors.black, 0.25)!,
                Color.lerp(selected.$2, Colors.black, 0.6)!,
              ],
            ),
          ),
          child: Row(
            children: [
              const SizedBox.square(
                dimension: 52,
                child: GhostSampleCover(radius: 12),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      labels[selectedIndex.clamp(0, labels.length - 1)],
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: 0.62,
                        minHeight: 4,
                        color: selected.$1,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected.$1,
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: selected.$1.computeLuminance() > 0.55
                      ? Colors.black
                      : Colors.white,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 14,
          children: [
            for (var i = 0; i < colors.length; i++)
              _ColorDrop(
                colors: colors[i],
                label: labels[i],
                selected: i == selectedIndex,
                onTap: () => onSelected(i),
                textColor: onSurface,
              ),
          ],
        ),
      ],
    );
  }
}

class _ColorDrop extends StatelessWidget {
  const _ColorDrop({
    required this.colors,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.textColor,
  });

  final (Color, Color) colors;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 58,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 50,
                height: 50,
                padding: EdgeInsets.all(selected ? 4 : 0),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? colors.$1 : Colors.transparent,
                    width: 2.5,
                  ),
                ),
                child: CustomPaint(painter: _DropPainter(colors)),
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: textColor.withValues(alpha: selected ? 1 : 0.6),
                  fontSize: 10.5,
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

/// Una gota partida en diagonal: mitad color claro, mitad oscuro, con brillo.
class _DropPainter extends CustomPainter {
  const _DropPainter(this.colors);

  final (Color, Color) colors;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = math.min(size.width, size.height) / 2;
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: radius)));
    canvas.drawRect(rect, Paint()..color = colors.$2);
    final half = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(half, Paint()..color = colors.$1);
    canvas.drawCircle(
      center.translate(-radius * 0.35, -radius * 0.35),
      radius * 0.45,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.55),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(
          Rect.fromCircle(
            center: center.translate(-radius * 0.35, -radius * 0.35),
            radius: radius * 0.45,
          ),
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DropPainter old) => old.colors != colors;
}
