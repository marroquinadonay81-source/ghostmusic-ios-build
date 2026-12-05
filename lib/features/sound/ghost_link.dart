// Conectar dispositivos por Wi-Fi (GhostMusic Link).
//
// Un equipo se vuelve "anfitrión" (por ejemplo la PC) y muestra un QR. Desde
// otro teléfono con GhostMusic lo escaneás y lo controlás: play/pausa,
// siguiente, anterior, adelantar, volumen, y podés mandarle lo que suena en
// tu teléfono para que siga allá. También se controla desde cualquier
// navegador (la misma dirección abre un control web). Todo va por la red
// local, con una clave al azar en la dirección.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/player/player_service.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_bridge.dart' show ghostTrackFromMap, ghostTrackToMap;

const _qrPrefix = 'GHOSTMUSIC:R:';
final RegExp _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

String _deviceName() {
  if (Platform.isIOS) return 'iPhone';
  if (Platform.isAndroid) return 'Android';
  if (Platform.isWindows) return 'PC (Windows)';
  if (Platform.isMacOS) return 'Mac';
  return 'Linux';
}

Future<String?> _localIp() async {
  try {
    String? fallback;
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        final ip = a.address;
        if (a.isLoopback) continue;
        final private = ip.startsWith('192.168.') ||
            ip.startsWith('10.') ||
            RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
        if (!private) continue;
        final name = i.name.toLowerCase();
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

/// Lo que suena, para mandarlo a otro equipo.
TrackInfo? ghostLinkTrackFromSnapshot(PlayerSnapshot? s) {
  final id = (s?.trackId ?? '').trim();
  if (s == null || !_videoId.hasMatch(id)) return null;
  return TrackInfo(
    id: id,
    title: s.title ?? '',
    artist: s.artist ?? '',
    url: 'https://music.youtube.com/watch?v=$id',
    thumbnailUrl: s.thumbnailUrl,
    duration: s.duration,
    metadataSource: TrackMetadataSource.youtubeMusic,
  );
}

// ---------------------------------------------------------------------------
// Anfitrión
// ---------------------------------------------------------------------------

class GhostLinkHost extends ChangeNotifier {
  GhostLinkHost._();

  static final GhostLinkHost instance = GhostLinkHost._();

  HttpServer? _server;
  ProviderContainer? _container;
  String? url;
  String? error;
  int clients = 0;
  DateTime? _lastClient;

  bool get running => _server != null;

  Future<void> start(ProviderContainer container) async {
    if (_server != null) return;
    _container = container;
    error = null;
    final ip = await _localIp();
    if (ip == null) {
      error = 'No encontré el Wi-Fi. Conectate a una red Wi-Fi.';
      notifyListeners();
      return;
    }
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 47820);
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    final random = math.Random.secure();
    final token = List.generate(10, (_) => random.nextInt(36).toRadixString(36)).join();
    _server = server;
    url = 'http://$ip:${server.port}/$token';
    server.listen((request) => unawaited(_handle(request, token)));
    notifyListeners();
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    url = null;
    notifyListeners();
  }

  Map<String, Object?> _state() {
    final s = _container?.read(playerControllerProvider).value;
    return {
      'device': _deviceName(),
      'title': s?.title ?? '',
      'artist': s?.artist ?? '',
      'thumb': s?.thumbnailUrl,
      'position': s?.position.inMilliseconds ?? 0,
      'duration': s?.duration?.inMilliseconds ?? 0,
      'playing': s?.status == PlayerStatus.playing,
      'volume': s?.volume ?? 1,
    };
  }

  Future<void> _command(Map<String, dynamic> body) async {
    final c = _container;
    if (c == null) return;
    final player = c.read(playerControllerProvider.notifier);
    switch (body['action']) {
      case 'toggle':
        await player.togglePlayPause();
      case 'next':
        await player.playNext();
      case 'prev':
        await player.playPrevious();
      case 'seek':
        final ms = (body['ms'] as num?)?.toInt();
        if (ms != null) await player.seek(Duration(milliseconds: math.max(0, ms)));
      case 'volume':
        final v = (body['value'] as num?)?.toDouble();
        if (v != null) await player.setVolume(v.clamp(0.0, 1.0));
      case 'play':
        final track = ghostTrackFromMap(body['track']);
        if (track == null) return;
        await player.playRemote(track);
        final ms = (body['ms'] as num?)?.toInt() ?? 0;
        if (ms > 1500) {
          // Que siga donde iba en el otro equipo.
          await Future<void>.delayed(const Duration(milliseconds: 1500));
          await player.seek(Duration(milliseconds: ms + 1500));
        }
    }
  }

  void _seen() {
    final now = DateTime.now();
    final first = _lastClient == null || now.difference(_lastClient!) > const Duration(seconds: 10);
    _lastClient = now;
    if (first) {
      clients++;
      notifyListeners();
    }
  }

  Future<void> _handle(HttpRequest request, String token) async {
    final res = request.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    try {
      final path = request.uri.path;
      if (!path.startsWith('/$token')) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final rest = path.substring(token.length + 1);
      if (rest == '/state') {
        _seen();
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_state()));
      } else if (rest == '/cmd' && request.method == 'POST') {
        _seen();
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
        await _command(body);
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(_state()));
      } else if (rest == '' || rest == '/') {
        res.headers.contentType = ContentType.html;
        res.write(_webRemote);
      } else {
        res.statusCode = HttpStatus.notFound;
      }
      await res.close();
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }
}

