part of 'player_panel.dart';

// GhostMusic: reproductores "Prisma" y "Lienzo".
//
// - Al tocar "Letra" (o deslizar hacia arriba la portada) la carátula sube,
//   se hace pequeña arriba a la izquierda y aparece la letra sincronizada.
//   Deslizar hacia abajo (o tocar la carátula pequeña) regresa.
// - Prisma: portada flotante, fondo con los colores de la portada y panel de
//   controles tipo vidrio. Letra "Brillo" (la línea actual crece y brilla).
// - Lienzo: portada / video de borde a borde que se funde con el fondo.
//   Letra "Karaoke" (cada palabra se va llenando al cantarse).
// - Con portada animada o video: tocar la pantalla esconde todo y deja solo
//   el video; otro toque lo regresa.
// - Botones laterales y diseño de anterior/pausa/siguiente editables.
//
// Código propio de GhostMusic (solo se tomó la idea visual).

class _GhostFlowPlayerLayout extends ConsumerStatefulWidget {
  const _GhostFlowPlayerLayout({
    required this.style,
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.visualIdentity,
    required this.canvasUrl,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.animatedArtworkEnabled,
    required this.drawBackground,
    required this.backgroundVideo,
    required this.autoHideControls,
    required this.trackTransitionsEnabled,
    required this.hasTrack,
    required this.isFavorite,
    required this.savedTrackId,
    required this.hasError,
    required this.errorText,
    required this.onCollapse,
    required this.onToggleQueue,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.onOpenSearch,
    required this.strings,
  });

  final PlayerStyle style;
  final PlayerSnapshot snapshot;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final String visualIdentity;
  final Uri? canvasUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final bool animatedArtworkEnabled;
  final bool drawBackground;

  /// Hay un video a pantalla completa detrás (Canvas / Video de YouTube).
  final bool backgroundVideo;

  /// Con video los controles se van solos; con portada animada se quedan
  /// hasta que tocás la pantalla.
  final bool autoHideControls;
  final bool trackTransitionsEnabled;
  final bool hasTrack;
  final bool isFavorite;
  final String? savedTrackId;
  final bool hasError;
  final String? errorText;
  final VoidCallback? onCollapse;
  final VoidCallback onToggleQueue;
  final VoidCallback? onOpenArtist;
  final VoidCallback? onOpenAlbum;
  final VoidCallback? onOpenSearch;
  final AppStrings strings;

  @override
  ConsumerState<_GhostFlowPlayerLayout> createState() =>
      _GhostFlowPlayerLayoutState();
}

