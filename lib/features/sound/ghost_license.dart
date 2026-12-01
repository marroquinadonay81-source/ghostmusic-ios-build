import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GhostLicenseResult {
  const GhostLicenseResult({
    required this.ok,
    required this.message,
  });

  final bool ok;
  final String message;
}

class GhostRemoteNowPlaying {
  const GhostRemoteNowPlaying({
    required this.deviceId,
    required this.device,
    required this.title,
    required this.artist,
    required this.url,
    this.album,
    this.trackId,
    this.thumbnailUrl,
    this.positionSec = 0,
    this.playing = false,
    this.updatedAtMs = 0,
  });

  final String deviceId;
  final String device;
  final String title;
  final String artist;
  final String url;
  final String? album;
  final String? trackId;
  final String? thumbnailUrl;
  final int positionSec;
  final bool playing;
  final int updatedAtMs;

  static GhostRemoteNowPlaying? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final title = (raw['title'] ?? '').toString().trim();
    final device = (raw['device'] ?? '').toString().trim();
    final deviceId = (raw['deviceId'] ?? '').toString().trim();
    if (title.isEmpty || device.isEmpty || deviceId.isEmpty) return null;
    return GhostRemoteNowPlaying(
      deviceId: deviceId,
      device: device,
      title: title,
      artist: (raw['artist'] ?? '').toString().trim(),
      url: (raw['url'] ?? '').toString().trim(),
      album: (raw['album'] as String?)?.trim(),
      trackId: (raw['trackId'] as String?)?.trim(),
      thumbnailUrl: (raw['thumbnailUrl'] as String?)?.trim(),
      positionSec: (raw['positionSec'] as num?)?.toInt() ?? 0,
      playing: raw['playing'] == true,
      updatedAtMs: (raw['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class GhostCloudSong {
  const GhostCloudSong({
    required this.key,
    required this.title,
    required this.artist,
    required this.url,
    this.thumbnailUrl,
    this.durationMs = 0,
    this.isFavorite = false,
    this.sourceDevice = '',
  });

  final String key;
  final String title;
  final String artist;
  final String url;
  final String? thumbnailUrl;
  final int durationMs;
  final bool isFavorite;
  final String sourceDevice;

  Map<String, Object?> toJson() => {
    'title': title,
    'artist': artist,
    'url': url,
    'thumbnailUrl': thumbnailUrl,
    'durationMs': durationMs,
    'isFavorite': isFavorite,
    'sourceDevice': sourceDevice,
  };

  static GhostCloudSong? fromJson(String key, dynamic raw) {
    if (raw is! Map) return null;
    final title = (raw['title'] ?? '').toString().trim();
    final url = (raw['url'] ?? '').toString().trim();
    if (title.isEmpty || url.isEmpty) return null;
    return GhostCloudSong(
      key: key,
      title: title,
      artist: (raw['artist'] ?? '').toString().trim(),
      url: url,
      thumbnailUrl: (raw['thumbnailUrl'] as String?)?.trim(),
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
      isFavorite: raw['isFavorite'] == true,
      sourceDevice: (raw['sourceDevice'] ?? '').toString().trim(),
    );
  }
}

/// Gestiona:
/// 1) Activación por código temporal/permanente en Firebase (Android y PC).
/// 2) Enlace de Premium, nombre de perfil, canciones y estado "Sonando en..."
///    entre todos los dispositivos que usen la misma cuenta (iPhone / Android / PC).
class GhostLicenseService extends ChangeNotifier {
  GhostLicenseService._();

  static final GhostLicenseService instance = GhostLicenseService._();

  static const String dbBaseUrl =
      'https://ghostcodigo-eb9d9-default-rtdb.firebaseio.com';

  static const _kDeviceId = 'ghost_pro_device_id_v1';
  static const _kCode = 'ghost_pro_active_code_v1';
  static const _kExpiresAt = 'ghost_pro_expires_at_ms_v1';
  static const _kDurationLabel = 'ghost_pro_duration_label_v1';
  static const _kPermanent = 'ghost_pro_permanent_v1';
  static const _kServerOffset = 'ghost_pro_server_offset_ms_v1';
  static const _kAccountKey = 'ghost_pro_account_key_v1';
  static const _kAccountPremium = 'ghost_pro_account_premium_v1';
  static const _kAccountExpiresAt = 'ghost_pro_account_expires_at_v1';
  static const _kAccountPermanent = 'ghost_pro_account_permanent_v1';

  bool _initialized = false;
  String _deviceId = '';
  String? _activeCode;
  int? _expiresAtMs;
  String? _durationLabel;
  bool _permanent = false;
  int _serverOffsetMs = 0;
  bool _revoked = false;
  bool _busy = false;
  Timer? _expiryTimer;

  // Cuenta vinculada (YouTube Music / Google channelId).
  String? _accountKey;
  bool _accountPremium = false;
  bool _accountPermanent = false;
  int? _accountExpiresAtMs;

  final ValueNotifier<String?> cloudProfileName = ValueNotifier<String?>(null);
  final ValueNotifier<GhostRemoteNowPlaying?> remoteNowPlaying =
      ValueNotifier<GhostRemoteNowPlaying?>(null);
  final ValueNotifier<List<GhostCloudSong>> cloudSongs =
      ValueNotifier<List<GhostCloudSong>>(const []);

  /// Desde 1.6.12 GhostMusic es gratis en todos lados (solo donaciones):
  /// ningún equipo pide código y todo queda desbloqueado.
  bool get isEnforcedPlatform => false;

  String get deviceId => _deviceId;
  String? get activeCode => _activeCode;
  String? get durationLabel => _durationLabel;
  int? get expiresAtMs => _expiresAtMs;
  bool get isPermanent => _permanent || _accountPermanent;
  bool get isBusy => _busy;
  String? get accountKey => _accountKey;

  static String get currentDeviceName {
    if (kIsWeb) return 'Web';
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isWindows) return 'PC';
    if (Platform.isMacOS) return 'Mac';
    return 'Linux';
  }

  int _serverNowMs() => DateTime.now().millisecondsSinceEpoch + _serverOffsetMs;

  bool get _hasValidAccountPremium {
    if (_accountKey == null || _accountKey!.trim().isEmpty) return false;
    if (!_accountPremium) return false;
    if (_accountPermanent) return true;
    final exp = _accountExpiresAtMs;
    if (exp == null) return false;
    return _serverNowMs() < exp;
  }

  bool get _hasValidLocalCode {
    if (_activeCode == null || _revoked) return false;
    if (_permanent) return true;
    final exp = _expiresAtMs;
    if (exp == null) return false;
    return _serverNowMs() < exp;
  }

  bool get isUnlocked {
    if (!isEnforcedPlatform) return true;
    return _hasValidAccountPremium || _hasValidLocalCode;
  }

  /// El nombre dorado con brillo y la etiqueta PREMIUM del perfil se
  /// quedan siempre (GhostMusic ahora es gratis para todos).
  bool get isPremium => true;

  Duration get remaining {
    if (!isUnlocked || isPermanent) return Duration.zero;
    final exp = _hasValidLocalCode ? _expiresAtMs : _accountExpiresAtMs;
    if (exp == null) return Duration.zero;
    final diff = exp - _serverNowMs();
    return diff > 0 ? Duration(milliseconds: diff) : Duration.zero;
  }

  String get remainingLabel {
    if (!isEnforcedPlatform) return 'Premium activo';
    if (!isUnlocked) return 'Sin activar';
    if (isPermanent) return 'Permanente';
    final rem = remaining;
    final totalMin = rem.inMinutes;
    final d = totalMin ~/ 1440;
    final h = (totalMin % 1440) ~/ 60;
    final m = totalMin % 60;
    if (d > 0) return '${d}d ${h}h';
    if (h > 0) return '${h}h ${m}m';
    return '${math.max(1, m)}m';
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      var id = prefs.getString(_kDeviceId);
      if (id == null || id.isEmpty) {
        id = _generateDeviceId();
        await prefs.setString(_kDeviceId, id);
      }
      _deviceId = id;
      _activeCode = prefs.getString(_kCode);
      _expiresAtMs = prefs.getInt(_kExpiresAt);
      _durationLabel = prefs.getString(_kDurationLabel);
      _permanent = prefs.getBool(_kPermanent) ?? false;
      _serverOffsetMs = prefs.getInt(_kServerOffset) ?? 0;
      _accountKey = prefs.getString(_kAccountKey);
      if (_accountKey == null || _accountKey!.trim().isEmpty) {
        _accountKey = null;
        _accountPremium = false;
        _accountPermanent = false;
        _accountExpiresAtMs = null;
        await prefs.remove(_kAccountKey);
        await prefs.remove(_kAccountPremium);
        await prefs.remove(_kAccountPermanent);
        await prefs.remove(_kAccountExpiresAt);
      } else {
        _accountPremium = prefs.getBool(_kAccountPremium) ?? false;
        _accountPermanent = prefs.getBool(_kAccountPermanent) ?? false;
        _accountExpiresAtMs = prefs.getInt(_kAccountExpiresAt);
      }
      _scheduleExpiryWatch();
      notifyListeners();
      if (isEnforcedPlatform && _activeCode != null) {
        unawaited(verifyWithServer());
      }
      if (_accountKey != null && _accountKey!.isNotEmpty) {
        unawaited(syncAccountFromCloud());
      }
    } catch (_) {}
  }

  void _scheduleExpiryWatch() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    if (!isEnforcedPlatform || !isUnlocked || isPermanent) return;
    final rem = remaining;
    final delay = rem.inSeconds <= 0
        ? const Duration(seconds: 2)
        : (rem > const Duration(hours: 6)
              ? const Duration(hours: 6)
              : rem + const Duration(seconds: 2));
    _expiryTimer = Timer(delay, () {
      notifyListeners();
      unawaited(verifyWithServer());
    });
  }