/// Control web (para cualquier navegador del Wi-Fi).
const String _webRemote = r'''<!DOCTYPE html><html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>GhostMusic · Control</title>
<style>
body{margin:0;font-family:system-ui,sans-serif;background:#07070c;color:#fff;display:flex;min-height:100vh;align-items:center;justify-content:center}
.c{width:min(420px,92vw);text-align:center}
img{width:100%;aspect-ratio:1;object-fit:cover;border-radius:28px;background:#1a1a24;box-shadow:0 20px 60px #0008}
h1{font-size:22px;margin:18px 0 4px}p{margin:0;color:#fff9}
.bar{height:6px;background:#ffffff1a;border-radius:3px;margin:18px 0 6px;cursor:pointer}
.bar i{display:block;height:100%;background:linear-gradient(90deg,#7b2ff7,#f107a3);border-radius:3px;width:0}
.t{display:flex;justify-content:space-between;font-size:12px;color:#fff8}
.b{display:flex;justify-content:center;gap:18px;margin:18px 0}
button{border:0;border-radius:50%;width:64px;height:64px;font-size:24px;background:#ffffff14;color:#fff;cursor:pointer}
button.p{width:80px;height:80px;background:linear-gradient(135deg,#7b2ff7,#f107a3)}
input{width:100%}small{color:#fff6}
</style></head><body><div class="c">
<img id="a" alt=""><h1 id="t">GhostMusic</h1><p id="r"></p>
<div class="bar" id="bar"><i id="f"></i></div><div class="t"><span id="p">0:00</span><span id="d">0:00</span></div>
<div class="b"><button onclick="cmd({action:'prev'})">⏮</button><button class="p" id="pp" onclick="cmd({action:'toggle'})">⏯</button><button onclick="cmd({action:'next'})">⏭</button></div>
<input type="range" min="0" max="100" id="v" onchange="cmd({action:'volume',value:this.value/100})"><br><small id="dev"></small>
</div><script>
const base=location.pathname.replace(/\/$/,'');let dur=0;
const f=s=>{s=Math.floor(s/1000);return Math.floor(s/60)+':'+String(s%60).padStart(2,'0')};
function show(s){t.textContent=s.title||'Nada sonando';r.textContent=s.artist||'';if(s.thumb)a.src=s.thumb;
dur=s.duration;p.textContent=f(s.position);d.textContent=f(s.duration);f_.style.width=(s.duration?s.position/s.duration*100:0)+'%';
pp.textContent=s.playing?'⏸':'▶';if(document.activeElement!==v)v.value=Math.round(s.volume*100);dev.textContent='Controlando: '+s.device}
const f_=document.getElementById('f');
async function load(){try{show(await (await fetch(base+'/state')).json())}catch(e){}}
async function cmd(b){try{show(await (await fetch(base+'/cmd',{method:'POST',body:JSON.stringify(b)})).json())}catch(e){}}
bar.onclick=e=>{const x=e.offsetX/bar.clientWidth;cmd({action:'seek',ms:Math.round(x*dur)})};
load();setInterval(load,1000);
</script></body></html>''';

// ---------------------------------------------------------------------------
// Pantallas
// ---------------------------------------------------------------------------

Future<void> openGhostLink(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostLinkPage()),
  );
}

