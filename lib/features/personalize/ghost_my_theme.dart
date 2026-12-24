// "Mi tema" de GhostMusic: cada quien arma sus colores, decide cómo se ve el
// Inicio (qué secciones salen y en qué orden) y lo comparte con un código o
// un QR. Un tema solo guarda ajustes de cómo se ve: nunca código.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../themes/ghost_themes.dart';

// ------------------------------------------------------------------ datos --

/// Las secciones del Inicio que se pueden ordenar, prender o apagar.
enum GhostHomeBlock {
  hero,
  chips,
  speedDial,
  recents,
  recommendations,
  mood,
  explore,
  newReleases,
  moreRecommendations,
  radio;

  String get label => switch (this) {
    GhostHomeBlock.hero => 'Portada grande',
    GhostHomeBlock.chips => 'Botones de ánimo',
    GhostHomeBlock.speedDial => 'Volver a escuchar',
    GhostHomeBlock.recents => 'Más recientes',
    GhostHomeBlock.recommendations => 'Recomendado para vos',
    GhostHomeBlock.mood => 'Encuentra tu mood',
    GhostHomeBlock.explore => 'Explorar',
    GhostHomeBlock.newReleases => 'Nuevos lanzamientos',
    GhostHomeBlock.moreRecommendations => 'Más recomendaciones',
    GhostHomeBlock.radio => 'Radio y Podcasts',
  };

  String get hint => switch (this) {
    GhostHomeBlock.hero => 'La portada grande de arriba que va pasando sola',
    GhostHomeBlock.chips => 'Concentración, Dormir, Ejercicio…',
    GhostHomeBlock.speedDial => 'Tus canciones recientes en cuadrícula',
    GhostHomeBlock.recents => 'Más canciones que escuchaste',
    GhostHomeBlock.recommendations => 'El primer estante de recomendaciones',
    GhostHomeBlock.mood => 'Mezclas según cómo te sentís',
    GhostHomeBlock.explore => 'Lo nuevo, lo que pega y los géneros',
    GhostHomeBlock.newReleases => 'Lo nuevo de tus artistas',
    GhostHomeBlock.moreRecommendations => 'Los demás estantes recomendados',
    GhostHomeBlock.radio => 'Radios en vivo, podcasts y audiolibros',
  };

  IconData get icon => switch (this) {
    GhostHomeBlock.hero => Icons.photo_size_select_large_rounded,
    GhostHomeBlock.chips => Icons.label_rounded,
    GhostHomeBlock.speedDial => Icons.grid_view_rounded,
    GhostHomeBlock.recents => Icons.history_rounded,
    GhostHomeBlock.recommendations => Icons.recommend_rounded,
    GhostHomeBlock.mood => Icons.mood_rounded,
    GhostHomeBlock.explore => Icons.explore_rounded,
    GhostHomeBlock.newReleases => Icons.new_releases_rounded,
    GhostHomeBlock.moreRecommendations => Icons.view_stream_rounded,
    GhostHomeBlock.radio => Icons.radio_rounded,
  };
}

class GhostMyTheme {
  const GhostMyTheme({
    this.colorsOn = false,
    this.name = 'Mi tema',
    this.accent = 0xFFBBA9FF,
    this.background = 0xFF0B0A12,
    this.background2,
    this.homeOrder = GhostHomeBlock.values,
    this.homeHidden = const <GhostHomeBlock>{},
  });

  /// Si están prendidos los colores propios.
  final bool colorsOn;
  final String name;
  final int accent;
  final int background;

  /// Segundo color del fondo (degradado). Null = color liso.
  final int? background2;
  final List<GhostHomeBlock> homeOrder;
  final Set<GhostHomeBlock> homeHidden;

  bool get isDark => Color(background).computeLuminance() < 0.45;

  bool shows(GhostHomeBlock block) => !homeHidden.contains(block);

  /// El orden guardado, con cualquier sección nueva al final.
  List<GhostHomeBlock> get orderedBlocks => <GhostHomeBlock>[
    ...homeOrder,
    for (final block in GhostHomeBlock.values)
      if (!homeOrder.contains(block)) block,
  ];