class _GhostFlowPlayerLayoutState extends ConsumerState<_GhostFlowPlayerLayout>
    with TickerProviderStateMixin {
  late final AnimationController _lyrics = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );
  late final AnimationController _immersive = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  late final Animation<double> _lyricsCurve = CurvedAnimation(
    parent: _lyrics,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );
  late final Animation<double> _immersiveCurve = CurvedAnimation(
    parent: _immersive,
    curve: Curves.easeInOutCubic,
  );

  /// Con la letra abierta los botones se esconden (1 = se ven). Un toque en
  /// la letra o en "Controles" los vuelve a mostrar un rato.
  late final AnimationController _lyricsChrome = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    value: 1,
  );
  late final Animation<double> _lyricsChromeCurve = CurvedAnimation(
    parent: _lyricsChrome,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );
  Timer? _lyricsChromeTimer;

  void _hideLyricsChromeLater([
    Duration delay = const Duration(milliseconds: 1400),
  ]) {
    _lyricsChromeTimer?.cancel();
    _lyricsChromeTimer = Timer(delay, () {
      if (!mounted || _lyrics.value < 0.9) return;
      _lyricsChrome.reverse();
    });
  }

  /// Toque en la letra: muestra u oculta los botones.
  void _toggleLyricsChrome() {
    if (_lyrics.value < 0.9) return;
    HapticFeedback.selectionClick();
    if (_lyricsChrome.value > 0.5 &&
        _lyricsChrome.status != AnimationStatus.reverse) {
      _lyricsChromeTimer?.cancel();
      _lyricsChrome.reverse();
      return;
    }
    _lyricsChrome.forward();
    _hideLyricsChromeLater(const Duration(seconds: 5));
  }

  void _onLyricsStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      // Se abrió la letra: los botones se van solos en un momento.
      _hideLyricsChromeLater();
    } else if (status == AnimationStatus.reverse ||
        status == AnimationStatus.dismissed) {
      _lyricsChromeTimer?.cancel();
      _lyricsChrome.value = 1;
    }
  }

  /// Con video, a los pocos segundos sin tocar nada se esconden los
  /// controles y queda solo el video (como Spotify).
  Timer? _autoHide;

  void _restartAutoHide() {
    _autoHide?.cancel();
    if (!_hasVideo || !widget.autoHideControls) return;
    _autoHide = Timer(const Duration(seconds: 5), () {
      if (!mounted || !_hasVideo || !widget.autoHideControls) return;
      if (_lyrics.value > 0.05 || _immersive.value > 0.5) return;
      if (widget.snapshot.status != PlayerStatus.playing) return;
      _immersive.forward();
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(GhostPlayerControlsPrefs.load());
    _lyrics.addListener(_publishChrome);
    _lyrics.addStatusListener(_onLyricsStatus);
    _immersive.addListener(_publishChrome);
    _restartAutoHide();
  }

  /// Avisa a los botones de encima (velocidad, Música/Video) si deben
  /// esconderse.
  void _publishChrome() {
    final hidden = _hasVideo && _immersive.value > 0.5;
    if (ghostPlayerChromeHidden.value != hidden) {
      ghostPlayerChromeHidden.value = hidden;
    }
    final lyricsOpen = _lyrics.value > 0.05;
    if (ghostPlayerLyricsOpen.value != lyricsOpen) {
      ghostPlayerLyricsOpen.value = lyricsOpen;
    }
  }

  @override
  void didUpdateWidget(covariant _GhostFlowPlayerLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Sin video ya no hay nada que ver a pantalla completa: se muestran los
    // controles otra vez.
    if (!_hasVideo && _immersive.value > 0) {
      _immersive.reverse();
    }
    if (_hasVideo != _hadVideo ||
        widget.autoHideControls != oldWidget.autoHideControls) {
      _hadVideo = _hasVideo;
      _restartAutoHide();
    }
  }

  late bool _hadVideo = _hasVideo;

  @override
  void dispose() {
    _autoHide?.cancel();
    _lyricsChromeTimer?.cancel();
    _lyrics.removeListener(_publishChrome);
    _lyrics.removeStatusListener(_onLyricsStatus);
    _immersive.removeListener(_publishChrome);
    _lyrics.dispose();
    _immersive.dispose();
    _lyricsChrome.dispose();
    ghostPlayerChromeHidden.value = false;
    ghostPlayerLyricsOpen.value = false;
    super.dispose();
  }

  bool get _lienzo => widget.style == PlayerStyle.lienzo;

  /// Nube: portada redonda con un anillo de onda que marca el avance y
  /// letra que crece y se apaga según la distancia (idea de Cloudy, MIT).
  bool get _nube => widget.style == PlayerStyle.nube;

  bool get _hasVideo =>
      widget.backgroundVideo ||
      (widget.canvasUrl != null && widget.animatedArtworkEnabled);

  void _toggleLyrics() {
    HapticFeedback.selectionClick();
    if (_lyrics.value > 0.5 || _lyrics.status == AnimationStatus.forward) {
      _lyrics.reverse();
    } else {
      _lyrics.forward();
    }
  }

  void _toggleImmersive() {
    if (!_hasVideo) return;
    if (_immersive.value > 0.5) {
      _immersive.reverse();
      _restartAutoHide();
    } else {
      _immersive.forward();
    }
  }

  void _onDragUpdate(DragUpdateDetails details, double distance) {
    final delta = details.primaryDelta ?? 0;
    _lyrics.value = (_lyrics.value - delta / distance).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -320) {
      _lyrics.forward();
    } else if (velocity > 320) {
      _lyrics.reverse();
    } else if (_lyrics.value > 0.35) {
      _lyrics.forward();
    } else {
      _lyrics.reverse();
    }
  }

  /// Si otro gesto (por ejemplo el de cerrar el reproductor) se queda con el
  /// deslizamiento a medias, la letra quedaba a medio camino: la portada
  /// encima y la letra tenue detrás. Ahora siempre termina en un lado.
  void _onDragCancel() {
    if (_lyrics.value > 0.2) {
      _lyrics.forward();
    } else {
      _lyrics.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final topInset = media.padding.top;
    final bottomInset = math.max(media.viewPadding.bottom, media.padding.bottom);
    final snapshot = widget.snapshot;

    return LayoutBuilder(
      builder: (context, constraints) {
        final fullW = constraints.maxWidth;
        final h = constraints.maxHeight;
        // En PC/tablet la columna queda centrada.
        final w = math.min(fullW, 560.0);
        final left = (fullW - w) / 2;
        const headerH = 52.0;
        // Con personaje en la barra, un poquito más de alto para él.
        final controlsH =
            (_lienzo ? 214.0 : 236.0) +
            (GhostBarPetScope.of(context) == GhostBarPet.none
                ? 0
                : ghostBarPetRoom);
        final controlsTop = h - bottomInset - controlsH - 8;

        final Rect bigArt;
        if (_lienzo) {
          final side = math.max(160.0, math.min(w, controlsTop - 118));
          bigArt = Rect.fromLTWH(left + (w - side) / 2, 0, side, side);
        } else {
          final side = math.max(
            140.0,
            math.min(w - 48, controlsTop - topInset - headerH - 118),
          );
          bigArt = Rect.fromLTWH(
            left + (w - side) / 2,
            topInset + headerH + 10,
            side,
            side,
          );
        }
        final smallArt = Rect.fromLTWH(left + 20, topInset + headerH + 4, 60, 60);
        final fullScreen = Offset.zero & Size(fullW, h);
        final bigTitleTop = bigArt.bottom + (_lienzo ? 6 : 18);

        return Listener(
          behavior: HitTestBehavior.translucent,
          // Cualquier toque reinicia la cuenta para esconder los controles.
          // (mientras tenés el dedo encima no se esconde nada).
          onPointerDown: (_) {
            _autoHide?.cancel();
            // Tocando los botones de la letra: que no se escondan.
            if (_lyricsChrome.value > 0.5) _lyricsChromeTimer?.cancel();
          },
          onPointerUp: (_) {
            if (_immersive.value < 0.5) _restartAutoHide();
            if (_lyrics.value > 0.9 &&
                _lyricsChrome.value > 0.5 &&
                _lyricsChrome.status != AnimationStatus.reverse) {
              _hideLyricsChromeLater(const Duration(seconds: 5));
            }
          },
          child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _hasVideo ? _toggleImmersive : null,
          child: AnimatedBuilder(
            animation: Listenable.merge([
              _lyricsCurve,
              _immersiveCurve,
              _lyricsChromeCurve,
            ]),
            builder: (context, _) {
              final t = _lyricsCurve.value;
              final im = _hasVideo ? _immersiveCurve.value : 0.0;
              final chrome = 1 - im;
              // Botones en modo letra: 1 = se ven, 0 = escondidos.
              final controlsShown =
                  1 - t * (1 - _lyricsChromeCurve.value);
              final controlsGone = 1 - controlsShown;
              // Nube: la portada redonda deja espacio para el anillo.
              final ringInset = _nube ? bigArt.width * 0.12 * (1 - t) : 0.0;
              final artRect = Rect.lerp(
                Rect.lerp(bigArt, smallArt, t)!.deflate(ringInset),
                fullScreen,
                widget.canvasUrl != null && !widget.backgroundVideo ? im : 0,
              )!;
              final radius = lerpDouble(
                _nube
                    ? lerpDouble(bigArt.width / 2, 12, t)!
                    : lerpDouble(_lienzo ? 0 : 24, 12, t)!,
                0,
                im,
              )!;
              final titleLeft = lerpDouble(left + 22, smallArt.right + 14, t)!;
              final titleTop = lerpDouble(bigTitleTop, smallArt.top + 6, t)!;
              final titleSize = lerpDouble(_lienzo ? 26 : 23, 16.5, t)!;
              final rightReserve = lerpDouble(70, 108, t)!;

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  if (widget.drawBackground && !widget.backgroundVideo)
                    Positioned.fill(
                      child: _FlowBackground(
                        source: widget.artworkSource,
                        fallbackSource: widget.artworkFallbackSource,
                        lienzo: _lienzo,
                      ),
                    ),
                  if (widget.backgroundVideo)
                    // Velo suave para que se lean los controles sobre el video.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.32 * chrome),
                        ),
                      ),
                    ),
                  // Velo extra en modo letra.
                  if (t > 0)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.38 * t * chrome),
                        ),
                      ),
                    ),
                  // Nube: anillo de onda alrededor de la portada.
                  if (_nube && t < 0.6 && im < 0.98)
                    Positioned.fromRect(
                      rect: Rect.lerp(bigArt, smallArt, t)!,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: ((1 - t / 0.6) * chrome).clamp(0.0, 1.0),
                          child: _NubeWavyRing(
                            playing: snapshot.status == PlayerStatus.playing,
                          ),
                        ),
                      ),
                    ),
                  // Carátula (o video) que se mueve entre los dos modos.
                  Positioned.fromRect(
                    rect: artRect,
                    child: GestureDetector(
                      onTap: t > 0.5 ? _toggleLyrics : null,
                      onVerticalDragUpdate: im > 0
                          ? null
                          : (d) => _onDragUpdate(d, bigArt.height * 0.85),
                      onVerticalDragEnd: im > 0 ? null : _onDragEnd,
                      onVerticalDragCancel: im > 0 ? null : _onDragCancel,
                      // Deslizar a los lados cambia de canción (solo con la
                      // portada grande, no con la letra abierta).
                      child: GhostSwipeToSkip(
                        enabled: t < 0.3 && im < 0.02,
                        child: _FlowArtwork(
                        source: widget.artworkSource,
                        fallbackSource: widget.artworkFallbackSource,
                        identity: widget.visualIdentity,
                        canvasUrl: widget.animatedArtworkEnabled
                            ? widget.canvasUrl
                            : null,
                        isPlaying: snapshot.status == PlayerStatus.playing,
                        videoStartOffset: widget.videoStartOffset,
                        videoDurationHint: widget.videoDurationHint,
                        radius: radius,
                        lienzo: _lienzo,
                        lienzoFade: _lienzo ? (1 - t) * chrome : 0,
                        shadow: !_lienzo && !_nube && t < 0.98,
                        trackTransitionsEnabled: widget.trackTransitionsEnabled,
                      ),
                      ),
                    ),
                  ),
                  // Encabezado.
                  Positioned(
                    top: topInset,
                    left: left,
                    width: w,
                    height: headerH,
                    child: _fade(
                      chrome,
                      _FlowHeader(
                        snapshot: snapshot,
                        isFavorite: widget.isFavorite,
                        savedTrackId: widget.savedTrackId,
                        onCollapse: widget.onCollapse,
                        onOpenSearch: widget.onOpenSearch,
                        onOpenArtist: widget.onOpenArtist,
                        onOpenAlbum: widget.onOpenAlbum,
                        strings: widget.strings,
                      ),
                    ),
                  ),
                  // Título y artista (grandes abajo de la portada / pequeños
                  // al lado de la carátula en modo letra).
                  Positioned(
                    left: titleLeft,
                    top: titleTop,
                    width: math.max(80.0, left + w - titleLeft - rightReserve),
                    child: _fade(
                      chrome,
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (d) =>
                            _onDragUpdate(d, bigArt.height * 0.85),
                        onVerticalDragEnd: _onDragEnd,
                        onVerticalDragCancel: _onDragCancel,
                        onTap: t > 0.5 ? _toggleLyrics : widget.onOpenArtist,
                        child: _FlowTitle(
                          title: snapshot.title ?? widget.strings.noTitle,
                          artist: snapshot.artist ?? widget.strings.unknownArtist,
                          size: titleSize,
                          identity: widget.visualIdentity,
                        ),
                      ),
                    ),
                  ),
                  // Botón derecho (por defecto "Me encanta") al lado del título.
                  Positioned(
                    right: left + 14,
                    top: titleTop - 4,
                    child: _fade(
                      chrome * controlsShown,
                      _FlowSlotButton(
                        action: GhostPlayerControlsPrefs.rightSlot,
                        snapshot: snapshot,
                        isFavorite: widget.isFavorite,
                        savedTrackId: widget.savedTrackId,
                        strings: widget.strings,
                        lyricsOpen: t > 0.5,
                        onToggleLyrics: _toggleLyrics,
                        onToggleQueue: widget.onToggleQueue,
                      ),
                    ),
                  ),
                  // Vista previa de la línea que se canta (modo reproductor).
                  if (t < 0.6)
                    Positioned(
                      left: left + 22,
                      right: fullW - left - w + 22,
                      top: bigTitleTop + (_lienzo ? 62 : 58),
                      bottom: h - controlsTop,
                      child: _fade(
                        (1 - t / 0.6) * chrome,
                        GestureDetector(
                          onTap: _toggleLyrics,
                          child: _FlowLyricPreview(lienzo: _lienzo),
                        ),
                      ),
                    ),
                  // Letra.
                  // (Sin botones, la letra baja hasta el fondo de la pantalla;
                  // un toque en un espacio vacío los vuelve a mostrar.)
                  if (t > 0.01)
                    Positioned(
                      left: left,
                      width: w,
                      top: smallArt.bottom + 10,
                      bottom: lerpDouble(
                        h - controlsTop + 4,
                        bottomInset + 58,
                        controlsGone,
                      )!,
                      child: _fade(
                        t * chrome,
                        GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: _toggleLyricsChrome,
                          child: _GhostFlowLyrics(
                            karaoke: _lienzo,
                            nube: _nube,
                            active: t > 0.01,
                          ),
                        ),
                      ),
                    ),
                  // Botón para que vuelvan los controles.
                  if (controlsGone > 0.02)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: bottomInset + 12,
                      child: _fade(
                        controlsGone * chrome,
                        Center(
                          child: _FlowPill(
                            icon: Icons.keyboard_arrow_up_rounded,
                            label: 'Controles',
                            active: false,
                            onTap: _toggleLyricsChrome,
                          ),
                        ),
                      ),
                    ),
                  // Controles.
                  Positioned(
                    left: left,
                    width: w,
                    top: controlsTop + 46 * controlsGone,
                    child: _fade(
                      chrome * controlsShown,
                      _FlowControls(
                        snapshot: snapshot,
                        lienzo: _lienzo,
                        hasTrack: widget.hasTrack,
                        isFavorite: widget.isFavorite,
                        savedTrackId: widget.savedTrackId,
                        hasError: widget.hasError,
                        errorText: widget.errorText,
                        lyricsOpen: t > 0.5,
                        onToggleLyrics: _toggleLyrics,
                        onToggleQueue: widget.onToggleQueue,
                        strings: widget.strings,
                      ),
                    ),
                  ),
                  // Modo solo video: lo mínimo, como Spotify (arriba cerrar
                  // y menú; abajo carátula, nombre, "+" y la barrita).
                  if (im > 0.02)
                    Positioned.fill(
                      child: _fade(
                        im,
                        _GhostVideoMiniChrome(
                          snapshot: snapshot,
                          artworkSource: widget.artworkSource,
                          artworkFallbackSource: widget.artworkFallbackSource,
                          isFavorite: widget.isFavorite,
                          savedTrackId: widget.savedTrackId,
                          onCollapse: widget.onCollapse,
                          onOpenSearch: widget.onOpenSearch,
                          onOpenArtist: widget.onOpenArtist,
                          onOpenAlbum: widget.onOpenAlbum,
                          strings: widget.strings,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          ),
        );
      },
    );
  }

  Widget _fade(double opacity, Widget child) {
    final o = opacity.clamp(0.0, 1.0);
    if (o <= 0.01) {
      return IgnorePointer(child: Opacity(opacity: 0, child: child));
    }
    if (o >= 0.99) return child;
    return IgnorePointer(ignoring: o < 0.5, child: Opacity(opacity: o, child: child));
  }
}

