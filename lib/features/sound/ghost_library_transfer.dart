// Pasar la biblioteca a otro teléfono (o PC) por Wi-Fi, con un QR.
//
// El que envía arma el respaldo completo de GhostMusic (playlists, Me gusta,
// historial, ajustes y descargas) y lo ofrece en la red local con una clave
// al azar. El que recibe escanea el QR (o escribe la dirección), lo baja y lo
// restaura. No pasa por internet ni por ninguna nube.
// Funciona entre iPhone, Android y PC.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/constants/app_constants.dart';
import '../music/presentation/providers/music_providers.dart';

const _qrPrefix = 'GHOSTMUSIC:L:';

String _fmtBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}

String _deviceLabel() {
  if (Platform.isIOS) return 'iPhone';
  if (Platform.isAndroid) return 'Android';
  if (Platform.isWindows) return 'PC';
  if (Platform.isMacOS) return 'Mac';
  return 'Linux';
}

/// Dirección de esta compu/teléfono en el Wi-Fi.
Future<String?> _localIp() async {
  try {
    final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    String? fallback;
    for (final i in interfaces) {
      for (final a in i.addresses) {
        final ip = a.address;
        if (a.isLoopback) continue;
        final private = ip.startsWith('192.168.') ||
            ip.startsWith('10.') ||
            RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
        if (!private) continue;
        final name = i.name.toLowerCase();
        // Preferir el Wi-Fi / Ethernet (no VPN ni datos móviles).
        if (name.contains('wlan') || name.startsWith('en') || name.contains('wi-fi') || name.contains('eth')) {
          return ip;
        }
        fallback ??= ip;
      }
    }
    return fallback;
  } catch (_) {
    return null;
  }
}

Future<void> openGhostLibraryTransfer(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostLibraryTransferPage()),
  );
}

class GhostLibraryTransferPage extends StatelessWidget {
  const GhostLibraryTransferPage({super.key});

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, padding.top + 8, 16, padding.bottom + 30),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton.filledTonal(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Pasar a otro\nteléfono',
            style: TextStyle(
              color: Colors.white,
              fontSize: 40,
              height: 1,
              fontWeight: FontWeight.w800,
              letterSpacing: -1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Tus playlists, Me gusta, historial, ajustes y canciones descargadas pasan '
            'directo por el Wi-Fi. Los dos tienen que estar en la misma red.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
          ),
          const SizedBox(height: 22),
          _BigChoice(
            icon: Icons.upload_rounded,
            colors: const [Color(0xFF7B2FF7), Color(0xFFF107A3)],
            title: 'Enviar desde aquí',
            subtitle: 'Este es el teléfono viejo: muestra un QR',
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const _SendPage()),
            ),
          ),
          const SizedBox(height: 12),
          _BigChoice(
            icon: Icons.download_rounded,
            colors: const [Color(0xFF00C6FF), Color(0xFF0072FF)],
            title: 'Recibir aquí',
            subtitle: 'Este es el teléfono nuevo: escanea el QR',
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const _ReceivePage()),
            ),
          ),
        ],
      ),
    );
  }
}

class _BigChoice extends StatelessWidget {
  const _BigChoice({
    required this.icon,
    required this.colors,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final List<Color> colors;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Ink(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
          child: Row(
            children: [
              Icon(icon, color: Colors.white, size: 40),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900),
                    ),
                    Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: 0.85))),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Enviar
// ---------------------------------------------------------------------------

class _SendPage extends ConsumerStatefulWidget {
  const _SendPage();