  bool get homeIsDefault =>
      homeHidden.isEmpty &&
      _sameOrder(orderedBlocks, GhostHomeBlock.values);

  static bool _sameOrder(List<GhostHomeBlock> a, List<GhostHomeBlock> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  GhostMyTheme copyWith({
    bool? colorsOn,
    String? name,
    int? accent,
    int? background,
    int? Function()? background2,
    List<GhostHomeBlock>? homeOrder,
    Set<GhostHomeBlock>? homeHidden,
  }) {
    return GhostMyTheme(
      colorsOn: colorsOn ?? this.colorsOn,
      name: name ?? this.name,
      accent: accent ?? this.accent,
      background: background ?? this.background,
      background2: background2 != null ? background2() : this.background2,
      homeOrder: homeOrder ?? this.homeOrder,
      homeHidden: homeHidden ?? this.homeHidden,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'v': 1,
    'colorsOn': colorsOn,
    'name': name,
    'accent': accent,
    'background': background,
    'background2': background2,
    'homeOrder': [for (final b in orderedBlocks) b.name],
    'homeHidden': [for (final b in homeHidden) b.name],
  };

  static GhostMyTheme fromJson(Map<String, Object?> json) {
    int color(Object? value, int fallback) {
      if (value is int) return value & 0xFFFFFFFF;
      return fallback;
    }

    List<GhostHomeBlock> blocks(Object? value) {
      if (value is! List) return const <GhostHomeBlock>[];
      final result = <GhostHomeBlock>[];
      for (final item in value) {
        for (final block in GhostHomeBlock.values) {
          if (block.name == item && !result.contains(block)) result.add(block);
        }
      }
      return result;
    }

    final rawName = json['name'];
    final name = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim().substring(0, math.min(rawName.trim().length, 40))
        : 'Mi tema';
    final order = blocks(json['homeOrder']);
    final second = json['background2'];
    return GhostMyTheme(
      colorsOn: json['colorsOn'] == true,
      name: name,
      accent: color(json['accent'], 0xFFBBA9FF),
      background: color(json['background'], 0xFF0B0A12),
      background2: second is int ? second & 0xFFFFFFFF : null,
      homeOrder: order.isEmpty ? GhostHomeBlock.values : order,
      homeHidden: blocks(json['homeHidden']).toSet(),
    );
  }

  static const _codePrefix = 'GHOSTTEMA1:';

  /// Texto para compartir (WhatsApp, Telegram, QR…).
  String toShareCode() =>
      '$_codePrefix${base64Url.encode(utf8.encode(jsonEncode(toJson())))}';

  /// Lee un código compartido. Acepta el mensaje completo con texto alrededor.
  static GhostMyTheme? fromShareCode(String raw) {
    final at = raw.indexOf(_codePrefix);
    if (at < 0) return null;
    final rest = raw.substring(at + _codePrefix.length);
    final match = RegExp(r'^[A-Za-z0-9_\-=]+').firstMatch(rest);
    if (match == null) return null;
    try {
      final payload = base64Url.normalize(match.group(0)!);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(payload)));
      if (decoded is! Map) return null;
      return fromJson(decoded.map((k, v) => MapEntry(k.toString(), v)));
    } on Object {
      return null;
    }
  }
}

final ghostMyThemeProvider =
    NotifierProvider<GhostMyThemeNotifier, GhostMyTheme>(
      GhostMyThemeNotifier.new,
    );

class GhostMyThemeNotifier extends Notifier<GhostMyTheme> {
  static const _key = 'ghost_my_theme_v1';

  @override
  GhostMyTheme build() {
    unawaited(Future<void>.microtask(_load));
    return const GhostMyTheme();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || !ref.mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        state = GhostMyTheme.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } on Object {
      // Sin tema guardado.
    }
  }

  Future<void> update(GhostMyTheme theme) async {
    state = theme;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(theme.toJson()));
    } on Object {
      // Sin guardar: se queda solo hasta cerrar la app.
    }
  }
}