class _FlowBackground extends StatelessWidget {
  const _FlowBackground({
    required this.source,
    required this.fallbackSource,
    required this.lienzo,
  });

  final String? source;
  final String? fallbackSource;
  final bool lienzo;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF0A0A0F)),
        _BlurredPlayerBackground(url: source, fallbackUrl: fallbackSource),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: lienzo
                  ? const [Color(0x33000000), Color(0x99000000), Color(0xF2000000)]
                  : const [Color(0x40000000), Color(0x66000000), Color(0xCC000000)],
              stops: const [0, 0.5, 1],
            ),
          ),
        ),
      ],
    );
  }
}

class _FlowArtwork extends StatelessWidget {
  const _FlowArtwork({
    required this.source,
    required this.fallbackSource,
    required this.identity,
    required this.canvasUrl,
    required this.isPlaying,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.radius,
    required this.lienzo,
    required this.lienzoFade,
    required this.shadow,
    required this.trackTransitionsEnabled,
  });

  final String? source;
  final String? fallbackSource;
  final String identity;
  final Uri? canvasUrl;
  final bool isPlaying;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final double radius;
  final bool lienzo;

  /// Lienzo: cuánto se funde el borde de abajo con el fondo.
  final double lienzoFade;
  final bool shadow;
  final bool trackTransitionsEnabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Cambio de portada suave (como Apple Music), también después de una
    // mezcla del DJ.
    Widget image = AnimatedSwitcher(
      duration: trackTransitionsEnabled
          ? const Duration(milliseconds: 800)
          : Duration.zero,
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, if (current != null) current],
      ),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 1.04, end: 1).animate(animation),
          child: child,
        ),
      ),
      child: SourceImage(
        key: ValueKey('flow-art-$identity'),
        source: source,
        fallbackSource: fallbackSource,
        fit: BoxFit.cover,
        cacheWidth: 900,
        fallback: ColoredBox(
          color: colors.primaryContainer,
          child: Icon(
            Icons.music_note_rounded,
            size: 56,
            color: colors.onPrimaryContainer.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        image,
        if (canvasUrl != null)
          SpotifyCanvasVideo(
            key: ValueKey('flow-canvas-$identity'),
            url: canvasUrl!,
            isPlaying: isPlaying,
            identity: identity,
            startOffset: videoStartOffset,
            durationHint: videoDurationHint,
          ),
      ],
    );
    Widget content = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: lienzoFade > 0.01
          ? ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white,
                  Colors.white,
                  Colors.white.withValues(alpha: 1 - lienzoFade),
                ],
                stops: const [0, 0.62, 1],
              ).createShader(rect),
              child: stack,
            )
          : stack,
    );
    if (shadow) {
      content = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: const [
            BoxShadow(
              color: Color(0x73000000),
              blurRadius: 30,
              offset: Offset(0, 16),
            ),
          ],
        ),
        child: content,
      );
    }
    return GhostCanvasHide(child: RepaintBoundary(child: content));
  }
}

class _FlowHeader extends StatelessWidget {
  const _FlowHeader({
    required this.snapshot,
    required this.isFavorite,
    required this.savedTrackId,
    required this.onCollapse,
    required this.onOpenSearch,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final bool isFavorite;
  final String? savedTrackId;
  final VoidCallback? onCollapse;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenArtist;
  final VoidCallback? onOpenAlbum;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final album = (snapshot.album ?? '').trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Cerrar',
            onPressed: onCollapse,
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 32,
              color: Colors.white,
            ),
          ),
          // iPhone: la velocidad va a la par del botón de cerrar.
          if (ghostIsIos)
            const GhostSpeedButton(color: Colors.white, compact: true),
          Expanded(
            child: ValueListenableBuilder<double?>(
              valueListenable: GhostDjMode.mixing,
              // Mientras se mezcla con la siguiente: la pastilla "Mezclando".
              builder: (context, mixing, header) => AnimatedSwitcher(
                duration: const Duration(milliseconds: 320),
                child: mixing == null
                    ? header
                    : const Center(child: GhostMixingBadge()),
              ),
              child: Column(
              key: const ValueKey('flow-header-normal'),
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'REPRODUCIENDO',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 10,
                    letterSpacing: 1.6,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (album.isNotEmpty)
                  Text(
                    album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            ),
          ),
          const _FlowSleepChip(),
          IconButton(
            tooltip: 'Editar botones',
            onPressed: () => unawaited(showGhostControlsEditor(context)),
            icon: const Icon(Icons.tune_rounded, color: Colors.white, size: 22),
          ),
          _PlayerMenu(
            snapshot: snapshot,
            isFavorite: isFavorite,
            savedTrackId: savedTrackId,
            onOpenSearch: onOpenSearch,
            onOpenArtist: onOpenArtist,
            onOpenAlbum: onOpenAlbum,
            strings: strings,
            appleStyle: true,
            compact: true,
            triggerIconColor: Colors.white,
          ),
        ],
      ),
    );
  }
}

class _FlowTitle extends StatelessWidget {
  const _FlowTitle({
    required this.title,
    required this.artist,
    required this.size,
    required this.identity,
  });

