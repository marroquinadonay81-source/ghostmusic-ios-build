// Ajustes de GhostMusic: cabecera de perfil con nombre y estado Premium/Gratis,
// buscador y cuadrícula 2×2 de tarjetas rectangulares con todas las funciones.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';

import '../sound/ghost_license.dart';
import 'ghost_personalize_page.dart';
import 'ghost_profile.dart';
import 'ghost_settings_home.dart';

/// Color base de las tarjetas de Ajustes.
Color ghostSetBubble(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark
      ? const Color(0xFF18181F)
      : theme.colorScheme.surfaceContainerHigh;
}

Color _selectedBubble(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF2C2C30)
    : Theme.of(context).colorScheme.surfaceContainerHighest;

/// Qué dibujo lleva cada tarjeta.
enum GhostSetDoodle {
  waves,
  play,
  sparkle,
  palette,
  notes,
  cloud,
  link,
  lock,
  gear,
  people,
  chart,
  info,
  box,
}

class GhostSettingsCategory {
  const GhostSettingsCategory({
    required this.icon,
    required this.colors,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.doodle = GhostSetDoodle.waves,
    this.keywords = '',
  });

  final IconData icon;
  final (Color, Color) colors;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final GhostSetDoodle doodle;

  /// Palabras extra para el buscador (por ejemplo "crossfade ecualizador").
  final String keywords;
}

/// Pantalla principal de Ajustes: Perfil + Premium/Gratis y tarjetas 2×2.
/// Botoncito discreto para apoyar GhostMusic en Ko-fi (debajo del perfil).
class _GhostSupportPill extends StatelessWidget {
  const _GhostSupportPill();

