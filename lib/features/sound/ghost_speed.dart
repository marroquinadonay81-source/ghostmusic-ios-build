import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'ghost_sound.dart';

/// Computadora e iPhone (Android todavía no).
bool get ghostSpeedAvailable =>
    !kIsWeb &&
    (Platform.isWindows ||
        Platform.isLinux ||
        Platform.isMacOS ||
        Platform.isIOS);

bool get ghostSpeedDesktop =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

String ghostSpeedLabel(double rate) {
  final text = rate == rate.roundToDouble()
      ? rate.toStringAsFixed(0)
      : rate.toString().replaceFirst(RegExp(r'0+$'), '');
  return '${text}x';
}

/// Botón "1x" que abre las velocidades 0.5x – 2x.
class GhostSpeedButton extends StatelessWidget {
  const GhostSpeedButton({super.key, this.color, this.compact = false});

  final Color? color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!ghostSpeedAvailable) return const SizedBox.shrink();
    final settings = GhostSoundSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final rate = settings.effectiveRate;
        final fg = color ?? Theme.of(context).colorScheme.onSurface;
        final changed = rate != 1.0;
        return PopupMenuButton<double>(
          tooltip: 'Velocidad de la música',
          initialValue: rate,
          onSelected: settings.setPlaybackRate,
          itemBuilder: (context) => [
            for (final value in GhostSoundSettings.playbackRates)
              PopupMenuItem<double>(
                value: value,
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: value == rate
                          ? const Icon(Icons.check_rounded, size: 18)
                          : null,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      value == 1.0
                          ? '1x (normal)'
                          : ghostSpeedLabel(value),
                    ),
                  ],
                ),
              ),
          ],
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 10,
              vertical: compact ? 4 : 6,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: fg.withValues(alpha: changed ? 0.9 : 0.35),
              ),
              color: changed ? fg.withValues(alpha: 0.12) : Colors.transparent,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.speed_rounded, size: compact ? 15 : 17, color: fg),
                const SizedBox(width: 4),
                Text(
                  ghostSpeedLabel(rate),
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontSize: compact ? 12 : 13,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
