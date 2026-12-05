// DAC USB bit-perfect de GhostMusic.
//
// - Android 14+: le pide a Android que la salida USB use exactamente el
//   formato de cada canción (misma frecuencia, 16 bits), sin mezclar ni
//   remuestrear. Se ajusta solo en cada canción.
// - PC: modo exclusivo de Windows sin filtros, sin cambio de velocidad y sin
//   remuestreo (lo más cercano a bit-perfect que deja mpv).
// - iPhone: iOS no lo permite (el sistema siempre mezcla).
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../music/presentation/providers/music_providers.dart';
import 'ghost_flac_resolver.dart';
import 'ghost_sound.dart';

/// Frecuencia (Hz) más probable de la canción según su archivo o stream.
int ghostGuessSampleRate(PlayerSnapshot snapshot) {
  var src = (snapshot.sourceUrl ?? '').trim();
  if (src.startsWith('file://')) src = Uri.decodeFull(src.substring(7));
  final lower = src.toLowerCase();
  if (!lower.startsWith('http') && lower.endsWith('.flac')) {
    try {
      final info = GhostFlacResolver.inspectLocalFlacHeaderSync(src);
      if (info != null && info.sampleRate > 0) return info.sampleRate;
    } catch (_) {}
  }
  if (lower.contains('mime=audio%2fwebm') ||
      lower.contains('mime=audio/webm') ||
      lower.endsWith('.opus') ||
      lower.endsWith('.webm') ||
      lower.endsWith('.ogg')) {
    return 48000;
  }
  if (lower.contains('mime=audio%2fmp4') ||
      lower.contains('mime=audio/mp4') ||
      lower.endsWith('.m4a') ||
      lower.endsWith('.aac') ||
      lower.endsWith('.mp3') ||
      lower.endsWith('.flac') ||
      lower.endsWith('.wav')) {
    return 44100;
  }
  return 48000;
}

class GhostUsbDac extends ChangeNotifier {
  GhostUsbDac._();

  static final GhostUsbDac instance = GhostUsbDac._();

  static const _channel = MethodChannel('ghost_music/usb_dac');
  static const _key = 'ghost_usb_dac_v1';

  static bool get isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
  static bool get available => isAndroid || isDesktop;

  /// Android: el usuario lo quiere prendido (se aplica cuando hay DAC).
  bool enabled = false;

  /// Estado del DAC (Android).
  bool supported = false;
  int sdk = 0;
  String? deviceName;
  List<int> deviceRates = const [];
  List<String> bitPerfectFormats = const [];
  bool active = false;
  int activeRate = 0;
  String activeBits = '';
  bool exact = false;
  String? problem;

  int _songRate = 48000;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded || !isAndroid) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        enabled = (jsonDecode(raw) as Map<String, dynamic>)['enabled'] == true;
      }
    } catch (_) {}
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        _readStatus(call.arguments);
        unawaited(_sync());
      }
      return null;
    });
    await refresh();
    unawaited(_sync());
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode({'enabled': enabled}));
    } catch (_) {}
  }

  void _readStatus(Object? raw) {
    final m = (raw as Map?) ?? const {};
    sdk = (m['sdk'] as num?)?.toInt() ?? 0;
    supported = m['supported'] == true;
    deviceName = m['device'] as String?;
    deviceRates = [for (final r in (m['rates'] as List? ?? const [])) (r as num).toInt()];
    bitPerfectFormats = [for (final f in (m['bitPerfect'] as List? ?? const [])) '$f'];
    active = m['active'] == true;
    activeRate = (m['rate'] as num?)?.toInt() ?? 0;
    activeBits = m['bits'] as String? ?? '';
    notifyListeners();
  }

  Future<void> refresh() async {
    if (!isAndroid) return;
    try {
      _readStatus(await _channel.invokeMethod<Object?>('status'));
    } catch (error) {
      debugPrint('GhostUsbDac status: $error');
    }
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    notifyListeners();
    unawaited(_save());
    await _sync(force: true);
  }

  /// La canción cambió: si su frecuencia es otra, se ajusta el DAC.
  void onTrack(PlayerSnapshot? snapshot) {
    if (snapshot == null || !isAndroid) return;
    final rate = ghostGuessSampleRate(snapshot);
    if (rate == _songRate) return;
    _songRate = rate;
    unawaited(_sync());
  }

  int get songRate => _songRate;

  Future<void> _sync({bool force = false}) async {
    if (!isAndroid) return;
    try {
      if (!enabled) {
        if (active || force) {
          _readStatus(await _channel.invokeMethod<Object?>('disable'));
        }
        problem = null;
        notifyListeners();
        return;
      }
      if (deviceName == null) {
        problem = null;
        notifyListeners();
        return;
      }
      if (!force && active && activeRate == _songRate) return;
      final r = await _channel.invokeMapMethod<String, Object?>('enable', {'sampleRate': _songRate});
      if (r == null) return;
      if (r['status'] != null) _readStatus(r['status']);
      exact = r['exact'] == true;
      problem = switch (r['reason']) {
        'old' => 'Necesita Android 14 o más nuevo (tenés Android con SDK $sdk).',
        'nodac' => null,
        'nobitperfect' => 'Este DAC no ofrece modo bit-perfect en tu teléfono.',
        _ => r['ok'] == true ? null : 'Android no aceptó el modo bit-perfect.',
      };
      notifyListeners();
    } catch (error) {
      problem = 'Error: $error';
      notifyListeners();
    }
  }
}

/// Mantiene el DAC al día con la canción que suena (se escucha en main).
final ghostUsbDacProvider = Provider<GhostUsbDac>((ref) {
  final dac = GhostUsbDac.instance;
  if (GhostUsbDac.isAndroid) {
    unawaited(dac.load());
    ref.listen<AsyncValue<PlayerSnapshot>>(
      playerControllerProvider,
      (previous, next) => scheduleMicrotask(() => dac.onTrack(next.value)),
      fireImmediately: true,
    );
  }
  return dac;
});

/// PC: modo bit-perfect (exclusivo, sin filtros ni remuestreo).
bool get ghostPcBitPerfect => GhostSoundSettings.instance.bitPerfect;
