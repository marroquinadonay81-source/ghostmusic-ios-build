// Códigos QR con el fantasmita para compartir canciones, playlists y Blends.
// - Canción: el QR lleva la canción (título, artista, id).
// - Playlist: el QR lleva un código; la lista viaja por el puente (dura unas
//   horas) y quien escanea recibe una copia en su Biblioteca.
// - Blend: el QR lleva el código del Blend.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../music/domain/entities/playlist.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_blend.dart';
import 'ghost_bridge.dart';

const _qrPrefix = 'GHOSTMUSIC:';

String ghostTrackQrData(TrackInfo track) {
  final json = jsonEncode(ghostTrackToMap(track));
  return '${_qrPrefix}T:${base64Url.encode(utf8.encode(json))}';
}

String ghostPlaylistQrData(String code) => '${_qrPrefix}P:$code';
String ghostBlendQrData(String code) => '${_qrPrefix}B:$code';

String? ghostBlendCodeFromQr(String data) {
  final text = data.trim();
  if (text.startsWith('${_qrPrefix}B:')) {
    return text.substring('${_qrPrefix}B:'.length);
  }
  // También sirve un código escrito a mano.
  final code = GhostBridge.normalizeCode(text);
  return code.length >= 6 && code.length <= 8 ? code : null;
}

/// La cámara para escanear solo existe en el celular.
bool get ghostQrScannerAvailable => Platform.isAndroid || Platform.isIOS;

/// El QR con el fantasmita en el centro.
class GhostQrView extends StatelessWidget {
  const GhostQrView({required this.data, this.size = 240, super.key});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(color: Color(0x55000000), blurRadius: 18),
        ],
      ),
      child: QrImageView(
        data: data,
        size: size,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.white,
        errorCorrectionLevel: QrErrorCorrectLevel.H,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.circle,
          color: Color(0xFF2B1B5C),
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.circle,
          color: Color(0xFF3A2A7A),
        ),
        embeddedImage: const AssetImage('assets/icons/ghost_icon.png'),
        embeddedImageStyle: QrEmbeddedImageStyle(
          size: Size.square(size * 0.22),
        ),
      ),
    );
  }
}

Future<void> _showQrSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required String data,
  String? footer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF111116),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 18),
            GhostQrView(data: data),
            const SizedBox(height: 16),
            Text(
              footer ??
                  'Escanealo con GhostMusic: Biblioteca › Escanear QR.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60),
            ),
          ],
        ),
      ),
    ),
  );
}

/// QR de una canción.
Future<void> showGhostTrackQr(BuildContext context, TrackInfo track) {
  return _showQrSheet(
    context,
    title: track.title,
    subtitle: track.artist,
    data: ghostTrackQrData(track),
  );
}

/// QR de una playlist: sube la lista al puente y muestra el código.
Future<void> showGhostPlaylistQr(
  BuildContext context,
  WidgetRef ref,
  Playlist playlist,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final items = <Map<String, Object?>>[];
  try {
    final catalog = await ref
        .read(databaseServiceProvider)
        .getCatalogPlaylist(playlist.id);
    for (final entry in catalog?.entries ?? const []) {
      if (entry.isDeleted) continue;
      final id = entry.videoId?.trim();
      if (id == null || id.isEmpty) continue;
      items.add({
        'i': id,
        't': entry.track.title,
        'a': entry.track.artists.join(', '),
        if (entry.track.thumbnailUrl != null) 'th': entry.track.thumbnailUrl,
        if (entry.track.duration != null)
          's': entry.track.duration!.inSeconds,
      });
      if (items.length >= 500) break;
    }
  } on Object {
    // se queda vacía
  }
  if (items.isEmpty) {
    messenger?.showSnackBar(
      const SnackBar(
        content: Text(
          'Esta playlist no tiene canciones de internet para compartir.',
        ),
      ),
    );
    return;
  }
  final code = GhostBridge.newCode(8);
  try {
    await GhostBridge.publish('ghostmusic-qrpl-${code.toLowerCase()}', {
      'v': 1,
      'n': playlist.isFavorites ? 'Me gusta' : playlist.name,
      'items': items,
    });
  } on Object {
    messenger?.showSnackBar(
      const SnackBar(content: Text('No se pudo preparar el QR. Revisá tu internet.')),
    );
    return;
  }
  if (!context.mounted) return;
  await _showQrSheet(
    context,
    title: playlist.isFavorites ? 'Me gusta' : playlist.name,
    subtitle: '${items.length} canciones',
    data: ghostPlaylistQrData(code),
    footer:
        'Escanealo con GhostMusic (Biblioteca › Escanear QR). '
        'El código sirve por unas horas.',
  );
}

