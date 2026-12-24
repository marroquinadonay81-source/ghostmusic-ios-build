import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/performance/performance_guard.dart';
import '../../core/stability/crash_guard.dart';
import '../../services/phone_export/phone_music_exporter.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_launcher_icon.dart';
import 'ghost_my_theme.dart';
import 'ghost_profile.dart';
import '../sound/ghost_license.dart';
import '../themes/ghost_themes.dart';

/// Abre la pantalla de personalización.
Future<void> openGhostPersonalizePage(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostPersonalizePage()),
  );
}

class GhostPersonalizePage extends ConsumerStatefulWidget {
  const GhostPersonalizePage({super.key});

  @override
  ConsumerState<GhostPersonalizePage> createState() =>
      _GhostPersonalizePageState();
}

class _GhostPersonalizePageState extends ConsumerState<GhostPersonalizePage> {
  bool _exporting = false;
  String? _exportStatus;

  @override
  void initState() {
    super.initState();
    unawaited(PhoneMusicExporter.instance.load());
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickAvatarPhoto() async {
    try {
      final picked = await ref.read(ghostProfileProvider.notifier).pickPhoto();
      if (picked) _toast('¡Listo! Ese es tu nuevo ícono de GhostMusic.');
    } on Object catch (error) {
      CrashGuard.instance.record(error, null);
      _toast('No se pudo abrir la galería.');
    }
  }

  Future<void> _pinLauncherIcon() async {
    try {
      final result = await GhostLauncherIcon.pin(ref.read(ghostProfileProvider));
      switch (result) {
        case 'updated':
          _toast('Listo, el ícono de tu pantalla de inicio ya cambió.');
        case 'requested':
          _toast('Toca "Añadir" en el aviso del teléfono para ponerlo.');
        default:
          _toast('Tu teléfono no deja poner íconos así.');
      }
    } on Object catch (error) {
      CrashGuard.instance.record(error, null);
      _toast('No se pudo poner el ícono en la pantalla de inicio.');
    }
  }

  Future<void> _pickBackgroundPhoto() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 88,
      );
      if (picked == null) return;
      await ref
          .read(settingsControllerProvider.notifier)
          .setAppBackgroundPhoto(File(picked.path));
      _toast('Fondo aplicado.');
    } on Object catch (error) {
      CrashGuard.instance.record(error, null);
      _toast('No se pudo poner esa foto de fondo.');
    }
  }

  Future<void> _clearBackground() async {
    try {
      await ref.read(settingsControllerProvider.notifier).clearAppBackgroundPhoto();
      _toast('Fondo quitado.');
    } on Object {
      _toast('No se pudo quitar el fondo.');
    }
  }

  Future<void> _exportAll() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportStatus = 'Preparando…';
    });
    try {
      final tracks = await ref.read(libraryTracksProvider.future);
      final items = tracks
          .where((track) => !track.isExternal)
          .map(
            (track) =>
                (path: track.filePath, title: track.title, artist: track.artist),
          )
          .toList(growable: false);
      if (items.isEmpty) {
        setState(() => _exportStatus = 'Todavía no tienes canciones descargadas.');
        return;
      }
      final saved = await PhoneMusicExporter.instance.exportAll(
        items,
        onProgress: (done, total) {
          if (mounted) {
            setState(() => _exportStatus = 'Copiando $done de $total…');
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _exportStatus = saved == 0
            ? 'No se pudo copiar. Revisa el espacio del teléfono.'
            : '$saved canciones guardadas en ${PhoneMusicExporter.instance.friendlyFolder}';
      });
    } on Object catch (error) {
      CrashGuard.instance.record(error, null);
      if (mounted) setState(() => _exportStatus = 'Ocurrió un error al copiar.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _shareLog() async {
    final log = await CrashGuard.instance.readLog();
    if (log.trim().isEmpty) {
      _toast('No hay errores guardados. ¡Todo bien!');
      return;
    }
    final text = log.length > 12000 ? log.substring(log.length - 12000) : log;
    try {
      await SharePlus.instance.share(
        ShareParams(text: text, subject: 'Registro de errores de GhostMusic'),
      );
    } on Object {
      _toast('No se pudo compartir el registro.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final profile = ref.watch(ghostProfileProvider);
    final hasBackground = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.appBackgroundPath != null,
      ),
    );
    final exporter = PhoneMusicExporter.instance;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Personalizar'),
        centerTitle: false,
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          // ---------------- Tema visual ----------------
          _SectionTitle('Tema'),
          const SizedBox(height: 10),
          // GhostMusic: tu propio tema (colores e Inicio) para compartir.
          _GhostCard(
            children: [
              ListTile(
                leading: const Icon(Icons.brush_rounded),
                title: const Text('Mi tema'),
                subtitle: const Text(
                  'Creá tus colores, armá tu Inicio y compartilo con un código o QR',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => unawaited(openGhostMyThemePage(context)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const _ThemePicker(),
          const SizedBox(height: 8),
          ValueListenableBuilder<bool>(
            valueListenable: GhostVisualThemeNotifier.animations,
            builder: (context, enabled, _) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.auto_awesome_rounded),
              title: const Text('Animaciones del tema'),
              subtitle: const Text('Chispas, notas, brillos y burbujas en movimiento'),
              value: enabled,
              onChanged: GhostVisualThemeNotifier.setAnimations,
            ),
          ),
          const SizedBox(height: 20),

          // ---------------- Perfil ----------------
          Center(
            child: Column(
              children: [
                const SizedBox(height: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: colors.primary.withValues(alpha: 0.35),
                        blurRadius: 28,
                      ),
                    ],
                  ),
                  child: GhostAvatarView(profile: profile, size: 112),
                ),
                const SizedBox(height: 12),
                Text(
                  'Tu ícono de GhostMusic',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Se usa en toda la app, en Ghost AI y en tu pantalla de inicio',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _pickAvatarPhoto,
                  icon: const Icon(Icons.photo_library_rounded),
                  label: const Text('Foto de mi galería'),
                ),
              ),
              if (profile.hasPhoto) ...[
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Quitar foto',
                  onPressed: () =>
                      ref.read(ghostProfileProvider.notifier).clearPhoto(),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ],
          ),
          if (GhostLauncherIcon.available) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _pinLauncherIcon,
              icon: const Icon(Icons.add_to_home_screen_rounded),
              label: const Text('Poner este ícono en mi pantalla de inicio'),
            ),
          ],
          const SizedBox(height: 16),
          _SectionTitle('Íconos musicales'),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 86,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.78,
            ),
            itemCount: ghostMusicIcons.length + 1,
            itemBuilder: (context, index) {
              final iconIndex = index - 1;
              final selected =
                  !profile.hasPhoto && profile.iconIndex == iconIndex;
              final label = iconIndex < 0
                  ? 'Ghost'
                  : ghostMusicIcons[iconIndex].label;
              return InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () =>
                    ref.read(ghostProfileProvider.notifier).setIcon(iconIndex),
                child: Column(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? colors.primary : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                      child: GhostAvatarView(
                        profile: GhostProfile(iconIndex: iconIndex),
                        size: 54,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: selected
                            ? FontWeight.w800
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 24),

          // ---------------- Fondo ----------------
          _SectionTitle('Fondo de la app'),
          const SizedBox(height: 8),
          _GhostCard(
            children: [
              ListTile(
                leading: const Icon(Icons.wallpaper_rounded),
                title: const Text('Poner una foto de fondo'),
                subtitle: const Text('Usa cualquier foto de tu galería'),
                onTap: _pickBackgroundPhoto,
              ),
              if (hasBackground)
                ListTile(
                  leading: const Icon(Icons.hide_image_outlined),
                  title: const Text('Quitar foto de fondo'),
                  onTap: _clearBackground,
                ),
            ],
          ),
          const SizedBox(height: 24),

          // ---------------- Descargas ----------------
          if (exporter.supported) ...[
            _SectionTitle('Descargas en el teléfono'),
            const SizedBox(height: 8),
            _GhostCard(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: exporter.enabled,
                  builder: (context, enabled, _) => SwitchListTile(
                    secondary: const Icon(Icons.sd_storage_rounded),
                    title: const Text('Guardar en el almacenamiento'),
                    subtitle: Text(
                      'Cada canción que descargues se copia también a '
                      '${exporter.friendlyFolder}. Ojo: en HiFi / FLAC '
                      'cada canción pesa bastante.',
                    ),
                    value: enabled,
                    onChanged: exporter.setEnabled,
                  ),
                ),
                ListTile(
                  leading: _exporting
                      ? const SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        )
                      : const Icon(Icons.drive_folder_upload_rounded),
                  title: const Text('Copiar mis descargas ahora'),
                  subtitle: Text(
                    _exportStatus ??
                        'Pasa al teléfono las canciones que ya descargaste',
                  ),
                  onTap: _exporting ? null : _exportAll,
                ),
              ],
            ),
            const SizedBox(height: 24),
          ],

          // ---------------- Estabilidad ----------------
          _SectionTitle('Rendimiento y estabilidad'),
          const SizedBox(height: 8),
          _GhostCard(
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: PerformanceGuard.lite,
                builder: (context, lite, _) => SwitchListTile(
                  secondary: const Icon(Icons.bolt_rounded),
                  title: const Text('Modo ligero'),
                  subtitle: const Text(
                    'Apaga efectos pesados (cristal y desenfoques). '
                    'Úsalo si la app se cierra o va lenta.',
                  ),
                  value: lite,
                  onChanged: (value) => PerformanceGuard.setLite(value),
                ),
              ),
              ValueListenableBuilder<int>(
                valueListenable: CrashGuard.instance.uncleanExits,
                builder: (context, count, _) => ListTile(
                  leading: const Icon(Icons.health_and_safety_rounded),
                  title: const Text('Cierres inesperados detectados'),
                  subtitle: Text(
                    count == 0
                        ? 'Ninguno. Si llega a pasar, se activa el modo ligero solo.'
                        : '$count. Se activó el modo ligero para evitarlo.',
                  ),
                  trailing: count == 0
                      ? null
                      : TextButton(
                          onPressed: CrashGuard.instance.resetCounter,
                          child: const Text('Reiniciar'),
                        ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('Compartir registro de errores'),
                subtitle: const Text(
                  'Mándalo para revisar por qué se cerró la app',
                ),
                onTap: _shareLog,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.2,
      ),
    );
  }
}

