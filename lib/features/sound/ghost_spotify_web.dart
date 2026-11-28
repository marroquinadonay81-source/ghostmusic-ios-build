import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Inicio de sesión de Spotify dentro de la app (como BitChord).
///
/// En vez del OAuth con Client ID (que solo deja entrar a las cuentas
/// agregadas a mano en developer.spotify.com), se abre la página real de
/// accounts.spotify.com en un WebView. Cuando la página llega a
/// open.spotify.com se guarda la cookie `sp_dc`; con ella se abre el
/// reproductor web en segundo plano y se lee el token que él mismo genera.

const _loginUrl =
    'https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F';

const _spotifyCookieUrls = [
  'https://open.spotify.com',
  'https://accounts.spotify.com',
  'https://www.spotify.com',
  'https://spotify.com',
];

String get _mobileUserAgent => Platform.isIOS
    ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 '
          'Mobile/15E148 Safari/604.1'
    : 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

/// Script que se inyecta antes que el código de Spotify: escucha las
/// respuestas de `/api/token` y se las pasa a Flutter.
const _tokenHookScript = r'''
(function () {
  if (window.__ghostTokenHook) return;
  window.__ghostTokenHook = true;
  var report = function (body) {
    try { window.flutter_inappwebview.callHandler('ghostToken', body); } catch (e) {}
  };
  var isToken = function (u) {
    try { return String(u).indexOf('/api/token') !== -1; } catch (e) { return false; }
  };
  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function (input, init) {
      var url = (input && input.url) ? input.url : input;
      var result = origFetch.apply(this, arguments);
      if (isToken(url)) {
        try {
          result.then(function (res) {
            res.clone().text().then(report).catch(function () {});
          }).catch(function () {});
        } catch (e) {}
      }
      return result;
    };
  }
  var origOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__ghostUrl = url;
    return origOpen.apply(this, arguments);
  };
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function () {
    var xhr = this;
    try {
      xhr.addEventListener('load', function () {
        if (isToken(xhr.__ghostUrl)) { try { report(xhr.responseText); } catch (e) {} }
      });
    } catch (e) {}
    return origSend.apply(this, arguments);
  };
})();
''';

class GhostSpotifyWebToken {
  const GhostSpotifyWebToken(this.value, this.expires);
  final String value;
  final DateTime expires;
  bool get isValid =>
      DateTime.now().isBefore(expires.subtract(const Duration(seconds: 30)));
}

GhostSpotifyWebToken? _parseToken(Object? payload) {
  if (payload is! String || payload.isEmpty) return null;
  try {
    final data = jsonDecode(payload);
    if (data is! Map) return null;
    final token = data['accessToken'];
    // El reproductor también crea un token anónimo antes de leer la cookie;
    // ese no sirve para tus playlists.
    if (token is! String || token.isEmpty || data['isAnonymous'] == true) {
      return null;
    }
    final ms = (data['accessTokenExpirationTimestampMs'] as num?)?.toInt();
    final expires = ms != null && ms > DateTime.now().millisecondsSinceEpoch
        ? DateTime.fromMillisecondsSinceEpoch(ms)
        : DateTime.now().add(const Duration(minutes: 55));
    return GhostSpotifyWebToken(token, expires);
  } on Object {
    return null;
  }
}

/// Borra la sesión de Spotify del WebView (solo cookies de Spotify).
Future<void> clearGhostSpotifyWebSession() async {
  final cookies = CookieManager.instance();
  for (final url in _spotifyCookieUrls) {
    try {
      await cookies.deleteCookies(url: WebUri(url));
      await cookies.deleteCookies(url: WebUri(url), domain: '.spotify.com');
    } on Object {
      // nada
    }
  }
  try {
    final storage = WebStorageManager.instance();
    for (final url in _spotifyCookieUrls) {
      await storage.deleteOrigin(origin: url);
    }
  } on Object {
    // nada
  }
}

/// Resultado del login: la cookie y, si ya llegó, el primer token.
typedef GhostSpotifyLoginResult = ({String cookie, GhostSpotifyWebToken? token});

