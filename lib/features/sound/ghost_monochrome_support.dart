// Apoyo a Monochrome: el sonido HiFi / FLAC de GhostMusic sale de los
// servidores de Monochrome, que son gratis de usar pero no de mantener.
// Como hace Mochy: a la canción número 15 del día con HiFi sale una vez
// (una sola vez por día) una tarjetita invitando a apoyarlos.
// Código propio de GhostMusic.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ghost_tv.dart';

class GhostMonochromeSupport {
  GhostMonochromeSupport._();

  static final GhostMonochromeSupport instance = GhostMonochromeSupport._();

  static const int songsPerDay = 15;
  static const String donateUrl = 'https://monochrome.st/donate';
  static const String siteUrl = 'https://monochrome.st';

  static const _dayKey = 'ghost_mono_support_day';
  static const _countKey = 'ghost_mono_support_count';
  static const _shownKey = 'ghost_mono_support_shown_day';

  /// Canciones ya contadas hoy (la misma canción no cuenta dos veces).
  final Set<String> _countedToday = <String>{};
  int _countedDay = -1;
  bool _showing = false;

  /// Hoy como número de día, en la hora del teléfono.
  static int _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day)
            .difference(DateTime(2020))
            .inDays;
  }

  /// Se llama cuando empieza a sonar una canción que viene de Monochrome.
  void countSong(String key) => unawaited(_count(key));

  Future<void> _count(String key) async {
    try {
      final day = _today();
      if (_countedDay != day) {
        _countedDay = day;
        _countedToday.clear();
      }
      if (!_countedToday.add(key)) return;
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_dayKey) == day
          ? prefs.getInt(_countKey) ?? 0
          : 0;
      final count = saved + 1;
      await prefs.setInt(_dayKey, day);
      await prefs.setInt(_countKey, count);
      if (count >= songsPerDay && prefs.getInt(_shownKey) != day) {
        await prefs.setInt(_shownKey, day);
        // Un ratito después, para no taparle el cambio de canción.
        Timer(const Duration(seconds: 4), show);
      }
    } catch (_) {
      // Sin preferencias guardadas: no pasa nada.
    }
  }

  /// Muestra la tarjeta (también se puede abrir a mano desde Fuentes de audio).
  void show() {
    if (_showing) return;
    final context = GhostTv.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    _showing = true;
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: const Color(0xFF14141B),
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => const _SupportSheet(),
      ).whenComplete(() => _showing = false),
    );
  }

  static Future<void> open(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
}

class _SupportSheet extends StatelessWidget {
  const _SupportSheet();

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF00E5A3);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.favorite_rounded, color: accent, size: 40),
          const SizedBox(height: 12),
          const Text(
            '¿Te está gustando cómo suena?',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'El sonido HiFi / FLAC que escuchás en GhostMusic viene de '
            'Monochrome. Usarlo es gratis, pero mantener sus servidores no. '
            'Si podés, echales la mano con una donación, que gracias a ellos '
            'esto suena así. Su página también está muy buena.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 14.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(
                GhostMonochromeSupport.open(GhostMonochromeSupport.donateUrl),
              );
            },
            icon: const Icon(Icons.volunteer_activism_rounded),
            label: const Text('Donar a Monochrome'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(
                GhostMonochromeSupport.open(GhostMonochromeSupport.siteUrl),
              );
            },
            child: const Text('Visitar su página'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'Ahora no',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
            ),
          ),
        ],
      ),
    );
  }
}