class _GhostCard extends StatelessWidget {
  const _GhostCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.onSurface.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}


class _ThemePicker extends ConsumerWidget {
  const _ThemePicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(ghostVisualThemeProvider);
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720 ? 4 : 2;
        const gap = 12.0;
        final tileWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final theme in GhostVisualTheme.values)
              SizedBox(
                width: tileWidth,
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () async {
                    const proThemes = {
                      GhostVisualTheme.phantom,
                      GhostVisualTheme.comic,
                      GhostVisualTheme.pixel,
                      GhostVisualTheme.ghostBall,
                    };
                    if (proThemes.contains(theme)) {
                      final ok = await ensureGhostProUnlocked(
                        context,
                        featureName: 'Tema ${theme.label}',
                      );
                      if (!ok) return;
                    }
                    ref.read(ghostVisualThemeProvider.notifier).select(theme);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      color: colors.onSurface.withValues(alpha: 0.05),
                      border: Border.all(
                        color: selected == theme
                            ? colors.primary
                            : colors.onSurface.withValues(alpha: 0.10),
                        width: selected == theme ? 2.5 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: AspectRatio(
                            aspectRatio: 16 / 10,
                            child: theme.isActive
                                ? IgnorePointer(
                                    child: GhostThemeBackdrop(theme: theme),
                                  )
                                : DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          colors.primary.withValues(alpha: 0.5),
                                          colors.surface,
                                        ],
                                      ),
                                    ),
                                    child: const Center(
                                      child: Icon(Icons.blur_on_rounded, size: 34),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                theme.label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            if (selected == theme)
                              Icon(
                                Icons.check_circle_rounded,
                                color: colors.primary,
                                size: 20,
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          theme.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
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
