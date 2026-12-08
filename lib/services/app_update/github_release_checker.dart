import 'dart:io';

import '../../core/constants/app_constants.dart';
import '../../core/utils/background_work.dart';
import '../../core/utils/bounded_byte_stream.dart';
import 'ghost_desktop_updater.dart';

typedef GitHubLatestReleaseFetcher =
    Future<Map<String, Object?>> Function(Uri endpoint);

class AppReleaseCheckResult {
  const AppReleaseCheckResult({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseTag,
    this.releaseNotes = '',
    this.apkUrl,
    this.desktopUrl,
    this.desktopAssetName,
  });

  final String currentVersion;
  final String latestVersion;
  final String releaseTag;
  final String releaseNotes;

  /// Link directo del APK del Release (para actualizar desde la app en
  /// Android). Null si el Release no trae APK.
  final String? apkUrl;

  /// Instalador de PC o archivo de Linux de este Release (para actualizar
  /// desde la app). Null si el Release no lo trae.
  final String? desktopUrl;
  final String? desktopAssetName;

  bool get updateAvailable =>
      compareAppVersions(latestVersion, currentVersion) > 0;
}

class GitHubReleaseChecker {
  GitHubReleaseChecker({
    this.repository = AppConstants.githubRepository,
    GitHubLatestReleaseFetcher? fetchLatestRelease,
  }) : _fetchLatestRelease = fetchLatestRelease ?? _fetchFromGitHub;

  final String repository;
  final GitHubLatestReleaseFetcher _fetchLatestRelease;

  Uri get latestReleaseEndpoint =>
      Uri.https('api.github.com', '/repos/$repository/releases/latest');

  Future<AppReleaseCheckResult> check({required String currentVersion}) async {
    // Sin repositorio configurado no hay nada que revisar. Se avisa en
    // Android, PC (Windows) y Linux; en iPhone no se puede actualizar así.
    final desktop = ghostDesktopCanSelfUpdate;
    if (repository.trim().isEmpty || !(Platform.isAndroid || desktop)) {
      return AppReleaseCheckResult(
        currentVersion: currentVersion,
        latestVersion: currentVersion,
        releaseTag: currentVersion,
      );
    }
    final payload = await _fetchLatestRelease(latestReleaseEndpoint);
    final rawTag = payload['tag_name'];
    if (rawTag is! String || rawTag.trim().isEmpty) {
      throw const FormatException(
        'The latest GitHub release does not contain a tag name.',
      );
    }
    final tag = rawTag.trim();
    final latestVersion = _AppVersion.parse(tag).normalized;
    final normalizedCurrent = _AppVersion.parse(currentVersion).normalized;
    if (desktop) {
      final assets = _assetUrls(payload['assets']);
      final name = ghostDesktopAssetName(assets.keys);
      // Si el Release todavía no trae el archivo de esta computadora, no se
      // avisa (la versión de Android a veces sale primero).
      if (name == null) {
        return AppReleaseCheckResult(
          currentVersion: normalizedCurrent,
          latestVersion: normalizedCurrent,
          releaseTag: tag,
        );
      }
      return AppReleaseCheckResult(
        currentVersion: normalizedCurrent,
        latestVersion: latestVersion,
        releaseTag: tag,
        releaseNotes: payload['body'] is String
            ? (payload['body']! as String).replaceAll('\u0000', '').trim()
            : '',
        desktopUrl: assets[name],
        desktopAssetName: name,
      );
    }
    return AppReleaseCheckResult(
      currentVersion: normalizedCurrent,
      latestVersion: latestVersion,
      releaseTag: tag,
      releaseNotes: payload['body'] is String
          ? (payload['body']! as String).replaceAll('\u0000', '').trim()
          : '',
      apkUrl: _apkUrl(payload['assets']),
    );
  }

