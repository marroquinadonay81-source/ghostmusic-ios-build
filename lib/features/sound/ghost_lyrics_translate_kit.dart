// Traducción de la letra para los reproductores que dibujan su propia letra
// (Ghost, Ghost 2 y Constelación). Mismo botón flotante y misma traducción
// que la página de Letras de GhostMusic y liquid-music.
// Código propio de GhostMusic.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/lyrics/lyrics_translation_service.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_lyrics_translate.dart';
import 'ghost_sing.dart';
import 'ghost_sound.dart' show GhostSoundSettings;

/// ¿Está prendida la traducción?
bool ghostTranslateOn(WidgetRef ref) => ref.watch(
  settingsControllerProvider.select(
    (s) => s.value?.lyricsTranslationEnabled == true,
  ),
);

/// La traducción lista de la canción actual, o null si está apagada,
/// cargando o la letra ya está en ese idioma.
TranslatedLyricsView? ghostWatchTranslation(WidgetRef ref) {
  if (!ghostTranslateOn(ref)) return null;
  final result = ref.watch(currentLyricsTranslationProvider).asData?.value;
  if (result == null || result.alreadyInTargetLanguage) return null;
  return result;
}

/// Texto traducido de la línea [index] de la letra sincronizada.
String? ghostTranslatedLine(TranslatedLyricsView? view, int index) {
  if (view == null || index < 0 || index >= view.syncedLines.length) {
    return null;
  }
  final text = view.syncedLines[index].trim();
  return text.isEmpty ? null : text;
}

/// Prende o apaga la traducción y avisa si algo sale mal.
Future<void> ghostToggleTranslation(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  HapticFeedback.selectionClick();
  final strings = ref.read(appStringsProvider);
  await ref
      .read(settingsControllerProvider.notifier)
      .setLyricsTranslationEnabled(enabled);
  if (!enabled || !context.mounted) return;
  try {
    final result = await ref.read(currentLyricsTranslationProvider.future);
    if (!context.mounted) return;
    if (result?.alreadyInTargetLanguage == true) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(strings.lyricsAlreadyInAppLanguage)),
      );
    }
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(strings.lyricsTranslationError),
        action: SnackBarAction(
          label: strings.retry,
          onPressed: () {
            // La letra pudo cerrarse antes de tocar "Reintentar".
            if (!context.mounted) return;
            ref.invalidate(currentLyricsTranslationProvider);
          },
        ),
      ),
    );
  }
}

/// Botón flotante "Traducir" (y la banderita del idioma cuando está
/// prendido), igual al de la página de Letras.
class GhostTranslateFab extends ConsumerWidget {
  const GhostTranslateFab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ghostTranslateOn(ref);
    final doc = ref.watch(currentLyricsDocumentProvider);
    final canTranslate = doc != null && doc.hasContent && !doc.instrumental;
    final busy = on && ref.watch(currentLyricsTranslationProvider).isLoading;
    final strings = ref.watch(appStringsProvider);
    final appLanguage =
        ref.watch(settingsControllerProvider).value?.language.code ?? 'es';
    return ListenableBuilder(
      listenable: GhostSoundSettings.instance,
      builder: (context, _) {
        // Cantando se esconde "Traducir" para que quepa el deslizador.
        final singing = GhostSoundSettings.instance.karaoke;
        final showTranslate = !singing && (canTranslate || on);
        return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // "Cantar" como en Apple Music: micrófono, voz y cámara.
        const GhostSingFab(),
        if (showTranslate) const SizedBox(width: 8),
        if (showTranslate && on) ...[
          GhostTranslateLanguageButton(appLanguage: appLanguage),
          const SizedBox(width: 8),
        ],
        if (showTranslate)
        Tooltip(
          message: on
              ? strings.choose('Ver letra original', 'Show original lyrics')
              : strings.choose('Traducir letra', 'Translate lyrics'),
          child: GestureDetector(
            onTap: () => unawaited(ghostToggleTranslation(context, ref, !on)),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.14),
                border: Border.all(
                  color: Colors.white.withValues(alpha: on ? 0 : 0.2),
                ),
              ),
              alignment: Alignment.center,
              child: busy
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: on ? Colors.black87 : Colors.white,
                      ),
                    )
                  : Icon(
                      on ? Icons.g_translate : Icons.translate_rounded,
                      color: on ? Colors.black87 : Colors.white,
                      size: 22,
                    ),
            ),
          ),
        ),
      ],
        );
      },
    );
  }
}

/// Línea traducida que va debajo de la original.
class GhostTranslatedText extends StatelessWidget {
  const GhostTranslatedText(
    this.text, {
    this.fontSize = 16,
    this.opacity = 0.72,
    this.textAlign,
    super.key,
  });

  final String text;
  final double fontSize;
  final double opacity;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(
      text,
      textAlign: textAlign,
      style: TextStyle(
        color: Colors.white.withValues(alpha: opacity),
        fontSize: fontSize,
        height: 1.3,
        fontWeight: FontWeight.w600,
        fontStyle: FontStyle.italic,
      ),
    ),
  );
}
