import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_sound.dart';
import 'ghost_sound_widgets.dart';

/// "Escuchando GhostMusic" en Discord (Rich Presence por la tubería local
/// que abre la app de Discord en Windows). No usa internet ni tokens.
class GhostDiscordPresence {
  GhostDiscordPresence._();

  static final GhostDiscordPresence instance = GhostDiscordPresence._();

  /// Application ID de la app "GhostMusic" en discord.com/developers.
  static const applicationId = '1571282785686257825';

  _Pipe? _pipe;
  String _lastKey = '';
  DateTime _lastAttempt = DateTime.fromMillisecondsSinceEpoch(0);

  String get _appId {
    final custom = GhostSoundSettings.instance.discordAppId;
    return custom.isNotEmpty ? custom : applicationId;
  }

  bool get _configured => _appId.isNotEmpty && !_appId.startsWith('PEGAR');

  bool _connect() {
    if (_pipe != null) return true;
    if (!Platform.isWindows || !_configured) return false;
    // No reintenta a cada rato si Discord está cerrado.
    if (DateTime.now().difference(_lastAttempt) < const Duration(seconds: 20)) {
      return false;
    }
    _lastAttempt = DateTime.now();
    for (var i = 0; i < 10; i++) {
      final pipe = _Pipe.open('\\\\.\\pipe\\discord-ipc-$i');
      if (pipe == null) continue;
      if (pipe.send(0, {'v': 1, 'client_id': _appId})) {
        pipe.drain();
        _pipe = pipe;
        return true;
      }
      pipe.close();
    }
    return false;
  }

  void update(PlayerSnapshot? snapshot) {
    if (!GhostSoundSettings.instance.discordEnabled) {
      if (_lastKey.isNotEmpty) clear();
      return;
    }
    final playing = snapshot != null &&
        snapshot.title != null &&
        snapshot.status == PlayerStatus.playing;
    final startBucket = playing
        ? ((DateTime.now().millisecondsSinceEpoch -
                      snapshot.position.inMilliseconds) /
                  5000)
              .round()
        : 0;
    final key = playing
        ? '${snapshot.title}|${snapshot.artist}|$startBucket'
        : 'idle';
    if (key == _lastKey) return;
    _lastKey = key;
    if (!_connect()) return;
    Map<String, Object?>? activity;
    if (playing) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final start = now - snapshot.position.inMilliseconds;
      final duration = snapshot.duration;
      final thumb = snapshot.thumbnailUrl;
      activity = {
        'type': 2,
        'details': _cut(snapshot.title!),
        'state': _cut(snapshot.artist ?? 'GhostMusic'),
        'timestamps': {
          'start': start,
          if (duration != null && duration > Duration.zero)
            'end': start + duration.inMilliseconds,
        },
        'assets': {
          if (thumb != null && thumb.startsWith('http')) 'large_image': thumb,
          'large_text': _cut(snapshot.album ?? snapshot.title!),
          'small_text': 'GhostMusic',
        },
      };
    }
    final ok = _pipe!.send(1, {
      'cmd': 'SET_ACTIVITY',
      'args': {'pid': pid, 'activity': activity},
      'nonce': '${DateTime.now().microsecondsSinceEpoch}',
    });
    if (ok) {
      _pipe!.drain();
    } else {
      _pipe!.close();
      _pipe = null;
    }
  }

  void clear() {
    _lastKey = '';
    final pipe = _pipe;
    if (pipe == null) return;
    pipe.send(1, {
      'cmd': 'SET_ACTIVITY',
      'args': {'pid': pid, 'activity': null},
      'nonce': '${DateTime.now().microsecondsSinceEpoch}',
    });
    pipe.drain();
  }

  String _cut(String text) => text.length <= 120 ? text : text.substring(0, 120);
}

/// Escucha al reproductor y actualiza Discord. Va en la raíz de la app.
class GhostDiscordBridge extends ConsumerWidget {
  const GhostDiscordBridge({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (Platform.isWindows) {
      // Modo exclusivo + crossfade = dos reproductores peleando por el DAC
      // (distorsión). Si están los dos, se apaga el crossfade.
      final crossfade = ref.watch(
        settingsControllerProvider.select(
          (settings) => settings.value?.crossfadeEnabled ?? false,
        ),
      );
      ref.watch(ghostSoundTickProvider);
      if (crossfade && GhostSoundSettings.instance.exclusive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(settingsControllerProvider.notifier).setCrossfadeEnabled(false);
        });
      }
      ref.listen(playerControllerProvider, (_, next) {
        GhostDiscordPresence.instance.update(next.value);
      });
      ref.listen(ghostSoundTickProvider, (_, _) {
        GhostDiscordPresence.instance.update(
          ref.read(playerControllerProvider).value,
        );
      });
    }
    return child;
  }
}

