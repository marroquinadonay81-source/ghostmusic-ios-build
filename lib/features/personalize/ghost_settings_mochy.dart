// Inicio de Ajustes de GhostMusic: cabecera de perfil con estado Premium/Gratis,
// buscador y cuadrícula 2×2 de tarjetas rectangulares con todas las funciones.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sound/ghost_license.dart';
import 'ghost_personalize_page.dart';
import 'ghost_profile.dart';
import 'ghost_settings_home.dart';

const _card = Color(0xFF15151B);

class GhostMochySettingsHome extends ConsumerStatefulWidget {
  const GhostMochySettingsHome({
    required this.items,
    required this.version,
    required this.onStats,
    required this.onAbout,
    required this.onImport,
    this.onAudioLab,
    this.extra,
    super.key,
  });

  final List<GhostSettingsItem> items;
  final String version;
  final VoidCallback onStats;
  final VoidCallback onAbout;
  final VoidCallback onImport;
  final VoidCallback? onAudioLab;

  /// Algo extra debajo de las tarjetas (por ejemplo la barra HiFi / Opus).
  final Widget? extra;

  @override
  ConsumerState<GhostMochySettingsHome> createState() =>
      _GhostMochySettingsHomeState();
}

class _GhostMochySettingsHomeState
    extends ConsumerState<GhostMochySettingsHome> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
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

  @override
  Widget build(BuildContext context) {
    final name = ref.watch(ghostProfileNameProvider);
    final stats = ref.watch(ghostListeningStatsProvider).value;
    final accent = Theme.of(context).colorScheme.primary;
    final q = _query.trim().toLowerCase();

    bool matches(String title, String subtitle, [String extra = '']) {
      if (q.isEmpty) return true;
      return '$title $subtitle $extra'.toLowerCase().contains(q);
    }

    final allCards = <GhostSettingsItem>[
      if (widget.onAudioLab != null &&
          matches(
            'Audio Lab',
            'Ecualizador, efectos y transiciones',
            'ecualizador sonido dsp',
          ))
        GhostSettingsItem(
          icon: Icons.graphic_eq_rounded,
          color: accent,
          title: 'Audio Lab',
          subtitle: 'Ecualizador, efectos y transiciones',
          onTap: widget.onAudioLab!,
        ),
      if (matches(
        'Importar playlists',
        'Spotify, Deezer, Apple Music',
        'importar texto',
      ))
        GhostSettingsItem(
          icon: Icons.playlist_add_check_rounded,
          color: const Color(0xFF1ED760),
          title: 'Importar playlists',
          subtitle: 'Spotify, Deezer, Apple Music',
          onTap: widget.onImport,
        ),
      for (final item in widget.items)
        if (matches(item.title, item.subtitle)) item,
      if (matches(
        'Estadísticas',
        stats == null
            ? 'Tiempo escuchado y top'
            : '${ghostFormatListening(stats.totalMs)} escuchados',
        'tiempo horas top artistas',
      ))
        GhostSettingsItem(
          icon: Icons.bar_chart_rounded,
          color: const Color(0xFF38BDF8),
          title: 'Estadísticas',
          subtitle: stats == null
              ? 'Tu historial y top'
              : '${ghostFormatListening(stats.totalMs)} escuchados',
          onTap: widget.onStats,
        ),
      if (matches(
        'Acerca de',
        'Versión ${widget.version}',
        'version info app licencia',
      ))
        GhostSettingsItem(
          icon: Icons.info_outline_rounded,
          color: const Color(0xFFA78BFA),
          title: 'Acerca de',
          subtitle: 'Versión ${widget.version}',
          onTap: widget.onAbout,
        ),
    ];

    final rows = <Widget>[];
    for (var i = 0; i < allCards.length; i += 2) {
      final left = allCards[i];
      final right = i + 1 < allCards.length ? allCards[i + 1] : null;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(
                child: _Entrance(
                  index: i,
                  child: _RectSettingCard(item: left),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: right != null
                    ? _Entrance(
                        index: i + 1,
                        child: _RectSettingCard(item: right),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Ajustes',
                style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.0,
                ),
              ),
            ),
            _Tappable(
              onTap: widget.onAbout,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'v${widget.version}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (q.isEmpty) ...[
          _ProfileStatusCard(
            name: name,
            accent: accent,
            totalMs: stats?.totalMs ?? 0,
            onEditName: () => _editName(name),
            onPersonalize: () => openGhostPersonalizePage(context),
            onStats: widget.onStats,
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _search,
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            hintText: 'Buscar en ajustes',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() {
                      _search.clear();
                      _query = '';
                    }),
                  ),
            filled: true,
            fillColor: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.06),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
        const SizedBox(height: 14),
        if (rows.isNotEmpty) ...rows,
        if (rows.isEmpty && q.isNotEmpty)
          const Padding(
            padding: EdgeInsets.all(30),
            child: Center(child: Text('No encontré ese ajuste')),
          ),
        if (q.isEmpty && widget.extra != null) ...[
          const SizedBox(height: 6),
          widget.extra!,
        ],
      ],
    );
  }
}

class _ProfileStatusCard extends StatelessWidget {
  const _ProfileStatusCard({
    required this.name,
    required this.accent,
    required this.totalMs,
    required this.onEditName,
    required this.onPersonalize,
    required this.onStats,
  });