  @override
  ConsumerState<_SendPage> createState() => _SendPageState();
}

class _SendPageState extends ConsumerState<_SendPage> {
  HttpServer? _server;
  File? _file;
  String? _url;
  String _status = 'Armando el respaldo… (puede tardar si tenés muchas descargas)';
  String? _error;
  int _size = 0;
  int _sent = 0;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final ip = await _localIp();
      if (ip == null) {
        throw const FormatException('No encontré el Wi-Fi. Conectate a una red Wi-Fi e intentá otra vez.');
      }
      final file = await ref.read(settingsControllerProvider.notifier).createBackupFile();
      _file = file;
      _size = await file.length();
      final random = math.Random.secure();
      final token = List.generate(16, (_) => random.nextInt(36).toRadixString(36)).join();
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = server;
      server.listen((request) => unawaited(_handle(request, token)));
      if (!mounted) return;
      setState(() {
        _url = 'http://$ip:${server.port}/$token';
        _status = 'Listo. Escaneá este QR desde el otro teléfono (GhostMusic → Pasar a otro teléfono → Recibir aquí).';
      });
    } catch (error) {
      if (mounted) setState(() => _error = error is FormatException ? error.message : '$error');
    }
  }

  Future<void> _handle(HttpRequest request, String token) async {
    final path = request.uri.path;
    final response = request.response;
    try {
      if (path == '/$token/info') {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({
          'app': 'GhostMusic',
          'version': AppConstants.appVersion,
          'device': _deviceLabel(),
          'size': _size,
        }));
        await response.close();
        return;
      }
      if (path == '/$token/backup.zip' && _file != null) {
        response.headers.contentType = ContentType('application', 'zip');
        response.contentLength = _size;
        if (mounted) setState(() => _status = 'Enviando…');
        var sent = 0;
        await response.addStream(
          _file!.openRead().map((chunk) {
            sent += chunk.length;
            if (mounted && (sent - _sent > 256 * 1024 || sent == _size)) {
              setState(() => _sent = sent);
            }
            return chunk;
          }),
        );
        await response.close();
        if (mounted && sent >= _size) {
          setState(() {
            _done = true;
            _status = '¡Listo! Ya se envió todo. El otro teléfono lo está guardando.';
          });
        }
        return;
      }
      response.statusCode = HttpStatus.notFound;
      await response.close();
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    unawaited(_server?.close(force: true));
    final file = _file;
    if (file != null) unawaited(file.delete().catchError((Object _) => file));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('Enviar biblioteca'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(20, 8, 20, padding.bottom + 24),
        children: [
          if (_error != null)
            Text(_error!, style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 15))
          else if (url == null) ...[
            const SizedBox(height: 60),
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 18),
            Text(_status, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
          ] else ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: QrImageView(
                  data: '$_qrPrefix$url',
                  size: 250,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 14),
            SelectableText(
              url,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            Text(
              'Tamaño: ${_fmtBytes(_size)}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            if (_sent > 0 && _size > 0)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _sent / _size,
                  minHeight: 6,
                  color: const Color(0xFFF107A3),
                  backgroundColor: Colors.white10,
                ),
              ),
            const SizedBox(height: 10),
            Text(
              _status,
              textAlign: TextAlign.center,
              style: TextStyle(color: _done ? const Color(0xFF8CF7B5) : Colors.white70),
            ),
            const SizedBox(height: 14),
            Text(
              'Dejá esta pantalla abierta hasta que termine.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Recibir
// ---------------------------------------------------------------------------

class _ReceivePage extends ConsumerStatefulWidget {
  const _ReceivePage();

  @override
  ConsumerState<_ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends ConsumerState<_ReceivePage> {
  final _manual = TextEditingController();
  MobileScannerController? _scanner;
  bool _busy = false;
  String? _status;
  double? _progress;
  bool _done = false;

  bool get _canScan => Platform.isIOS || Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (_canScan) _scanner = MobileScannerController();
  }

  @override
  void dispose() {
    _manual.dispose();
    unawaited(_scanner?.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_busy || _done) return;
    for (final code in capture.barcodes) {
      final raw = code.rawValue ?? '';
      if (raw.startsWith(_qrPrefix)) {
        unawaited(_receive(raw.substring(_qrPrefix.length)));
        return;
      }
    }
  }

  Future<void> _receive(String input) async {
    var base = input.trim();
    if (base.startsWith(_qrPrefix)) base = base.substring(_qrPrefix.length);
    if (!base.startsWith('http')) base = 'http://$base';
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final uri = Uri.tryParse(base);
    if (uri == null || uri.host.isEmpty) {
      setState(() => _status = 'Esa dirección no está bien escrita.');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Conectando…';
      _progress = null;
    });
    unawaited(_scanner?.stop());
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    File? temp;
    try {
      final infoRequest = await client.getUrl(Uri.parse('$base/info'));
      final infoResponse = await infoRequest.close();
      if (infoResponse.statusCode != 200) throw const FormatException('El otro teléfono no respondió. ¿Están en el mismo Wi-Fi?');
      final info = jsonDecode(await infoResponse.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final size = (info['size'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('¿Reemplazar tu biblioteca?'),
          content: Text(
            'Vas a recibir la biblioteca de ${info['device'] ?? 'otro teléfono'} '
            '(GhostMusic ${info['version'] ?? ''}, ${_fmtBytes(size)}).\n\n'
            'Lo que tenés ahora en este teléfono (playlists, descargas y ajustes) se '
            'cambia por lo que viene.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Recibir')),
          ],
        ),
      );
      if (ok != true) {
        if (mounted) {
          setState(() {
            _busy = false;
            _status = null;
          });
        }
        unawaited(_scanner?.start());
        return;
      }
      setState(() => _status = 'Recibiendo…');
      final dir = await getTemporaryDirectory();
      temp = File('${dir.path}/ghost_transfer_${DateTime.now().millisecondsSinceEpoch}.zip');
      final request = await client.getUrl(Uri.parse('$base/backup.zip'));
      final response = await request.close();
      if (response.statusCode != 200) throw const FormatException('No se pudo bajar el respaldo.');
      final total = response.contentLength > 0 ? response.contentLength : size;
      final sink = temp.openWrite();
      var got = 0;
      await for (final chunk in response) {
        sink.add(chunk);
        got += chunk.length;
        if (mounted && total > 0) {
          setState(() {
            _progress = got / total;
            _status = 'Recibiendo… ${_fmtBytes(got)} de ${_fmtBytes(total)}';
          });
        }
      }
      await sink.close();
      if (total > 0 && got < total) throw const FormatException('Se cortó la conexión. Intentá otra vez.');
      if (mounted) {
        setState(() {
          _progress = null;
          _status = 'Guardando tu biblioteca…';
        });
      }
      await ref.read(settingsControllerProvider.notifier).restoreBackupFile(temp.path);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _done = true;
        _status = '¡Listo! Tu biblioteca ya está en este teléfono 🎉';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _progress = null;
        _status = error is FormatException
            ? error.message
            : 'No se pudo recibir: $error\n¿Están los dos en el mismo Wi-Fi?';
      });
      unawaited(_scanner?.start());
    } finally {
      client.close(force: true);
      if (temp != null) unawaited(temp.delete().catchError((Object _) => temp!));
    }
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('Recibir biblioteca'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(20, 8, 20, padding.bottom + 24),
        children: [
          if (_canScan && !_busy && !_done)
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: SizedBox(
                height: 300,
                child: MobileScanner(controller: _scanner, onDetect: _onDetect),
              ),
            ),
          if (_canScan && !_busy && !_done) const SizedBox(height: 14),
          if (!_done) ...[
            Text(
              _canScan
                  ? 'Apuntá al QR del otro teléfono, o escribí la dirección que sale abajo del QR:'
                  : 'Escribí la dirección que sale abajo del QR en el otro teléfono:',
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _manual,
                    enabled: !_busy,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'http://192.168.…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : () => unawaited(_receive(_manual.text)),
                  child: const Text('Recibir'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          if (_progress != null || _busy)
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _progress,
                minHeight: 6,
                color: const Color(0xFF00C6FF),
                backgroundColor: Colors.white10,
              ),
            ),
          if (_status != null) ...[
            const SizedBox(height: 10),
            Text(
              _status!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _done ? const Color(0xFF8CF7B5) : Colors.white70,
                fontSize: _done ? 18 : 14,
                fontWeight: _done ? FontWeight.w800 : FontWeight.w400,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