  final String title;
  final String artist;
  final double size;
  final String identity;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _TitleWithQuality(child: MarqueeText(
          title,
          key: ValueKey('flow-title-$identity'),
          style: TextStyle(
            color: Colors.white,
            fontSize: size,
            fontWeight: FontWeight.w800,
            height: 1.15,
            letterSpacing: -0.3,
          ),
        )),
        const SizedBox(height: 2),
        Text(
          artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.68),
            fontSize: size * 0.68,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _FlowControls extends ConsumerWidget {
  const _FlowControls({
    required this.snapshot,
    required this.lienzo,
    required this.hasTrack,
    required this.isFavorite,
    required this.savedTrackId,
    required this.hasError,
    required this.errorText,
    required this.lyricsOpen,
    required this.onToggleLyrics,
    required this.onToggleQueue,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final bool lienzo;
  final bool hasTrack;
  final bool isFavorite;
  final String? savedTrackId;
  final bool hasError;
  final String? errorText;
  final bool lyricsOpen;
  final VoidCallback onToggleLyrics;
  final VoidCallback onToggleQueue;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final playing = snapshot.status == PlayerStatus.playing;
    final loading = snapshot.status == PlayerStatus.loading;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _AppleMusicTimeline(
          strings: strings,
          activeTrackColor: Colors.white,
          sliderKey: const ValueKey('flow-player-seek'),
        ),
        if (hasError && errorText != null) ...[
          const SizedBox(height: 4),
          PlayerErrorMessage(message: errorText!),
        ],
        const SizedBox(height: 6),
        Row(
          children: [
            _FlowSlotButton(
              action: GhostPlayerControlsPrefs.leftSlot,
              snapshot: snapshot,
              isFavorite: isFavorite,
              savedTrackId: savedTrackId,
              strings: strings,
              lyricsOpen: lyricsOpen,
              onToggleLyrics: onToggleLyrics,
              onToggleQueue: onToggleQueue,
            ),
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: GhostTransportRow(
                    isPlaying: playing,
                    loading: loading,
                    enabled: hasTrack,
                    onPrevious: () => unawaited(controller.playPrevious()),
                    onPlayPause: () => unawaited(controller.togglePlayPause()),
                    onNext: () => unawaited(controller.playNext()),
                  ),
                ),
              ),
            ),
            _FlowSlotButton(
              action: GhostPlayerControlsPrefs.rightSlot,
              snapshot: snapshot,
              isFavorite: isFavorite,
              savedTrackId: savedTrackId,
              strings: strings,
              lyricsOpen: lyricsOpen,
              onToggleLyrics: onToggleLyrics,
              onToggleQueue: onToggleQueue,
              mirrorOf: GhostPlayerControlsPrefs.leftSlot,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _FlowPill(
              icon: lyricsOpen ? Icons.lyrics_rounded : Icons.lyrics_outlined,
              label: 'Letra',
              active: lyricsOpen,
              onTap: hasTrack ? onToggleLyrics : null,
            ),
            IconButton(
              tooltip: 'Salida de audio',
              onPressed: () => unawaited(showAudioOutputPicker(context, ref)),
              icon: Icon(
                Icons.speaker_group_outlined,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
            _FlowPill(
              icon: Icons.queue_music_rounded,
              label: 'Cola',
              active: false,
              onTap: onToggleQueue,
            ),
          ],
        ),
        // Estudio del reproductor: tus atajos.
        const GhostPlayerQuickRow(),
      ],
    );
    final padded = Padding(
      padding: EdgeInsets.fromLTRB(lienzo ? 18 : 14, 12, lienzo ? 18 : 14, 8),
      child: body,
    );
    if (lienzo) return padded;
    // Prisma: panel tipo vidrio (sin desenfoque en vivo para no gastar GPU).
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.13),
              Colors.white.withValues(alpha: 0.05),
            ],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: padded,
      ),
    );
  }
}

class _FlowPill extends StatelessWidget {
  const _FlowPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: active
              ? Colors.white
              : Colors.white.withValues(alpha: 0.1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: active ? Colors.black : Colors.white),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.black : Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Botón lateral editable (Me encanta, Descargar, Playlist, Compartir...).
class _FlowSlotButton extends ConsumerWidget {
  const _FlowSlotButton({
    required this.action,
    required this.snapshot,
    required this.isFavorite,
    required this.savedTrackId,
    required this.strings,
    required this.lyricsOpen,
    required this.onToggleLyrics,
    required this.onToggleQueue,
    this.mirrorOf,
  });

  final ValueListenable<GhostSlotAction> action;
  final PlayerSnapshot snapshot;
  final bool isFavorite;
  final String? savedTrackId;
  final AppStrings strings;
  final bool lyricsOpen;
  final VoidCallback onToggleLyrics;
  final VoidCallback onToggleQueue;

  /// Solo para la fila de controles: si el botón derecho repite al de arriba
  /// del título no se dibuja dos veces.
  final ValueListenable<GhostSlotAction>? mirrorOf;

  _PlayerMenu _menu() => _PlayerMenu(
    snapshot: snapshot,
    isFavorite: isFavorite,
    savedTrackId: savedTrackId,
    onOpenSearch: null,
    onOpenArtist: null,
    onOpenAlbum: null,
    strings: strings,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<GhostSlotAction>(
      valueListenable: action,
      builder: (context, value, _) {
        // El botón derecho ya va al lado del título; en la fila de controles
        // ese espacio muestra "Repetir" para que quede simétrico.
        final shown = mirrorOf != null ? GhostSlotAction.repeat : value;
        return _buildFor(context, ref, shown);
      },
    );
  }

  Widget _buildFor(BuildContext context, WidgetRef ref, GhostSlotAction value) {
    final controller = ref.read(playerControllerProvider.notifier);
    final inactive = Colors.white.withValues(alpha: 0.78);
    final active = Theme.of(context).colorScheme.primary;
    Widget icon(IconData data, {bool on = false, VoidCallback? onTap, String? tip}) =>
        IconButton(
          tooltip: tip ?? value.label,
          onPressed: onTap,
          iconSize: 26,
          icon: Icon(data, color: on ? active : inactive),
        );

    switch (value) {
      case GhostSlotAction.none:
        return const SizedBox(width: 48, height: 48);
      case GhostSlotAction.favorite:
        return _PlayerFavoriteButton(
          snapshot: snapshot,
          isFavorite: isFavorite,
          savedTrackId: savedTrackId,
          strings: strings,
        );
      case GhostSlotAction.download:
        final sourceUrl = snapshot.sourceUrl;
        final task = ref.watch(
          downloadControllerProvider.select(
            (tasks) => sourceUrl == null ? null : tasks[sourceUrl],
          ),
        );
        final busy = task?.isCancellable == true;
        final canDownload = snapshot.isRemote && sourceUrl != null;
        if (busy) {
          return SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              tooltip: strings.downloadCancelled,
              onPressed: () => unawaited(_menu()._downloadCurrent(context, ref)),
              icon: const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
              ),
            ),
          );
        }
        return icon(
          Icons.download_rounded,
          onTap: canDownload
              ? () => unawaited(_menu()._downloadCurrent(context, ref))
              : null,
        );
      case GhostSlotAction.playlist:
        return icon(
          Icons.playlist_add_rounded,
          onTap: snapshot.trackId == null
              ? null
              : () => unawaited(_menu()._showPlaylistPicker(context, ref)),
        );
      case GhostSlotAction.share:
        return icon(
          Icons.ios_share_rounded,
          onTap: snapshot.isExternal
              ? null
              : () => unawaited(
                  _shareTrack(
                    context: context,
                    ref: ref,
                    track: _shareTrackForSnapshot(
                      snapshot,
                      ref,
                      strings,
                      savedTrackId: savedTrackId,
                    ),
                    strings: strings,
                  ),
                ),
        );
      case GhostSlotAction.lyrics:
        return icon(
          lyricsOpen ? Icons.lyrics_rounded : Icons.lyrics_outlined,
          on: lyricsOpen,
          onTap: onToggleLyrics,
        );
      case GhostSlotAction.queue:
        return icon(Icons.queue_music_rounded, onTap: onToggleQueue);
      case GhostSlotAction.shuffle:
        return icon(
          Icons.shuffle_rounded,
          on: snapshot.shuffleEnabled,
          onTap: controller.toggleShuffle,
        );
      case GhostSlotAction.sleep:
        final timer = ref.watch(sleepTimerControllerProvider);
        return icon(
          timer.isActive ? Icons.bedtime_rounded : Icons.bedtime_outlined,
          on: timer.isActive,
          onTap: () => unawaited(showGhostSleepTimer(context)),
        );
      case GhostSlotAction.together:
        return ListenableBuilder(
          listenable: GhostListenTogether.instance,
          builder: (context, _) => icon(
            Icons.groups_rounded,
            on: GhostListenTogether.instance.role != GhostTogetherRole.none,
            onTap: () => unawaited(showGhostListenTogether(context)),
          ),
        );
      case GhostSlotAction.repeat:
        return icon(
          snapshot.repeatMode == PlaybackRepeatMode.one
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
          on: snapshot.repeatMode != PlaybackRepeatMode.off,
          onTap: controller.cycleRepeatMode,
        );
    }
  }
}

