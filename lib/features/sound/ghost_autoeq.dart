// AutoEQ de GhostMusic: elegís el modelo de tus audífonos y el ecualizador
// se ajusta solo para que suenen neutros y parejos.
//
// Los perfiles salen del proyecto AutoEq de Jaakko Pasanen (licencia MIT,
// assets/autoeq/LICENSE-AutoEq.txt): mediciones de oratory1990, crinacle,
// Rtings y otros, ya convertidas a las mismas 10 bandas del ecualizador de
// GhostMusic (32 Hz … 16 kHz). Funciona en iPhone, Android y PC.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ghost_audio_lab.dart';
import 'ghost_audio_route.dart';

enum GhostHeadphoneKind { inEar, overEar, earbud }

class GhostAutoEqProfile {
  const GhostAutoEqProfile(this.name, this.kind, this.preamp, this.gains);

  final String name;
  final GhostHeadphoneKind kind;
  final double preamp;
  final List<double> gains;

  String get kindLabel => switch (kind) {
    GhostHeadphoneKind.inEar => 'In-ear',
    GhostHeadphoneKind.overEar => 'Diadema',
    GhostHeadphoneKind.earbud => 'Earbud',
  };

  IconData get icon => switch (kind) {
    GhostHeadphoneKind.overEar => Icons.headphones_rounded,
    _ => Icons.earbuds_rounded,
  };
}

List<GhostAutoEqProfile> _parse(String raw) {
  final list = jsonDecode(raw) as List<dynamic>;
  final out = <GhostAutoEqProfile>[];
  for (final row in list) {
    if (row is! List || row.length < 13) continue;
    final kind = switch (row[1]) {
      'i' => GhostHeadphoneKind.inEar,
      'e' => GhostHeadphoneKind.earbud,
      _ => GhostHeadphoneKind.overEar,
    };
    out.add(
      GhostAutoEqProfile(
        row[0] as String,
        kind,
        (row[2] as num).toDouble(),
        [for (var i = 3; i < 13; i++) (row[i] as num).toDouble()],
      ),
    );
  }
  return out;
}

class GhostAutoEq {
  GhostAutoEq._();

  static List<GhostAutoEqProfile>? _cache;

  static Future<List<GhostAutoEqProfile>> profiles() async {
    final cached = _cache;
    if (cached != null) return cached;
    final raw = await rootBundle.loadString('assets/autoeq/autoeq.json');
    final parsed = await compute(_parse, raw);
    _cache = parsed;
    return parsed;
  }

  static String _norm(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  /// Busca el perfil de los audífonos conectados (por su nombre).
  static GhostAutoEqProfile? matchDevice(
    List<GhostAutoEqProfile> all,
    String deviceName,
  ) {
    final wanted = _norm(deviceName);
    if (wanted.length < 4) return null;
    GhostAutoEqProfile? best;
    var bestScore = 0;
    for (final p in all) {
      final name = _norm(p.name);
      var score = 0;
      if (name == wanted) {
        score = 1000;
      } else if (name.startsWith(wanted) || wanted.startsWith(name)) {
        score = 500 - (name.length - wanted.length).abs();
      } else if (name.contains(wanted) || wanted.contains(name)) {
        score = 200 - (name.length - wanted.length).abs();
      }
      if (score > bestScore) {
        bestScore = score;
        best = p;
      }
    }
    return bestScore > 0 ? best : null;
  }
}

// ---------------------------------------------------------------------------
// Pantalla
// ---------------------------------------------------------------------------

class GhostAutoEqPage extends StatefulWidget {
  const GhostAutoEqPage({super.key});

  @override
  State<GhostAutoEqPage> createState() => _GhostAutoEqPageState();
}

class _GhostAutoEqPageState extends State<GhostAutoEqPage> {
  List<GhostAutoEqProfile>? _all;
  String _query = '';
  GhostHeadphoneKind? _kind;
  String? _error;