  String _generateDeviceId() {
    final prefix = Platform.isAndroid
        ? 'AND'
        : (Platform.isWindows
              ? 'WIN'
              : (Platform.isIOS ? 'IOS' : 'DEV'));
    final rng = math.Random.secure();
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final part = List<String>.generate(
      12,
      (_) => chars[rng.nextInt(chars.length)],
    ).join();
    return '$prefix-$part';
  }

  static String _sanitizeKey(String raw) {
    final clean = raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return clean.length > 96 ? clean.substring(0, 96) : clean;
  }

  Future<({int statusCode, dynamic body, int? serverNowMs})> _httpJson(
    String method,
    String path, {
    Object? jsonBody,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$dbBaseUrl$path.json');
      final req = await client.openUrl(method, uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (jsonBody != null) {
        req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        req.write(jsonEncode(jsonBody));
      }
      final res = await req.close().timeout(const Duration(seconds: 12));
      int? srvNow;
      final dateHeader = res.headers.value(HttpHeaders.dateHeader);
      if (dateHeader != null) {
        try {
          srvNow = HttpDate.parse(dateHeader).millisecondsSinceEpoch;
        } catch (_) {}
      }
      final raw = await utf8.decodeStream(res);
      dynamic parsed;
      if (raw.trim().isNotEmpty) {
        try {
          parsed = jsonDecode(raw);
        } catch (_) {}
      }
      return (statusCode: res.statusCode, body: parsed, serverNowMs: srvNow);
    } finally {
      client.close(force: true);
    }
  }

  // -------------------------------------------------------------------------
  // Enlace de cuenta (misma cuenta en iPhone / PC / Android)
  // -------------------------------------------------------------------------

  Future<void> bindAccount(String? rawChannelId) async {
    await init();
    final safe = (rawChannelId == null || rawChannelId.trim().isEmpty)
        ? null
        : _sanitizeKey(rawChannelId);
    if (safe == _accountKey) {
      if (safe != null) unawaited(syncAccountFromCloud());
      return;
    }
    _accountKey = safe;
    final prefs = await SharedPreferences.getInstance();
    if (safe == null) {
      _accountPremium = false;
      _accountPermanent = false;
      _accountExpiresAtMs = null;
      remoteNowPlaying.value = null;
      cloudSongs.value = const [];
      await prefs.remove(_kAccountKey);
      await prefs.remove(_kAccountPremium);
      await prefs.remove(_kAccountPermanent);
      await prefs.remove(_kAccountExpiresAt);
      notifyListeners();
      return;
    }
    await prefs.setString(_kAccountKey, safe);
    await syncAccountFromCloud();
  }

  Future<void> syncAccountFromCloud() async {
    final key = _accountKey;
    if (key == null || key.isEmpty) return;
    try {
      final res = await _httpJson('GET', '/config/accounts/$key');
      if (res.serverNowMs != null) {
        _serverOffsetMs =
            res.serverNowMs! - DateTime.now().millisecondsSinceEpoch;
      }
      if (res.statusCode != 200) return;
      final data = res.body;
      final map = data is Map ? data : const <String, dynamic>{};

      // 1. Nombre de perfil sincronizado entre iPhone / PC / Android.
      final remoteName = (map['profileName'] ?? '').toString().trim();
      final prefs = await SharedPreferences.getInstance();
      final localName = (prefs.getString('ghost_profile_name_v1') ?? '').trim();
      if (remoteName.isNotEmpty && remoteName != localName) {
        await prefs.setString('ghost_profile_name_v1', remoteName);
        cloudProfileName.value = remoteName;
      } else if (remoteName.isEmpty && localName.isNotEmpty) {
        unawaited(pushProfileName(localName));
      }

      // 2. Estado Premium compartido en la cuenta.
      final prem = map['premium'];
      if (prem is Map && prem['active'] == true) {
        final perm = prem['permanent'] == true;
        final exp = (prem['expiresAtMs'] as num?)?.toInt();
        final valid = perm || exp == null || _serverNowMs() < exp;
        _accountPremium = valid;
        _accountPermanent = perm;
        _accountExpiresAtMs = exp;
        await prefs.setBool(_kAccountPremium, _accountPremium);
        await prefs.setBool(_kAccountPermanent, _accountPermanent);
        if (exp != null) {
          await prefs.setInt(_kAccountExpiresAt, exp);
        } else {
          await prefs.remove(_kAccountExpiresAt);
        }
      } else if (_hasValidLocalCode || !isEnforcedPlatform) {
        // Si este dispositivo tiene código válido local o es iPhone, lo publicamos
        // en la cuenta para el resto de equipos.
        unawaited(_pushAccountPremium());
      } else {
        // La cuenta en la nube no tiene Premium activo y este equipo no tiene
        // código válido: limpiar cualquier estado Premium viejo.
        _accountPremium = false;
        _accountPermanent = false;
        _accountExpiresAtMs = null;
        await prefs.remove(_kAccountPremium);
        await prefs.remove(_kAccountPermanent);
        await prefs.remove(_kAccountExpiresAt);
      }

      // 3. Reproducción en vivo en otro dispositivo ("Sonando en tu iPhone/PC").
      _ingestNowPlaying(map['nowPlaying']);

      // 4. Canciones sincronizadas de la cuenta.
      _ingestCloudSongs(map['songs']);

      notifyListeners();
    } catch (_) {}
  }

  Future<void> _pushAccountPremium() async {
    final key = _accountKey;
    if (key == null || key.isEmpty || !isUnlocked) return;
    try {
      await _httpJson(
        'PUT',
        '/config/accounts/$key/premium',
        jsonBody: {
          'active': true,
          'permanent': !isEnforcedPlatform || isPermanent,
          'code': _activeCode ?? 'ACCOUNT-PREMIUM',
          'expiresAtMs': (!isEnforcedPlatform || isPermanent)
              ? null
              : _expiresAtMs,
          'sourceDevice': currentDeviceName,
          'updatedAtMs': _serverNowMs(),
        },
      );
    } catch (_) {}
  }

  Future<void> pushProfileName(String name) async {
    final key = _accountKey;
    final clean = name.trim();
    if (key == null || key.isEmpty || clean.isEmpty) return;
    cloudProfileName.value = clean;
    try {
      await _httpJson(
        'PUT',
        '/config/accounts/$key/profileName',
        jsonBody: clean,
      );
    } catch (_) {}
  }

  void _ingestNowPlaying(dynamic raw) {
    final parsed = GhostRemoteNowPlaying.fromJson(raw);
    if (parsed == null || parsed.deviceId == _deviceId) {
      remoteNowPlaying.value = null;
      return;
    }
    final ageMs = _serverNowMs() - parsed.updatedAtMs;
    if (ageMs > const Duration(minutes: 4).inMilliseconds) {
      remoteNowPlaying.value = null;
      return;
    }
    remoteNowPlaying.value = parsed;
  }

  Future<void> pushNowPlaying({
    required String title,
    required String artist,
    required String url,
    String? album,
    String? trackId,
    String? thumbnailUrl,
    required int positionSec,
    required bool playing,
  }) async {
    final key = _accountKey;
    if (key == null || key.isEmpty || title.trim().isEmpty) return;
    try {
      await _httpJson(
        'PUT',
        '/config/accounts/$key/nowPlaying',
        jsonBody: {
          'deviceId': _deviceId,
          'device': currentDeviceName,
          'title': title.trim(),
          'artist': artist.trim(),
          'album': album?.trim(),
          'trackId': trackId?.trim(),
          'url': url.trim(),
          'thumbnailUrl': thumbnailUrl?.trim(),
          'positionSec': positionSec,
          'playing': playing,
          'updatedAtMs': _serverNowMs(),
        },
      );
    } catch (_) {}
  }

  Future<void> pullNowPlaying() async {
    final key = _accountKey;
    if (key == null || key.isEmpty) return;
    try {
      final res = await _httpJson('GET', '/config/accounts/$key/nowPlaying');
      if (res.serverNowMs != null) {
        _serverOffsetMs =
            res.serverNowMs! - DateTime.now().millisecondsSinceEpoch;
      }
      if (res.statusCode == 200) {
        _ingestNowPlaying(res.body);
      }
    } catch (_) {}
  }

  void _ingestCloudSongs(dynamic raw) {
    if (raw is! Map) {
      cloudSongs.value = const [];
      return;
    }
    final list = <GhostCloudSong>[];
    raw.forEach((k, v) {
      final song = GhostCloudSong.fromJson(k.toString(), v);
      if (song != null) list.add(song);
    });
    list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    cloudSongs.value = List<GhostCloudSong>.unmodifiable(list);
  }

  Future<void> pushLibrarySongs(List<GhostCloudSong> songs) async {
    final key = _accountKey;
    if (key == null || key.isEmpty || songs.isEmpty) return;
    try {
      final payload = <String, Object?>{};
      for (final s in songs.take(150)) {
        final safeSongKey = _sanitizeKey(s.key);
        if (safeSongKey.isEmpty) continue;
        payload[safeSongKey] = s.toJson();
      }
      if (payload.isEmpty) return;
      await _httpJson('PATCH', '/config/accounts/$key/songs', jsonBody: payload);
    } catch (_) {}
  }

  Future<void> verifyWithServer() async {
    if (!isEnforcedPlatform) return;
    final code = _activeCode;
    if (code == null || code.isEmpty) return;
    try {
      final res = await _httpJson('GET', '/codes/${Uri.encodeComponent(code)}');
      if (res.serverNowMs != null) {
        _serverOffsetMs =
            res.serverNowMs! - DateTime.now().millisecondsSinceEpoch;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_kServerOffset, _serverOffsetMs);
      }
      if (res.statusCode != 200) return;
      final data = res.body;
      if (data is! Map<String, dynamic>) {
        _revoked = true;
        await _persistCleared();
        notifyListeners();
        return;
      }
      final status = (data['status'] ?? '').toString();
      final owner = (data['deviceId'] ?? '').toString();
      final exp = (data['expiresAtMs'] as num?)?.toInt();
      final perm = data['permanent'] == true;
      if (status == 'revoked' || (owner.isNotEmpty && owner != _deviceId)) {
        _revoked = true;
        notifyListeners();
        return;
      }
      _revoked = false;
      _permanent = perm;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPermanent, perm);
      if (exp != null) {
        _expiresAtMs = exp;
        await prefs.setInt(_kExpiresAt, exp);
      }
      _scheduleExpiryWatch();
      notifyListeners();
    } catch (_) {}
  }

  Future<GhostLicenseResult> redeemCode(String rawInput) async {
    await init();
    final code = rawInput.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
    if (code.length < 6) {
      return const GhostLicenseResult(
        ok: false,
        message: 'Ingresa un código válido (ej. GHOST-XXXX-XXXX).',
      );
    }
    _busy = true;
    notifyListeners();
    try {
      final res = await _httpJson('GET', '/codes/${Uri.encodeComponent(code)}');
      if (res.statusCode != 200) {
        return const GhostLicenseResult(
          ok: false,
          message: 'No se pudo conectar con el servidor de códigos.',
        );
      }
      final data = res.body;
      if (data is! Map<String, dynamic>) {
        return const GhostLicenseResult(
          ok: false,
          message: 'Código no válido o no existe.',
        );
      }
      final serverNow = res.serverNowMs ?? DateTime.now().millisecondsSinceEpoch;
      _serverOffsetMs = serverNow - DateTime.now().millisecondsSinceEpoch;

      final status = (data['status'] ?? 'available').toString();
      final durationSeconds = (data['durationSeconds'] as num?)?.toInt() ?? 0;
      final durationLabel = (data['durationLabel'] ?? '').toString();
      final permanent = data['permanent'] == true;

      if (status == 'revoked') {
        return const GhostLicenseResult(
          ok: false,
          message: 'Este código fue revocado por el administrador.',
        );
      }

      if (status == 'active') {
        final owner = (data['deviceId'] ?? '').toString();
        final exp = (data['expiresAtMs'] as num?)?.toInt() ?? 0;
        if (owner.isNotEmpty && owner != _deviceId) {
          return const GhostLicenseResult(
            ok: false,
            message: 'Este código ya fue canjeado en otro dispositivo.',
          );
        }
        if (!permanent && exp <= serverNow) {
          return const GhostLicenseResult(
            ok: false,
            message: 'Este código ya venció.',
          );
        }
        await _persistActive(
          code: code,
          expiresAtMs: permanent ? null : exp,
          durationLabel: permanent ? 'Permanente' : durationLabel,
          permanent: permanent,
        );
        unawaited(_pushAccountPremium());
        return GhostLicenseResult(
          ok: true,
          message: permanent
              ? '¡Código permanente restaurado!'
              : '¡Código restaurado! Tiempo restante: $remainingLabel.',
        );
      }

      if (!permanent && durationSeconds <= 0) {
        return const GhostLicenseResult(
          ok: false,
          message: 'El código no tiene una duración válida.',
        );
      }

      final int? expiresAtMs = permanent
          ? null
          : serverNow + durationSeconds * 1000;
      final patch = await _httpJson(
        'PATCH',
        '/codes/${Uri.encodeComponent(code)}',
        jsonBody: {
          'status': 'active',
          'deviceId': _deviceId,
          'deviceLabel': currentDeviceName,
          'activatedAtMs': serverNow,
          'expiresAtMs': expiresAtMs,
          'permanent': permanent,
        },
      );
      if (patch.statusCode < 200 || patch.statusCode >= 300) {
        return const GhostLicenseResult(
          ok: false,
          message: 'No se pudo activar el código. Intenta de nuevo.',
        );
      }

      await _persistActive(
        code: code,
        expiresAtMs: expiresAtMs,
        durationLabel: permanent ? 'Permanente' : durationLabel,
        permanent: permanent,
      );
      unawaited(_pushAccountPremium());
      return GhostLicenseResult(
        ok: true,
        message: permanent
            ? '¡GhostMusic Pro activado de forma permanente!'
            : '¡GhostMusic Pro activado ($durationLabel)!',
      );
    } catch (_) {
      return const GhostLicenseResult(
        ok: false,
        message: 'Sin conexión a internet para validar el código.',
      );
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _persistActive({
    required String code,
    required int? expiresAtMs,
    required String durationLabel,
    required bool permanent,
  }) async {
    _activeCode = code;
    _expiresAtMs = expiresAtMs;
    _durationLabel = durationLabel;
    _permanent = permanent;
    _revoked = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCode, code);
    if (expiresAtMs != null) {
      await prefs.setInt(_kExpiresAt, expiresAtMs);
    } else {
      await prefs.remove(_kExpiresAt);
    }
    await prefs.setString(_kDurationLabel, durationLabel);
    await prefs.setBool(_kPermanent, permanent);
    await prefs.setInt(_kServerOffset, _serverOffsetMs);
    _scheduleExpiryWatch();
    notifyListeners();
  }

  Future<void> _persistCleared() async {
    _activeCode = null;
    _expiresAtMs = null;
    _durationLabel = null;
    _permanent = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kCode);
    await prefs.remove(_kExpiresAt);
    await prefs.remove(_kDurationLabel);
    await prefs.remove(_kPermanent);
  }
}