  static Map<String, String> _assetUrls(Object? assets) {
    final out = <String, String>{};
    if (assets is! List) return out;
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'];
      final url = asset['browser_download_url'];
      if (name is String && url is String) out[name] = url;
    }
    return out;
  }

  static String? _apkUrl(Object? assets) {
    if (assets is! List) return null;
    String? any;
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'];
      final url = asset['browser_download_url'];
      if (name is! String || url is! String) continue;
      if (!name.toLowerCase().endsWith('.apk')) continue;
      if (name == 'GhostMusic-arm64.apk') return url;
      any ??= url;
    }
    return any;
  }

  static Future<Map<String, Object?>> _fetchFromGitHub(Uri endpoint) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(endpoint)
          .timeout(const Duration(seconds: 10));
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'GhostMusic-Music-update-check')
        ..set('X-GitHub-Api-Version', '2022-11-28');
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'GitHub latest release request failed (${response.statusCode}).',
          uri: endpoint,
        );
      }
      final bytes = await collectBoundedByteStream(
        response,
        maximumBytes: 512 * 1024,
        declaredLength: response.contentLength < 0
            ? null
            : response.contentLength,
        idleTimeout: const Duration(seconds: 10),
        totalTimeout: const Duration(seconds: 10),
      );
      return await parseJsonBytesInBackground(bytes, _githubReleasePayload);
    } finally {
      client.close(force: true);
    }
  }
}

Map<String, Object?> _githubReleasePayload(Object? decoded) {
  if (decoded is! Map) {
    throw const FormatException(
      'The latest GitHub release response is not an object.',
    );
  }
  return decoded.map(
    (key, value) => MapEntry(key.toString(), value as Object?),
  );
}

int compareAppVersions(String left, String right) {
  return _AppVersion.parse(left).compareTo(_AppVersion.parse(right));
}

class _AppVersion implements Comparable<_AppVersion> {
  const _AppVersion(this.numbers, this.preRelease);

  static final RegExp _pattern = RegExp(
    r'^v?(\d+(?:\.\d+)*)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
    caseSensitive: false,
  );

  final List<int> numbers;
  final List<String> preRelease;

  String get normalized {
    final base = numbers.join('.');
    return preRelease.isEmpty ? base : '$base-${preRelease.join('.')}';
  }

  static _AppVersion parse(String value) {
    final match = _pattern.firstMatch(value.trim());
    if (match == null) {
      throw FormatException('Invalid app version: $value');
    }
    return _AppVersion(
      match.group(1)!.split('.').map(int.parse).toList(growable: false),
      match.group(2)?.split('.') ?? const <String>[],
    );
  }

  @override
  int compareTo(_AppVersion other) {
    final partCount = numbers.length > other.numbers.length
        ? numbers.length
        : other.numbers.length;
    for (var index = 0; index < partCount; index += 1) {
      final left = index < numbers.length ? numbers[index] : 0;
      final right = index < other.numbers.length ? other.numbers[index] : 0;
      if (left != right) {
        return left.compareTo(right);
      }
    }
    if (preRelease.isEmpty || other.preRelease.isEmpty) {
      if (preRelease.isEmpty == other.preRelease.isEmpty) {
        return 0;
      }
      return preRelease.isEmpty ? 1 : -1;
    }
    final identifierCount = preRelease.length > other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (var index = 0; index < identifierCount; index += 1) {
      if (index >= preRelease.length) return -1;
      if (index >= other.preRelease.length) return 1;
      final comparison = _comparePreReleaseIdentifier(
        preRelease[index],
        other.preRelease[index],
      );
      if (comparison != 0) return comparison;
    }
    return 0;
  }

  static int _comparePreReleaseIdentifier(String left, String right) {
    final leftNumber = int.tryParse(left);
    final rightNumber = int.tryParse(right);
    if (leftNumber != null && rightNumber != null) {
      return leftNumber.compareTo(rightNumber);
    }
    if (leftNumber != null) return -1;
    if (rightNumber != null) return 1;
    return left.compareTo(right);
  }
}
