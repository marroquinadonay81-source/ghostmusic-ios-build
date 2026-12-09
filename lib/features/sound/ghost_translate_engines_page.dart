// Pantalla para elegir con qué se traduce la letra: Google, DeepL o IA.
// Código propio de GhostMusic.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/lyrics/ghost_translation_engines.dart';

Future<void> openGhostTranslateEngines(BuildContext context) {
  unawaited(GhostTranslationEngines.instance.load());
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const GhostTranslateEnginesPage()),
  );
}

class GhostTranslateEnginesPage extends StatefulWidget {
  const GhostTranslateEnginesPage({super.key});

  @override
  State<GhostTranslateEnginesPage> createState() =>
      _GhostTranslateEnginesPageState();
}

class _GhostTranslateEnginesPageState extends State<GhostTranslateEnginesPage> {
  final _settings = GhostTranslationEngines.instance;
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _url = TextEditingController();
  final _wish = TextEditingController();
  String _filledFor = '';
  bool _testing = false;
  String? _testResult;
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onChange);
    _fill();
  }

  @override
  void dispose() {
    _settings.removeListener(_onChange);
    _key.dispose();
    _model.dispose();
    _url.dispose();
    _wish.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (_filledFor != _settings.engineId) _fill();
    setState(() {});
  }

  void _fill() {
    final e = _settings.engine;
    _filledFor = e.id;
    _key.text = _settings.keyFor(e.id);
    _model.text = _settings.modelFor(e) == e.defaultModel
        ? ''
        : _settings.modelFor(e);
    _url.text = _settings.urlFor(e) == e.baseUrl ? '' : _settings.urlFor(e);
    if (_wish.text != _settings.wish) _wish.text = _settings.wish;
    _testResult = null;
  }

  Future<void> _save() async {
    final e = _settings.engine;
    FocusScope.of(context).unfocus();
    await _settings.setKey(e.id, _key.text);
    if (e.isAi) await _settings.setModel(e.id, _model.text);
    if (e.api == GhostTranslateApi.openai) {
      await _settings.setUrl(e.id, _url.text);
    }
    await _settings.setWish(_wish.text);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Guardado')),
    );
  }

  Future<void> _test() async {
    await _save();
    if (!_settings.ready) {
      setState(() {
        _testOk = false;
        _testResult = 'Falta la llave (o la dirección del servidor).';
      });
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final text = await ghostTestTranslationEngine();
      if (!mounted) return;
      setState(() {
        _testOk = text.trim().isNotEmpty;
        _testResult = _testOk ? text : 'No devolvió nada.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testResult = 'No funcionó: $error';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final engine = _settings.engine;
    return Scaffold(
      appBar: AppBar(title: const Text('Motor de traducción')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          Text(
            'Elegí con qué se traduce la letra. Google es gratis y no pide '
            'nada; los demás necesitan tu propia llave (se guarda solo en '
            'este equipo).',
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in ghostTranslateEngines)
                ChoiceChip(
                  label: Text(e.label),
                  selected: e.id == engine.id,
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    unawaited(_settings.setEngine(e.id));
                  },
                ),
            ],
          ),
          if (engine.note.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              engine.note,
              style: TextStyle(color: scheme.onSurfaceVariant, height: 1.35),
            ),
          ],
          if (engine.api != GhostTranslateApi.google) ...[
            const SizedBox(height: 16),
            if (engine.needsKey || engine.id == 'custom')
              TextField(
                controller: _key,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: engine.needsKey
                      ? 'Llave (API key)'
                      : 'Llave (si tu servidor la pide)',
                  hintText: engine.keyHint,
                  border: const OutlineInputBorder(),
                ),
              ),
            if (engine.api == GhostTranslateApi.openai) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _url,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'Dirección del servidor',
                  hintText: engine.baseUrl.isEmpty
                      ? 'https://mi-servidor.com/v1'
                      : engine.baseUrl,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
            if (engine.isAi) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _model,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Modelo',
                  hintText: engine.defaultModel.isEmpty
                      ? 'nombre-del-modelo'
                      : engine.defaultModel,
                  helperText: 'Dejalo vacío para usar el de siempre.',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ],
          if (engine.isAi) ...[
            const SizedBox(height: 20),
            const Text(
              'Cómo traducir',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            const SizedBox(height: 8),
            SegmentedButton<GhostTranslateMode>(
              segments: const [
                ButtonSegment(
                  value: GhostTranslateMode.natural,
                  label: Text('Natural'),
                  icon: Icon(Icons.favorite_rounded),
                ),
                ButtonSegment(
                  value: GhostTranslateMode.literal,
                  label: Text('Literal'),
                  icon: Icon(Icons.menu_book_rounded),
                ),
              ],
              selected: {_settings.mode},
              onSelectionChanged: (v) =>
                  unawaited(_settings.setMode(v.first)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _wish,
              maxLines: 3,
              minLines: 2,
              decoration: const InputDecoration(
                labelText: 'Tu deseo (opcional)',
                hintText:
                    'Ej.: usá español salvadoreño, con voseo y palabras de aquí',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          if (engine.api != GhostTranslateApi.google) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _testing ? null : _test,
                    icon: _testing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.science_rounded),
                    label: const Text('Probar'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('Guardar'),
                  ),
                ),
              ],
            ),
            if (_testResult != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: (_testOk ? Colors.green : Colors.red).withValues(
                    alpha: 0.12,
                  ),
                ),
                child: Text(_testResult!),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Mientras falte la llave se sigue usando Google. Si el motor '
              'falla (sin internet, llave vencida o sin saldo), la letra se '
              'queda en su idioma original.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
            ),
          ],
        ],
      ),
    );
  }
}