// ---------------------------------------------------------------------------
// Letras de Prisma ("Brillo") y Lienzo ("Karaoke")
// ---------------------------------------------------------------------------

class _FlowLine {
  _FlowLine(
    this.text,
    this.startMs,
    this.endMs,
    this.words, {
    this.gap = false,
    this.src = -1,
  });
  final String text;

  /// Línea original de la letra (para buscar su traducción).
  final int src;
  final int startMs;
  final int endMs;

  /// Palabra y su momento aproximado (repartido por letras de la línea).
  final List<(String, int, int)> words;

  /// Pausa instrumental: se dibujan tres puntos que respiran.
  final bool gap;
}

List<_FlowLine> _flowLines(LyricsDocument doc) {
  final src = doc.lines;
  final out = <_FlowLine>[];
  for (var i = 0; i < src.length; i += 1) {
    final text = src[i].text.trim();
    final start = src[i].timestamp.inMilliseconds;
    if (text.isEmpty) continue;
    var end = i + 1 < src.length
        ? src[i + 1].timestamp.inMilliseconds
        : start + 5000;
    end = math.max(start + 500, end);
    final singEnd = math.min(end, start + 7000);
    final parts = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final total = parts.fold<int>(0, (a, w) => a + w.length + 1);
    final span = (singEnd - start) * 0.9;
    var acc = 0;
    final words = <(String, int, int)>[];
    for (final w in parts) {
      final s = start + (span * acc / total).round();
      acc += w.length + 1;
      final e = start + (span * acc / total).round();
      words.add((w, s, e));
    }
    if (out.isEmpty && start > 6000) {
      out.add(_FlowLine('', 0, start, const [], gap: true));
    }
    out.add(_FlowLine(text, start, singEnd, words, src: i));
    // Hueco largo antes de la siguiente línea: puntos de pausa.
    if (end - singEnd > 4500) {
      out.add(_FlowLine('', singEnd, end, const [], gap: true));
    }
  }
  return out;
}

class _GhostFlowLyrics extends ConsumerStatefulWidget {
  const _GhostFlowLyrics({
    required this.karaoke,
    required this.active,
    this.nube = false,
  });

  final bool karaoke;
  final bool active;

  /// Estilo Nube: tamaño y brillo según la distancia a la línea que se canta
  /// y barrido palabra por palabra.
  final bool nube;

  /// Nube y Karaoke necesitan el tiempo exacto para el barrido.
  bool get sweeps => karaoke || nube;

  @override
  ConsumerState<_GhostFlowLyrics> createState() => _GhostFlowLyricsState();
}