  Future<void> _open(BuildContext context) async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(AppConstants.supportDevelopmentUrl),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
    if (!opened && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('No se pudo abrir ko-fi.com/ghostmusic')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('settings-support-kofi'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => _open(context),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: const Color(0xFFFF5E5B).withValues(alpha: 0.10),
            border: Border.all(
              color: const Color(0xFFFF5E5B).withValues(alpha: 0.28),
            ),
          ),
          child: Row(
            children: [
              const Text('☕', style: TextStyle(fontSize: 16)),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Apoyá GhostMusic',
                        style: TextStyle(
                          color: onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextSpan(
                        text: '  ·  Invitame un café',
                        style: TextStyle(
                          color: onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              Icon(
                Icons.open_in_new_rounded,
                size: 16,
                color: onSurface.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GhostSettingsRootView extends ConsumerStatefulWidget {
  const GhostSettingsRootView({
    required this.categories,
    required this.recommended,
    required this.version,
    this.nested = const [],
    super.key,
  });

  final List<GhostSettingsCategory> categories;

  /// Lo que vive dentro de otra tarjeta: solo sale al buscar.
  final List<GhostSettingsCategory> nested;
  final List<GhostSettingsCategory> recommended;
  final String version;

  @override
  ConsumerState<GhostSettingsRootView> createState() =>
      _GhostSettingsRootViewState();
}

class _GhostSettingsRootViewState extends ConsumerState<GhostSettingsRootView>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  final _focus = FocusNode();
  String _query = '';
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  )..forward();

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    _entrance.dispose();
    super.dispose();
  }

  Future<void> _editName(String current) async {
    final controller = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tu nombre'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'Cómo querés que te diga',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null && mounted) {
      await ref.read(ghostProfileNameProvider.notifier).set(value);
    }
  }

  Widget _staggered(int index, Widget child) {
    final start = math.min(0.55, index * 0.045);
    final animation = CurvedAnimation(
      parent: _entrance,
      curve: Interval(
        start,
        math.min(1, start + 0.42),
        curve: Curves.easeOutCubic,
      ),
    );
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) => Opacity(
        opacity: animation.value,
        child: Transform.translate(
          offset: Offset(0, (1 - animation.value) * 14),
          child: child,
        ),
      ),
    );
  }

  List<Widget> _buildGridRows(
    List<GhostSettingsCategory> items, {
    required bool animate,
  }) {
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += 2) {
      final left = items[i];
      final right = i + 1 < items.length ? items[i + 1] : null;
      final leftCard = _GhostRectCategoryCard(category: left);
      final rightCard = right != null
          ? _GhostRectCategoryCard(category: right)
          : const SizedBox.shrink();
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(child: animate ? _staggered(i + 1, leftCard) : leftCard),
              const SizedBox(width: 10),
              Expanded(
                child: right != null
                    ? (animate ? _staggered(i + 2, rightCard) : rightCard)
                    : rightCard,
              ),
            ],
          ),
        ),
      );
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final name = ref.watch(ghostProfileNameProvider);
    final stats = ref.watch(ghostListeningStatsProvider).value;
    final q = _query.trim().toLowerCase();
    final searching = q.isNotEmpty;
    final results = searching
        ? [...widget.nested, ...widget.categories]
              .where(
                (c) => '${c.title} ${c.subtitle} ${c.keywords}'
                    .toLowerCase()
                    .contains(q),
              )
              .toList(growable: false)
        : const <GhostSettingsCategory>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Logo y título "Ajustes" arriba + versión a la derecha.
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const GhostAppLogo(size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Ajustes',
                  key: const ValueKey('settings-tab-title'),
                  style: TextStyle(
                    color: onSurface,
                    fontSize: 30,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: onSurface.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'v${widget.version}',
                  style: TextStyle(
                    color: onSurface.withValues(alpha: 0.65),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        // Tarjeta de perfil: nombre de usuario + estado PREMIUM / PLAN GRATIS.
        if (!searching) ...[
          _staggered(
            0,
            _GhostProfileStatusCard(
              name: name,
              totalMs: stats?.totalMs ?? 0,
              onEditName: () => _editName(name),
              onPersonalize: () => openGhostPersonalizePage(context),
            ),
          ),
          const SizedBox(height: 8),
          if (!AppConstants.appStoreEdition &&
              AppConstants.supportDevelopmentUrl.isNotEmpty) ...[
            _staggered(1, const _GhostSupportPill()),
            const SizedBox(height: 12),
          ] else
            const SizedBox(height: 4),
        ],
        // Buscador en forma de píldora.
        Container(
          height: 48,
          decoration: BoxDecoration(
            color: ghostSetBubble(context),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: onSurface.withValues(alpha: 0.07)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(
                Icons.search_rounded,
                color: onSurface.withValues(alpha: 0.55),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _search,
                  focusNode: _focus,
                  onChanged: (value) => setState(() => _query = value),
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: onSurface, fontSize: 15),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: 'Buscar en ajustes',
                    hintStyle: TextStyle(
                      color: onSurface.withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ),
              if (_query.isNotEmpty)
                GestureDetector(
                  onTap: () => setState(() {
                    _search.clear();
                    _query = '';
                  }),
                  child: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: onSurface.withValues(alpha: 0.7),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Cuadrícula 2×2 de tarjetas rectangulares (2 arriba, 2 abajo).
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          child: searching
              ? Column(
                  key: const ValueKey('settings-search-results'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (results.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 16,
                        ),
                        child: Text(
                          'Nada coincide con "$_query"',
                          style: TextStyle(
                            color: onSurface.withValues(alpha: 0.6),
                            fontSize: 15,
                          ),
                        ),
                      )
                    else
                      ..._buildGridRows(results, animate: false),
                  ],
                )
              : Column(
                  key: const ValueKey('settings-home'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ..._buildGridRows(widget.categories, animate: true),
                    const SizedBox(height: 6),
                    Center(
                      child: Text(
                        'GhostMusic ${widget.version}',
                        style: TextStyle(
                          color: onSurface.withValues(alpha: 0.38),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _GhostProfileStatusCard extends StatelessWidget {
  const _GhostProfileStatusCard({
    required this.name,
    required this.totalMs,
    required this.onEditName,
    required this.onPersonalize,
  });

  final String name;
  final int totalMs;
  final VoidCallback onEditName;
  final VoidCallback onPersonalize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final accent = theme.colorScheme.primary;
    final base = ghostSetBubble(context);

    return ListenableBuilder(
      listenable: GhostLicenseService.instance,
      builder: (context, _) {
        final license = GhostLicenseService.instance;
        final isPremium = license.isPremium;
        final isEnforced = license.isEnforcedPlatform;
        final displayName = name.isEmpty ? 'Tu perfil' : name;
        const gold = Color(0xFFFFD54F);
        final tint = isPremium ? const Color(0xFFFFB300) : accent;

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(base, tint, isDark ? 0.22 : 0.14)!,
                base,
              ],
            ),
            border: Border.all(
              color: isPremium
                  ? gold.withValues(alpha: 0.45)
                  : onSurface.withValues(alpha: 0.08),
              width: 1.1,
            ),
          ),
          child: Row(
            children: [
              GestureDetector(
                onTap: onPersonalize,
                child: Container(
                  padding: const EdgeInsets.all(2.8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: SweepGradient(
                      colors: isPremium
                          ? const [
                              Color(0xFFFFF176),
                              Color(0xFFFFB300),
                              Color(0xFFE65100),
                              Color(0xFFFFD54F),
                              Color(0xFFFFF176),
                            ]
                          : [
                              accent,
                              accent.withValues(alpha: 0.35),
                              accent,
                            ],
                    ),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: base,
                    ),
                    child: const GhostAvatar(size: 56),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: onEditName,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: isPremium
                                ? GhostGoldShimmerText(
                                    displayName,
                                    style: TextStyle(
                                      color: onSurface,
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                    ),
                                  )
                                : Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: onSurface,
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.edit_rounded,
                            size: 14,
                            color: onSurface.withValues(alpha: 0.45),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // Ya no se muestra la etiqueta PREMIUM (todo es
                        // gratis); el nombre dorado sí se queda.
                        if (!isPremium)
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: isEnforced
                              ? () => showGhostLicenseDialog(context)
                              : null,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isPremium
                                  ? gold.withValues(alpha: 0.2)
                                  : onSurface.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isPremium
                                    ? gold.withValues(alpha: 0.65)
                                    : onSurface.withValues(alpha: 0.16),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isPremium
                                      ? Icons.workspace_premium_rounded
                                      : Icons.lock_outline_rounded,
                                  size: 13,
                                  color: isPremium
                                      ? (isDark ? gold : const Color(0xFFB26A00))
                                      : onSurface.withValues(alpha: 0.72),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  isPremium ? 'PREMIUM' : 'PLAN GRATIS',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    color: isPremium
                                        ? (isDark
                                              ? gold
                                              : const Color(0xFFB26A00))
                                        : onSurface.withValues(alpha: 0.75),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!isPremium && isEnforced)
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => showGhostLicenseDialog(context),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.vpn_key_rounded,
                                    size: 12,
                                    color: Colors.white,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Activar código',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (totalMs > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${ghostFormatListening(totalMs)} escuchados',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Tarjeta rectangular para la cuadrícula 2×2 de Ajustes.
class _GhostRectCategoryCard extends StatefulWidget {
  const _GhostRectCategoryCard({required this.category});

  final GhostSettingsCategory category;

  @override
  State<_GhostRectCategoryCard> createState() => _GhostRectCategoryCardState();
}

class _GhostRectCategoryCardState extends State<_GhostRectCategoryCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final base = ghostSetBubble(context);

    return AnimatedScale(
      scale: _pressed ? 0.97 : 1,
      duration: const Duration(milliseconds: 120),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          height: 114,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(base, category.colors.$1, isDark ? 0.16 : 0.10)!,
                base,
              ],
            ),
            border: Border.all(
              color: onSurface.withValues(alpha: 0.08),
              width: 1,
            ),
          ),
          child: InkWell(
            onTap: category.onTap,
            onHighlightChanged: (value) => setState(() => _pressed = value),
            child: Stack(
              children: [
                Positioned(
                  right: -6,
                  top: 0,
                  bottom: 0,
                  width: 84,
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _DoodlePainter(
                        category.doodle,
                        category.colors.$1,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          GhostSetIconCircle(
                            icon: category.icon,
                            colors: category.colors,
                            size: 36,
                          ),
                          const Spacer(),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: onSurface.withValues(alpha: 0.35),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        category.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: onSurface,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                      if (category.subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          category.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: onSurface.withValues(alpha: 0.55),
                            fontSize: 11.2,
                            height: 1.2,
                          ),
                        ),
                      ],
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

/// Círculo de color con el ícono (degradado propio de cada apartado).
class GhostSetIconCircle extends StatelessWidget {
  const GhostSetIconCircle({
    required this.icon,
    required this.colors,
    this.size = 40,
    super.key,
  });

  final IconData icon;
  final (Color, Color) colors;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.$1, colors.$2],
        ),
      ),
      child: Icon(icon, color: Colors.white, size: size * 0.5),
    );
  }
}

/// Burbuja de apartado (se conserva por compatibilidad con vistas secundarias).
class GhostCategoryBubble extends StatefulWidget {
  const GhostCategoryBubble({
    required this.category,
    this.selected = false,
    super.key,
  });

  final GhostSettingsCategory category;
  final bool selected;

  @override
  State<GhostCategoryBubble> createState() => _GhostCategoryBubbleState();
}

class _GhostCategoryBubbleState extends State<GhostCategoryBubble> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return AnimatedScale(
      scale: _pressed ? 0.97 : 1,
      duration: const Duration(milliseconds: 120),
      child: Material(
        color: widget.selected
            ? _selectedBubble(context)
            : ghostSetBubble(context),
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: category.onTap,
          onHighlightChanged: (value) => setState(() => _pressed = value),
          child: SizedBox(
            height: 64,
            child: Stack(
              children: [
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 120,
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _DoodlePainter(
                        category.doodle,
                        category.colors.$1,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      GhostSetIconCircle(
                        icon: category.icon,
                        colors: category.colors,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              category.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: onSurface,
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (category.subtitle.isNotEmpty)
                              Text(
                                category.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: onSurface.withValues(alpha: 0.5),
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: onSurface.withValues(alpha: 0.4),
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

class _DoodlePainter extends CustomPainter {
  const _DoodlePainter(this.doodle, this.color);

  final GhostSetDoodle doodle;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = color.withValues(alpha: 0.09);
    final w = size.width;
    final h = size.height;
    switch (doodle) {
      case GhostSetDoodle.waves:
        for (var line = 0; line < 3; line++) {
          final path = Path();
          for (var x = 0.0; x <= w; x += 4) {
            final y =
                h * (0.3 + line * 0.2) +
                math.sin(x / w * math.pi * 3 + line) * 5;
            x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
          }
          canvas.drawPath(path, stroke);
        }
      case GhostSetDoodle.play:
        final path = Path()
          ..moveTo(w * 0.5, h * 0.2)
          ..lineTo(w * 0.85, h * 0.5)
          ..lineTo(w * 0.5, h * 0.8)
          ..close();
        canvas.drawPath(path, fill);
        canvas.drawCircle(Offset(w * 0.65, h * 0.5), h * 0.34, stroke);
      case GhostSetDoodle.sparkle:
        for (final (dx, dy, r) in const [
          (0.45, 0.3, 6.0),
          (0.75, 0.6, 9.0),
          (0.9, 0.22, 4.5),
        ]) {
          final c = Offset(w * dx, h * dy);
          canvas.drawLine(c.translate(-r, 0), c.translate(r, 0), stroke);
          canvas.drawLine(c.translate(0, -r), c.translate(0, r), stroke);
        }
      case GhostSetDoodle.palette:
        for (final (dx, dy, r) in const [
          (0.5, 0.35, 7.0),
          (0.7, 0.62, 9.0),
          (0.88, 0.3, 6.0),
        ]) {
          canvas.drawCircle(Offset(w * dx, h * dy), r, fill);
        }
      case GhostSetDoodle.notes:
        void note(double x, double y) {
          canvas.drawOval(
            Rect.fromCenter(center: Offset(x, y), width: 9, height: 6),
            fill,
          );
          canvas.drawLine(Offset(x + 4, y), Offset(x + 4, y - 16), stroke);
        }
        note(w * 0.5, h * 0.7);
        note(w * 0.8, h * 0.55);
      case GhostSetDoodle.cloud:
        canvas.drawCircle(Offset(w * 0.6, h * 0.55), 11, fill);
        canvas.drawCircle(Offset(w * 0.75, h * 0.45), 14, fill);
        canvas.drawCircle(Offset(w * 0.9, h * 0.58), 10, fill);
      case GhostSetDoodle.link:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.4, h * 0.35, 26, 14),
            const Radius.circular(7),
          ),
          stroke,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.56, h * 0.45, 26, 14),
            const Radius.circular(7),
          ),
          stroke,
        );
      case GhostSetDoodle.lock:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.56, h * 0.45, 24, 18),
            const Radius.circular(5),
          ),
          fill,
        );
        canvas.drawArc(
          Rect.fromLTWH(w * 0.56 + 4, h * 0.27, 15, 16),
          math.pi,
          math.pi,
          false,
          stroke,
        );
      case GhostSetDoodle.gear:
        final c = Offset(w * 0.72, h * 0.5);
        canvas.drawCircle(c, 8, stroke);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          canvas.drawLine(
            c + Offset(math.cos(a), math.sin(a)) * 11,
            c + Offset(math.cos(a), math.sin(a)) * 15,
            stroke,
          );
        }
      case GhostSetDoodle.people:
        canvas.drawCircle(Offset(w * 0.58, h * 0.38), 6, fill);
        canvas.drawCircle(Offset(w * 0.78, h * 0.38), 6, fill);
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(w * 0.58, h * 0.74),
            width: 20,
            height: 16,
          ),
          math.pi,
          math.pi,
          false,
          stroke,
        );
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(w * 0.78, h * 0.74),
            width: 20,
            height: 16,
          ),
          math.pi,
          math.pi,
          false,
          stroke,
        );
      case GhostSetDoodle.chart:
        for (final (i, v) in const [0.4, 0.7, 0.5, 0.9].indexed) {
          final x = w * 0.4 + i * 12;
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, h * (0.85 - v * 0.55), 8, h * v * 0.55),
              const Radius.circular(3),
            ),
            fill,
          );
        }
      case GhostSetDoodle.info:
        canvas.drawCircle(Offset(w * 0.72, h * 0.5), 14, stroke);
        canvas.drawCircle(
          Offset(w * 0.72, h * 0.4),
          2,
          fill..color = color.withValues(alpha: 0.25),
        );
      case GhostSetDoodle.box:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.52, h * 0.3, 28, 24),
            const Radius.circular(6),
          ),
          stroke,
        );
        canvas.drawLine(
          Offset(w * 0.52, h * 0.3 + 8),
          Offset(w * 0.52 + 28, h * 0.3 + 8),
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_DoodlePainter old) =>
      old.doodle != doodle || old.color != color;
}

/// Título de un grupo dentro de una página de Ajustes.
class GhostSetSectionTitle extends StatelessWidget {
  const GhostSetSectionTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
      child: Text(
        title,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
