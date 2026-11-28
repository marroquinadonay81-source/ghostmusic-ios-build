import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../core/utils/background_work.dart';

import '../../core/utils/bounded_byte_stream.dart';

class InnerTubeHttpResponse {
  const InnerTubeHttpResponse({
    required this.statusCode,
    required this.body,
    this.headers = const <String, String>{},
    this.effectiveUri,
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;

  /// Final URI after redirects, when the transport can report it.
  final Uri? effectiveUri;
}

abstract interface class InnerTubeTransport {
  Future<InnerTubeHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    Duration? timeout,
  });

  Future<InnerTubeHttpResponse> postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Object body,
    Duration? timeout,
  });

  void close();
}

class IoInnerTubeTransport implements InnerTubeTransport {
  IoInnerTubeTransport({
    HttpClient? client,
    Duration connectionTimeout = const Duration(seconds: 6),
    this.maxResponseBytes = 4 * 1024 * 1024,
  }) : _client = client ?? HttpClient() {
    if (connectionTimeout <= Duration.zero) {
      throw ArgumentError.value(
        connectionTimeout,
        'connectionTimeout',
        'Must be positive.',
      );
    }
    if (maxResponseBytes <= 0) {
      throw ArgumentError.value(
        maxResponseBytes,
        'maxResponseBytes',
        'Must be positive.',
      );
    }
    _client.connectionTimeout = connectionTimeout;
  }

  final HttpClient _client;
  final int maxResponseBytes;
  bool _closed = false;

  @override
  Future<InnerTubeHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    Duration? timeout,
  }) {
    return _send(
      uri,
      headers: headers,
      timeout: timeout,
      openRequest: _client.getUrl,
    );
  }

  @override
  Future<InnerTubeHttpResponse> postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Object body,
    Duration? timeout,
  }) {
    return _send(
      uri,
      headers: headers,
      timeout: timeout,
      openRequest: _client.postUrl,
      body: body,
    );
  }

  // -------------------------------------------------------------------------
  // Redes con bloqueo (Wi-Fi de empresas, colegios): muchas bloquean
  // music.youtube.com pero dejan pasar YouTube normal. Si music.youtube.com
  // no responde, se usa la misma API por la dirección que usa la app oficial
  // de YouTube (youtubei.googleapis.com) o por www.youtube.com. Se recuerda
  // durante 10 minutos para no esperar cada vez.
  // -------------------------------------------------------------------------
  static DateTime? _musicHostBlockedUntil;

  static bool get musicHostBlocked {
    final until = _musicHostBlockedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  static bool _isNetworkFailure(Object error) =>
      error is SocketException ||
      error is HandshakeException ||
      error is TlsException ||
      error is TimeoutException ||
      error is HttpException ||
      error is OSError;

  static bool _looksBlocked(InnerTubeHttpResponse response) {
    final code = response.statusCode;
    if (code < 400 && code != 0) {
      // Algunos filtros responden 200 con su propia página HTML.
      final head = response.body.trimLeft();
      final contentType = response.headers['content-type'] ?? '';
      return contentType.contains('text/html') &&
          head.startsWith('<') &&
          !head.contains('ytcfg') &&
          !head.contains('INNERTUBE');
    }
    final head = response.body.trimLeft();
    return (code == 403 || code == 407 || code == 451 || code >= 500) &&
        !head.startsWith('{');
  }

  static List<String> _alternativeHosts(Uri uri) {
    if (uri.path.startsWith('/youtubei/')) {
      return const ['youtubei.googleapis.com', 'www.youtube.com'];
    }
    return const ['www.youtube.com'];
  }

  static Map<String, String> _alternativeHeaders(
    Map<String, String> headers,
    String host,
  ) {
    final out = <String, String>{};
    headers.forEach((key, value) {
      final lower = key.toLowerCase();
      if (host == 'youtubei.googleapis.com' &&
          (lower == 'origin' || lower == 'referer' || lower == 'x-origin')) {
        return;
      }
      out[key] = value.replaceAll(
        'https://music.youtube.com',
        'https://www.youtube.com',
      );
    });
    return out;
  }

  Future<InnerTubeHttpResponse> _send(
    Uri uri, {
    required Map<String, String> headers,
    required Future<HttpClientRequest> Function(Uri uri) openRequest,
    Duration? timeout,
    Object? body,
  }) async {
    if (uri.host != 'music.youtube.com') {
      return _sendOnce(
        uri,
        headers: headers,
        openRequest: openRequest,
        timeout: timeout,
        body: body,
      );
    }
    if (!musicHostBlocked) {
      try {
        final response = await _sendOnce(
          uri,
          headers: headers,
          openRequest: openRequest,
          timeout: timeout,
          body: body,
        );
        if (!_looksBlocked(response)) return response;
      } on Object catch (error) {
        if (!_isNetworkFailure(error)) rethrow;
      }
      _musicHostBlockedUntil = DateTime.now().add(const Duration(minutes: 10));
    }
    Object? lastError;
    for (final host in _alternativeHosts(uri)) {
      try {
        final response = await _sendOnce(
          uri.replace(host: host),
          headers: _alternativeHeaders(headers, host),
          openRequest: openRequest,
          timeout: timeout,
          body: body,
        );
        if (!_looksBlocked(response) &&
            response.statusCode != 404 &&
            response.statusCode != 400) {
          return response;
        }
      } on Object catch (error) {
        if (!_isNetworkFailure(error)) rethrow;
        lastError = error;
      }
    }
    // Último intento por la dirección original.
    try {
      return await _sendOnce(
        uri,
        headers: headers,
        openRequest: openRequest,
        timeout: timeout,
        body: body,
      );
    } on Object {
      if (lastError != null) throw lastError;
      rethrow;
    }
  }

  Future<InnerTubeHttpResponse> _sendOnce(
    Uri uri, {
    required Map<String, String> headers,
    required Future<HttpClientRequest> Function(Uri uri) openRequest,
    Duration? timeout,
    Object? body,
  }) async {
    if (_closed) {
      throw StateError('The InnerTube transport is closed.');
    }

    HttpClientRequest? activeRequest;
    final operation = () async {
      final request = await openRequest(uri);
      activeRequest = request;
      headers.forEach(request.headers.set);
      if (body != null) {
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final responseTimeout = timeout ?? const Duration(seconds: 15);
      late final List<int> bytes;
      try {
        bytes = await collectBoundedByteStream(
          response,
          maximumBytes: maxResponseBytes,
          declaredLength: response.contentLength < 0
              ? null
              : response.contentLength,
          idleTimeout: responseTimeout,
          totalTimeout: responseTimeout,
        );
      } on ByteStreamLimitException catch (error) {
        throw FormatException(error.toString());
      }
      final responseHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        responseHeaders[name.toLowerCase()] = values.join(',');
      });
      return InnerTubeHttpResponse(
        statusCode: response.statusCode,
        body: await decodeUtf8InBackground(bytes),
        headers: responseHeaders,
        effectiveUri: _effectiveUri(uri, response.redirects),
      );
    }();

    if (timeout == null) {
      return operation;
    }
    try {
      return await operation.timeout(timeout);
    } on TimeoutException catch (error) {
      activeRequest?.abort(error);
      rethrow;
    }
  }

  Uri _effectiveUri(Uri initial, List<RedirectInfo> redirects) {
    var current = initial;
    for (final redirect in redirects) {
      current = current.resolveUri(redirect.location);
    }
    return current;
  }

  @override
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _client.close(force: true);
  }
}