// -------------------------------------------------------------- aplicar --

/// Pone los colores de "Mi tema" encima del tema de la app.
ThemeData applyGhostMyTheme(ThemeData base, GhostMyTheme theme) {
  if (!theme.colorsOn) return base;
  final accent = Color(theme.accent);
  final background = Color(theme.background);
  final dark = theme.isDark;
  final onBackground = dark ? Colors.white : const Color(0xFF15131C);
  final surface = Color.alphaBlend(
    (dark ? Colors.white : Colors.black).withValues(alpha: 0.06),
    background,
  );
  final onAccent =
      ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
      ? Colors.white
      : Colors.black;
  final scheme = base.colorScheme.copyWith(
    primary: accent,
    onPrimary: onAccent,
    primaryContainer: accent.withValues(alpha: 0.28),
    onPrimaryContainer: onBackground,
    secondary: accent,
    onSecondary: onAccent,
    tertiary: accent,
    surface: surface,
    onSurface: onBackground,
    onSurfaceVariant: onBackground.withValues(alpha: 0.72),
    surfaceContainerHighest: Color.alphaBlend(
      accent.withValues(alpha: 0.10),
      surface,
    ),
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    canvasColor: surface,
    textTheme: base.textTheme.apply(
      bodyColor: onBackground,
      displayColor: onBackground,
    ),
    iconTheme: base.iconTheme.copyWith(color: onBackground),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: accent,
      thumbColor: accent,
      inactiveTrackColor: onBackground.withValues(alpha: 0.18),
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: accent,
    ),
  );
}

/// Fondo de la app con los colores de "Mi tema".
class GhostMyThemeBackdrop extends StatelessWidget {
  const GhostMyThemeBackdrop({required this.theme, super.key});

  final GhostMyTheme theme;

  @override
  Widget build(BuildContext context) {
    final background = Color(theme.background);
    final second = theme.background2 == null
        ? Color.alphaBlend(
            Color(theme.accent).withValues(alpha: 0.16),
            background,
          )
        : Color(theme.background2!);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [background, second],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

// --------------------------------------------------------------- editor --

const _accentChoices = <int>[
  0xFFBBA9FF, 0xFF8B5CF6, 0xFFEC4899, 0xFFF43F5E, 0xFFF97316, 0xFFF59E0B,
  0xFFFACC15, 0xFF84CC16, 0xFF22C55E, 0xFF14B8A6, 0xFF06B6D4, 0xFF3B82F6,
  0xFF6366F1, 0xFFFFFFFF,
];

const _backgroundChoices = <int>[
  0xFF000000, 0xFF0B0A12, 0xFF14121C, 0xFF101826, 0xFF0F1F1A, 0xFF1F0F14,
  0xFF1E1B4B, 0xFF3B0764, 0xFFF5F5F7, 0xFFFFF8EC, 0xFFEFF6FF, 0xFFFDF2F8,
];

const _gradientChoices = <int>[
  0xFF3B0764, 0xFF1E3A8A, 0xFF064E3B, 0xFF7F1D1D, 0xFF7C2D12, 0xFF831843,
  0xFF000000, 0xFFE9D5FF, 0xFFBFDBFE, 0xFFFBCFE8,
];

/// Abre "Mi tema".
Future<void> openGhostMyThemePage(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostMyThemePage()),
  );
}

class GhostMyThemePage extends ConsumerStatefulWidget {
  const GhostMyThemePage({super.key});

  @override
  ConsumerState<GhostMyThemePage> createState() => _GhostMyThemePageState();
}

