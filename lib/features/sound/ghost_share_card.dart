import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/utils/image_source.dart';
import '../../services/spotify_canvas/youtube_clip_canvas.dart';
import '../themes/ghost_bar_pet.dart';
import 'ghost_share_video.dart';

export 'ghost_share_video.dart' show GhostShareCanvas;

/// Hoja "Compartir" estilo Spotify: tarjeta con carátula (para historias de
/// Instagram, WhatsApp, etc.), tarjeta con letra o solo el enlace.
Future<void> showGhostShareSheet(
  BuildContext context, {
  required String title,
  required String artist,
  required String? artworkUrl,
  required String link,
  required Future<void> Function() onShareLink,
  List<String> lyrics = const [],
  Future<GhostShareAudio?> Function()? resolveAudio,
  Future<GhostShareCanvas?> Function()? resolveCanvas,
  Future<String?> Function()? resolveArtwork,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _GhostShareSheet(
      title: title,
      artist: artist,
      artworkUrl: artworkUrl,
      link: link,
      onShareLink: onShareLink,
      lyrics: lyrics,
      resolveAudio: resolveAudio,
      resolveCanvas: resolveCanvas,
      resolveArtwork: resolveArtwork,
    ),
  );
}

enum _CardStyle { video, gradient, vinyl, poster }

enum _CardShape { story, square }

class _GhostShareSheet extends StatefulWidget {
  const _GhostShareSheet({
    required this.title,
    required this.artist,
    required this.artworkUrl,
    required this.link,
    required this.onShareLink,
    required this.lyrics,
    this.resolveAudio,
    this.resolveCanvas,
    this.resolveArtwork,
  });

  /// Busca una portada que sí se pueda mostrar (archivo o internet) cuando
  /// [artworkUrl] no sirve (música local, ruta vieja del iPhone…).
  final Future<String?> Function()? resolveArtwork;
  final String title;
  final String artist;
  final String? artworkUrl;
  final String link;
  final Future<void> Function() onShareLink;
  final List<String> lyrics;
  final Future<GhostShareAudio?> Function()? resolveAudio;
  final Future<GhostShareCanvas?> Function()? resolveCanvas;

  @override
  State<_GhostShareSheet> createState() => _GhostShareSheetState();
}

class _GhostShareSheetState extends State<_GhostShareSheet> {
  final GlobalKey _cardKey = GlobalKey();
  _CardStyle _style = _CardStyle.gradient;
  _CardShape _shape = _CardShape.story;
  bool _withLyrics = false;
  final Set<int> _lines = {};
  Color _a = const Color(0xFF6C4BD6);
  Color _b = const Color(0xFF111118);
  bool _busy = false;
  String? _videoStatus;

  /// El pedacito del video musical (estilo "Video", como Spotify).
  GhostShareCanvas? _canvas;
  VideoPlayerController? _preview;
  bool _styleTouched = false;

  /// Al compartir como imagen, la tarjeta "Video" lleva fondo (si no,
  /// quedaría transparente).
  bool _opaqueCard = false;

  bool get _videoStyle => _style == _CardStyle.video && _canvas != null;