/// Verifica si las funciones Pro están desbloqueadas; si no, abre el diálogo
/// para ingresar un código y devuelve `true` solo si el usuario lo activó.
Future<bool> ensureGhostProUnlocked(
  BuildContext context, {
  required String featureName,
}) async {
  if (GhostLicenseService.instance.isUnlocked) return true;
  final unlocked = await showGhostLicenseDialog(
    context,
    featureName: featureName,
  );
  return unlocked == true || GhostLicenseService.instance.isUnlocked;
}

Future<bool?> showGhostLicenseDialog(
  BuildContext context, {
  String? featureName,
}) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => _GhostLicenseDialog(featureName: featureName),
  );
}

class _GhostLicenseDialog extends StatefulWidget {
  const _GhostLicenseDialog({this.featureName});

  final String? featureName;

  @override
  State<_GhostLicenseDialog> createState() => _GhostLicenseDialogState();
}

class _GhostLicenseDialogState extends State<_GhostLicenseDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _error = null;
      _submitting = true;
    });
    final result = await GhostLicenseService.instance.redeemCode(
      _controller.text,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (result.ok) {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message)),
      );
    } else {
      setState(() => _error = result.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final service = GhostLicenseService.instance;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.workspace_premium_rounded, color: scheme.primary),
          const SizedBox(width: 8),
          const Expanded(child: Text('GhostMusic Premium')),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.featureName != null) ...[
                Text(
                  'Necesitas un código activo o una cuenta Premium para usar ${widget.featureName}.',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
              ],
              Text(
                'Al activar tu código (o iniciar sesión con una cuenta Premium) desbloqueas:\n'
                '• Audio HiFi / FLAC y alta calidad\n'
                '• Descargas sin internet\n'
                '• Temas exclusivos (Fantasma, Cómic, Pixel Ghost, Ghost-Ball)\n'
                '• Videos en el reproductor\n'
                '• Reproductor Constelación + Letras (Constelaciones, Verso y Línea)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (service.isUnlocked) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0x26FFD54F),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x88FFD54F)),
                  ),
                  child: Text(
                    'Estado: PREMIUM (${service.remainingLabel})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFFE082),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _controller,
                textCapitalization: TextCapitalization.characters,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Código de activación',
                  hintText: 'GHOST-XXXX-XXXX',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: scheme.error, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Activar código'),
        ),
      ],
    );
  }
}