/// Abre la cámara y devuelve lo que diga el QR (o null).
Future<String?> scanGhostQr(BuildContext context) {
  if (!ghostQrScannerAvailable) return Future<String?>.value();
  return Navigator.of(context).push<String>(
    MaterialPageRoute<String>(builder: (_) => const _GhostQrScannerPage()),
  );
}

/// Escanear y hacer lo que corresponda (sonar la canción, copiar la
/// playlist o unirse al Blend).
Future<void> scanAndOpenGhostQr(BuildContext context, WidgetRef ref) async {
  final data = await scanGhostQr(context);
  if (data == null || !context.mounted) return;
  await openGhostQrData(context, ref, data);
}

Future<void> openGhostQrData(
  BuildContext context,
  WidgetRef ref,
  String data,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  final text = data.trim();
  if (!text.startsWith(_qrPrefix)) {
    say('Ese QR no es de GhostMusic.');
    return;
  }
  final body = text.substring(_qrPrefix.length);
  if (body.startsWith('T:')) {
    try {
      final json = utf8.decode(base64Url.decode(body.substring(2)));
      final track = ghostTrackFromMap(jsonDecode(json));
      if (track == null) throw const FormatException();
      await ref.read(playerControllerProvider.notifier).playRemote(track);
      say('Sonando: ${track.title}');
    } on Object {
      say('No pude leer esa canción.');
    }
    return;
  }
  if (body.startsWith('P:')) {
    final code = body.substring(2);
    say('Buscando la playlist…');
    final messages = await GhostBridge.fetchAll(
      'ghostmusic-qrpl-${code.toLowerCase()}',
    );
    if (messages.isEmpty) {
      say('Ese QR ya venció. Pedí que te lo vuelvan a mostrar.');
      return;
    }
    final latest = messages.last;
    final tracks = <TrackInfo>[
      for (final raw in (latest['items'] as List? ?? const []))
        if (ghostTrackFromMap(raw) case final track?) track,
    ];
    if (tracks.isEmpty) {
      say('La playlist venía vacía.');
      return;
    }
    final name = (latest['n'] as String?)?.trim();
    final playlists = ref.read(playlistsControllerProvider.notifier);
    final playlist = await playlists.create(
      name == null || name.isEmpty ? 'Playlist compartida' : name,
    );
    if (playlist == null) {
      say('No se pudo crear la playlist.');
      return;
    }
    await playlists.addRemoteTracksToPlaylist(playlist.id, tracks);
    say('¡Listo! "${playlist.name}" ya está en tu Biblioteca.');
    return;
  }
  if (body.startsWith('B:')) {
    if (!context.mounted) return;
    await showGhostBlend(context, joinCode: body.substring(2));
    return;
  }
  say('Ese QR no es de GhostMusic.');
}

class _GhostQrScannerPage extends StatefulWidget {
  const _GhostQrScannerPage();

  @override
  State<_GhostQrScannerPage> createState() => _GhostQrScannerPageState();
}

class _GhostQrScannerPageState extends State<_GhostQrScannerPage> {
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
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Escanear QR'),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: 3),
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
            ),
          ),
          const Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Text(
              'Apuntá al QR de GhostMusic (canción, playlist o Blend).',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
        ],
      ),
    );
  }
}
