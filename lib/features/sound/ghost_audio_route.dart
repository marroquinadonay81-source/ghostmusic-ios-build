// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ghost_sound.dart';

class GhostAudioRouteInfo {
  const GhostAudioRouteInfo({
    required this.isExternal,
    required this.isBluetooth,
    required this.kindLabel,
    required this.deviceName,
    required this.deliveryNote,
    required this.icon,
    required this.accent,
  });

  static const internal = GhostAudioRouteInfo(
    isExternal: false,
    isBluetooth: false,
    kindLabel: 'Altavoz',
    deviceName: '',
    deliveryNote: '',
    icon: Icons.volume_up_rounded,
    accent: Color(0xFF94A3B8),
  );

  final bool isExternal;
  final bool isBluetooth;
  final String kindLabel;
  final String deviceName;
  final String deliveryNote;
  final IconData icon;
  final Color accent;

  String get displayText {
    final name = deviceName.trim();
    final parts = <String>[if (kindLabel.trim().isNotEmpty) kindLabel];
    if (name.isNotEmpty &&
        name.toLowerCase() != kindLabel.toLowerCase() &&
        name.toLowerCase() != 'headphones' &&
        name.toLowerCase() != 'wired headset' &&
        name.toLowerCase() != 'wired headphones') {
      parts.add(name);
    }
    if (deliveryNote.isNotEmpty) {
      parts.add(deliveryNote);
    }
    return parts.join(' · ');
  }
}

/// Detecta en tiempo real la salida de audio activa (audífonos por cable,
/// DAC USB, Bluetooth/AirPods, AirPlay o dispositivo elegido en Windows).
class GhostAudioRouteMonitor extends ChangeNotifier {
  GhostAudioRouteMonitor._();

  static final GhostAudioRouteMonitor instance = GhostAudioRouteMonitor._();

  bool _started = false;
  GhostAudioRouteInfo _current = GhostAudioRouteInfo.internal;
  StreamSubscription<Set<AudioDevice>>? _sub;

  GhostAudioRouteInfo get current => _current;

