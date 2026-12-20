// Fuentes de audio de GhostMusic: de dónde sale el FLAC / HiFi.
// - Monochrome ya no viene incluida (dic 2026: dejó de dar el audio a otras
//   apps y hacía esperar); el HiFi sale de tu propio servidor.
// - JioSaavn 320 kbps de respaldo.
// - Solo se usan las fuentes encendidas, para sonar, buscar y descargar. Si
//   ninguna encendida tiene la canción, suena en Opus (YouTube).
// - Podés agregar más servidores por si uno falla; se prueban todos a la
//   vez (gana el de más arriba que la tenga) y, si ninguno tiene la canción,
//   sale de una vez en Opus.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ghost_flac_resolver.dart';

/// Tipo de servidor.
enum GhostSourceKind {
  /// Como tracks.monochrome.st: `/search/tracks?q=` y `/track/<id>`.
  monochrome,

  /// Servidores hifi-api (Tidal): `/search/?s=` y `/track/?id=`.
  hifiApi,

  /// qobuz-rest-api o Tidal sin detectar (se prueban los dos).
  custom,

  /// JioSaavn 320 kbps (respaldo incluido).
  jiosaavn,
}

extension GhostSourceKindLabel on GhostSourceKind {
  String get label => switch (this) {
    GhostSourceKind.monochrome => 'Monochrome FLAC',
    GhostSourceKind.hifiApi => 'HiFi-API (Tidal FLAC)',
    GhostSourceKind.custom => 'Qobuz / Tidal',
    GhostSourceKind.jiosaavn => 'JioSaavn 320 kbps',
  };
}

class GhostAudioSource {
  GhostAudioSource({
    required this.id,
    required this.name,
    required this.url,
    required this.kind,
    this.enabled = true,
    this.builtIn = false,
  });

  final String id;
  String name;
  final String url;
  final GhostSourceKind kind;
  bool enabled;
  final bool builtIn;

  /// Estado en esta sesión (para el puntito de color).
  DateTime? lastOk;
  DateTime? lastFail;
  String? lastNote;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'kind': kind.name,
    'enabled': enabled,
    'builtIn': builtIn,
  };

  static GhostAudioSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = GhostSourceKind.values
        .where((k) => k.name == raw['kind'])
        .firstOrNull;
    final id = '${raw['id'] ?? ''}';
    if (kind == null || id.isEmpty) return null;
    return GhostAudioSource(
      id: id,
      name: '${raw['name'] ?? kind.label}',
      url: '${raw['url'] ?? ''}',
      kind: kind,
      enabled: raw['enabled'] != false,
      builtIn: raw['builtIn'] == true,
    );
  }
}

class GhostAudioSources extends ChangeNotifier {
  GhostAudioSources._();

  static final GhostAudioSources instance = GhostAudioSources._();
  static const _key = 'ghost_audio_sources_v1';

  static const String monochromeDefaultUrl = 'https://tracks.monochrome.st';
  static const String _monoId = 'builtin-monochrome';
  static const String _jioId = 'builtin-jiosaavn';

  List<GhostAudioSource> _sources = _defaults();
  bool _loaded = false;
  Future<void>? _loading;

  static List<GhostAudioSource> _defaults() => [
    GhostAudioSource(
      id: _jioId,
      name: 'JioSaavn',
      url: 'https://www.jiosaavn.com',
      kind: GhostSourceKind.jiosaavn,
      builtIn: true,
    ),
  ];

  List<GhostAudioSource> get sources => List.unmodifiable(_sources);

  List<GhostAudioSource> get enabledInOrder =>
      _sources.where((s) => s.enabled).toList(growable: false);

  /// ¿Hay algún servidor tipo Monochrome encendido? Si no, no se le pide
  /// nada a Monochrome (ni para buscar ni para sonar).
  bool get hasEnabledMonochrome =>
      enabledInOrder.any((s) => s.kind == GhostSourceKind.monochrome);

  /// Primer servidor tipo Monochrome activo (para el catálogo HiFi).
  String get primaryMonochromeUrl =>
      enabledInOrder
          .where((s) => s.kind == GhostSourceKind.monochrome)
          .map((s) => s.url)
          .firstOrNull ??
      monochromeDefaultUrl;

  /// Todos los servidores tipo Monochrome (activos o no), para reconocer
  /// canciones guardadas con su enlace.
  List<String> get allMonochromeUrls => {
    monochromeDefaultUrl,
    for (final s in _sources)
      if (s.kind == GhostSourceKind.monochrome) s.url,
  }.toList(growable: false);

