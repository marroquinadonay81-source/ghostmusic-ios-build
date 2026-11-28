// Temporizador para dormir (hoja reutilizable).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/presentation/providers/music_providers.dart';

/// Temporizador para dormir: la música se detiene sola.
Future<void> showGhostSleepTimer(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF111116),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        final timer = ref.watch(sleepTimerControllerProvider);
        final controller = ref.read(sleepTimerControllerProvider.notifier);
        final snapshot = ref.read(playerControllerProvider).value;
        final remainingSong = snapshot?.duration == null
            ? null
            : snapshot!.duration! - snapshot.position;
        Widget option(String label, Duration? d) => ListTile(
          leading: const Icon(Icons.timer_outlined, color: Colors.white70),
          title: Text(label, style: const TextStyle(color: Colors.white)),
          enabled: d != null && d > Duration.zero,
          onTap: d == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  controller.start(d);
                  Navigator.of(context).pop();
                },
        );
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    timer.isActive
                        ? 'Se apaga en ${timer.remaining.inMinutes} min'
                        : 'Temporizador para dormir',
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 6),
                option('15 minutos', const Duration(minutes: 15)),
                option('30 minutos', const Duration(minutes: 30)),
                option('45 minutos', const Duration(minutes: 45)),
                option('1 hora', const Duration(hours: 1)),
                option('Al terminar esta canción', remainingSong),
                if (timer.isActive)
                  ListTile(
                    leading: const Icon(Icons.close_rounded, color: Color(0xFFFF6B6B)),
                    title: const Text('Apagar temporizador', style: TextStyle(color: Color(0xFFFF6B6B))),
                    onTap: () {
                      controller.cancel();
                      Navigator.of(context).pop();
                    },
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
