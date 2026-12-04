// Actualizar GhostMusic desde la misma app (solo Android): baja el APK del
// último Release de GitHub con su barra de progreso y abre el instalador de
// Android. Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _channel = MethodChannel('ghost_music/updater');

Future<void> showGhostApkUpdate(
  BuildContext context, {
  required String url,
  required String version,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GhostApkUpdateDialog(url: url, version: version),
  );
}

enum _Stage { downloading, ready, installing, needsPermission, failed }

class _GhostApkUpdateDialog extends StatefulWidget {
  const _GhostApkUpdateDialog({required this.url, required this.version});

  final String url;
  final String version;

  @override
  State<_GhostApkUpdateDialog> createState() => _GhostApkUpdateDialogState();
}

class _GhostApkUpdateDialogState extends State<_GhostApkUpdateDialog>
    with WidgetsBindingObserver {
  _Stage _stage = _Stage.downloading;
  double? _progress;
  int _received = 0;
  int _total = 0;
  String _error = '';
  File? _file;
  HttpClient? _client;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_download());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelled = true;
    _client?.close(force: true);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Al volver de los ajustes de "instalar apps desconocidas", se intenta
    // instalar otra vez solo.
    if (state == AppLifecycleState.resumed &&
        _stage == _Stage.needsPermission) {
      unawaited(_install());
    }
  }

  Future<void> _download() async {
    setState(() {
      _stage = _Stage.downloading;
      _progress = null;
      _received = 0;
      _error = '';
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'GhostMusic-updater';
    _client = client;
    IOSink? sink;
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/GhostMusic-update.apk');
      if (await file.exists()) await file.delete();
      final request = await client.getUrl(Uri.parse(widget.url));
      request.followRedirects = true;
      request.maxRedirects = 8;
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      _total = response.contentLength;
      sink = file.openWrite();
      var lastPaint = DateTime.now();
      await for (final chunk in response) {
        if (_cancelled) throw const _Cancelled();
        sink.add(chunk);
        _received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastPaint).inMilliseconds > 120 && mounted) {
          lastPaint = now;
          setState(() {
            _progress = _total > 0 ? _received / _total : null;
          });
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (_total > 0 && await file.length() != _total) {
        throw const HttpException('La descarga quedó incompleta.');
      }
      _file = file;
      if (!mounted) return;
      setState(() {
        _stage = _Stage.ready;
        _progress = 1;
      });
      await _install();
    } on _Cancelled {
      // Se cerró el diálogo.
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = '$error';
      });
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close(force: true);
      if (identical(_client, client)) _client = null;
    }
  }

  Future<void> _install() async {
    final file = _file;
    if (file == null || !mounted) return;
    setState(() => _stage = _Stage.installing);
    String? result;
    try {
      result = await _channel.invokeMethod<String>('installApk', {
        'path': file.path,
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = error.message ?? error.code;
      });
      return;
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = 'Esta versión no puede instalar sola.';
      });
      return;
    }
    if (!mounted) return;
    if (result == 'needs_permission') {
      setState(() => _stage = _Stage.needsPermission);
      return;
    }
    // Android ya muestra su ventana de "¿Instalar?"; la nuestra se cierra.
    Navigator.of(context).pop();
  }

  String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Widget body;
    switch (_stage) {
      case _Stage.downloading:
        body = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(value: _progress, minHeight: 6),
            const SizedBox(height: 10),
            Text(
              _total > 0
                  ? '${_mb(_received)} de ${_mb(_total)} MB · '
                        '${((_progress ?? 0) * 100).round()}%'
                  : '${_mb(_received)} MB',
              style: theme.textTheme.bodySmall,
            ),
          ],
        );
      case _Stage.ready:
      case _Stage.installing:
        body = const Text('Abriendo el instalador de Android…');
      case _Stage.needsPermission:
        body = const Text(
          'Android pide permiso para que GhostMusic instale la actualización. '
          'Activá "Permitir de esta fuente" y volvé a la app: la instalación '
          'sigue sola.',
        );
      case _Stage.failed:
        body = Text('No se pudo actualizar: $_error');
    }
    return AlertDialog(
      title: Text('GhostMusic ${widget.version}'),
      content: body,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_stage == _Stage.downloading ? 'Cancelar' : 'Cerrar'),
        ),
        if (_stage == _Stage.failed)
          FilledButton(
            onPressed: _file == null ? _download : _install,
            child: const Text('Reintentar'),
          ),
        if (_stage == _Stage.needsPermission)
          FilledButton(onPressed: _install, child: const Text('Instalar')),
      ],
    );
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}