class _GhostMyThemePageState extends ConsumerState<GhostMyThemePage> {
  late final TextEditingController _name;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: ref.read(ghostMyThemeProvider).name);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  GhostMyTheme get _theme => ref.read(ghostMyThemeProvider);

  void _set(GhostMyTheme theme) =>
      unawaited(ref.read(ghostMyThemeProvider.notifier).update(theme));

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  // ------------------------------------------------------- compartir --

  Future<void> _share() async {
    final code = _theme.toShareCode();
    await SharePlus.instance.share(
      ShareParams(
        text:
            'Te paso mi tema de GhostMusic "${_theme.name}" 👻🎨\n'
            'Copiá este mensaje, abrí GhostMusic › Personalizar › Mi tema › '
            'Aplicar un tema y pegalo:\n\n$code',
        subject: 'Tema de GhostMusic',
      ),
    );
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _theme.toShareCode()));
    _toast('Código copiado. Pegalo donde quieras.');
  }

  void _showQr() {
    final code = _theme.toShareCode();
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_theme.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: QrImageView(
                  data: code,
                  size: 230,
                  padding: EdgeInsets.zero,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Que lo escaneen desde Mi tema › Escanear QR.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Listo'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _paste() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final controller = TextEditingController(text: clip?.text ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pegar un tema'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'Pegá aquí el código GHOSTTEMA1:…',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Seguir'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text != null) await _import(text);
  }

  Future<void> _scan() async {
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const _ThemeQrScannerPage()),
    );
    if (value != null) await _import(value);
  }

  Future<void> _import(String raw) async {
    final incoming = GhostMyTheme.fromShareCode(raw);
    if (incoming == null) {
      _toast('Ese código no es un tema de GhostMusic.');
      return;
    }
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Usar "${incoming.name}"?'),
        content: _ThemePreview(theme: incoming.copyWith(colorsOn: true)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('colors'),
            child: const Text('Solo colores'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop('all'),
            child: const Text('Todo'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    final current = _theme;
    final applied = choice == 'all'
        ? incoming.copyWith(colorsOn: true)
        : current.copyWith(
            colorsOn: true,
            name: incoming.name,
            accent: incoming.accent,
            background: incoming.background,
            background2: () => incoming.background2,
          );
    _name.text = applied.name;
    _set(applied);
    _toast('¡Listo! Ya tenés "${applied.name}".');
  }

  // ------------------------------------------------------------ build --

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(ghostMyThemeProvider);
    final visual = ref.watch(ghostVisualThemeProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    Widget title(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w800,
        ),
      ),
    );

    Widget swatches(
      List<int> colors,
      int? selected,
      ValueChanged<int?> onPick, {
      bool withNone = false,
    }) {
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (withNone)
            _Swatch(
              color: null,
              selected: selected == null,
              label: 'Liso',
              onTap: () => onPick(null),
            ),
          for (final color in colors)
            _Swatch(
              color: Color(color),
              selected: selected == color,
              label: '#${color.toRadixString(16).substring(2).toUpperCase()}',
              onTap: () => onPick(color),
            ),
        ],
      );
    }

    final blocks = theme.orderedBlocks;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Mi tema',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          _ThemePreview(theme: theme.copyWith(colorsOn: true)),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: 'Nombre de tu tema',
              counterText: '',
            ),
            onChanged: (value) => _set(
              _theme.copyWith(
                name: value.trim().isEmpty ? 'Mi tema' : value.trim(),
              ),
            ),
          ),
          if (visual.isActive) ...[
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: Text('Tenés puesto el tema "${visual.label}"'),
                subtitle: const Text(
                  'Tus colores se ven cuando no hay un tema puesto.',
                ),
                trailing: TextButton(
                  onPressed: () => unawaited(
                    ref
                        .read(ghostVisualThemeProvider.notifier)
                        .select(GhostVisualTheme.none),
                  ),
                  child: const Text('Quitarlo'),
                ),
              ),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.palette_rounded),
            title: const Text('Usar mis colores'),
            subtitle: const Text('Toda la app se pinta con los colores de abajo'),
            value: theme.colorsOn,
            onChanged: (value) => _set(_theme.copyWith(colorsOn: value)),
          ),

          title('Color principal'),
          swatches(
            _accentChoices,
            theme.accent,
            (color) => _set(
              _theme.copyWith(accent: color ?? theme.accent, colorsOn: true),
            ),
          ),
          title('Fondo'),
          swatches(
            _backgroundChoices,
            theme.background,
            (color) => _set(
              _theme.copyWith(
                background: color ?? theme.background,
                colorsOn: true,
              ),
            ),
          ),
          title('Degradado del fondo'),
          swatches(
            _gradientChoices,
            theme.background2,
            (color) =>
                _set(_theme.copyWith(background2: () => color, colorsOn: true)),
            withNone: true,
          ),

          title('Tu Inicio'),
          Text(
            'Prendé o apagá cada parte y arrastrala para cambiar el orden.',
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 6),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorder: (from, to) {
              final order = List<GhostHomeBlock>.of(blocks);
              if (to > from) to -= 1;
              final moved = order.removeAt(from);
              order.insert(to, moved);
              _set(_theme.copyWith(homeOrder: order));
            },
            children: [
              for (final (index, block) in blocks.indexed)
                ListTile(
                  key: ValueKey('home-block-${block.name}'),
                  contentPadding: EdgeInsets.zero,
                  leading: ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.drag_indicator_rounded),
                    ),
                  ),
                  title: Text(block.label),
                  subtitle: Text(block.hint, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Switch(
                    value: theme.shows(block),
                    onChanged: (on) {
                      final hidden = Set<GhostHomeBlock>.of(_theme.homeHidden);
                      if (on) {
                        hidden.remove(block);
                      } else {
                        hidden.add(block);
                      }
                      _set(_theme.copyWith(homeHidden: hidden));
                    },
                  ),
                ),
            ],
          ),
          if (!theme.homeIsDefault)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _set(
                  _theme.copyWith(
                    homeOrder: GhostHomeBlock.values,
                    homeHidden: const <GhostHomeBlock>{},
                  ),
                ),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Dejar el Inicio como venía'),
              ),
            ),

          title('Compartir tu tema'),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: () => unawaited(_share()),
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Compartir'),
              ),
              OutlinedButton.icon(
                onPressed: _showQr,
                icon: const Icon(Icons.qr_code_2_rounded),
                label: const Text('Mostrar QR'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(_copy()),
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copiar código'),
              ),
            ],
          ),
          title('Aplicar un tema'),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: () => unawaited(_paste()),
                icon: const Icon(Icons.content_paste_rounded),
                label: const Text('Pegar código'),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(_scan()),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('Escanear QR'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Un tema solo trae colores y cómo se acomoda el Inicio. Nunca '
            'trae nada que se ejecute en tu teléfono.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final Color? color;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ring = Theme.of(context).colorScheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: Border.all(
              color: selected ? ring : ring.withValues(alpha: 0.18),
              width: selected ? 3 : 1,
            ),
          ),
          alignment: Alignment.center,
          child: color == null
              ? Icon(Icons.block_rounded, size: 18, color: ring)
              : null,
        ),
      ),
    );
  }
}

/// Vista previa chiquita del tema (fondo, texto y botón).
class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.theme});

  final GhostMyTheme theme;

  @override
  Widget build(BuildContext context) {
    final accent = Color(theme.accent);
    final text = theme.isDark ? Colors.white : const Color(0xFF15131C);
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: 170,
        child: Stack(
          children: [
            Positioned.fill(child: GhostMyThemeBackdrop(theme: theme)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    theme.name,
                    style: TextStyle(
                      color: text,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.music_note_rounded, color: text),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tu canción favorita',
                              style: TextStyle(
                                color: text,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Tu artista',
                              style: TextStyle(
                                color: text.withValues(alpha: 0.7),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'Reproducir',
                      style: TextStyle(
                        color: onAccent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeQrScannerPage extends StatefulWidget {
  const _ThemeQrScannerPage();

  @override
  State<_ThemeQrScannerPage> createState() => _ThemeQrScannerPageState();
}

class _ThemeQrScannerPageState extends State<_ThemeQrScannerPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _done = false;

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value == null || value.isEmpty) continue;
      _done = true;
      Navigator.of(context).pop(value);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Escanear tema')),
      body: MobileScanner(controller: _controller, onDetect: _onDetect),
    );
  }
}