class GhostLinkPage extends StatelessWidget {
  const GhostLinkPage({super.key});

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final host = GhostLinkHost.instance;
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      body: ListenableBuilder(
        listenable: host,
        builder: (context, _) => ListView(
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
              'Conectar\ndispositivos',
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
              'Controlá GhostMusic de otro equipo desde este teléfono, o mandale lo que suena. '
              'Los dos en el mismo Wi-Fi.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
            ),
            const SizedBox(height: 20),
            _Choice(
              icon: Icons.cast_rounded,
              colors: const [Color(0xFF11998E), Color(0xFF38EF7D)],
              title: host.running ? 'Este equipo se puede controlar' : 'Dejar que me controlen',
              subtitle: host.running
                  ? 'Tocá para ver el QR · ${host.clients} conexión(es)'
                  : 'Muestra un QR (ideal en la PC)',
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const _HostPage()),
              ),
            ),
            const SizedBox(height: 12),
            _Choice(
              icon: Icons.settings_remote_rounded,
              colors: const [Color(0xFF7B2FF7), Color(0xFFF107A3)],
              title: 'Controlar otro equipo',
              subtitle: 'Escaneá el QR del otro equipo',
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const _ConnectPage()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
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
              Icon(icon, color: Colors.white, size: 38),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900)),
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

class _HostPage extends ConsumerStatefulWidget {
  const _HostPage();

  @override
  ConsumerState<_HostPage> createState() => _HostPageState();
}

class _HostPageState extends ConsumerState<_HostPage> {
  @override
  void initState() {
    super.initState();
    final host = GhostLinkHost.instance;
    if (!host.running) {
      final container = ProviderScope.containerOf(context, listen: false);
      unawaited(host.start(container));
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = GhostLinkHost.instance;
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('Dejar que me controlen'),
      ),
      body: ListenableBuilder(
        listenable: host,
        builder: (context, _) {
          final url = host.url;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (host.error != null)
                Text(host.error!, style: const TextStyle(color: Color(0xFFFF8A80)))
              else if (url == null)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28)),
                    child: QrImageView(data: '$_qrPrefix$url', size: 240, backgroundColor: Colors.white),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Escaneálo desde GhostMusic en tu teléfono:\nConectar dispositivos → Controlar otro equipo',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 14),
                Text(
                  'O abrí esta dirección en cualquier navegador del Wi-Fi:',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12.5),
                ),
                SelectableText(
                  url,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFF8CF7B5), fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 18),
                Text(
                  host.clients == 0 ? 'Esperando conexión…' : '${host.clients} conexión(es) desde que lo prendiste',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  onPressed: () async {
                    await host.stop();
                    if (context.mounted) Navigator.of(context).maybePop();
                  },
                  icon: const Icon(Icons.power_settings_new_rounded),
                  label: const Text('Dejar de compartir'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Sigue activo aunque cierres esta pantalla, mientras la app esté abierta.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 12),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ConnectPage extends StatefulWidget {
  const _ConnectPage();

  @override
  State<_ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<_ConnectPage> {
  final _manual = TextEditingController();
  MobileScannerController? _scanner;
  bool _opened = false;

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

  void _open(String raw) {
    var base = raw.trim();
    if (base.startsWith(_qrPrefix)) base = base.substring(_qrPrefix.length);
    if (!base.startsWith('http')) base = 'http://$base';
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (Uri.tryParse(base)?.host.isEmpty ?? true) return;
    _opened = true;
    unawaited(_scanner?.stop());
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => _RemotePage(base: base)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('Controlar otro equipo'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_canScan)
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: SizedBox(
                height: 300,
                child: MobileScanner(
                  controller: _scanner,
                  onDetect: (capture) {
                    if (_opened) return;
                    for (final code in capture.barcodes) {
                      final raw = code.rawValue ?? '';
                      if (raw.startsWith(_qrPrefix)) {
                        _open(raw);
                        return;
                      }
                    }
                  },
                ),
              ),
            ),
          const SizedBox(height: 14),
          Text(
            _canScan ? 'O escribí la dirección del otro equipo:' : 'Escribí la dirección del otro equipo:',
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _manual,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(hintText: 'http://192.168.…', border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => _open(_manual.text), child: const Text('Conectar')),
            ],
          ),
        ],
      ),
    );
  }
}

/// Control remoto de otro equipo.
class _RemotePage extends ConsumerStatefulWidget {
  const _RemotePage({required this.base});

  final String base;

