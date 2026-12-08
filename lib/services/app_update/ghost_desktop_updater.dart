// Actualizar GhostMusic desde la misma app en PC (Windows) y Linux.
//
// - Windows: baja GhostMusic-Setup.exe del último Release de GitHub, lo
//   corre en silencio, GhostMusic se cierra y el instalador la vuelve a abrir
//   ya actualizada. Si es la versión portable (sin instalador), se abre el
//   instalador normal para que la persona lo instale.
// - Linux con AppImage: baja el AppImage nuevo y reemplaza el archivo.
// - Linux instalado con install.sh (~/.local/opt/ghostmusic): baja el
//   .tar.gz, cambia la carpeta y se vuelve a abrir.
// - Linux con paquete del sistema (Arch / pacman): explica cómo actualizar.
//
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';

/// ¿Esta plataforma se puede actualizar sola desde la app?
bool get ghostDesktopCanSelfUpdate => Platform.isWindows || Platform.isLinux;

/// Nombre del archivo del Release que le sirve a esta computadora.
String? ghostDesktopAssetName(Iterable<String> available) {
  final names = available.toList();
  String? find(bool Function(String n) test) {
    for (final n in names) {
      if (test(n.toLowerCase())) return n;
    }
    return null;
  }

  if (Platform.isWindows) {
    return find((n) => n == 'ghostmusic-setup.exe') ??
        find((n) => n.endsWith('.exe') && n.contains('setup'));
  }
  if (Platform.isLinux) {
    final appImage = find((n) => n.endsWith('.appimage'));
    final tarball = find((n) => n.endsWith('.tar.gz') && n.contains('linux'));
    final runningAppImage = Platform.environment['APPIMAGE']?.isNotEmpty == true;
    return runningAppImage ? (appImage ?? tarball) : (tarball ?? appImage);
  }
  return null;
}

Future<void> showGhostDesktopUpdate(
  BuildContext context, {
  required String url,
  required String assetName,
  required String version,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GhostDesktopUpdateDialog(
      url: url,
      assetName: assetName,
      version: version,
    ),
  );
}

enum _Stage { checking, downloading, installing, manual, failed }

class _GhostDesktopUpdateDialog extends StatefulWidget {
  const _GhostDesktopUpdateDialog({
    required this.url,
    required this.assetName,
    required this.version,
  });

  final String url;
  final String assetName;
  final String version;

  @override
  State<_GhostDesktopUpdateDialog> createState() =>
      _GhostDesktopUpdateDialogState();
}

class _GhostDesktopUpdateDialogState extends State<_GhostDesktopUpdateDialog> {
  _Stage _stage = _Stage.checking;
  double? _progress;
  int _received = 0;
  int _total = 0;
  String _message = '';
  HttpClient? _client;
  bool _cancelled = false;