/// Fila de Ajustes para activar Discord.
class GhostDiscordTile extends StatelessWidget {
  const GhostDiscordTile({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = GhostSoundSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => GhostSettingsTile(
      icon: Icons.headset_mic_rounded,
      color: const Color(0xFF5865F2),
      title: 'Mostrar en Discord lo que escucho',
      subtitle:
          'Aparece "Escuchando" con la canción en tu perfil (Discord debe estar abierto en la PC)',
      trailing: Switch(
        value: settings.discordEnabled,
        onChanged: (on) async {
          if (on &&
              settings.discordAppId.isEmpty &&
              GhostDiscordPresence.applicationId.startsWith('PEGAR')) {
            final controller = TextEditingController();
            final id = await showDialog<String>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Application ID de Discord'),
                content: TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    hintText: 'Pegá el Application ID de discord.com/developers',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, controller.text),
                    child: const Text('Guardar'),
                  ),
                ],
              ),
            );
            if (id == null || id.trim().isEmpty) return;
            settings.setDiscordAppId(id);
          }
          settings.setDiscordEnabled(on);
        },
      ),
    ),
    );
  }
}

// ---- Tubería con nombre de Windows (kernel32) ----

typedef _CreateFileC = IntPtr Function(
  Pointer<Utf16>,
  Uint32,
  Uint32,
  Pointer<Void>,
  Uint32,
  Uint32,
  IntPtr,
);
typedef _CreateFileDart = int Function(
  Pointer<Utf16>,
  int,
  int,
  Pointer<Void>,
  int,
  int,
  int,
);
typedef _RwC = Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>);
typedef _RwDart = int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>);
typedef _PeekC = Int32 Function(IntPtr, Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>);
typedef _PeekDart = int Function(int, Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>);
typedef _CloseC = Int32 Function(IntPtr);
typedef _CloseDart = int Function(int);

class _Pipe {
  _Pipe(this._handle);

  static final _k32 = DynamicLibrary.open('kernel32.dll');
  static final _createFile =
      _k32.lookupFunction<_CreateFileC, _CreateFileDart>('CreateFileW');
  static final _writeFile = _k32.lookupFunction<_RwC, _RwDart>('WriteFile');
  static final _readFile = _k32.lookupFunction<_RwC, _RwDart>('ReadFile');
  static final _peek =
      _k32.lookupFunction<_PeekC, _PeekDart>('PeekNamedPipe');
  static final _close = _k32.lookupFunction<_CloseC, _CloseDart>('CloseHandle');

  final int _handle;

  static _Pipe? open(String path) {
    final name = path.toNativeUtf16();
    try {
      const genericRw = 0x80000000 | 0x40000000;
      const openExisting = 3;
      final handle = _createFile(name, genericRw, 0, nullptr, openExisting, 0, 0);
      if (handle == -1 || handle == 0) return null;
      return _Pipe(handle);
    } finally {
      calloc.free(name);
    }
  }

  bool send(int opcode, Map<String, Object?> payload) {
    final body = utf8.encode(jsonEncode(payload));
    final frame = BytesBuilder()
      ..add((ByteData(8)
            ..setInt32(0, opcode, Endian.little)
            ..setInt32(4, body.length, Endian.little))
          .buffer
          .asUint8List())
      ..add(body);
    final bytes = frame.takeBytes();
    final buffer = calloc<Uint8>(bytes.length);
    final written = calloc<Uint32>();
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      final ok = _writeFile(_handle, buffer, bytes.length, written, nullptr);
      return ok != 0 && written.value == bytes.length;
    } finally {
      calloc.free(buffer);
      calloc.free(written);
    }
  }

  /// Lee (sin bloquear) lo que Discord haya respondido.
  void drain() {
    final available = calloc<Uint32>();
    try {
      for (var tries = 0; tries < 20; tries++) {
        final ok = _peek(_handle, nullptr, 0, nullptr, available, nullptr);
        if (ok == 0) return;
        if (available.value == 0) {
          sleep(const Duration(milliseconds: 10));
          continue;
        }
        final size = available.value;
        final buffer = calloc<Uint8>(size);
        final read = calloc<Uint32>();
        _readFile(_handle, buffer, size, read, nullptr);
        calloc.free(buffer);
        calloc.free(read);
        return;
      }
    } finally {
      calloc.free(available);
    }
  }

  void close() => _close(_handle);
}
