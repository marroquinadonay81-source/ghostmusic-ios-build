// Idioma al que se traduce la letra en GhostMusic (antes solo el de la app).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/lyrics/ghost_translation_engines.dart';
import 'ghost_translate_engines_page.dart';

class GhostTranslateLanguage {
  const GhostTranslateLanguage(this.code, this.label, this.flag);

  final String code;
  final String label;
  final String flag;
}

const ghostTranslateLanguages = <GhostTranslateLanguage>[
  GhostTranslateLanguage('es', 'Español', '🇪🇸'),
  GhostTranslateLanguage('en', 'Inglés', '🇺🇸'),
  GhostTranslateLanguage('pt', 'Portugués', '🇧🇷'),
  GhostTranslateLanguage('fr', 'Francés', '🇫🇷'),
  GhostTranslateLanguage('it', 'Italiano', '🇮🇹'),
  GhostTranslateLanguage('de', 'Alemán', '🇩🇪'),
  GhostTranslateLanguage('ja', 'Japonés', '🇯🇵'),
  GhostTranslateLanguage('ko', 'Coreano', '🇰🇷'),
  GhostTranslateLanguage('zh-CN', 'Chino', '🇨🇳'),
  GhostTranslateLanguage('ru', 'Ruso', '🇷🇺'),
  GhostTranslateLanguage('ar', 'Árabe', '🇸🇦'),
  GhostTranslateLanguage('hi', 'Hindi', '🇮🇳'),
  GhostTranslateLanguage('tr', 'Turco', '🇹🇷'),
  GhostTranslateLanguage('nl', 'Neerlandés', '🇳🇱'),
  GhostTranslateLanguage('pl', 'Polaco', '🇵🇱'),
  GhostTranslateLanguage('id', 'Indonesio', '🇮🇩'),
  GhostTranslateLanguage('tl', 'Filipino', '🇵🇭'),
  GhostTranslateLanguage('vi', 'Vietnamita', '🇻🇳'),
  GhostTranslateLanguage('th', 'Tailandés', '🇹🇭'),
];

class GhostTranslateTarget extends ChangeNotifier {
  GhostTranslateTarget._();

  static final GhostTranslateTarget instance = GhostTranslateTarget._();
  static const _key = 'ghost_lyrics_translate_to_v1';

  /// null = el idioma de la app.
  String? code;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      code = prefs.getString(_key);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> set(String? value) async {
    code = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value == null) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, value);
      }
    } catch (_) {}
  }

  GhostTranslateLanguage? get language =>
      ghostTranslateLanguages.where((l) => l.code == code).firstOrNull;

  /// Idioma final: el elegido o el de la app.
  String resolve(String appLanguage) => code ?? appLanguage;
}

/// Botoncito con la bandera del idioma, al lado de "Traducir".
class GhostTranslateLanguageButton extends StatelessWidget {
  const GhostTranslateLanguageButton({required this.appLanguage, super.key});

  final String appLanguage;

  @override
  Widget build(BuildContext context) {
    final target = GhostTranslateTarget.instance;
    return ListenableBuilder(
      listenable: target,
      builder: (context, _) {
        final code = target.resolve(appLanguage);
        final lang = ghostTranslateLanguages.where((l) => l.code == code).firstOrNull;
        return GestureDetector(
          onTap: () => unawaited(showGhostTranslateLanguageSheet(context, appLanguage)),
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              color: Colors.white.withValues(alpha: 0.12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(lang?.flag ?? '🌐', style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 4),
                Text(
                  code.split('-').first.toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
                ),
                const Icon(Icons.expand_more_rounded, color: Colors.white70, size: 18),
              ],
            ),
          ),
        );
      },
    );
  }
}

Future<void> showGhostTranslateLanguageSheet(BuildContext context, String appLanguage) {
  final target = GhostTranslateTarget.instance;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) {
      final bottom = MediaQuery.paddingOf(context).bottom;
      return ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            height: MediaQuery.sizeOf(context).height * 0.7,
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
            color: const Color(0xFF12121A).withValues(alpha: 0.93),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Traducir la letra a…',
                  style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                // Con qué se traduce: Google, DeepL o IA.
                ListenableBuilder(
                  listenable: GhostTranslationEngines.instance,
                  builder: (context, _) {
                    final engines = GhostTranslationEngines.instance;
                    unawaited(engines.load());
                    return Material(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(16),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        leading: const Icon(
                          Icons.auto_awesome_rounded,
                          color: Colors.white,
                        ),
                        title: const Text(
                          'Motor de traducción',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        subtitle: Text(
                          engines.ready
                              ? engines.engine.label
                              : '${engines.engine.label} · falta la llave '
                                    '(usando Google)',
                          style: const TextStyle(color: Colors.white70),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Colors.white70,
                        ),
                        onTap: () {
                          final navigator = Navigator.of(context);
                          navigator.pop();
                          unawaited(
                            navigator.push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    const GhostTranslateEnginesPage(),
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListenableBuilder(
                    listenable: target,
                    builder: (context, _) => GridView.count(
                      crossAxisCount: 2,
                      childAspectRatio: 3.2,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      children: [
                        _LangTile(
                          flag: '📱',
                          label: 'Idioma de la app',
                          selected: target.code == null,
                          onTap: () {
                            unawaited(target.set(null));
                            Navigator.of(context).maybePop();
                          },
                        ),
                        for (final l in ghostTranslateLanguages)
                          _LangTile(
                            flag: l.flag,
                            label: l.label,
                            selected: target.code == l.code,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(target.set(l.code));
                              Navigator.of(context).maybePop();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _LangTile extends StatelessWidget {
  const _LangTile({
    required this.flag,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String flag;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: selected
              ? const LinearGradient(colors: [Color(0xFF4285F4), Color(0xFF34A853)])
              : null,
          color: selected ? null : Colors.white.withValues(alpha: 0.06),
        ),
        child: Row(
          children: [
            Text(flag, style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