  List<String> get enabledHiFiApiUrls => enabledInOrder
      .where((s) => s.kind == GhostSourceKind.hifiApi)
      .map((s) => s.url)
      .toList(growable: false);

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) {
          final parsed = list
              .map(GhostAudioSource.fromJson)
              .whereType<GhostAudioSource>()
              .toList();
          // La Monochrome incluida ya no existe: se quita de la lista
          // guardada (una que hayas agregado vos a mano sí se queda).
          final hadMono = parsed.any((s) => s.id == _monoId);
          parsed.removeWhere((s) => s.id == _monoId);
          // Las incluidas siempre existen (aunque estén apagadas).
          for (final builtIn in _defaults()) {
            if (!parsed.any((s) => s.id == builtIn.id)) parsed.add(builtIn);
          }
          if (parsed.isNotEmpty) _sources = parsed;
          if (hadMono) unawaited(_save());
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  /// Pasa el "Servidor FLAC (opcional)" viejo a la lista nueva (una vez).
  Future<void> migrateLegacyEndpoint(String endpoint) async {
    await ensureLoaded();
    final url = normalizeUrl(endpoint);
    if (url == null) return;
    if (_sources.any((s) => s.url == url)) return;
    // "monochrome.st" / "monochrome.tf" son la página, no el servidor de
    // canciones: ya está incluido.
    final host = Uri.tryParse(url)?.host ?? '';
    if (host == 'monochrome.st' || host == 'monochrome.tf') return;
    _sources.insert(
      _sources.indexWhere((s) => s.id == _jioId).clamp(0, _sources.length),
      GhostAudioSource(
        id: 'user-${DateTime.now().microsecondsSinceEpoch}',
        name: host.isEmpty ? 'Mi servidor' : host,
        url: url,
        kind: GhostSourceKind.custom,
      ),
    );
    _changed();
  }

  static String? normalizeUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return null;
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return null;
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}$path';
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode([for (final s in _sources) s.toJson()]),
      );
    } catch (_) {}
  }

  void _changed() {
    notifyListeners();
    unawaited(_save());
  }

  void setEnabled(String id, bool enabled) {
    final source = _sources.where((s) => s.id == id).firstOrNull;
    if (source == null) return;
    source.enabled = enabled;
    _changed();
  }

  void reorder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    final list = List<GhostAudioSource>.of(_sources);
    list.insert(newIndex, list.removeAt(oldIndex));
    _sources = list;
    _changed();
  }

  void remove(String id) {
    _sources.removeWhere((s) => s.id == id && !s.builtIn);
    _changed();
  }

  void rename(String id, String name) {
    final source = _sources.where((s) => s.id == id).firstOrNull;
    if (source == null || name.trim().isEmpty) return;
    source.name = name.trim();
    _changed();
  }

  void add(GhostAudioSource source) {
    // Las nuevas van antes de JioSaavn (que es el respaldo de 320 kbps).
    final jio = _sources.indexWhere((s) => s.id == _jioId);
    _sources.insert(jio < 0 ? _sources.length : jio, source);
    _changed();
  }

  void report(String id, {required bool ok, String? note}) {
    final source = _sources.where((s) => s.id == id).firstOrNull;
    if (source == null) return;
    if (ok) {
      source.lastOk = DateTime.now();
    } else {
      source.lastFail = DateTime.now();
    }
    source.lastNote = note;
    notifyListeners();
  }

  /// Reconoce qué tipo de servidor es (Monochrome, HiFi-API u otro).
  static Future<GhostSourceKind?> detectKind(String url) async {
    if ((await _getJson(Uri.parse('$url/search/tracks?q=test&limit=1')))
        case final Map json when json['tracks'] is List) {
      return GhostSourceKind.monochrome;
    }
    if ((await _getJson(Uri.parse('$url/search/?s=test'))) case final Map json
        when json['data'] is Map || json['items'] is List || json['tracks'] is Map) {
      return GhostSourceKind.hifiApi;
    }
    // Responde algo pero no sabemos qué es: se prueba como Qobuz / Tidal.
    final alive = await _isReachable(Uri.parse(url));
    return alive ? GhostSourceKind.custom : null;
  }

  static Future<Object?> _getJson(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 5));
      request.headers.set('Accept', 'application/json');
      final response = await request.close().timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      return jsonDecode(body);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> _isReachable(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(const Duration(seconds: 6));
      await response.drain<void>();
      return response.statusCode < 500;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Prueba de verdad: pide una canción conocida a esa fuente y revisa los
  /// primeros bytes del audio. Solo sale ✅ si de verdad da FLAC (antes
  /// bastaba con que la búsqueda respondiera, y Monochrome salía "Funciona"
  /// aunque ya no diera el FLAC).
  static Future<String> test(GhostAudioSource source) =>
      GhostFlacResolver.instance.testSourceForReal(source);

  /// Probando todas a la vez (para el botón de arriba).
  final ValueNotifier<bool> testingAll = ValueNotifier<bool>(false);

  Future<void> testAll() async {
    if (testingAll.value) return;
    testingAll.value = true;
    try {
      await Future.wait(
        _sources.where((s) => s.enabled).map((source) async {
          final result = await test(source);
          report(source.id, ok: result.startsWith('✅'), note: result);
        }),
      );
    } finally {
      testingAll.value = false;
    }
  }

  /// Prueba vieja (solo la búsqueda). Se deja por si hace falta.
  static Future<String> quickTest(GhostAudioSource source) async {
    final watch = Stopwatch()..start();
    switch (source.kind) {
      case GhostSourceKind.monochrome:
        final json = await _getJson(
          Uri.parse('${source.url}/search/tracks?q=bad%20bunny&limit=1'),
        );
        if (json is Map && json['tracks'] is List && (json['tracks'] as List).isNotEmpty) {
          return '✅ Funciona (${watch.elapsedMilliseconds} ms)';
        }
        return '❌ No respondió';
      case GhostSourceKind.hifiApi:
        final json = await _getJson(Uri.parse('${source.url}/search/?s=bad%20bunny'));
        if (json != null) return '✅ Funciona (${watch.elapsedMilliseconds} ms)';
        return '❌ No respondió';
      case GhostSourceKind.custom:
        return await _isReachable(Uri.parse(source.url))
            ? '✅ Responde (${watch.elapsedMilliseconds} ms)'
            : '❌ No respondió';
      case GhostSourceKind.jiosaavn:
        return await _isReachable(Uri.parse('https://www.jiosaavn.com'))
            ? '✅ Responde (${watch.elapsedMilliseconds} ms)'
            : '❌ No respondió';
    }
  }
}