  @override
  void initState() {
    super.initState();
    GhostAudioRouteMonitor.instance.ensureStarted();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final all = await GhostAutoEq.profiles();
      if (mounted) setState(() => _all = all);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  List<GhostAutoEqProfile> _filtered(List<GhostAutoEqProfile> all) {
    final words = _query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    return all
        .where((p) {
          if (_kind != null && p.kind != _kind) return false;
          if (words.isEmpty) return true;
          final name = p.name.toLowerCase();
          return words.every(name.contains);
        })
        .take(250)
        .toList();
  }

  void _apply(GhostAutoEqProfile profile) {
    GhostAudioLab.instance.applyAutoEq(
      profile.name,
      preamp: profile.preamp,
      gains: profile.gains,
    );
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('AutoEQ: ${profile.name} aplicado 🎧')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final lab = GhostAudioLab.instance;
    final all = _all;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0B12),
      body: ListenableBuilder(
        listenable: Listenable.merge([lab, GhostAudioRouteMonitor.instance]),
        builder: (context, _) {
          final current = lab.autoEqModel;
          final route = GhostAudioRouteMonitor.instance.current;
          final suggestion = all == null || !route.isExternal
              ? null
              : GhostAutoEq.matchDevice(all, route.deviceName);
          final items = all == null
              ? const <GhostAutoEqProfile>[]
              : _filtered(all);
          final currentProfile = all == null || current == null
              ? null
              : all.where((p) => p.name == current).firstOrNull;
          return CustomScrollView(
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor: const Color(0xFF0B0B12),
                foregroundColor: Colors.white,
                title: const Text(
                  'AutoEQ',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                  child: _HeroCard(
                    profile: currentProfile,
                    name: current,
                    onRemove: current == null ? null : lab.clearAutoEq,
                  ),
                ),
              ),
              if (suggestion != null && suggestion.name != current)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                    child: _SuggestionCard(
                      device: route.deviceName,
                      profile: suggestion,
                      onApply: () => _apply(suggestion),
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Buscá tus audífonos (ej. AirPods, Buds, Sony)',
                      hintStyle: const TextStyle(color: Colors.white38),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        color: Colors.white54,
                      ),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.06),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    children: [
                      for (final (label, kind) in const [
                        ('Todos', null),
                        ('In-ear', GhostHeadphoneKind.inEar),
                        ('Diadema', GhostHeadphoneKind.overEar),
                        ('Earbuds', GhostHeadphoneKind.earbud),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8, top: 4),
                          child: ChoiceChip(
                            label: Text(label),
                            selected: _kind == kind,
                            onSelected: (_) => setState(() => _kind = kind),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_error != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No se pudieron cargar los perfiles: $_error',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                )
              else if (all == null)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final profile = items[index];
                    final selected = profile.name == current;
                    return _ProfileTile(
                      profile: profile,
                      selected: selected,
                      onTap: () => _apply(profile),
                    );
                  },
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    18,
                    16,
                    18,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: Text(
                    all == null
                        ? ''
                        : '${all.length} audífonos medidos. Perfiles del '
                              'proyecto AutoEq (oratory1990, crinacle, Rtings '
                              'y más), licencia MIT.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white38, fontSize: 12),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.profile, required this.name, this.onRemove});

  final GhostAutoEqProfile? profile;
  final String? name;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final on = name != null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: on
                  ? const [Color(0xFF2B1F4F), Color(0xFF0F3B3A)]
                  : const [Color(0xFF1A1A26), Color(0xFF121218)],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    profile?.icon ?? Icons.headphones_rounded,
                    color: on ? const Color(0xFF8CF7B5) : Colors.white54,
                    size: 28,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          on ? name! : 'Sin AutoEQ',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          on
                              ? 'Tus audífonos ajustados para sonar neutros'
                              : 'Elegí tus audífonos y el ecualizador se ajusta solo',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onRemove != null)
                    TextButton(
                      onPressed: onRemove,
                      child: const Text('Quitar'),
                    ),
                ],
              ),
              if (profile != null) ...[
                const SizedBox(height: 14),
                _Curve(gains: profile!.gains),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({
    required this.device,
    required this.profile,
    required this.onApply,
  });

  final String device;
  final GhostAutoEqProfile profile;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF8E54E9).withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onApply,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Text('👻', style: TextStyle(fontSize: 22)),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Tenés conectados: $device\n',
                        style: const TextStyle(color: Colors.white70),
                      ),
                      TextSpan(
                        text: 'Usar el perfil ${profile.name}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const Icon(Icons.auto_fix_high_rounded, color: Color(0xFFB794F6)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.selected,
    required this.onTap,
  });

  final GhostAutoEqProfile profile;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: selected
            ? const Color(0xFF38EF7D).withValues(alpha: 0.2)
            : Colors.white.withValues(alpha: 0.06),
        child: Icon(
          profile.icon,
          color: selected ? const Color(0xFF8CF7B5) : Colors.white70,
          size: 20,
        ),
      ),
      title: Text(
        profile.name,
        style: TextStyle(
          color: Colors.white,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
        ),
      ),
      subtitle: Text(
        profile.kindLabel,
        style: const TextStyle(color: Colors.white38, fontSize: 12),
      ),
      trailing: selected
          ? const Icon(Icons.check_circle_rounded, color: Color(0xFF38EF7D))
          : SizedBox(width: 70, height: 26, child: _Curve(gains: profile.gains)),
    );
  }
}

/// Curva del ecualizador (dibujada con las 10 bandas).
class _Curve extends StatelessWidget {
  const _Curve({required this.gains});

  final List<double> gains;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 60,
      width: double.infinity,
      child: CustomPaint(painter: _CurvePainter(gains)),
    );
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.gains);

  final List<double> gains;

  @override
  void paint(Canvas canvas, Size size) {
    if (gains.isEmpty) return;
    final mid = size.height / 2;
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      Paint()
        ..color = Colors.white12
        ..strokeWidth = 1,
    );
    final path = Path();
    for (var i = 0; i < gains.length; i++) {
      final x = gains.length == 1 ? 0.0 : size.width * i / (gains.length - 1);
      final y = mid - (gains[i].clamp(-12.0, 12.0) / 12) * (size.height / 2 - 2);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        final px = size.width * (i - 1) / (gains.length - 1);
        final py =
            mid - (gains[i - 1].clamp(-12.0, 12.0) / 12) * (size.height / 2 - 2);
        final cx = (px + x) / 2;
        path.cubicTo(cx, py, cx, y, x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..shader = const LinearGradient(
          colors: [Color(0xFF4776E6), Color(0xFF8E54E9), Color(0xFF38EF7D)],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_CurvePainter oldDelegate) => oldDelegate.gains != gains;
}