Future<GhostSpotifyLoginResult?> showGhostSpotifyWebLogin(
  BuildContext context,
) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<GhostSpotifyLoginResult>(
      fullscreenDialog: true,
      builder: (_) => const _GhostSpotifyLoginPage(),
    ),
  );
}

class _GhostSpotifyLoginPage extends StatefulWidget {
  const _GhostSpotifyLoginPage();

  @override
  State<_GhostSpotifyLoginPage> createState() => _GhostSpotifyLoginPageState();
}

class _GhostSpotifyLoginPageState extends State<_GhostSpotifyLoginPage> {
  InAppWebViewController? _controller;
  double _progress = 0;
  bool _finishing = false;
  bool _done = false;
  GhostSpotifyWebToken? _token;
  String? _cookie;
  Timer? _waitForToken;

  @override
  void dispose() {
    _waitForToken?.cancel();
    super.dispose();
  }

  void _finish() {
    if (_done || _cookie == null || !mounted) return;
    _done = true;
    Navigator.of(context).pop((cookie: _cookie!, token: _token));
  }

  Future<void> _checkSignedIn(WebUri? url) async {
    if (_done || url == null) return;
    if (!url.toString().startsWith('https://open.spotify.com')) return;
    final cookie = await CookieManager.instance().getCookie(
      url: WebUri('https://open.spotify.com'),
      name: 'sp_dc',
    );
    final value = cookie?.value?.toString() ?? '';
    if (value.isEmpty) return;
    _cookie = value;
    if (!mounted) return;
    setState(() => _finishing = true);
    if (_token != null) {
      _finish();
      return;
    }
    // Damos unos segundos para que el reproductor web cree su token; si no,
    // se pide luego en segundo plano.
    _waitForToken ??= Timer(const Duration(seconds: 6), _finish);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final controller = _controller;
        if (controller != null && await controller.canGoBack()) {
          await controller.goBack();
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF121212),
        appBar: AppBar(
          backgroundColor: const Color(0xFF121212),
          foregroundColor: Colors.white,
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_rounded, size: 15, color: Color(0xFF1ED760)),
              SizedBox(width: 6),
              Text(
                'accounts.spotify.com',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          centerTitle: true,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _progress < 1
                ? LinearProgressIndicator(
                    value: _progress,
                    minHeight: 2,
                    color: const Color(0xFF1ED760),
                    backgroundColor: Colors.transparent,
                  )
                : const SizedBox(height: 2),
          ),
        ),
        body: Stack(
          children: [
            InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(_loginUrl)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                thirdPartyCookiesEnabled: true,
                userAgent: _mobileUserAgent,
                transparentBackground: false,
                supportZoom: false,
              ),
              initialUserScripts: UnmodifiableListView([
                UserScript(
                  source: _tokenHookScript,
                  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                ),
              ]),
              onWebViewCreated: (controller) {
                _controller = controller;
                controller.addJavaScriptHandler(
                  handlerName: 'ghostToken',
                  callback: (args) {
                    final token = _parseToken(args.isEmpty ? null : args.first);
                    if (token == null) return null;
                    _token = token;
                    if (_cookie != null) _finish();
                    return null;
                  },
                );
              },
              onProgressChanged: (_, progress) {
                if (mounted) setState(() => _progress = progress / 100);
              },
              onLoadStop: (_, url) => _checkSignedIn(url),
              onUpdateVisitedHistory: (controller, url, isReload) =>
                  _checkSignedIn(url),
            ),
            // Tapa el reproductor web mientras se cierra la pantalla.
            if (_finishing)
              const ColoredBox(
                color: Color(0xFF121212),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Color(0xFF1ED760)),
                      SizedBox(height: 18),
                      Text(
                        'Conectando con GhostMusic…',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Reproductor web de Spotify en segundo plano: crea el token con la cookie
/// guardada y hace las peticiones desde la propia página (igual que la web).
class GhostSpotifyWebSession {
  GhostSpotifyWebSession._();
  static final GhostSpotifyWebSession instance = GhostSpotifyWebSession._();

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  GhostSpotifyWebToken? token;
  Completer<GhostSpotifyWebToken?>? _pending;
  Timer? _idle;
  String? _cookie;

  void adoptToken(GhostSpotifyWebToken? value) {
    if (value != null) token = value;
  }

  Future<void> close() async {
    _idle?.cancel();
    final headless = _headless;
    _headless = null;
    _controller = null;
    if (headless != null) {
      try {
        await headless.dispose();
      } on Object {
        // nada
      }
    }
  }

  void _touch() {
    _idle?.cancel();
    _idle = Timer(const Duration(minutes: 3), close);
  }

  Future<InAppWebViewController?> _ensurePage(String cookie) async {
    if (_controller != null && _cookie == cookie) return _controller;
    await close();
    _cookie = cookie;
    final cookies = CookieManager.instance();
    for (final url in const [
      'https://open.spotify.com',
      'https://accounts.spotify.com',
    ]) {
      await cookies.setCookie(
        url: WebUri(url),
        name: 'sp_dc',
        value: cookie,
        domain: '.spotify.com',
        path: '/',
        isSecure: true,
      );
    }
    // El reproductor guarda su token en el almacenamiento y no lo vuelve a
    // pedir si ya hay uno; lo borramos para que se cree uno nuevo.
    try {
      await WebStorageManager.instance().deleteOrigin(
        origin: 'https://open.spotify.com',
      );
    } on Object {
      // nada
    }
    final ready = Completer<InAppWebViewController?>();
    _headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri('https://open.spotify.com/')),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        userAgent: _mobileUserAgent,
      ),
      initialUserScripts: UnmodifiableListView([
        UserScript(
          source: _tokenHookScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      ]),
      onWebViewCreated: (controller) {
        controller.addJavaScriptHandler(
          handlerName: 'ghostToken',
          callback: (args) {
            final parsed = _parseToken(args.isEmpty ? null : args.first);
            if (parsed != null) {
              token = parsed;
              final pending = _pending;
              if (pending != null && !pending.isCompleted) {
                pending.complete(parsed);
              }
            }
            return null;
          },
        );
      },
      onLoadStop: (controller, _) {
        _controller = controller;
        if (!ready.isCompleted) ready.complete(controller);
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame == true && !ready.isCompleted) {
          ready.complete(null);
        }
      },
    );
    await _headless!.run();
    _touch();
    return ready.future.timeout(
      const Duration(seconds: 25),
      onTimeout: () => null,
    );
  }

  /// Token válido del reproductor web (lo crea si hace falta).
  Future<GhostSpotifyWebToken?> accessToken(String cookie) async {
    final current = token;
    if (current != null && current.isValid && _cookie == cookie) return current;
    if (current != null && current.isValid && _cookie == null) {
      _cookie = cookie;
      return current;
    }
    token = null;
    _pending = Completer<GhostSpotifyWebToken?>();
    final controller = await _ensurePage(cookie);
    if (controller == null) return null;
    _touch();
    if (token != null) return token;
    return _pending!.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () => token,
    );
  }

  /// GET a la API de Spotify hecho desde la página de open.spotify.com.
  Future<({int status, String body})?> fetchFromPage(
    String cookie,
    String url,
    String bearer,
  ) async {
    final controller = await _ensurePage(cookie);
    if (controller == null) return null;
    _touch();
    final result = await controller.callAsyncJavaScript(
      functionBody: '''
        const r = await fetch(url, {headers: {Authorization: 'Bearer ' + bearer, Accept: 'application/json'}});
        return JSON.stringify({status: r.status, body: await r.text()});
      ''',
      arguments: {'url': url, 'bearer': bearer},
    );
    final value = result?.value;
    if (value is! String) return null;
    final data = jsonDecode(value) as Map<String, dynamic>;
    return (
      status: (data['status'] as num?)?.toInt() ?? 0,
      body: '${data['body'] ?? ''}',
    );
  }
}
