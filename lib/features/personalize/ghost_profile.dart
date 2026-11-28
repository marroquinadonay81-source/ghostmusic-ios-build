import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ghost_launcher_icon.dart';

/// Fantasmita original de GhostMusic.
const String ghostDefaultIconAsset = 'assets/icons/ghost_icon.png';

/// Ícono musical que el usuario puede usar como foto de perfil.
class GhostMusicIcon {
  const GhostMusicIcon(
    this.icon,
    this.label,
    this.start,
    this.end, {
    this.asset,
  });

  final IconData icon;
  final String label;
  final Color start;
  final Color end;

  /// Imagen propia en vez de un ícono dibujado.
  final String? asset;
}

const List<GhostMusicIcon> ghostMusicIcons = <GhostMusicIcon>[
  GhostMusicIcon(
    Icons.headphones_rounded,
    'Audífonos',
    Color(0xFF8B6CFF),
    Color(0xFF4B2FD3),
  ),
  GhostMusicIcon(
    Icons.music_note_rounded,
    'Nota',
    Color(0xFF1ED760),
    Color(0xFF0E7A37),
  ),
  GhostMusicIcon(
    Icons.mic_external_on_rounded,
    'Micrófono',
    Color(0xFFFF5E7E),
    Color(0xFFB0164A),
  ),
  GhostMusicIcon(
    Icons.piano_rounded,
    'Piano',
    Color(0xFF6E7BFF),
    Color(0xFF26308F),
  ),
  GhostMusicIcon(
    Icons.album_rounded,
    'Vinilo',
    Color(0xFF3A3A3A),
    Color(0xFF0D0D0D),
  ),
  GhostMusicIcon(
    Icons.graphic_eq_rounded,
    'Ecualizador',
    Color(0xFF00C6FF),
    Color(0xFF0060B8),
  ),
  GhostMusicIcon(
    Icons.speaker_rounded,
    'Bocina',
    Color(0xFFFF9F1C),
    Color(0xFFB85C00),
  ),
  GhostMusicIcon(
    Icons.radio_rounded,
    'Radio',
    Color(0xFFE4B363),
    Color(0xFF8A5A12),
  ),
  GhostMusicIcon(
    Icons.queue_music_rounded,
    'Playlist',
    Color(0xFF9D4EDD),
    Color(0xFF5A189A),
  ),
  GhostMusicIcon(
    Icons.nightlife_rounded,
    'Fiesta',
    Color(0xFFFF4D9D),
    Color(0xFF7A1FA2),
  ),
  GhostMusicIcon(
    Icons.surround_sound_rounded,
    'Sonido',
    Color(0xFF2EC4B6),
    Color(0xFF0B6E66),
  ),
  GhostMusicIcon(
    Icons.library_music_rounded,
    'Biblioteca',
    Color(0xFFFF6B35),
    Color(0xFFA2310C),
  ),
  GhostMusicIcon(
    Icons.lyrics_rounded,
    'Letras',
    Color(0xFF90E0EF),
    Color(0xFF2A6F97),
  ),
  GhostMusicIcon(
    Icons.celebration_rounded,
    'Celebración',
    Color(0xFFFFD60A),
    Color(0xFFC08A00),
  ),
  GhostMusicIcon(
    Icons.equalizer_rounded,
    'Barras',
    Color(0xFFEF233C),
    Color(0xFF8D0801),
  ),
  GhostMusicIcon(
    Icons.campaign_rounded,
    'Megáfono',
    Color(0xFF57CC99),
    Color(0xFF1B6B47),
  ),
  GhostMusicIcon(
    Icons.local_fire_department_rounded,
    'Calavera',
    Color(0xFFFF6A00),
    Color(0xFF1A0D06),
    asset: 'assets/themes/skull.png',
  ),
  GhostMusicIcon(
    Icons.headphones_rounded,
    'Fantasma DJ',
    Color(0xFFFF9A6B),
    Color(0xFFF56E4A),
    asset: ghostDefaultIconAsset,
  ),
];

@immutable
class GhostProfile {
  const GhostProfile({this.iconIndex = -1, this.photoPath});

  /// -1 = el fantasmita de GhostMusic.
  final int iconIndex;
  final String? photoPath;

  bool get hasPhoto => photoPath != null;

  /// true si el usuario cambió el fantasmita por otro ícono o una foto.
  bool get isCustom => hasPhoto || musicIcon != null;

  GhostMusicIcon? get musicIcon =>
      iconIndex >= 0 && iconIndex < ghostMusicIcons.length
      ? ghostMusicIcons[iconIndex]
      : null;
}

final ghostProfileProvider = NotifierProvider<GhostProfileNotifier, GhostProfile>(
  GhostProfileNotifier.new,
);

