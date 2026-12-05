// Descargas automáticas de GhostMusic: las playlists que marques se bajan
// solas y, cada vez que les agregás canciones (en el teléfono o desde la
// sincronización con YouTube Music), se bajan las nuevas.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/domain/entities/playlist.dart';
import '../music/presentation/providers/music_providers.dart';

class GhostAutoDownloads extends ChangeNotifier {
  GhostAutoDownloads._();

  static final GhostAutoDownloads instance = GhostAutoDownloads._();
  static const _key = 'ghost_auto_downloads_v1';
  static const _net = MethodChannel('ghost_music/net');

  final Set<String> ids = {};

  /// Android: no gastar datos móviles.
  bool wifiOnly = true;
  bool _loaded = false;

  static bool get canCheckWifi => !kIsWeb && Platform.isAndroid;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final d = jsonDecode(raw) as Map<String, dynamic>;
        ids.addAll([for (final v in (d['ids'] as List? ?? const [])) '$v']);
        wifiOnly = d['wifiOnly'] as bool? ?? true;
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode({'ids': ids.toList(), 'wifiOnly': wifiOnly}));
    } catch (_) {}
  }

  void toggle(String playlistId, bool value) {
    if (value) {
      ids.add(playlistId);
    } else {
      ids.remove(playlistId);
    }
    notifyListeners();
    unawaited(_save());
  }

  void setWifiOnly(bool value) {
    wifiOnly = value;
    notifyListeners();
    unawaited(_save());
  }

  /// ¿Se puede descargar ahora? (Wi-Fi si así lo pediste.)
  Future<bool> networkAllowed() async {
    if (!wifiOnly || !canCheckWifi) return true;
    try {
      final metered = await _net.invokeMethod<bool>('isMetered');
      return metered != true;
    } catch (_) {
      return true;
    }
  }
}

/// Se escucha en main.dart: revisa las playlists marcadas cuando cambian.
final ghostAutoDownloadsProvider = Provider<void>((ref) {
  final auto = GhostAutoDownloads.instance;
  unawaited(auto.load());
  final lastSignature = <String, String>{};
  Timer? debounce;
  List<Playlist> latest = const [];

  Future<void> run({bool force = false}) async {
    if (auto.ids.isEmpty) return;
    if (!await auto.networkAllowed()) return;
    final controller = ref.read(downloadControllerProvider.notifier);
    for (final playlist in latest) {
      if (!auto.ids.contains(playlist.id)) continue;
      final signature = '${playlist.trackIds.length}:${playlist.trackIds.join(',').hashCode}';
      if (!force && lastSignature[playlist.id] == signature) continue;
      lastSignature[playlist.id] = signature;
      try {
        await controller.downloadPlaylist(playlist);
      } catch (error) {
        debugPrint('GhostAutoDownloads ${playlist.name}: $error');
      }
    }
  }

  void schedule({Duration wait = const Duration(seconds: 4), bool force = false}) {
    debounce?.cancel();
    debounce = Timer(wait, () => unawaited(run(force: force)));
  }

  ref.listen<AsyncValue<List<Playlist>>>(playlistsControllerProvider, (previous, next) {
    final list = next.value;
    if (list == null) return;
    latest = list;
    // Al abrir la app se espera un poco para no frenar el inicio.
    schedule(wait: previous == null ? const Duration(seconds: 15) : const Duration(seconds: 4));
  }, fireImmediately: true);

  void onSettings() => schedule(wait: const Duration(seconds: 1));
  auto.addListener(onSettings);
  ref.onDispose(() {
    debounce?.cancel();
    auto.removeListener(onSettings);
  });
});

// ---------------------------------------------------------------------------
// Pantalla
// ---------------------------------------------------------------------------

Future<void> openGhostAutoDownloads(BuildContext context) {
  unawaited(GhostAutoDownloads.instance.load());
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const GhostAutoDownloadsPage()),
  );
}

class GhostAutoDownloadsPage extends ConsumerWidget {
  const GhostAutoDownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auto = GhostAutoDownloads.instance;
    final playlists = ref.watch(playlistsControllerProvider).value ?? const <Playlist>[];
    final visible = playlists.where((p) => p.deletedAt == null).toList()
      ..sort((a, b) => a.isFavorites ? -1 : (b.isFavorites ? 1 : a.name.compareTo(b.name)));
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF07070A),
      body: ListenableBuilder(
        listenable: auto,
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
              'Descargas\nautomáticas',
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
              'Las playlists que marqués se bajan solas para escucharlas sin internet. '
              'Cuando les agregás canciones, se bajan las nuevas.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
            ),
            const SizedBox(height: 16),
            if (GhostAutoDownloads.canCheckWifi)
              _Card(
                child: SwitchListTile(
                  value: auto.wifiOnly,
                  onChanged: auto.setWifiOnly,
                  secondary: const Icon(Icons.wifi_rounded, color: Color(0xFF64B5F6)),
                  title: const Text('Solo con Wi-Fi', style: TextStyle(color: Colors.white)),
                  subtitle: Text(
                    'No gasta tus datos móviles',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                  ),
                ),
              ),
            const SizedBox(height: 10),
            if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Todavía no tenés playlists.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
                ),
              ),
            for (final p in visible)
              _Card(
                child: SwitchListTile(
                  value: auto.ids.contains(p.id),
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    auto.toggle(p.id, v);
                  },
                  secondary: Icon(
                    p.isFavorites ? Icons.favorite_rounded : Icons.queue_music_rounded,
                    color: p.isFavorites ? const Color(0xFFFF4E7A) : const Color(0xFF9C7BFF),
                  ),
                  title: Text(
                    p.isFavorites ? 'Me gusta' : p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${p.trackIds.length} canciones',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12),
                  ),
                ),
              ),
            if (auto.ids.isNotEmpty) ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(),
                ),
                onPressed: () async {
                  final controller = ref.read(downloadControllerProvider.notifier);
                  var queued = 0;
                  for (final p in visible) {
                    if (!auto.ids.contains(p.id)) continue;
                    try {
                      queued += await controller.downloadPlaylist(p);
                    } catch (_) {}
                  }
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text(
                        queued == 0
                            ? 'Ya tenés todo descargado ✔'
                            : 'Bajando $queued canciones que faltaban',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.download_rounded),
                label: const Text('Bajar ahora lo que falta'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: const Color(0xFF15151B),
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}