/// Texto dorado con brillo animado para usuarios Premium.
class GhostGoldShimmerText extends StatefulWidget {
  const GhostGoldShimmerText(
    this.text, {
    required this.style,
    this.maxLines = 1,
    super.key,
  });

  final String text;
  final TextStyle? style;
  final int maxLines;

  @override
  State<GhostGoldShimmerText> createState() => _GhostGoldShimmerTextState();
}

class _GhostGoldShimmerTextState extends State<GhostGoldShimmerText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final shift = _ctrl.value * 2 - 0.5;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(shift - 1.0, -0.3),
            end: Alignment(shift + 1.0, 0.3),
            colors: const [
              Color(0xFFD97706),
              Color(0xFFFFD54F),
              Color(0xFFFFFDE7),
              Color(0xFFFFCA28),
              Color(0xFFB45309),
            ],
            stops: const [0.0, 0.32, 0.5, 0.68, 1.0],
          ).createShader(bounds),
          child: Text(
            widget.text,
            maxLines: widget.maxLines,
            overflow: TextOverflow.ellipsis,
            style: (widget.style ?? const TextStyle()).copyWith(
              color: Colors.white,
              shadows: const [
                Shadow(
                  color: Color(0x88FFB300),
                  blurRadius: 12,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Etiqueta dorada brillante "PREMIUM" para el perfil del usuario.
class GhostPremiumBadge extends StatelessWidget {
  const GhostPremiumBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: const LinearGradient(
          colors: [Color(0xFFFFF176), Color(0xFFFFB300), Color(0xFFE65100)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66FFB300),
            blurRadius: 12,
            spreadRadius: 0.5,
          ),
        ],
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.workspace_premium_rounded, size: 13, color: Color(0xFF2B1400)),
          SizedBox(width: 4),
          Text(
            'PREMIUM',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.1,
              color: Color(0xFF2B1400),
            ),
          ),
        ],
      ),
    );
  }
}