class GhostProfileNotifier extends Notifier<GhostProfile> {
  static const _iconKey = 'ghost_profile_icon_v1';
  static const _photoKey = 'ghost_profile_photo_v1';

  @override
  GhostProfile build() {
    Future<void>.microtask(_load);
    return const GhostProfile();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final icon = prefs.getInt(_iconKey) ?? -1;
      var photo = prefs.getString(_photoKey);
      if (photo != null && !await File(photo).exists()) photo = null;
      if (!ref.mounted) return;
      state = GhostProfile(iconIndex: icon, photoPath: photo);
      if (state.isCustom) {
        unawaited(GhostLauncherIcon.updateDesktopIcon(state));
      }
    } on Object {
      // Se queda con el perfil por defecto.
    }
  }

  Future<void> setIcon(int index) async {
    final old = state.photoPath;
    state = GhostProfile(iconIndex: index);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_iconKey, index);
      await prefs.remove(_photoKey);
    } on Object {
      // sin persistencia
    }
    await _deleteQuietly(old);
    await GhostLauncherIcon.updateIfPinned(state);
  }

  /// Abre la galería. Devuelve true si se eligió una foto.
  Future<bool> pickPhoto() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 640,
      maxHeight: 640,
      imageQuality: 86,
    );
    if (picked == null) return false;
    final directory = await getApplicationSupportDirectory();
    final target = p.join(
      directory.path,
      'ghost_avatar_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await File(picked.path).copy(target);
    final old = state.photoPath;
    state = GhostProfile(iconIndex: state.iconIndex, photoPath: target);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_photoKey, target);
    } on Object {
      // sin persistencia
    }
    if (old != target) await _deleteQuietly(old);
    await GhostLauncherIcon.updateIfPinned(state);
    return true;
  }

  Future<void> clearPhoto() async {
    final old = state.photoPath;
    state = GhostProfile(iconIndex: state.iconIndex);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_photoKey);
    } on Object {
      // sin persistencia
    }
    await _deleteQuietly(old);
    await GhostLauncherIcon.updateIfPinned(state);
  }

  Future<void> _deleteQuietly(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on Object {
      // nada
    }
  }
}

/// Avatar del usuario: su foto, un ícono musical o el fantasmita.
class GhostAvatar extends ConsumerWidget {
  const GhostAvatar({this.size = 34, this.onTap, super.key});

  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(ghostProfileProvider);
    return GhostAvatarView(profile: profile, size: size, onTap: onTap);
  }
}

class GhostAvatarView extends StatelessWidget {
  const GhostAvatarView({
    required this.profile,
    this.size = 34,
    this.onTap,
    super.key,
  });

  final GhostProfile profile;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Widget child;
    final photo = profile.photoPath;
    final icon = profile.musicIcon;
    if (photo != null) {
      child = Image.file(
        File(photo),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * 3).round(),
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _ghost(),
      );
    } else if (icon != null) {
      child = GhostMusicIconBadge(icon: icon, size: size);
    } else {
      child = _ghost();
    }
    final avatar = ClipOval(
      child: SizedBox.square(dimension: size, child: child),
    );
    if (onTap == null) return avatar;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: avatar,
    );
  }

  Widget _ghost() => Image.asset(
    ghostDefaultIconAsset,
    width: size,
    height: size,
    fit: BoxFit.cover,
  );
}

class GhostMusicIconBadge extends StatelessWidget {
  const GhostMusicIconBadge({required this.icon, this.size = 48, super.key});

  final GhostMusicIcon icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final asset = icon.asset;
    if (asset != null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [icon.start, icon.end],
          ),
        ),
        child: Image.asset(
          asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 3).round(),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [icon.start, icon.end],
        ),
      ),
      child: SizedBox.square(
        dimension: size,
        child: Icon(icon.icon, color: Colors.white, size: size * 0.54),
      ),
    );
  }
}

/// Logo de GhostMusic: el ícono que eligió el usuario o, si no eligió
/// ninguno, el fantasmita (o la imagen que se pase en [fallbackAsset]).
class GhostAppLogo extends ConsumerWidget {
  const GhostAppLogo({
    this.size = 40,
    this.fallbackAsset,
    this.circle = true,
    super.key,
  });

  final double size;
  final String? fallbackAsset;
  final bool circle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(ghostProfileProvider);
    if (profile.isCustom) {
      return GhostAvatarView(profile: profile, size: size);
    }
    final image = Image.asset(
      fallbackAsset ?? ghostDefaultIconAsset,
      width: size,
      height: size,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
      isAntiAlias: true,
    );
    if (!circle) return image;
    return ClipOval(child: SizedBox.square(dimension: size, child: image));
  }
}