  void ensureStarted() {
    if (_started || kIsWeb) return;
    _started = true;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      GhostSoundSettings.instance.addListener(_refreshDesktop);
      _refreshDesktop();
      return;
    }
    if (Platform.isIOS || Platform.isAndroid) {
      unawaited(_startMobile());
    }
    if (Platform.isAndroid) {
      _btChannel.setMethodCallHandler((call) async {
        if (call.method == 'changed' && _current.isBluetooth) {
          unawaited(_refreshBtCodec());
        }
        return null;
      });
    }
  }

  // ---- Android: códec Bluetooth real (LDAC, aptX, AAC, SBC…) -------------
  static const _btChannel = MethodChannel('ghost_music/bt_codec');
  GhostAudioRouteInfo? _btBase;
  bool _btAsked = false;

  Future<void> _refreshBtCodec() async {
    final base = _btBase;
    if (base == null || !_current.isBluetooth) return;
    try {
      var info = await _btChannel.invokeMapMethod<String, Object?>('codec');
      if (info != null && info['permission'] == false) {
        // Se pide una sola vez el permiso de "Dispositivos cercanos".
        if (!_btAsked) {
          _btAsked = true;
          final prefs = await SharedPreferences.getInstance();
          if (prefs.getBool('ghost_bt_codec_asked') != true) {
            await prefs.setBool('ghost_bt_codec_asked', true);
            await _btChannel.invokeMethod<void>('requestPermission');
            // Cuando contestes el permiso, se vuelve a leer el códec.
            for (final wait in const [5, 12, 25]) {
              unawaited(
                Future<void>.delayed(Duration(seconds: wait), _refreshBtCodec),
              );
            }
          }
        }
        return;
      }
      if (info == null || info['codec'] == null) return;
      final codec = info['codec'] as String;
      final rate = (info['rate'] as num?)?.toInt() ?? 0;
      final bits = (info['bits'] as num?)?.toInt() ?? 0;
      final quality = info['quality'] as String?;
      final parts = <String>[
        quality == null ? codec : '$codec $quality',
        if (rate > 0)
          '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)} kHz'
              '${bits > 0 ? '/$bits-bit' : ''}',
      ];
      if (!identical(_btBase, base) || !_current.isBluetooth) return;
      _set(
        GhostAudioRouteInfo(
          isExternal: true,
          isBluetooth: true,
          kindLabel: base.kindLabel,
          deviceName: base.deviceName,
          deliveryNote: parts.join(' · '),
          icon: base.icon,
          accent: codec == 'LDAC' || codec.startsWith('aptX')
              ? const Color(0xFFB794F6)
              : base.accent,
        ),
      );
    } catch (_) {}
  }

  bool _lookingUpName = false;

  /// Busca el nombre que Windows le da a la salida (mpv solo guarda un
  /// código como "wasapi/{14d2df4f-…}").
  Future<void> _lookupDesktopName(String dev) async {
    if (_lookingUpName) return;
    _lookingUpName = true;
    try {
      final devices = await GhostAudioFx.instance.devices();
      for (final device in devices) {
        if (device.name == dev && device.description.trim().isNotEmpty) {
          GhostSoundSettings.instance.rememberOutputDeviceName(
            device.description.trim(),
          );
          break;
        }
      }
    } catch (_) {
    } finally {
      _lookingUpName = false;
    }
  }

  void _refreshDesktop() {
    final settings = GhostSoundSettings.instance;
    final dev = settings.outputDevice.trim();
    if (dev.isEmpty || dev.toLowerCase() == 'auto') {
      _set(GhostAudioRouteInfo.internal);
      return;
    }
    var name = settings.outputDeviceName.trim();
    if (name.isEmpty) {
      unawaited(_lookupDesktopName(dev));
      // Mientras tanto, nada de códigos raros: solo "Salida elegida".
      name = dev.contains('{') ? 'Salida elegida' : dev.replaceFirst(RegExp(r'^\w+/'), '');
    }
    final lower = '$dev $name'.toLowerCase();
    final isBt = lower.contains('bluetooth') ||
        lower.contains('airpods') ||
        lower.contains('hands-free') ||
        lower.contains('buds');
    _set(
      GhostAudioRouteInfo(
        isExternal: true,
        isBluetooth: isBt,
        kindLabel: isBt ? 'Bluetooth' : '',
        deviceName: name,
        // "Directo" solo si el modo exclusivo está activo (Windows no mezcla
        // el audio); si no, Windows lo pasa por su mezclador normal.
        deliveryNote: settings.exclusive ? 'Directo' : '',
        icon: isBt ? Icons.bluetooth_audio_rounded : Icons.headphones_rounded,
        accent: isBt ? const Color(0xFF7DD3FC) : const Color(0xFF00E5A3),
      ),
    );
  }

  Future<void> _startMobile() async {
    try {
      final session = await AudioSession.instance;
      final initial = await session.getDevices(includeInputs: false);
      _updateFromDevices(initial);
      _sub = session.devicesStream.listen(
        _updateFromDevices,
        onError: (_) {},
      );
    } catch (_) {}
  }

  void _updateFromDevices(Set<AudioDevice> devices) {
    final outputs = devices.where((d) => d.isOutput).toList();
    if (outputs.isEmpty) {
      _set(GhostAudioRouteInfo.internal);
      return;
    }

    AudioDevice? pick(Set<AudioDeviceType> types) {
      for (final d in outputs) {
        if (types.contains(d.type)) return d;
      }
      return null;
    }

    // 1. DAC USB / audífonos USB-C (máxima fidelidad sin pérdida)
    final usb = pick(const {AudioDeviceType.usbAudio});
    if (usb != null) {
      _set(
        GhostAudioRouteInfo(
          isExternal: true,
          isBluetooth: false,
          kindLabel: 'DAC USB',
          deviceName: usb.name,
          deliveryNote: 'Lossless real',
          icon: Icons.usb_rounded,
          accent: const Color(0xFFFFC94D),
        ),
      );
      return;
    }

    // 2. Audífonos por cable / auxiliar
    final wired = pick(const {
      AudioDeviceType.wiredHeadphones,
      AudioDeviceType.wiredHeadset,
      AudioDeviceType.lineDigital,
      AudioDeviceType.lineAnalog,
      AudioDeviceType.hdmi,
    });
    if (wired != null) {
      _set(
        GhostAudioRouteInfo(
          isExternal: true,
          isBluetooth: false,
          kindLabel: 'Cable',
          deviceName: wired.name,
          deliveryNote: 'Lossless real',
          icon: Icons.headphones_rounded,
          accent: const Color(0xFF00E5A3),
        ),
      );
      return;
    }

    // 3. Audífonos Bluetooth (AirPods, Sony, JBL, etc.)
    final bt = pick(const {
      AudioDeviceType.bluetoothA2dp,
      AudioDeviceType.bluetoothLe,
      AudioDeviceType.bluetoothSco,
    });
    if (bt != null) {
      final base = GhostAudioRouteInfo(
        isExternal: true,
        isBluetooth: true,
        kindLabel: 'Bluetooth',
        deviceName: bt.name,
        // Android: se cambia por el códec real apenas se sabe.
        deliveryNote: Platform.isIOS ? 'AAC' : '',
        icon: Icons.bluetooth_audio_rounded,
        accent: const Color(0xFF7DD3FC),
      );
      final sameDevice = _btBase?.deviceName == base.deviceName && _current.isBluetooth;
      _btBase = base;
      if (!sameDevice) _set(base);
      if (Platform.isAndroid) unawaited(_refreshBtCodec());
      return;
    }

    // 4. AirPlay / Auto
    final airplay = pick(const {AudioDeviceType.airPlay});
    if (airplay != null) {
      _set(
        GhostAudioRouteInfo(
          isExternal: true,
          isBluetooth: false,
          kindLabel: 'AirPlay',
          deviceName: airplay.name,
          deliveryNote: 'ALAC',
          icon: Icons.airplay_rounded,
          accent: const Color(0xFF9FFFD9),
        ),
      );
      return;
    }

    final car = pick(const {AudioDeviceType.carAudio});
    if (car != null) {
      _set(
        GhostAudioRouteInfo(
          isExternal: true,
          isBluetooth: false,
          kindLabel: 'Auto',
          deviceName: car.name,
          deliveryNote: '',
          icon: Icons.directions_car_rounded,
          accent: const Color(0xFF93C5FD),
        ),
      );
      return;
    }

    _set(GhostAudioRouteInfo.internal);
  }

  void _set(GhostAudioRouteInfo next) {
    if (_current.isExternal == next.isExternal &&
        _current.kindLabel == next.kindLabel &&
        _current.deviceName == next.deviceName &&
        _current.deliveryNote == next.deliveryNote) {
      return;
    }
    _current = next;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