/// Indicador compacto dentro del reproductor: "Sonando en tu iPhone / Android / PC".
class GhostRemoteDevicePill extends StatelessWidget {
  const GhostRemoteDevicePill({this.onTap, super.key});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GhostRemoteNowPlaying?>(
      valueListenable: GhostLicenseService.instance.remoteNowPlaying,
      builder: (context, remote, _) {
        if (remote == null || !remote.playing) return const SizedBox.shrink();
        final icon = remote.device == 'iPhone'
            ? Icons.phone_iphone_rounded
            : remote.device == 'Android'
            ? Icons.phone_android_rounded
            : Icons.computer_rounded;
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: GestureDetector(
            onTap: onTap,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.white.withValues(alpha: 0.22),
                        const Color(0xFF0E1B20).withValues(alpha: 0.52),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.34),
                      width: 0.9,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 13, color: const Color(0xFF8CFFDA)),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Sonando en tu ${remote.device}: ${remote.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFE8FFF8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Tarjeta compacta para Ajustes donde el usuario ve su estado Pro e ingresa código.
class GhostLicenseSettingsCard extends StatelessWidget {
  const GhostLicenseSettingsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final service = GhostLicenseService.instance;
    if (!service.isEnforcedPlatform) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final active = service.isUnlocked;
        final scheme = Theme.of(context).colorScheme;
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            leading: Icon(
              active ? Icons.workspace_premium_rounded : Icons.lock_outline_rounded,
              color: active ? const Color(0xFFFFD54F) : scheme.primary,
            ),
            title: Text(
              active ? 'GhostMusic Premium activo' : 'Activar código GhostMusic Pro',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              active
                  ? '${service.activeCode ?? 'Cuenta Premium'} · ${service.remainingLabel}'
                  : 'Desbloquea HiFi/FLAC, descargas, temas nuevos, videos y Constelación',
            ),
            trailing: FilledButton.tonal(
              onPressed: () => showGhostLicenseDialog(context),
              child: Text(active ? 'Cambiar' : 'Ingresar'),
            ),
          ),
        );
      },
    );
  }
}