class _GhostFlowLyricsState extends ConsumerState<_GhostFlowLyrics>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final Stopwatch _clock = Stopwatch();
  final ValueNotifier<int> _ms = ValueNotifier(0);
  final ValueNotifier<int> _current = ValueNotifier(-1);
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _keys = {};
  LyricsDocument? _doc;
  List<_FlowLine> _lines = const [];
  int _anchorMs = 0;
  bool _playing = false;
  DateTime _userScrolledAt = DateTime(2000);
  Duration _lastPaint = Duration.zero;

  @override
  void initState() {
    super.initState();
    final snap = ref.read(playerControllerProvider).value;
    _anchorMs = snap?.position.inMilliseconds ?? 0;
    _playing = snap?.status == PlayerStatus.playing;
    _clock.start();
    if (_playing) {
      _ticker.start();
    } else {
      // Pausado: se dibuja una vez en la línea correcta.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onTick(const Duration(seconds: 1));
      });
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _ms.dispose();
    _current.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    if (!widget.active) return;
    // ~30 cuadros por segundo alcanzan para el llenado del karaoke.
    if (elapsed - _lastPaint < const Duration(milliseconds: 33)) return;
    _lastPaint = elapsed;
    final ms = _anchorMs + (_playing ? _clock.elapsedMilliseconds : 0);
    if (widget.sweeps) _ms.value = ms;
    var idx = -1;
    for (var i = 0; i < _lines.length; i += 1) {
      if (_lines[i].startMs <= ms) {
        idx = i;
      } else {
        break;
      }
    }
    if (!widget.sweeps && idx >= 0 && _lines[idx].gap) {
      _ms.value = ms; // los puntos de pausa se animan
    }
    if (idx != _current.value) {
      final previous = _current.value;
      _current.value = idx;
      _scrollTo(idx, jump: widget.nube && (idx - previous).abs() > 1);
    }
  }

  void _scrollTo(int idx, {bool jump = false}) {
    if (idx < 0) return;
    if (DateTime.now().difference(_userScrolledAt) < const Duration(seconds: 3)) {
      return;
    }
    final ctx = _keys[idx]?.currentContext;
    if (ctx == null) {
      // Todavía no se construyó: se estima por posición.
      if (_scroll.hasClients && _lines.isNotEmpty) {
        final max = _scroll.position.maxScrollExtent;
        unawaited(
          _scroll.animateTo(
            (max * idx / _lines.length).clamp(0.0, max),
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
          ),
        );
      }
      return;
    }
    // Nube: la línea se acomoda al 38 % de la altura, rápido y suave (y de
    // un salto si se brincó varias líneas, por ejemplo al adelantar).
    unawaited(
      Scrollable.ensureVisible(
        ctx,
        alignment: widget.nube ? 0.38 : 0.32,
        duration: jump
            ? Duration.zero
            : Duration(milliseconds: widget.nube ? 300 : 520),
        curve: widget.nube
            ? const Cubic(0.16, 1, 0.3, 1)
            : Curves.easeOutCubic,
      ),
    );
  }

  void _seek(int ms) {
    HapticFeedback.selectionClick();
    _userScrolledAt = DateTime(2000);
    unawaited(
      ref.read(playerControllerProvider.notifier).seek(Duration(milliseconds: ms)),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Botón "Traducir" flotante, como en la página de Letras.
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildLyricsBody(context),
        const Positioned(
          right: 16,
          bottom: 6,
          child: GhostTranslateFab(),
        ),
      ],
    );
  }

  Widget _buildLyricsBody(BuildContext context) {
    final translated = ghostWatchTranslation(ref);
    ref.listen(
      playerControllerProvider.select(
        (p) => (
          p.value?.position ?? Duration.zero,
          p.value?.status == PlayerStatus.playing,
        ),
      ),
      (_, next) {
        _anchorMs = next.$1.inMilliseconds;
        _playing = next.$2;
        _clock
          ..reset()
          ..start();
        // En pausa no se piden cuadros (ahorra batería y no traba la app).
        if (_playing && !_ticker.isActive) {
          _ticker.start();
        } else if (!_playing && _ticker.isActive) {
          _ticker.stop();
          _lastPaint = Duration.zero;
        }
      },
    );
    final doc = ref.watch(currentLyricsDocumentProvider);
    if (!identical(doc, _doc)) {
      _doc = doc;
      _lines = doc == null ? const [] : _flowLines(doc);
      _keys.clear();
      _current.value = -1;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }

    if (doc == null) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
        ),
      );
    }
    if (doc.instrumental) {
      return const _FlowLyricsMessage(
        icon: Icons.graphic_eq_rounded,
        text: 'Instrumental — solo disfrutá la música',
      );
    }
    if (_lines.isEmpty) {
      final plain = (doc.plainLyrics ?? '').trim();
      if (plain.isEmpty) {
        return const _FlowLyricsMessage(
          icon: Icons.lyrics_outlined,
          text: 'No encontramos letra para esta canción',
        );
      }
      final plainStyle = const TextStyle(
        color: Colors.white,
        fontSize: 22,
        height: 1.45,
        fontWeight: FontWeight.w700,
      );
      final translatedPlain = translated?.plainLyrics?.trim();
      final Widget plainBody;
      if (translatedPlain == null || translatedPlain.isEmpty) {
        plainBody = Text(plain, style: plainStyle);
      } else {
        // Cada línea con su traducción debajo.
        final original = plain.split('\n');
        final other = translatedPlain.split('\n');
        plainBody = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var k = 0; k < original.length; k += 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(original[k], style: plainStyle),
                    if (k < other.length &&
                        other[k].trim().isNotEmpty &&
                        other[k].trim() != original[k].trim())
                      GhostTranslatedText(other[k].trim(), fontSize: 16),
                  ],
                ),
              ),
          ],
        );
      }
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: _edgeFade,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 80),
          child: plainBody,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: _edgeFade,
        child: NotificationListener<ScrollStartNotification>(
          onNotification: (n) {
            if (n.dragDetails != null) _userScrolledAt = DateTime.now();
            return false;
          },
          child: ListView.builder(
            controller: _scroll,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.only(
              top: box.maxHeight * 0.22,
              bottom: box.maxHeight * 0.6,
            ),
            itemCount: _lines.length + 1,
            itemBuilder: (context, i) {
              if (i == _lines.length) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
                  child: Text(
                    'Letra: ${doc.provider}',
                    style: const TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                );
              }
              final line = _lines[i];
              final key = _keys.putIfAbsent(i, GlobalKey.new);
              return KeyedSubtree(
                key: key,
                child: ValueListenableBuilder<int>(
                  valueListenable: _current,
                  builder: (context, current, _) {
                    final distance = (i - current).abs();
                    if (line.gap) {
                      return _FlowGapDots(
                        visible: i == current,
                        ms: _ms,
                        startMs: line.startMs,
                        endMs: line.endMs,
                      );
                    }
                    final translation = ghostTranslatedLine(
                      translated,
                      line.src,
                    );
                    final lineWidget = widget.nube
                        ? _NubeLine(
                            line: line,
                            distance: current < 0 ? 99 : distance,
                            active: i == current,
                            past: i < current,
                            ms: _ms,
                          )
                        : widget.karaoke
                        ? _KaraokeLine(
                            line: line,
                            active: i == current,
                            past: i < current,
                            ms: _ms,
                          )
                        : _GlowLine(
                            text: line.text,
                            active: i == current,
                            past: i < current,
                            distance: distance,
                          );
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _seek(line.startMs),
                      child: translation == null ||
                              translation == line.text.trim()
                          ? lineWidget
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                lineWidget,
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    24,
                                    0,
                                    24,
                                    6,
                                  ),
                                  child: AnimatedOpacity(
                                    duration: const Duration(
                                      milliseconds: 320,
                                    ),
                                    opacity: i == current
                                        ? 1
                                        : i < current
                                        ? 0.35
                                        : 0.6,
                                    child: GhostTranslatedText(
                                      translation,
                                      fontSize: 17,
                                      opacity: 0.8,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  static Shader _edgeFade(Rect rect) => const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
    stops: [0, 0.1, 0.85, 1],
  ).createShader(rect);
}

class _FlowLyricsMessage extends StatelessWidget {
  const _FlowLyricsMessage({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: Colors.white54, size: 34),
        const SizedBox(height: 10),
        Text(text, style: const TextStyle(color: Colors.white70, fontSize: 14)),
      ],
    ),
  );
}

/// Prisma: la línea actual crece y brilla; las demás se apagan.
class _GlowLine extends StatelessWidget {
  const _GlowLine({
    required this.text,
    required this.active,
    required this.past,
    required this.distance,
  });

  final String text;
  final bool active;
  final bool past;
  final int distance;

  @override
  Widget build(BuildContext context) {
    final opacity = active
        ? 1.0
        : past
        ? 0.28
        : (0.55 - distance * 0.06).clamp(0.22, 0.55);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 9),
      child: AnimatedScale(
        scale: active ? 1.0 : 0.93,
        alignment: Alignment.centerLeft,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutBack,
        child: AnimatedOpacity(
          opacity: opacity,
          duration: const Duration(milliseconds: 380),
          child: Text(
            text,
            style: TextStyle(
              color: Colors.white,
              fontSize: 28,
              height: 1.22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              shadows: active
                  ? const [Shadow(color: Color(0x99FFFFFF), blurRadius: 18)]
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Lienzo: cada palabra se llena de blanco al cantarse.
class _KaraokeLine extends StatelessWidget {
  const _KaraokeLine({
    required this.line,
    required this.active,
    required this.past,
    required this.ms,
  });

  final _FlowLine line;
  final bool active;
  final bool past;
  final ValueListenable<int> ms;

  static const _style = TextStyle(
    color: Colors.white,
    fontSize: 27,
    height: 1.25,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.3,
  );

  @override
  Widget build(BuildContext context) {
    final words = Wrap(
      spacing: 7,
      runSpacing: 2,
      children: [
        for (final (word, s, e) in line.words)
          active
              ? ValueListenableBuilder<int>(
                  valueListenable: ms,
                  builder: (context, now, _) {
                    final p = e <= s ? 1.0 : ((now - s) / (e - s)).clamp(0.0, 1.0);
                    if (p <= 0) {
                      return Text(word, style: _style.copyWith(color: Colors.white30));
                    }
                    if (p >= 1) {
                      return Transform.translate(
                        offset: const Offset(0, -1.5),
                        child: Text(word, style: _style),
                      );
                    }
                    return Transform.translate(
                      offset: Offset(0, -1.5 * p),
                      child: ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: (rect) => LinearGradient(
                          colors: const [Colors.white, Colors.white, Colors.white30, Colors.white30],
                          stops: [0, p, math.min(1, p + 0.08), 1],
                        ).createShader(rect),
                        child: Text(word, style: _style),
                      ),
                    );
                  },
                )
              : Text(
                  word,
                  style: _style.copyWith(
                    color: past ? Colors.white38 : Colors.white30,
                  ),
                ),
      ],
    );
    return AnimatedPadding(
      duration: const Duration(milliseconds: 300),
      padding: EdgeInsets.symmetric(horizontal: 24, vertical: active ? 14 : 8),
      child: words,
    );
  }
}

class _FlowGapDots extends StatelessWidget {
  const _FlowGapDots({
    required this.visible,
    required this.ms,
    required this.startMs,
    required this.endMs,
  });

  final bool visible;
  final ValueListenable<int> ms;
  final int startMs;
  final int endMs;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 320),
      child: !visible
          ? const SizedBox(height: 6, width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(26, 12, 24, 12),
              child: ValueListenableBuilder<int>(
                valueListenable: ms,
                builder: (context, now, _) {
                  final p = ((now - startMs) / math.max(1, endMs - startMs))
                      .clamp(0.0, 1.0);
                  final breathe = 1 + 0.18 * math.sin(now / 260);
                  return Row(
                    children: [
                      for (var d = 0; d < 3; d += 1)
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: Transform.scale(
                            scale: breathe,
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white.withValues(
                                  alpha: p > d / 3 ? 0.95 : 0.3,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
    );
  }
}

/// Línea que se está cantando, debajo del título (toca para abrir la letra).
class _FlowLyricPreview extends ConsumerWidget {
  const _FlowLyricPreview({required this.lienzo});

  final bool lienzo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doc = ref.watch(currentLyricsDocumentProvider);
    final lines = doc?.lines ?? const <LyricLine>[];
    final text = lines.isEmpty
        ? ''
        : ref.watch(
            playerControllerProvider.select((p) {
              final pos = p.value?.position ?? Duration.zero;
              var current = '';
              for (final l in lines) {
                if (l.timestamp <= pos) {
                  current = l.text.trim();
                } else {
                  break;
                }
              }
              return current;
            }),
          );
    if (text.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topLeft,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 360),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.4),
              end: Offset.zero,
            ).animate(a),
            child: child,
          ),
        ),
        child: Row(
          key: ValueKey(text),
          children: [
            Icon(
              Icons.format_quote_rounded,
              size: 18,
              color: Colors.white.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: lienzo ? 16 : 15,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Para los demás reproductores: con video a pantalla completa detrás, un
/// toque en la pantalla esconde los controles y deja solo el video; otro
/// toque los regresa.
class _GhostImmersiveChrome extends StatefulWidget {
  const _GhostImmersiveChrome({
    required this.enabled,
    required this.child,
    this.overlay,
    this.autoHide = true,
    this.isPlaying = true,
  });

  final bool enabled;
  final Widget child;

  /// Lo mínimo que queda encima del video cuando se esconden los controles.
  final Widget? overlay;

  /// Si no, los controles solo se esconden al tocar la pantalla.
  final bool autoHide;
  final bool isPlaying;

  @override
  State<_GhostImmersiveChrome> createState() => _GhostImmersiveChromeState();
}

class _GhostImmersiveChromeState extends State<_GhostImmersiveChrome> {
  bool _hidden = false;
  Timer? _autoHide;

  @override
  void initState() {
    super.initState();
    _restartAutoHide();
  }

  void _setHidden(bool value) {
    if (_hidden == value) return;
    setState(() => _hidden = value);
    ghostPlayerChromeHidden.value = value;
  }

  /// A los pocos segundos sin tocar nada se esconden los controles.
  void _restartAutoHide() {
    _autoHide?.cancel();
    if (!widget.enabled || !widget.autoHide || _hidden) return;
    _autoHide = Timer(const Duration(seconds: 5), () {
      if (!mounted ||
          !widget.enabled ||
          !widget.autoHide ||
          !widget.isPlaying) {
        return;
      }
      _setHidden(true);
    });
  }

  @override
  void didUpdateWidget(covariant _GhostImmersiveChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _hidden) {
      _hidden = false;
      ghostPlayerChromeHidden.value = false;
    }
    if (widget.enabled != oldWidget.enabled ||
        widget.autoHide != oldWidget.autoHide) {
      _restartAutoHide();
    }
  }

  @override
  void dispose() {
    _autoHide?.cancel();
    if (_hidden) ghostPlayerChromeHidden.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final overlay = widget.overlay;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _autoHide?.cancel(),
      onPointerUp: (_) {
        if (!_hidden) _restartAutoHide();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          _setHidden(!_hidden);
          _restartAutoHide();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedOpacity(
              opacity: _hidden ? 0 : 1,
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeInOutCubic,
              child: IgnorePointer(ignoring: _hidden, child: widget.child),
            ),
            if (overlay != null)
              AnimatedOpacity(
                opacity: _hidden ? 1 : 0,
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeInOutCubic,
                // Escondida no gasta: sus animaciones se quedan quietas.
                child: TickerMode(
                  enabled: _hidden,
                  child: IgnorePointer(ignoring: !_hidden, child: overlay),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Modo solo video (como Spotify): arriba cerrar, "Reproduciendo" y el
/// menú; abajo la carátula chiquita, el nombre, el botón de favoritos y una
/// barrita de progreso finita. Tocar cualquier otro lado regresa los
/// controles completos.
class _GhostVideoMiniChrome extends ConsumerWidget {
  const _GhostVideoMiniChrome({
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.isFavorite,
    required this.savedTrackId,
    required this.onCollapse,
    required this.onOpenSearch,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final bool isFavorite;
  final String? savedTrackId;
  final VoidCallback? onCollapse;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenArtist;
  final VoidCallback? onOpenAlbum;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = MediaQuery.of(context);
    final bottomInset = math.max(media.viewPadding.bottom, media.padding.bottom);
    final album = (snapshot.album ?? '').trim();
    const shadow = <Shadow>[Shadow(color: Color(0x99000000), blurRadius: 10)];
    final durationMs = snapshot.duration?.inMilliseconds ?? 0;
    final progress = durationMs <= 0
        ? 0.0
        : ref.watch(
            playerControllerProvider.select((p) {
              final pos = p.value?.position.inMilliseconds ?? 0;
              // Redondeado para no redibujar a cada instante.
              return ((pos / durationMs).clamp(0.0, 1.0) * 400).round() / 400;
            }),
          );

    return Stack(
      fit: StackFit.expand,
      children: [
        // Sombras suaves arriba y abajo para que se lea sobre el video.
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.18, 0.62, 1],
                colors: [
                  Color(0x73000000),
                  Color(0x00000000),
                  Color(0x00000000),
                  Color(0xA6000000),
                ],
              ),
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Cerrar',
                    onPressed: onCollapse,
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 32,
                      color: Colors.white,
                      shadows: shadow,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      album.isNotEmpty ? album : 'Reproduciendo',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        shadows: shadow,
                      ),
                    ),
                  ),
                  _PlayerMenu(
                    snapshot: snapshot,
                    isFavorite: isFavorite,
                    savedTrackId: savedTrackId,
                    onOpenSearch: onOpenSearch,
                    onOpenArtist: onOpenArtist,
                    onOpenAlbum: onOpenAlbum,
                    strings: strings,
                    appleStyle: true,
                    compact: true,
                    triggerIconColor: Colors.white,
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: bottomInset + 18,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox.square(
                            dimension: 48,
                            child: SourceImage(
                              source: artworkSource,
                              fallbackSource: artworkFallbackSource,
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                              fallback: const ColoredBox(color: Colors.black26),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: onOpenArtist,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  snapshot.title ?? strings.noTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    shadows: shadow,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  snapshot.artist ?? strings.unknownArtist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.78),
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    shadows: shadow,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _GhostMiniAddButton(
                          snapshot: snapshot,
                          isFavorite: isFavorite,
                          savedTrackId: savedTrackId,
                          strings: strings,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (GhostBarPetScope.of(context) != GhostBarPet.none)
                      const _GhostMiniPetBar()
                    else
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: SizedBox(
                        height: 3,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(
                              color: Colors.white.withValues(alpha: 0.28),
                            ),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: progress,
                              child: const ColoredBox(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// La barrita de la pantalla limpia cuando hay personaje: él también se queda,
/// con sus barritas.
class _GhostMiniPetBar extends ConsumerWidget {
  const _GhostMiniPetBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visible = TickerMode.valuesOf(context).enabled;
    final now = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = visible ? player.value : null;
        return (
          position: snapshot?.position ?? Duration.zero,
          duration: snapshot?.duration ?? Duration.zero,
          playing: snapshot?.status == PlayerStatus.playing,
          track: snapshot?.trackId ?? snapshot?.title ?? '',
        );
      }),
    );
    final total = now.duration.inMilliseconds;
    return SizedBox(
      height: 34,
      child: total <= 0
          ? null
          : GhostBarPetOverlay(
              pet: GhostBarPetScope.of(context),
              progress: (now.position.inMilliseconds / total)
                  .clamp(0.0, 1.0)
                  .toDouble(),
              position: now.position,
              playing: now.playing,
              track: now.track,
              trackHeight: 3,
              color: Colors.white,
              size: 32,
              restColor: Colors.white.withValues(alpha: 0.28),
            ),
    );
  }
}

/// El "+" de Spotify: agrega a favoritos (y se vuelve un check verde si ya
/// está).
class _GhostMiniAddButton extends ConsumerStatefulWidget {
  const _GhostMiniAddButton({
    required this.snapshot,
    required this.isFavorite,
    required this.savedTrackId,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final bool isFavorite;
  final String? savedTrackId;
  final AppStrings strings;

  @override
  ConsumerState<_GhostMiniAddButton> createState() =>
      _GhostMiniAddButtonState();
}

class _GhostMiniAddButtonState extends ConsumerState<_GhostMiniAddButton>
    with _GhostHeartHost<_GhostMiniAddButton> {
  @override
  Widget build(BuildContext context) {
    final _GhostMiniAddButton(:snapshot, :savedTrackId, :strings) = widget;
    final isFavorite = heartShown(widget.isFavorite, snapshot);
    final hasIdentity =
        (snapshot.trackId?.trim().isNotEmpty ?? false) ||
        (snapshot.sourceUrl?.trim().isNotEmpty ?? false);
    return IconButton(
      tooltip: isFavorite
          ? strings.removeFromFavorites
          : strings.addToFavorites,
      onPressed: hasIdentity
          ? () {
              unawaited(HapticFeedback.selectionClick());
              playHeart(widget.isFavorite, snapshot);
              unawaited(
                _toggleFavoriteForSnapshot(
                  context: context,
                  ref: ref,
                  snapshot: snapshot,
                  isFavorite: widget.isFavorite,
                  savedTrackId: savedTrackId,
                  strings: strings,
                ),
              );
            }
          : null,
      icon: Opacity(
        opacity: _heartGone ? 0 : 1,
        child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: isFavorite
            ? const Icon(
                Icons.check_circle_rounded,
                key: ValueKey('mini-fav-on'),
                size: 32,
                color: Color(0xFF1ED760),
              )
            : const Icon(
                Icons.add_circle_outline_rounded,
                key: ValueKey('mini-fav-off'),
                size: 32,
                color: Colors.white,
                shadows: <Shadow>[
                  Shadow(color: Color(0x99000000), blurRadius: 10),
                ],
              ),
        ),
      ),
    );
  }
}


/// Muestra cuánto falta del temporizador para dormir (toca para cambiarlo).
class _FlowSleepChip extends ConsumerWidget {
  const _FlowSleepChip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timer = ref.watch(sleepTimerControllerProvider);
    if (!timer.isActive) return const SizedBox.shrink();
    final m = timer.remaining.inMinutes;
    final s = timer.remaining.inSeconds % 60;
    return GestureDetector(
      onTap: () => unawaited(showGhostSleepTimer(context)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: Colors.white.withValues(alpha: 0.14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.bedtime_rounded, size: 14, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              '$m:${s.toString().padLeft(2, '0')}',
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Nube ----
// Ideas de Cloudy (cloudy-music-player, licencia MIT): letra que crece y se
// apaga según la distancia a la línea que se canta, barrido por palabra y
// un anillo de onda alrededor de la portada que marca el avance. Escrito
// de nuevo para GhostMusic en Flutter.

/// Una línea de la letra Nube.
class _NubeLine extends StatelessWidget {
  const _NubeLine({
    required this.line,
    required this.distance,
    required this.active,
    required this.past,
    required this.ms,
  });

  final _FlowLine line;
  final int distance;
  final bool active;
  final bool past;
  final ValueListenable<int> ms;

  static const _curve = Cubic(0.16, 1, 0.3, 1);

  @override
  Widget build(BuildContext context) {
    final steps = distance;
    final double size = steps == 0
        ? 30
        : steps == 1
        ? 24
        : steps <= 3
        ? 20
        : 17.5;
    final double alpha = steps == 0
        ? 1
        : steps == 1
        ? 0.7
        : steps <= 3
        ? 0.38
        : 0.15;
    final style = TextStyle(
      color: Colors.white.withValues(alpha: active ? 1 : alpha),
      fontSize: size,
      height: steps == 0 ? 1.25 : 1.35,
      fontWeight: steps == 0 ? FontWeight.w800 : FontWeight.w600,
      letterSpacing: -0.3,
    );
    final Widget body = active && line.words.isNotEmpty
        ? Wrap(
            spacing: size * 0.26,
            runSpacing: 2,
            children: [
              for (final (word, start, end) in line.words)
                _NubeWord(word: word, start: start, end: end, ms: ms),
            ],
          )
        : Text(line.text);
    return AnimatedPadding(
      duration: const Duration(milliseconds: 240),
      curve: _curve,
      padding: EdgeInsets.symmetric(
        horizontal: 24,
        vertical: steps == 0 ? 12 : 7,
      ),
      child: AnimatedScale(
        scale: active ? 1 : 0.97,
        alignment: Alignment.centerLeft,
        duration: const Duration(milliseconds: 240),
        curve: _curve,
        child: AnimatedDefaultTextStyle(
          style: style,
          duration: const Duration(milliseconds: 240),
          curve: _curve,
          child: body,
        ),
      ),
    );
  }
}

/// Palabra con barrido: se llena de izquierda a derecha mientras se canta y
/// crece un poquito.
class _NubeWord extends StatelessWidget {
  const _NubeWord({
    required this.word,
    required this.start,
    required this.end,
    required this.ms,
  });

  final String word;
  final int start;
  final int end;
  final ValueListenable<int> ms;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return ValueListenableBuilder<int>(
      valueListenable: ms,
      builder: (context, now, _) {
        final span = math.max(80, end - start);
        final p = ((now - start) / span).clamp(0.0, 1.0).toDouble();
        if (p <= 0) {
          return Text(
            word,
            style: base.copyWith(color: Colors.white.withValues(alpha: 0.38)),
          );
        }
        if (p >= 1) return Text(word, style: base.copyWith(color: Colors.white));
        return Transform.scale(
          scale: 1.03,
          alignment: Alignment.bottomCenter,
          child: ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) => LinearGradient(
              colors: const [
                Colors.white,
                Colors.white,
                Color(0x61FFFFFF),
                Color(0x61FFFFFF),
              ],
              stops: [0, p, math.min(1, p + 0.12), 1],
            ).createShader(rect),
            child: Text(word, style: base.copyWith(color: Colors.white)),
          ),
        );
      },
    );
  }
}

/// Anillo de onda alrededor de la portada (Nube). La onda se mueve mientras
/// suena, se calma al pausar, late con el ritmo (si el Modo DJ ya lo midió)
/// y la parte llena marca cuánto va de la canción.
class _NubeWavyRing extends ConsumerStatefulWidget {
  const _NubeWavyRing({required this.playing});

  final bool playing;

  @override
  ConsumerState<_NubeWavyRing> createState() => _NubeWavyRingState();
}

class _NubeWavyRingState extends ConsumerState<_NubeWavyRing>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  final Stopwatch _clock = Stopwatch()..start();
  Duration _last = Duration.zero;
  int _anchorMs = 0;
  int _durationMs = 0;
  int _lastBeat = -1;

  double phase = 0;
  double level = 0;
  double scale = 1;
  double _velocity = 0;

  double get progress {
    if (_durationMs <= 0) return 0;
    final ms = _anchorMs + (widget.playing ? _clock.elapsedMilliseconds : 0);
    return (ms / _durationMs).clamp(0.0, 1.0).toDouble();
  }

  @override
  void initState() {
    super.initState();
    final snap = ref.read(playerControllerProvider).value;
    _anchorMs = snap?.position.inMilliseconds ?? 0;
    _durationMs = snap?.duration?.inMilliseconds ?? 0;
    if (widget.playing) _ticker.start();
  }

  @override
  void didUpdateWidget(covariant _NubeWavyRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    final dt = _last == Duration.zero
        ? 0.016
        : math.min(0.05, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    // "Bajo" de mentira: un golpe en cada tiempo si se conoce el ritmo, o
    // una respiración suave si no.
    final bpm = GhostDjMode.instance.bpm;
    final seconds =
        (_anchorMs + (widget.playing ? _clock.elapsedMilliseconds : 0)) / 1000;
    double bass;
    if (bpm != null && bpm > 0) {
      final beats = seconds * bpm / 60;
      final beat = beats.floor();
      final frac = beats - beat;
      bass = math.exp(-frac * 6) * 0.6;
      if (widget.playing && beat != _lastBeat) {
        _lastBeat = beat;
        _velocity += 0.5;
      }
    } else {
      bass = 0.15 + 0.1 * math.sin(seconds * 2);
    }
    if (!widget.playing) bass = 0;
    if (widget.playing) phase += dt * (1.1 + bass * 2.4);
    final double target = widget.playing
        ? (0.3 + bass * 1.05).clamp(0.0, 1.0).toDouble()
        : 0.0;
    level += (target - level) * math.min(1.0, dt * 6);
    // Resorte del latido.
    final accel = -130 * (scale - 1) - 13 * _velocity;
    _velocity += accel * dt;
    scale = (scale + _velocity * dt).clamp(0.97, 1.06).toDouble();
    _frame.value++;
    final settled =
        level < 0.004 && (scale - 1).abs() < 0.001 && _velocity.abs() < 0.01;
    if (!widget.playing && settled) {
      _ticker.stop();
      _last = Duration.zero;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      playerControllerProvider.select(
        (p) => (
          p.value?.position ?? Duration.zero,
          p.value?.duration,
        ),
      ),
      (_, next) {
        _anchorMs = next.$1.inMilliseconds;
        _durationMs = next.$2?.inMilliseconds ?? 0;
        _clock
          ..reset()
          ..start();
        // En pausa se redibuja solo el avance.
        if (!_ticker.isActive) _frame.value++;
      },
    );
    return RepaintBoundary(
      child: CustomPaint(
        painter: _NubeRingPainter(this, _frame),
        size: Size.infinite,
      ),
    );
  }
}

class _NubeRingPainter extends CustomPainter {
  _NubeRingPainter(this.ring, Listenable repaint) : super(repaint: repaint);

  final _NubeWavyRingState ring;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    if (side <= 0) return;
    final center = size.center(Offset.zero);
    final thickness = (side * 0.035).clamp(2.5, 12.0).toDouble();
    final maxAmplitude = math.max(2.2, side * 0.032);
    final radius = math.max(2.0, side / 2 - thickness / 2 - maxAmplitude - 1);
    final amplitude = ring.level * maxAmplitude;
    final phase = ring.phase;

    Path outline(double sweep) {
      final path = Path();
      const segments = 200;
      final count = math.max(2, (segments * sweep).ceil());
      for (var i = 0; i <= count; i += 1) {
        final theta = -math.pi / 2 + 2 * math.pi * sweep * i / count;
        final wobble = (0.55 * math.sin(3 * theta + phase) +
                0.3 * math.sin(5 * theta - 1.4 * phase) +
                0.25 * math.sin(2 * theta + 0.6 * phase)) /
            1.1;
        final r = radius + amplitude * wobble;
        final point = center + Offset(math.cos(theta), math.sin(theta)) * r;
        if (i == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      return path;
    }

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(ring.scale);
    canvas.translate(-center.dx, -center.dy);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      outline(1),
      stroke..color = Colors.white.withValues(alpha: 0.2),
    );
    final progress = ring.progress;
    if (progress > 0.002) {
      canvas.drawPath(outline(progress), stroke..color = Colors.white);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NubeRingPainter oldDelegate) =>
      oldDelegate.ring != ring;
}