  Future<void> _loadCanvas() async {
    final resolve = widget.resolveCanvas;
    if (resolve == null || !GhostShareVideo.supported) return;
    try {
      final canvas = await resolve().timeout(const Duration(seconds: 25));
      if (canvas == null || !mounted) return;
      final controller = VideoPlayerController.networkUrl(
        canvas.uri,
        httpHeaders: canvas.headers,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await controller.initialize().timeout(const Duration(seconds: 20));
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await controller.setVolume(0);
      await controller.seekTo(canvas.start);
      controller.addListener(() {
        final end = canvas.start + canvas.length;
        if (controller.value.position >= end) {
          unawaited(controller.seekTo(canvas.start));
        }
      });
      await controller.play();
      setState(() {
        _canvas = canvas;
        _preview = controller;
        // Como Spotify: abre con el video, si todavía no escogiste otro.
        if (!_styleTouched) _style = _CardStyle.video;
      });
    } on Object {
      // Sin video: quedan los otros estilos.
    }
  }

  @override
  void dispose() {
    unawaited(_preview?.dispose());
    super.dispose();
  }

  bool get _canShareVideo =>
      GhostShareVideo.supported && widget.resolveAudio != null;

  /// La carátula (tal como se ve, con el sello de GhostMusic) con la
  /// canción sonando. Se manda como archivo, sin enlaces.
  Future<void> _shareVideo() async {
    final resolve = widget.resolveAudio;
    if (resolve == null) return;
    setState(() {
      _busy = true;
      _videoStatus = 'Preparando la carátula…';
    });
    try {
      final card = await _renderCard();
      if (mounted) setState(() => _videoStatus = 'Buscando la canción…');
      final audio = await resolve();
      if (audio == null) {
        throw StateError('No encontramos el audio de esta canción.');
      }
      final canvas = _videoStyle ? _canvas : null;
      File file;
      if (canvas != null) {
        try {
          file = await GhostShareVideo.makeWithCanvas(
            overlay: card,
            canvas: canvas,
            audio: audio,
            title: widget.title,
            onStatus: (status) {
              if (mounted) setState(() => _videoStatus = status);
            },
          );
        } on Object catch (error) {
          // Si el video no se pudo armar, se manda la tarjeta quieta con la
          // canción (con fondo, para que no salga transparente) y se avisa.
          final reason = error is StateError ? error.message : '$error';
          debugPrint('[Compartir] sin video: $reason');
          if (mounted) {
            setState(() => _videoStatus = 'Probando sin el video…');
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text('No se pudo poner el video ($reason). '
                    'Se manda con la carátula.'),
              ),
            );
          }
          final still = await _renderCard(opaque: true);
          file = await GhostShareVideo.make(
            card: still,
            audio: audio,
            title: widget.title,
            onStatus: (status) {
              if (mounted) setState(() => _videoStatus = status);
            },
          );
        }
      } else {
        file = await GhostShareVideo.make(
          card: card,
          audio: audio,
          title: widget.title,
          onStatus: (status) {
            if (mounted) setState(() => _videoStatus = status);
          },
        );
      }
      if (mounted) setState(() => _videoStatus = null);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'video/mp4')],
          text: '${widget.title} · ${widget.artist}',
        ),
      );
    } on Object catch (error) {
      if (mounted) {
        final message = error is StateError ? error.message : '$error';
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('No se pudo compartir con sonido: $message')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _videoStatus = null;
        });
      }
    }
  }

  /// La portada ya revisada (archivo que existe o dirección de internet).
  String? _artwork;

  ImageProvider? get _image {
    final url = _artwork ?? widget.artworkUrl;
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('http')) return NetworkImage(url);
    final file = imageFileFromSource(url);
    return file != null && file.existsSync() ? FileImage(file) : null;
  }

  Future<void> _loadArtwork() async {
    final resolve = widget.resolveArtwork;
    if (resolve == null) return;
    try {
      final found = await resolve().timeout(const Duration(seconds: 12));
      if (!mounted || found == null || found.isEmpty) return;
      if (found == _artwork) return;
      setState(() => _artwork = found);
      await _loadColors();
    } on Object {
      // Se queda con la que había.
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadArtwork());
    unawaited(_loadColors());
    unawaited(_loadCanvas());
    if (widget.lyrics.isNotEmpty) {
      for (var i = 0; i < math.min(3, widget.lyrics.length); i++) {
        _lines.add(i);
      }
    }
  }

  /// Saca dos colores de la carátula (promedio arriba y abajo).
  Future<void> _loadColors() async {
    final provider = _image;
    if (provider == null) return;
    try {
      final stream = provider.resolve(const ImageConfiguration(size: Size(64, 64)));
      final completer = Completer<ui.Image>();
      late ImageStreamListener listener;
      listener = ImageStreamListener((info, _) {
        completer.complete(info.image);
        stream.removeListener(listener);
      }, onError: (error, _) {
        completer.completeError(error);
        stream.removeListener(listener);
      });
      stream.addListener(listener);
      final image = await completer.future.timeout(const Duration(seconds: 6));
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return;
      Color average(int fromRow, int toRow) {
        var r = 0, g = 0, b = 0, n = 0;
        final step = math.max(1, image.width ~/ 24);
        for (var y = fromRow; y < toRow; y += step) {
          for (var x = 0; x < image.width; x += step) {
            final i = (y * image.width + x) * 4;
            r += data.getUint8(i);
            g += data.getUint8(i + 1);
            b += data.getUint8(i + 2);
            n++;
          }
        }
        if (n == 0) return Colors.black;
        return Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n);
      }

      final top = average(0, image.height ~/ 2);
      final bottom = average(image.height ~/ 2, image.height);
      if (!mounted) return;
      setState(() {
        _a = Color.lerp(top, Colors.white, 0.08)!;
        _b = Color.lerp(bottom, Colors.black, 0.55)!;
      });
    } on Object {
      // Se quedan los colores por defecto.
    }
  }

  Future<File> _renderCard({bool opaque = false}) async {
    // Que la portada ya esté cargada antes de "tomarle foto" a la tarjeta
    // (si no, a veces salía sin portada).
    final provider = _image;
    if (provider != null) {
      try {
        await precacheImage(provider, context).timeout(
          const Duration(seconds: 8),
        );
        await WidgetsBinding.instance.endOfFrame;
      } on Object {
        // Se manda como esté.
      }
    }
    if (!mounted) throw StateError('Se cerró la hoja.');
    if (opaque && _style == _CardStyle.video) {
      setState(() => _opaqueCard = true);
      await WidgetsBinding.instance.endOfFrame;
    }
    try {
      return await _captureCard();
    } finally {
      if (_opaqueCard && mounted) setState(() => _opaqueCard = false);
    }
  }

  Future<File> _captureCard() async {
    final boundary =
        _cardKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final logical = boundary.size;
    final ratio = 1080 / logical.width;
    final image = await boundary.toImage(pixelRatio: ratio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await getTemporaryDirectory();
    final safe = widget.title.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    final file = File(
      '${dir.path}/GhostMusic_${safe.isEmpty ? 'cancion' : safe}_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    return file;
  }

  Future<void> _shareCard() async {
    setState(() => _busy = true);
    try {
      final file = await _renderCard(opaque: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: '${widget.title} · ${widget.artist}',
        ),
      );
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('No se pudo compartir: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height;
    final previewHeight = math.min(height * 0.5, 460.0);
    final aspect = _shape == _CardShape.story ? 9 / 16 : 1.0;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        10,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Compartir',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: previewHeight,
              child: Center(
                child: AspectRatio(
                  aspectRatio: aspect,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_style == _CardStyle.video && _preview != null)
                          FittedBox(
                            fit: BoxFit.cover,
                            clipBehavior: Clip.hardEdge,
                            child: SizedBox(
                              width: _preview!.value.size.width,
                              height: _preview!.value.size.height,
                              child: VideoPlayer(_preview!),
                            ),
                          ),
                        RepaintBoundary(
                      key: _cardKey,
                      child: Consumer(
                        builder: (context, ref, _) => _ShareCard(
                        pet: ref.watch(ghostCurrentBarPetProvider),
                        opaque: _opaqueCard,
                        style: _style,
                        shape: _shape,
                        title: widget.title,
                        artist: widget.artist,
                        image: _image,
                        colorA: _a,
                        colorB: _b,
                        lyrics: _withLyrics
                            ? [
                                for (var i = 0; i < widget.lyrics.length; i++)
                                  if (_lines.contains(i)) widget.lyrics[i],
                              ]
                            : const [],
                        ),
                      ),
                    ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final (style, label) in [
                  if (_canvas != null) (_CardStyle.video, 'Video'),
                  (_CardStyle.gradient, 'Degradado'),
                  (_CardStyle.vinyl, 'Vinilo'),
                  (_CardStyle.poster, 'Póster'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _style == style,
                    onSelected: (_) => setState(() {
                      _style = style;
                      _styleTouched = true;
                    }),
                  ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Historia 9:16'),
                  selected: _shape == _CardShape.story,
                  onSelected: (_) => setState(() => _shape = _CardShape.story),
                ),
                ChoiceChip(
                  label: const Text('Cuadrada'),
                  selected: _shape == _CardShape.square,
                  onSelected: (_) => setState(() => _shape = _CardShape.square),
                ),
                if (widget.lyrics.isNotEmpty)
                  FilterChip(
                    label: const Text('Con letra'),
                    selected: _withLyrics,
                    onSelected: (on) => setState(() => _withLyrics = on),
                  ),
              ],
            ),
            if (_withLyrics && widget.lyrics.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'Elegí hasta 4 líneas de la letra:',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              SizedBox(
                height: 150,
                child: ListView.builder(
                  itemCount: widget.lyrics.length,
                  itemBuilder: (context, i) => CheckboxListTile(
                    dense: true,
                    value: _lines.contains(i),
                    title: Text(widget.lyrics[i]),
                    onChanged: (on) => setState(() {
                      if (on == true) {
                        if (_lines.length < 4) _lines.add(i);
                      } else {
                        _lines.remove(i);
                      }
                    }),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_videoStatus != null) ...[
              Text(
                _videoStatus!,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.7)),
              ),
              const SizedBox(height: 8),
            ],
            if (_canShareVideo) ...[
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                onPressed: _busy ? null : _shareVideo,
                icon: _busy && _videoStatus != null
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.music_note_rounded),
                label: Text(
                  _videoStyle
                      ? 'Compartir video con la canción'
                      : 'Compartir con la canción',
                ),
              ),
              const SizedBox(height: 8),
            ],
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _busy ? null : _shareCard,
              icon: _busy && _videoStatus == null
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.image_rounded),
              label: const Text('Compartir imagen'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({
    required this.style,
    required this.shape,
    required this.title,
    required this.artist,
    required this.image,
    required this.colorA,
    required this.colorB,
    required this.lyrics,
    this.pet = GhostBarPet.none,
    this.opaque = false,
  });

  /// La mascota del reproductor va junto al nombre de la app.
  final GhostBarPet pet;

  /// Estilo "Video": con fondo (para la imagen) o transparente (para que se
  /// vea el video detrás).
  final bool opaque;
  final _CardStyle style;
  final _CardShape shape;
  final String title;
  final String artist;
  final ImageProvider? image;
  final Color colorA;
  final Color colorB;
  final List<String> lyrics;

  Widget _cover(double size, {double radius = 12}) {
    final img = image;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: const [
          BoxShadow(color: Color(0x80000000), blurRadius: 30, offset: Offset(0, 12)),
        ],
        color: colorA,
        image: img == null
            ? null
            : DecorationImage(image: img, fit: BoxFit.cover),
      ),
      child: img == null
          ? Icon(Icons.music_note_rounded, color: Colors.white, size: size * 0.4)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final story = shape == _CardShape.story;
        final titleStyle = TextStyle(
          color: Colors.white,
          fontSize: w * 0.075,
          fontWeight: FontWeight.w900,
          height: 1.1,
        );
        final artistStyle = TextStyle(
          color: Colors.white.withValues(alpha: 0.8),
          fontSize: w * 0.048,
          fontWeight: FontWeight.w600,
        );
        final lyricStyle = TextStyle(
          color: Colors.white,
          fontSize: w * 0.052,
          fontWeight: FontWeight.w800,
          height: 1.3,
        );
        final brand = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pet == GhostBarPet.none)
              Icon(
                Icons.graphic_eq_rounded,
                color: Colors.white,
                size: w * 0.05,
              )
            else
              GhostPetIcon(pet: pet, size: w * 0.09),
            SizedBox(width: w * (pet == GhostBarPet.none ? 0.015 : 0.02)),
            Text(
              'GhostMusic',
              style: TextStyle(
                color: Colors.white,
                fontSize: w * 0.04,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
          ],
        );
        final info = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: titleStyle),
            SizedBox(height: w * 0.012),
            Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: artistStyle),
          ],
        );
        final lyricBlock = lyrics.isEmpty
            ? const SizedBox.shrink()
            : Container(
                width: double.infinity,
                padding: EdgeInsets.all(w * 0.05),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(w * 0.04),
                ),
                child: Text(lyrics.join('\n'), style: lyricStyle),
              );

        switch (style) {
          case _CardStyle.video:
            // Como Spotify: la tarjeta encima y el video moviéndose detrás.
            final img = image;
            final cardW = w * (story ? 0.74 : 0.56);
            final card = Container(
              width: cardW,
              padding: EdgeInsets.all(cardW * 0.06),
              decoration: BoxDecoration(
                color: colorB.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(cardW * 0.06),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 30,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cover(cardW * 0.88, radius: cardW * 0.035),
                  SizedBox(height: cardW * 0.06),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle.copyWith(fontSize: cardW * 0.085),
                  ),
                  SizedBox(height: cardW * 0.015),
                  Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: artistStyle.copyWith(fontSize: cardW * 0.058),
                  ),
                  SizedBox(height: cardW * 0.05),
                  brand,
                ],
              ),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                if (opaque)
                  if (img != null)
                    Image(image: img, fit: BoxFit.cover)
                  else
                    ColoredBox(color: colorA),
                if (opaque)
                  ColoredBox(color: Colors.black.withValues(alpha: 0.35)),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      card,
                      if (lyrics.isNotEmpty) ...[
                        SizedBox(height: w * 0.04),
                        SizedBox(width: cardW, child: lyricBlock),
                      ],
                    ],
                  ),
                ),
              ],
            );
          case _CardStyle.gradient:
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [colorA, colorB],
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(w * 0.08),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    brand,
                    const Spacer(),
                    Center(child: _cover(w * (story ? 0.78 : 0.5))),
                    SizedBox(height: w * 0.06),
                    info,
                    if (lyrics.isNotEmpty) ...[
                      SizedBox(height: w * 0.05),
                      lyricBlock,
                    ],
                    const Spacer(),
                  ],
                ),
              ),
            );
          case _CardStyle.vinyl:
            final disc = w * (story ? 0.7 : 0.48);
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.3),
                  radius: 1.1,
                  colors: [colorA, colorB, Colors.black],
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(w * 0.08),
                child: Column(
                  children: [
                    Align(alignment: Alignment.centerLeft, child: brand),
                    const Spacer(),
                    SizedBox(
                      width: disc * 1.3,
                      height: disc,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Positioned(
                            left: disc * 0.3,
                            child: Container(
                              width: disc,
                              height: disc,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    Color(0xFF2A2A2A),
                                    Color(0xFF0E0E0E),
                                    Color(0xFF1C1C1C),
                                    Color(0xFF080808),
                                  ],
                                  stops: [0.3, 0.55, 0.8, 1],
                                ),
                              ),
                              child: Center(
                                child: ClipOval(child: _cover(disc * 0.38, radius: 0)),
                              ),
                            ),
                          ),
                          _cover(disc * 0.92, radius: 6),
                        ],
                      ),
                    ),
                    SizedBox(height: w * 0.07),
                    Align(alignment: Alignment.centerLeft, child: info),
                    if (lyrics.isNotEmpty) ...[
                      SizedBox(height: w * 0.05),
                      lyricBlock,
                    ],
                    const Spacer(),
                  ],
                ),
              ),
            );
          case _CardStyle.poster:
            final img = image;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (img != null)
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0),
                    child: Image(image: img, fit: BoxFit.cover),
                  )
                else
                  ColoredBox(color: colorA),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.15),
                        Colors.transparent,
                        colorB.withValues(alpha: 0.85),
                        Colors.black.withValues(alpha: 0.95),
                      ],
                      stops: const [0, 0.35, 0.75, 1],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(w * 0.08),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      brand,
                      const Spacer(),
                      if (lyrics.isNotEmpty) ...[
                        lyricBlock,
                        SizedBox(height: w * 0.05),
                      ],
                      info,
                    ],
                  ),
                ),
              ],
            );
        }
      },
    );
  }
}