  @override
  ConsumerState<_RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends ConsumerState<_RemotePage> {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  Map<String, dynamic>? _state;
  String? _error;
  Timer? _timer;
  double? _dragVolume;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _client.close(force: true);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final req = await _client.getUrl(Uri.parse('${widget.base}/state'));
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (!mounted) return;
      setState(() {
        _state = jsonDecode(body) as Map<String, dynamic>;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Sin conexión con el otro equipo. ¿Siguen en el mismo Wi-Fi?');
    }
  }

  Future<void> _cmd(Map<String, Object?> body) async {
    HapticFeedback.selectionClick();
    try {
      final req = await _client.postUrl(Uri.parse('${widget.base}/cmd'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      if (mounted) setState(() => _state = jsonDecode(text) as Map<String, dynamic>);
    } catch (_) {}
  }

  Future<void> _sendMine() async {
    final snap = ref.read(playerControllerProvider).value;
    final track = ghostLinkTrackFromSnapshot(snap);
    if (track == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Esta canción no se puede mandar (no es de YouTube Music).')),
      );
      return;
    }
    await _cmd({
      'action': 'play',
      'track': ghostTrackToMap(track),
      'ms': snap?.position.inMilliseconds ?? 0,
    });
    if (snap?.status == PlayerStatus.playing) {
      await ref.read(playerControllerProvider.notifier).togglePlayPause();
    }
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('"${track.title}" sigue en ${_state?['device'] ?? 'el otro equipo'} 🎶')),
      );
    }
  }

  String _fmt(int ms) {
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    final position = (s?['position'] as num?)?.toInt() ?? 0;
    final duration = (s?['duration'] as num?)?.toInt() ?? 0;
    final playing = s?['playing'] == true;
    final volume = _dragVolume ?? ((s?['volume'] as num?)?.toDouble() ?? 1);
    final thumb = s?['thumb'] as String?;
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text('Controlando ${s?['device'] ?? '…'}'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 30),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: const TextStyle(color: Color(0xFFFF8A80))),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: SizedBox(
              width: width,
              height: width - 48,
              child: thumb == null
                  ? Container(
                      color: const Color(0xFF1A1A24),
                      child: const Icon(Icons.music_note_rounded, color: Colors.white24, size: 80),
                    )
                  : Image.network(thumb, fit: BoxFit.cover, errorBuilder: (_, _, _) => Container(color: const Color(0xFF1A1A24))),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            (s?['title'] as String?)?.isNotEmpty == true ? s!['title'] as String : 'Nada sonando',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900),
          ),
          Text(
            s?['artist'] as String? ?? '',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 16),
          ),
          const SizedBox(height: 10),
          Slider(
            value: duration <= 0 ? 0 : (position / duration).clamp(0.0, 1.0),
            onChanged: duration <= 0 ? null : (_) {},
            onChangeEnd: duration <= 0 ? null : (v) => unawaited(_cmd({'action': 'seek', 'ms': (v * duration).round()})),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_fmt(position), style: const TextStyle(color: Colors.white54, fontSize: 12)),
              Text(_fmt(duration), style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                iconSize: 44,
                color: Colors.white,
                onPressed: () => unawaited(_cmd({'action': 'prev'})),
                icon: const Icon(Icons.skip_previous_rounded),
              ),
              GestureDetector(
                onTap: () => unawaited(_cmd({'action': 'toggle'})),
                child: Container(
                  width: 84,
                  height: 84,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [Color(0xFF7B2FF7), Color(0xFFF107A3)]),
                  ),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 46),
                ),
              ),
              IconButton(
                iconSize: 44,
                color: Colors.white,
                onPressed: () => unawaited(_cmd({'action': 'next'})),
                icon: const Icon(Icons.skip_next_rounded),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.volume_down_rounded, color: Colors.white54),
              Expanded(
                child: Slider(
                  value: volume.clamp(0.0, 1.0),
                  onChanged: (v) => setState(() => _dragVolume = v),
                  onChangeEnd: (v) {
                    _dragVolume = null;
                    unawaited(_cmd({'action': 'volume', 'value': v}));
                  },
                ),
              ),
              const Icon(Icons.volume_up_rounded, color: Colors.white54),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
            onPressed: () => unawaited(_sendMine()),
            icon: const Icon(Icons.send_to_mobile_rounded),
            label: const Text('Mandar lo que suena aquí a ese equipo'),
          ),
        ],
      ),
    );
  }
}