  bool get _isAppImageAsset =>
      widget.assetName.toLowerCase().endsWith('.appimage');
  bool get _isTarball => widget.assetName.toLowerCase().endsWith('.tar.gz');

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _cancelled = true;
    _client?.close(force: true);
    super.dispose();
  }

  Future<void> _start() async {
    // Linux instalado por el sistema (pacman, /usr/...): la app no tiene
    // permiso para cambiarse sola.
    if (Platform.isLinux && !_isAppImageAsset) {
      final appDir = File(Platform.resolvedExecutable).parent;
      if (!await _canWrite(appDir)) {
        _showManual(
          'GhostMusic está instalada con el paquete del sistema, así que '
          'Linux no la deja cambiarse sola.\n\n'
          'En Arch / Manjaro, entrá a la carpeta "arch" y corré:\n'
          '  makepkg -si --cleanbuild\n\n'
          'O bajá la versión nueva desde la página de GitHub.',
        );
        return;
      }
    }
    await _download();
  }

  void _showManual(String text) {
    if (!mounted) return;
    setState(() {
      _stage = _Stage.manual;
      _message = text;
    });
  }

  Future<bool> _canWrite(Directory dir) async {
    try {
      final probe = File(
        '${dir.path}/.ghost_write_test_${DateTime.now().microsecondsSinceEpoch}',
      );
      await probe.writeAsString('ok');
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _download() async {
    setState(() {
      _stage = _Stage.downloading;
      _progress = null;
      _received = 0;
      _message = '';
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'GhostMusic-updater';
    _client = client;
    IOSink? sink;
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}${Platform.pathSeparator}ghost_update_${widget.assetName}',
      );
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
          setState(() => _progress = _total > 0 ? _received / _total : null);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (_total > 0 && await file.length() != _total) {
        throw const HttpException('La descarga quedó incompleta.');
      }
      if (!mounted) return;
      setState(() {
        _stage = _Stage.installing;
        _progress = 1;
      });
      await _install(file);
    } on _Cancelled {
      // Se cerró la ventana.
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _message = '$error';
      });
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close(force: true);
      if (identical(_client, client)) _client = null;
    }
  }

  Future<void> _install(File file) async {
    if (Platform.isWindows) {
      await _installWindows(file);
    } else if (_isAppImageAsset) {
      await _installAppImage(file);
    } else if (_isTarball) {
      await _installTarball(file);
    } else {
      throw const FileSystemException('Archivo de actualización desconocido.');
    }
  }

  Future<void> _installWindows(File setup) async {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final installed = await File('$exeDir\\unins000.exe').exists();
    if (!installed) {
      // Versión portable: se abre el instalador normal.
      await Process.start(setup.path, const [], mode: ProcessStartMode.detached);
      _showManual(
        'Tenés la versión portable de GhostMusic. Se abrió el instalador: '
        'seguí los pasos y desde ahí las próximas actualizaciones se '
        'instalan solas.',
      );
      return;
    }
    // Instalada: el instalador corre en silencio, cierra GhostMusic y la
    // vuelve a abrir al terminar.
    await Process.start(
      setup.path,
      const [
        '/VERYSILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/CLOSEAPPLICATIONS',
        '/SP-',
      ],
      mode: ProcessStartMode.detached,
    );
    await _closeSoon();
  }

  Future<void> _installAppImage(File downloaded) async {
    final current = Platform.environment['APPIMAGE'];
    if (current == null || current.isEmpty) {
      throw const FileSystemException('No encontré el AppImage actual.');
    }
    final next = File('$current.new');
    await downloaded.copy(next.path);
    await Process.run('chmod', ['+x', next.path]);
    // En Linux se puede cambiar el archivo aunque esté abierto.
    await next.rename(current);
    await Process.start(current, const [], mode: ProcessStartMode.detached);
    await _closeSoon();
  }

  Future<void> _installTarball(File tarball) async {
    final appDir = File(Platform.resolvedExecutable).parent.path;
    final work = await Directory.systemTemp.createTemp('ghost_update_');
    final untar = await Process.run('tar', ['-xzf', tarball.path, '-C', work.path]);
    if (untar.exitCode != 0) {
      throw ProcessException('tar', const [], '${untar.stderr}', untar.exitCode);
    }
    final source = '${work.path}/GhostMusic/ghostmusic';
    if (!await Directory(source).exists()) {
      throw const FileSystemException('El paquete no trae la app.');
    }
    // Un script chiquito cambia la carpeta cuando GhostMusic ya cerró y la
    // vuelve a abrir. Si algo falla, deja la versión anterior.
    final script = File('${work.path}/actualizar.sh');
    await script.writeAsString('''#!/bin/sh
sleep 1
APP_DIR="$appDir"
SRC="$source"
rm -rf "\$APP_DIR.old"
if mv "\$APP_DIR" "\$APP_DIR.old" && cp -r "\$SRC" "\$APP_DIR"; then
  chmod +x "\$APP_DIR/ghostmusic"
  rm -rf "\$APP_DIR.old"
else
  rm -rf "\$APP_DIR"
  mv "\$APP_DIR.old" "\$APP_DIR"
fi
nohup "\$APP_DIR/ghostmusic" >/dev/null 2>&1 &
rm -rf "${work.path}"
''');
    await Process.start('sh', [script.path], mode: ProcessStartMode.detached);
    await _closeSoon();
  }

  Future<void> _closeSoon() async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    exit(0);
  }

  String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Widget body;
    switch (_stage) {
      case _Stage.checking:
        body = const LinearProgressIndicator(minHeight: 6);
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
      case _Stage.installing:
        body = const Text(
          'Instalando… GhostMusic se va a cerrar un momento y se abre sola '
          'ya actualizada.',
        );
      case _Stage.manual:
        body = Text(_message);
      case _Stage.failed:
        body = Text('No se pudo actualizar: $_message');
    }
    return AlertDialog(
      title: Text('GhostMusic ${widget.version}'),
      content: body,
      actions: [
        if (_stage != _Stage.installing)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_stage == _Stage.downloading ? 'Cancelar' : 'Cerrar'),
          ),
        if (_stage == _Stage.manual || _stage == _Stage.failed)
          TextButton(
            onPressed: () => unawaited(
              launchUrl(
                Uri.parse(AppConstants.appDownloadUrl),
                mode: LaunchMode.externalApplication,
              ),
            ),
            child: const Text('Abrir GitHub'),
          ),
        if (_stage == _Stage.failed)
          FilledButton(onPressed: _download, child: const Text('Reintentar')),
      ],
    );
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}
