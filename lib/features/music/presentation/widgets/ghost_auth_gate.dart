import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/app_strings.dart';
import '../providers/music_providers.dart';
import '../providers/youtube_music_auth_controller.dart';
import 'ghost_logo.dart';
import 'youtube_music_account_button.dart'
    show buildYouTubeMusicLoginPageForPlatform;
import 'youtube_music_login_disclosure_dialog.dart';

/// Abre el flujo oficial de inicio de sesión de YouTube Music / Google.
Future<void> openGhostYouTubeSignIn(
  BuildContext context,
  AppStrings strings,
) async {
  final accepted = await YouTubeMusicLoginDisclosureDialog.show(
    context,
    strings: strings,
  );
  if (!accepted || !context.mounted) return;
  final loginPage = buildYouTubeMusicLoginPageForPlatform(
    isWeb: kIsWeb,
    platform: defaultTargetPlatform,
  );
  await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (context) => loginPage,
      settings: const RouteSettings(name: 'youtube-music-login'),
    ),
  );
}

/// Pantalla que bloquea el contenido online hasta que el usuario inicie sesión.
/// Mientras tanto, la pestaña de Música Local (FLAC, HiFi, Opus, MP3) y el
/// estilo del reproductor en Ajustes siguen disponibles.
class GhostSignInRequiredView extends ConsumerStatefulWidget {
  const GhostSignInRequiredView({
    this.title = 'Iniciá sesión para continuar',
    this.subtitle =
        'Entrá con tu cuenta de Google para cargar música en Inicio, buscar canciones online e importar tus playlists.',
    this.bottomContentPadding = 0,
    super.key,
  });

  final String title;
  final String subtitle;
  final double bottomContentPadding;

  @override
  ConsumerState<GhostSignInRequiredView> createState() =>
      _GhostSignInRequiredViewState();
}

class _GhostSignInRequiredViewState
    extends ConsumerState<GhostSignInRequiredView> {
  bool _busy = false;

  Future<void> _signIn() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final strings = ref.read(appStringsProvider);
      await openGhostYouTubeSignIn(context, strings);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(youtubeMusicAuthControllerProvider);
    final isRestoring = auth.phase == YouTubeMusicAuthPhase.restoring;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark
        ? const Color(0xFF18181F)
        : colors.surfaceContainerHigh;

    return SafeArea(
      bottom: false,
      child: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            24,
            24,
            24,
            widget.bottomContentPadding + 32,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Container(
              padding: const EdgeInsets.all(26),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(cardColor, colors.primary, isDark ? 0.18 : 0.10)!,
                    cardColor,
                  ],
                ),
                border: Border.all(
                  color: colors.onSurface.withValues(alpha: 0.09),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.primary.withValues(alpha: 0.14),
                      border: Border.all(
                        color: colors.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const GhostLogo(size: 46),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    isRestoring ? 'Comprobando tu sesión…' : widget.title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    isRestoring
                        ? 'Un momento mientras verificamos tu cuenta.'
                        : widget.subtitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurface.withValues(alpha: 0.72),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: colors.onSurface.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.folder_special_rounded,
                          size: 20,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Sin iniciar sesión solo podés reproducir tu música local (FLAC, HiFi, Opus, MP3) y cambiar el estilo del reproductor.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurface.withValues(alpha: 0.72),
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton.icon(
                      onPressed: isRestoring || _busy ? null : _signIn,
                      icon: isRestoring || _busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const _GoogleMark(),
                      label: Text(
                        isRestoring
                            ? 'Comprobando cuenta…'
                            : 'Continuar con Google',
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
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

/// Tarjeta pequeña en Inicio cuando no hay cuenta: la cuenta de Google es
/// opcional. Se puede cerrar y no vuelve a salir.
class GhostSignInHint extends ConsumerStatefulWidget {
  const GhostSignInHint({super.key});

  @override
  ConsumerState<GhostSignInHint> createState() => _GhostSignInHintState();
}

class _GhostSignInHintState extends ConsumerState<GhostSignInHint> {
  static const _prefKey = 'ghost_signin_hint_hidden_v1';
  bool _hidden = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() => _hidden = prefs.getBool(_prefKey) ?? false);
      }
    });
  }

  Future<void> _dismiss() async {
    setState(() => _hidden = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, true);
  }

  Future<void> _signIn() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await openGhostYouTubeSignIn(context, ref.read(appStringsProvider));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: colors.primary.withValues(alpha: 0.10),
          border: Border.all(color: colors.primary.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            const _GoogleMark(),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Tu música, más tuya',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Opcional: entrá con Google para ver tus recomendaciones '
                    'y traer tus playlists.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurface.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: _busy ? null : _signIn,
              child: _busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Entrar'),
            ),
            IconButton(
              tooltip: 'Cerrar',
              visualDensity: VisualDensity.compact,
              onPressed: _dismiss,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

/// La "G" de Google en un circulito blanco.
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
      ),
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => const SweepGradient(
          colors: [
            Color(0xFF4285F4),
            Color(0xFF34A853),
            Color(0xFFFBBC05),
            Color(0xFFEA4335),
            Color(0xFF4285F4),
          ],
        ).createShader(bounds),
        child: const Text(
          'G',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w900,
            height: 1,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