// ------------------------------------------------------------------ UI ----

Future<void> openGhostAudioSources(BuildContext context) {
  unawaited(GhostAudioSources.instance.ensureLoaded());
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const _GhostAudioSourcesPage()),
  );
}

class _GhostAudioSourcesPage extends StatelessWidget {
  const _GhostAudioSourcesPage();

  @override
  Widget build(BuildContext context) {
    final store = GhostAudioSources.instance;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Fuentes de audio',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final sources = store.sources;
          return ListView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 32),
            children: [
              Text(
                'Solo se usan las fuentes encendidas, para sonar, buscar y '
                'descargar. Se prueban todas a la vez y gana la de más arriba '
                'que tenga la canción. Si ninguna encendida la tiene (o no '
                'tenés servidor), suena en Opus. Arrastrá ⠿ para cambiar el '
                'orden.',
                style: TextStyle(
                  color: scheme.onSurface.withValues(alpha: 0.65),
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 10),
              ValueListenableBuilder<bool>(
                valueListenable: store.testingAll,
                builder: (context, testing, _) => FilledButton.tonalIcon(
                  onPressed: testing ? null : () => unawaited(store.testAll()),
                  icon: testing
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.fact_check_rounded),
                  label: Text(
                    testing
                        ? 'Probando cuáles dan FLAC…'
                        : 'Probar cuáles dan FLAC de verdad',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: sources.length,
                onReorder: store.reorder,
                itemBuilder: (context, index) {
                  final source = sources[index];
                  return _SourceRow(
                    key: ValueKey(source.id),
                    source: source,
                    index: index,
                  );
                },
              ),
              const SizedBox(height: 4),
              _AddSourceRow(onTap: () => _addSource(context)),
              const SizedBox(height: 18),
              Text(
                'Podés agregar tu servidor hifi-api de Tidal, servidores '
                'qobuz-rest-api o tipo Monochrome. La app detecta el tipo '
                'sola.',
                style: TextStyle(
                  color: scheme.onSurface.withValues(alpha: 0.5),
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _addSource(BuildContext context) async {
    final urlController = TextEditingController();
    final nameController = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _AddSourceDialog(
        urlController: urlController,
        nameController: nameController,
      ),
    );
    urlController.dispose();
    nameController.dispose();
  }
}

class _SourceRow extends StatefulWidget {
  const _SourceRow({required this.source, required this.index, super.key});

  final GhostAudioSource source;
  final int index;

  @override
  State<_SourceRow> createState() => _SourceRowState();
}

class _SourceRowState extends State<_SourceRow> {
  bool _testing = false;

  Future<void> _test() async {
    setState(() => _testing = true);
    final result = await GhostAudioSources.test(widget.source);
    if (!mounted) return;
    setState(() => _testing = false);
    GhostAudioSources.instance.report(
      widget.source.id,
      ok: result.startsWith('✅'),
      note: result,
    );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${widget.source.name}: $result')));
  }

  Future<void> _options() async {
    final source = widget.source;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.network_check_rounded),
              title: const Text('Probar ahora'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_test());
              },
            ),
            if (!source.builtIn)
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Cambiar nombre'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  final controller = TextEditingController(text: source.name);
                  final name = await showDialog<String>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Nombre'),
                      content: TextField(controller: controller, autofocus: true),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('Cancelar'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(c, controller.text),
                          child: const Text('Guardar'),
                        ),
                      ],
                    ),
                  );
                  controller.dispose();
                  if (name != null) GhostAudioSources.instance.rename(source.id, name);
                },
              ),
            if (!source.builtIn)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                title: const Text('Quitar', style: TextStyle(color: Colors.redAccent)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  GhostAudioSources.instance.remove(source.id);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final Color dot;
    if (source.lastOk != null &&
        (source.lastFail == null || source.lastOk!.isAfter(source.lastFail!))) {
      dot = const Color(0xFF38EF7D);
    } else if (source.lastFail != null) {
      dot = const Color(0xFFFF5252);
    } else {
      dot = Colors.transparent;
    }
    final icon = switch (source.kind) {
      GhostSourceKind.monochrome => Icons.graphic_eq_rounded,
      GhostSourceKind.hifiApi => Icons.extension_rounded,
      GhostSourceKind.custom => Icons.dns_rounded,
      GhostSourceKind.jiosaavn => Icons.hd_rounded,
    };
    final host = Uri.tryParse(source.url)?.host ?? source.url;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: dark ? const Color(0xFF17171D) : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _options,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 8, 10),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: widget.index,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(
                      Icons.drag_indicator_rounded,
                      color: scheme.onSurface.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(icon, color: scheme.primary),
                    ),
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: dot,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (widget.index == 0 && source.enabled)
                            const Padding(
                              padding: EdgeInsets.only(right: 4),
                              child: Icon(Icons.bolt_rounded, size: 16, color: Color(0xFFFFC94D)),
                            ),
                          Flexible(
                            child: Text(
                              source.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        source.lastNote ?? '${source.kind.label} · $host',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface.withValues(alpha: 0.6),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_testing)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  Switch(
                    value: source.enabled,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      GhostAudioSources.instance.setEnabled(source.id, v);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddSourceRow extends StatelessWidget {
  const _AddSourceRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: dark ? const Color(0xFF17171D) : scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(Icons.add_rounded, color: scheme.primary),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Agregar fuente de audio',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.onSurface.withValues(alpha: 0.5)),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddSourceDialog extends StatefulWidget {
  const _AddSourceDialog({
    required this.urlController,
    required this.nameController,
  });

  final TextEditingController urlController;
  final TextEditingController nameController;

  @override
  State<_AddSourceDialog> createState() => _AddSourceDialogState();
}

class _AddSourceDialogState extends State<_AddSourceDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    final url = GhostAudioSources.normalizeUrl(widget.urlController.text);
    if (url == null) {
      setState(() => _error = 'Escribí una dirección válida');
      return;
    }
    if (GhostAudioSources.instance.sources.any((s) => s.url == url)) {
      setState(() => _error = 'Esa fuente ya está en la lista');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final kind = await GhostAudioSources.detectKind(url);
    if (!mounted) return;
    if (kind == null) {
      setState(() {
        _busy = false;
        _error = 'No responde. Revisá la dirección o probá más tarde.';
      });
      return;
    }
    final host = Uri.tryParse(url)?.host ?? url;
    final name = widget.nameController.text.trim();
    GhostAudioSources.instance.add(
      GhostAudioSource(
        id: 'user-${DateTime.now().microsecondsSinceEpoch}',
        name: name.isEmpty ? host : name,
        url: url,
        kind: kind,
      )..lastNote = 'Agregada · ${kind.label}',
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Agregar fuente de audio'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: widget.urlController,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Dirección del servidor',
              hintText: 'https://tracks.ejemplo.com',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: widget.nameController,
            decoration: const InputDecoration(
              labelText: 'Nombre (opcional)',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _busy ? null : () => unawaited(_save()),
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Agregar'),
        ),
      ],
    );
  }
}