  final String name;
  final Color accent;
  final int totalMs;
  final VoidCallback onEditName;
  final VoidCallback onPersonalize;
  final VoidCallback onStats;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: GhostLicenseService.instance,
      builder: (context, _) {
        final license = GhostLicenseService.instance;
        final isPremium = license.isPremium;
        final isEnforced = license.isEnforcedPlatform;
        final displayName = name.isEmpty ? 'Tu perfil' : name;
        const gold = Color(0xFFFFD54F);
        final borderColor = isPremium
            ? gold.withValues(alpha: 0.45)
            : Colors.white.withValues(alpha: 0.08);

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(
                  _card,
                  isPremium ? const Color(0xFFFFB300) : accent,
                  isPremium ? 0.22 : 0.20,
                )!,
                _card,
              ],
            ),
            border: Border.all(color: borderColor, width: 1.1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned(
                right: 12,
                top: -12,
                bottom: -12,
                width: 120,
                child: IgnorePointer(
                  child: CustomPaint(painter: _GhostLinePainter(accent)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _Tappable(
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
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: _card,
                              ),
                              child: const GhostAvatar(size: 58),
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
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 20,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: -0.4,
                                              ),
                                            )
                                          : Text(
                                              displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 20,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: -0.4,
                                              ),
                                            ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      Icons.edit_rounded,
                                      size: 14,
                                      color: Colors.white.withValues(
                                        alpha: 0.45,
                                      ),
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
                                  _Tappable(
                                    onTap: () {
                                      if (isEnforced) {
                                        showGhostLicenseDialog(context);
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isPremium
                                            ? gold.withValues(alpha: 0.2)
                                            : Colors.white.withValues(
                                                alpha: 0.1,
                                              ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: isPremium
                                              ? gold.withValues(alpha: 0.65)
                                              : Colors.white.withValues(
                                                  alpha: 0.18,
                                                ),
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
                                                ? gold
                                                : Colors.white70,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            isPremium
                                                ? 'PREMIUM'
                                                : 'PLAN GRATIS',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.5,
                                              color: isPremium
                                                  ? gold
                                                  : Colors.white70,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (!isPremium && isEnforced)
                                    _Tappable(
                                      onTap: () =>
                                          showGhostLicenseDialog(context),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: accent,
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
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
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _Tappable(
                            onTap: onStats,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.headphones_rounded,
                                    size: 15,
                                    color: Colors.white.withValues(alpha: 0.7),
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      totalMs > 0
                                          ? '${ghostFormatListening(totalMs)} escuchados'
                                          : 'Ver estadísticas',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white.withValues(
                                          alpha: 0.8,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _Tappable(
                          onTap: onPersonalize,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.face_retouching_natural_rounded,
                                  size: 15,
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Avatar',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white.withValues(alpha: 0.8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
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

class _RectSettingCard extends StatelessWidget {
  const _RectSettingCard({required this.item});

  final GhostSettingsItem item;

  @override
  Widget build(BuildContext context) {
    return _Tappable(
      onTap: item.onTap,
      child: Container(
        height: 114,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(_card, item.color, 0.14)!,
              _card,
            ],
          ),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.07),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: item.color.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(item.icon, color: item.color, size: 20),
                ),
                const Spacer(),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.35),
                ),
              ],
            ),
            const Spacer(),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 14.5,
                letterSpacing: -0.2,
              ),
            ),
            if (item.subtitle.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                item.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 11.5,
                  height: 1.2,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GhostLinePainter extends CustomPainter {
  _GhostLinePainter(this.accent);
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = Colors.white.withValues(alpha: 0.10);
    final w = size.width;
    final h = size.height;
    final body = Path()
      ..moveTo(w * 0.15, h * 0.9)
      ..lineTo(w * 0.15, h * 0.45)
      ..arcToPoint(
        Offset(w * 0.85, h * 0.45),
        radius: Radius.circular(w * 0.35),
      )
      ..lineTo(w * 0.85, h * 0.9);
    for (var i = 0; i < 4; i++) {
      final x0 = w * (0.85 - i * 0.175);
      body.quadraticBezierTo(
        x0 - w * 0.044,
        h * (i.isEven ? 0.8 : 0.98),
        x0 - w * 0.0875,
        h * 0.9,
      );
      body.quadraticBezierTo(
        x0 - w * 0.13,
        h * (i.isEven ? 0.98 : 0.8),
        x0 - w * 0.175,
        h * 0.9,
      );
    }
    canvas.drawPath(body, p);
    canvas.drawCircle(Offset(w * 0.38, h * 0.45), w * 0.05, p);
    canvas.drawCircle(Offset(w * 0.62, h * 0.45), w * 0.05, p);
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(w * 0.5, h * 0.42),
        width: w * 0.95,
        height: h * 0.6,
      ),
      math.pi * 1.05,
      math.pi * 0.9,
      false,
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _GhostLinePainter old) => old.accent != accent;
}

class _Tappable extends StatefulWidget {
  const _Tappable({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  @override
  State<_Tappable> createState() => _TappableState();
}

class _TappableState extends State<_Tappable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTapDown: (_) => setState(() => _down = true),
    onTapCancel: () => setState(() => _down = false),
    onTapUp: (_) => setState(() => _down = false),
    onTap: () {
      HapticFeedback.selectionClick();
      widget.onTap();
    },
    child: AnimatedScale(
      scale: _down ? 0.97 : 1,
      duration: const Duration(milliseconds: 120),
      child: widget.child,
    ),
  );
}

class _Entrance extends StatelessWidget {
  const _Entrance({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = Duration(milliseconds: 280 + math.min(index, 10) * 35);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: d,
      curve: Curves.easeOutCubic,
      builder: (context, t, c) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 12), child: c),
      ),
      child: child,
    );
  }
}
