part of 'home_page.dart';

// Inicio nuevo de GhostMusic (ideas de Mochy, diseño y código propios):
// - Portada grande arriba que va pasando sola cada 5.5 s. Al pasar, la
//   carátula hace zoom y se mueve más lento que la tarjeta (efecto
//   profundidad) y el texto se desliza y se desvanece.
// - Tarjeta "Al azar": una tira de carátulas que baja desde arriba, se
//   inclinan en 3D y frenan poco a poco hasta caer en la ganadora, con
//   clics de vibración, rebote y un anillo que se expande.

const Cubic _heroSlideCurve = Cubic(0.32, 0, 0.15, 1);

class _GhostHomeHero extends ConsumerStatefulWidget {
  const _GhostHomeHero({
    required this.sections,
    required this.libraryTracks,
    required this.history,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
    this.header,
  });

  /// Fantasmita + Recap + refrescar: van encima de la portada.
  final Widget? header;
  final List<HomeRecommendationSection> sections;
  final List<LocalTrack> libraryTracks;
  final List<LocalTrack> history;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  ConsumerState<_GhostHomeHero> createState() => _GhostHomeHeroState();
}

class _GhostHomeHeroState extends ConsumerState<_GhostHomeHero> {
  static const _virtualPages = 100000;
  static const _middle = _virtualPages ~/ 2;

  late final PageController _pages = PageController(initialPage: _middle);
  Timer? _auto;
  bool _dragging = false;
  bool _gachaBusy = false;
  bool _gachaRolled = false;
  int _page = _middle;
  int _count = 1;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void dispose() {
    _auto?.cancel();
    _pages.dispose();
    super.dispose();
  }

  List<_BitPick> _buildPages(BuildContext context) {
    final pages = <_BitPick>[];
    if (widget.history.isNotEmpty) {
      final last = widget.history.first;
      pages.add(
        _BitPick(
          eyebrow: 'Seguí escuchando',
          title: last.title,
          subtitle: last.artist,
          artwork: _firstHomeArtworkSource([
            last.thumbnailPath,
            last.catalogThumbnailUrl,
            last.thumbnailUrl,
          ]),
          onTap: () {
            final play = ref
                .read(playerControllerProvider.notifier)
                .playFromHistory(last, fallbackQueue: widget.history);
            widget.onOpenPlayer();
            unawaited(play);
          },
        ),
      );
    }
    final picks = _BitTopPicks(
      sections: widget.sections,
      libraryTracks: widget.libraryTracks,
      onOpenPlayer: widget.onOpenPlayer,
      onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
    )._picks(context, ref);
    // La tarjeta "Al azar" va de segunda (o primera si no hay historial).
    pages.add(_gachaMarker);
    pages.addAll(picks.take(6));
    return pages;
  }

  static final _BitPick _gachaMarker = const _BitPick(
    eyebrow: 'gacha',
    title: '',
    subtitle: null,
    artwork: null,
    onTap: null,
  );

  bool _isGacha(_BitPick pick) => identical(pick, _gachaMarker);

  void _schedule({bool gacha = false}) {
    _auto?.cancel();
    _auto = Timer(
      Duration(milliseconds: gacha ? 11000 : 5500),
      _advance,
    );
  }

  void _advance() {
    if (!mounted) return;
    final scrolledAway = (Scrollable.maybeOf(context)?.position.pixels ?? 0) >
        MediaQuery.sizeOf(context).height * 0.08;
    if (_dragging || _gachaBusy || _gachaRolled || scrolledAway ||
        _count <= 1 || !_pages.hasClients) {
      _schedule();
      return;
    }
    unawaited(
      _pages.nextPage(
        duration: const Duration(milliseconds: 1150),
        curve: _heroSlideCurve,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = _buildPages(context);
    final size = MediaQuery.sizeOf(context);
    // La portada ocupa todo el ancho y sube hasta arriba (detrás de la hora).
    final topInset = MediaQuery.paddingOf(context).top;
    final height =
        math.min(560.0, math.max(360.0, size.height * 0.56)) + topInset;
    final count = pages.length;
    _count = count;
    final current = ((_page % count) + count) % count;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: _bitSectionGap),
      child: SizedBox(
        height: height,
        child: ClipRect(
          child: Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollStartNotification &&
                      notification.dragDetails != null) {
                    _dragging = true;
                  } else if (notification is ScrollEndNotification) {
                    _dragging = false;
                  }
                  return false;
                },
                child: PageView.builder(
                  controller: _pages,
                  physics: _gachaBusy || count <= 1
                      ? const NeverScrollableScrollPhysics()
                      : const PageScrollPhysics(),
                  itemCount: _virtualPages,
                  onPageChanged: (page) {
                    final index = ((page % count) + count) % count;
                    setState(() {
                      _page = page;
                      _gachaRolled = false;
                    });
                    _schedule(gacha: _isGacha(pages[index]));
                  },
                  itemBuilder: (context, page) {
                    final index = ((page % count) + count) % count;
                    final pick = pages[index];
                    return AnimatedBuilder(
                      animation: _pages,
                      builder: (context, child) {
                        final position = _pages.hasClients &&
                                _pages.position.haveDimensions
                            ? (_pages.page ?? page.toDouble())
                            : _page.toDouble();
                        final d = (page - position).clamp(-1.0, 1.0).toDouble();
                        return _isGacha(pick)
                            ? _GachaPageShell(
                                drift: d,
                                child: _GhostGachaStage(
                                  topInset: widget.header == null
                                      ? topInset
                                      : topInset +
                                          appTabTitleVerticalPadding * 2 +
                                          48,
                                  onOpenPlayer: widget.onOpenPlayer,
                                  onBusyChanged: (busy) {
                                    if (mounted) setState(() => _gachaBusy = busy);
                                  },
                                  onRolled: () {
                                    if (mounted) setState(() => _gachaRolled = true);
                                  },
                                ),
                              )
                            : _HeroPage(pick: pick, drift: d);
                      },
                    );
                  },
                ),
              ),
              // Arriba: el logo y el Recap encima de la portada, en blanco.
              if (widget.header != null)
                Positioned(
                  top: topInset + appTabTitleVerticalPadding,
                  left: appTabTitleHorizontalPadding,
                  right: appTabTitleHorizontalPadding,
                  child: Theme(
                    data: theme.copyWith(
                      colorScheme: theme.colorScheme.copyWith(
                        onSurface: Colors.white,
                        onSurfaceVariant: Colors.white,
                      ),
                      iconTheme: theme.iconTheme.copyWith(color: Colors.white),
                    ),
                    child: IconTheme.merge(
                      data: const IconThemeData(color: Colors.white),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: widget.header!,
                      ),
                    ),
                  ),
                ),
              // Puntitos de página.
              if (count > 1)
                Positioned(
                  right: 18,
                  bottom: 22,
                  child: IgnorePointer(
                    child: Row(
                      children: [
                        for (var i = 0; i < count; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeOutCubic,
                            margin: const EdgeInsets.only(left: 5),
                            width: i == current ? 18 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(
                                alpha: i == current ? 0.95 : 0.4,
                              ),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Una página de la portada grande.
class _HeroPage extends StatelessWidget {
  const _HeroPage({required this.pick, required this.drift});

  final _BitPick pick;

  /// -1..1: cuánto falta para que la página quede quieta.
  final double drift;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final d = drift;
    final textAlpha = (1 - 1.9 * d.abs()).clamp(0.0, 1.0).toDouble();
    final isPlayable = pick.onTap != null;
    return GestureDetector(
      onTap: pick.onTap,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Carátula: zoom y se mueve más lento que la tarjeta.
            Transform.translate(
              offset: Offset(d * width * 0.18, 0),
              child: Transform.scale(
                scale: 1 + 0.36 * d.abs(),
                child: SourceImage(
                  source: pick.artwork,
                  cacheWidth: 1000,
                  fallback: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [scheme.primary, scheme.tertiary],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Arriba: la misma carátula difuminada que se va desvaneciendo
            // (sin franjas negras), para que se lea la hora y el Recap.
            IgnorePointer(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.16, 0.34],
                  colors: [
                    Color(0xFFFFFFFF),
                    Color(0xB3FFFFFF),
                    Color(0x00FFFFFF),
                  ],
                ).createShader(rect),
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 22,
                    sigmaY: 22,
                    tileMode: TileMode.clamp,
                  ),
                  child: Transform.translate(
                    offset: Offset(d * width * 0.18, 0),
                    child: Transform.scale(
                      scale: 1.08 + 0.36 * d.abs(),
                      child: SourceImage(
                        source: pick.artwork,
                        cacheWidth: 400,
                        fallback: const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Sombra suave solo abajo para que se lea el título.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.18, 0.5, 1],
                  colors: [
                    Color(0x26000000),
                    Color(0x00000000),
                    Color(0x0A000000),
                    Color(0xCC000000),
                  ],
                ),
              ),
            ),
            if (d.abs() > 0.001)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.45 * d.abs()),
              ),
            Positioned(
              left: 22,
              right: 90,
              bottom: 22,
              child: Opacity(
                opacity: textAlpha,
                child: Transform.translate(
                  offset: Offset(d * width * 0.6, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        pick.eyebrow.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        pick.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 30,
                          height: 1.05,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.8,
                        ),
                      ),
                      if ((pick.subtitle ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          pick.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      if (isPlayable)
                        Container(
                          height: 34,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(17),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                pick.isArtist
                                    ? Icons.person_rounded
                                    : Icons.play_arrow_rounded,
                                color: Colors.black,
                                size: 20,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                pick.isArtist ? 'Ver' : 'Escuchar',
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GachaPageShell extends StatelessWidget {
  const _GachaPageShell({required this.drift, required this.child});

  final double drift;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = drift;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Transform.scale(scale: 1 + 0.12 * d.abs(), child: child),
          if (d.abs() > 0.001)
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.45 * d.abs()),
              ),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------- Al azar ----

/// Ventana con la tarjeta "Al azar" (para el botón flotante).
class _GhostGachaSheet {
  static Future<void> show(BuildContext context, VoidCallback onOpenPlayer) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Cerrar',
      barrierColor: Colors.black.withValues(alpha: 0.45),
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (context, _, _) {
        final size = MediaQuery.sizeOf(context);
        return Center(
          child: SizedBox(
            width: math.min(size.width - 24, 440),
            height: math.min(size.height * 0.62, 520),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: Material(
                type: MaterialType.transparency,
                child: _GhostGachaStage(
                  onOpenPlayer: onOpenPlayer,
                  closeOnWin: true,
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.88, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

class _GhostGachaStage extends ConsumerStatefulWidget {
  const _GhostGachaStage({
    required this.onOpenPlayer,
    this.onBusyChanged,
    this.onRolled,
    this.closeOnWin = false,
    this.topInset = 0,
  });

  /// Espacio libre arriba (en Inicio ahí van la hora y el Recap).
  final double topInset;
  final VoidCallback onOpenPlayer;
  final ValueChanged<bool>? onBusyChanged;
  final VoidCallback? onRolled;
  final bool closeOnWin;

  @override
  ConsumerState<_GhostGachaStage> createState() => _GhostGachaStageState();
}

class _GhostGachaStageState extends ConsumerState<_GhostGachaStage>
    with TickerProviderStateMixin {
  static List<TrackInfo>? _cachedPool;

  late final AnimationController _spin = AnimationController(vsync: this)
    ..addListener(_onSpinTick);
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  late final AnimationController _kick = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  late final AnimationController _die = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  List<TrackInfo> _pool = const <TrackInfo>[];
  List<TrackInfo> _reel = const <TrackInfo>[];
  bool _loading = true;
  bool _spinning = false;
  TrackInfo? _winner;
  double _from = 0;
  double _to = 0;
  int _lastTick = 0;
  DateTime _lastHaptic = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSound = DateTime.fromMillisecondsSinceEpoch(0);
  double _speed = 0;
  double _prevOffset = 0;
  DateTime _prevTime = DateTime.now();

  double get _offset => _from + (_to - _from) * _spin.value;

  TrackInfo? get _focused {
    if (_reel.isEmpty) return null;
    final i = _offset.round() % _reel.length;
    return _reel[i < 0 ? i + _reel.length : i];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _spin.dispose();
    _pop.dispose();
    _ring.dispose();
    _kick.dispose();
    _die.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final cached = _cachedPool;
    if (cached != null && cached.isNotEmpty) {
      _setPool(cached);
      return;
    }
    try {
      final picks = await _ghostShufflePicks(ref, context);
      if (!mounted) return;
      final withArt = picks
          .where((t) => (t.thumbnailUrl ?? '').trim().isNotEmpty)
          .toList(growable: false);
      _cachedPool = withArt;
      _setPool(withArt);
    } on Object {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setPool(List<TrackInfo> pool) {
    final shuffled = List<TrackInfo>.of(pool)..shuffle();
    setState(() {
      _pool = pool;
      _reel = shuffled.take(14).toList(growable: false);
      _loading = false;
    });
  }

  void _onSpinTick() {
    final now = DateTime.now();
    final offset = _offset;
    final dt = now.difference(_prevTime).inMicroseconds / 1e6;
    if (dt > 0) {
      final v = (offset - _prevOffset).abs() / dt;
      _speed = _speed * 0.7 + v * 0.3;
    }
    _prevOffset = offset;
    _prevTime = now;
    final tick = offset.floor();
    if (tick != _lastTick) {
      _lastTick = tick;
      if (now.difference(_lastHaptic).inMilliseconds >= 45) {
        _lastHaptic = now;
        unawaited(HapticFeedback.selectionClick());
      }
      if (now.difference(_lastSound).inMilliseconds >= 28) {
        _lastSound = now;
        unawaited(SystemSound.play(SystemSoundType.click));
      }
      // El puntero "patea" cada vez que pasa una carátula.
      _kick
        ..value = 1
        ..animateBack(0, curve: Curves.easeOutBack);
    }
    setState(() {});
  }

  Future<void> _roll() async {
    if (_spinning || _reel.length < 2) return;
    final random = math.Random();
    // Las carátulas que no se ven se cambian por otras antes de girar.
    if (_pool.length > _reel.length) {
      final fresh = List<TrackInfo>.of(_pool)..shuffle(random);
      _reel = fresh.take(14).toList(growable: false);
    }
    final count = _reel.length;
    final winnerIndex = random.nextInt(count);
    final durationMs = 3500 + random.nextInt(5500);
    final laps = 2 + durationMs ~/ 2200;
    final start = _offset;
    var target = (start.floor() + laps * count).toDouble();
    while (((target.round() % count) + count) % count != winnerIndex) {
      target += 1;
    }
    setState(() {
      _spinning = true;
      _winner = null;
      _from = start;
      _to = target;
    });
    widget.onBusyChanged?.call(true);
    _die.repeat();
    _spin
      ..duration = Duration(milliseconds: durationMs)
      ..value = 0;
    // Arranca rápido y llega gateando al final.
    await _spin.animateTo(1, curve: const Cubic(0.08, 0.8, 0.12, 1));
    if (!mounted) return;
    _die
      ..stop()
      ..animateTo(1, duration: const Duration(milliseconds: 500), curve: Curves.elasticOut);
    final winner = _reel[winnerIndex];
    unawaited(HapticFeedback.heavyImpact());
    setState(() {
      _spinning = false;
      _winner = winner;
      _speed = 0;
    });
    unawaited(_pop.forward(from: 0));
    unawaited(_ring.forward(from: 0));
    widget.onBusyChanged?.call(false);
    widget.onRolled?.call();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    if (widget.closeOnWin) Navigator.of(context).maybePop();
    _ghostPlayShuffle(ref, _pool, winner, widget.onOpenPlayer);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final focused = _focused;
    final winner = _winner;
    return LayoutBuilder(
      builder: (context, box) {
        final reelWidth = math.min(box.maxWidth * 0.36, 170.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            // Fondo: el color de la carátula que va pasando.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [scheme.primary, scheme.tertiary, Colors.black],
                ),
              ),
            ),
            if (focused?.thumbnailUrl != null)
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                child: ImageFiltered(
                  key: ValueKey(focused!.thumbnailUrl),
                  imageFilter: ImageFilter.blur(sigmaX: 46, sigmaY: 46),
                  child: Opacity(
                    opacity: 0.85,
                    child: SourceImage(
                      source: focused.thumbnailUrl,
                      cacheWidth: 96,
                      fallback: const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Color(0xCC000000)],
                ),
              ),
            ),
            // La tira de carátulas a la derecha.
            Positioned(
              right: 0,
              top: widget.topInset,
              bottom: 0,
              width: reelWidth,
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    )
                  : _reel.isEmpty
                  ? const SizedBox.shrink()
                  : LayoutBuilder(
                      builder: (context, reelBox) => _buildReel(reelBox, scheme),
                    ),
            ),
            // Texto y botón a la izquierda.
            Positioned(
              left: 22,
              right: reelWidth + 8,
              top: 22 + widget.topInset,
              bottom: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'AL AZAR',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  const Spacer(),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.35),
                          end: Offset.zero,
                        ).animate(
                          CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
                        ),
                        child: child,
                      ),
                    ),
                    child: Column(
                      key: ValueKey(winner?.id ?? (_spinning ? 'spin' : 'idle')),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          winner != null
                              ? winner.title
                              : _spinning
                              ? 'Girando…'
                              : _reel.isEmpty && !_loading
                              ? 'Escuchá algunas canciones'
                              : '¿Qué suena hoy?',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            height: 1.05,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.7,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          winner != null
                              ? winner.artist
                              : _reel.isEmpty && !_loading
                              ? 'y te armo una ruleta con tus gustos'
                              : 'Girá la ruleta y sale una canción para vos',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  GestureDetector(
                    onTap: _spinning || _reel.length < 2 ? null : () => unawaited(_roll()),
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: _spinning ? 0.6 : 1,
                      child: Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // El dado da vueltas mientras gira.
                            AnimatedBuilder(
                              animation: _die,
                              builder: (context, child) => Transform.rotate(
                                angle: _die.value * math.pi * 2,
                                child: child,
                              ),
                              child: const Icon(
                                Icons.casino_rounded,
                                color: Colors.black,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              winner != null ? 'Otra vez' : '¡Girar!',
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Carátulas en columna que bajan desde arriba, inclinadas en 3D.
  Widget _buildReel(BoxConstraints box, ColorScheme scheme) {
    final count = _reel.length;
    final focusSize = math.min(box.maxWidth * 0.82, box.maxHeight * 0.36);
    // A más velocidad la columna se estira un poquito (hasta 10 %).
    final stretch = 1 + (_speed / 40).clamp(0.0, 1.0) * 0.10;
    final spacing = focusSize * 0.62 * stretch;
    final centerY = box.maxHeight / 2;
    final offset = _offset;
    final base = offset.floor();
    final winner = _winner;
    final items = <({int k, double d})>[
      for (var k = base - 5; k <= base + 5; k++) (k: k, d: k - offset),
    ]..sort((a, b) => b.d.abs().compareTo(a.d.abs()));
    final popScale = TweenSequence<double>([
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: 1.0, end: 1.1),
        weight: 30,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 1.1,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.elasticOut)),
        weight: 70,
      ),
    ]).evaluate(_pop);

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        for (final item in items)
          () {
            final d = item.d;
            final index = ((item.k % count) + count) % count;
            final track = _reel[index];
            final dist = d.abs();
            final isFocus = dist < 0.5;
            final scale = (1 - 0.18 * dist).clamp(0.45, 1.0).toDouble() *
                (isFocus && winner != null ? popScale : 1.0);
            final opacity = (1 - 0.22 * dist).clamp(0.0, 1.0).toDouble();
            final tilt = (d * 18).clamp(-60.0, 60.0).toDouble() * math.pi / 180;
            // d negativo = arriba. Al girar, el offset crece y las carátulas
            // bajan: entran desde arriba.
            final y = centerY + d * -spacing - focusSize / 2;
            if (y < -focusSize * 1.4 || y > box.maxHeight + focusSize * 0.4) {
              return const SizedBox.shrink();
            }
            return Positioned(
              left: (box.maxWidth - focusSize) / 2,
              top: y,
              child: Opacity(
                opacity: opacity,
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0015)
                    ..rotateX(tilt),
                  child: Transform.scale(
                    scale: scale,
                    child: GestureDetector(
                    onTap: isFocus && !_spinning ? () => unawaited(_roll()) : null,
                    child: Container(
                      width: focusSize,
                      height: focusSize,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(focusSize * 0.12),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x77000000),
                            blurRadius: 16,
                            offset: Offset(0, 8),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: SourceImage(
                        source: track.thumbnailUrl,
                        cacheWidth: 300,
                        fallback: ColoredBox(
                          color: scheme.primary.withValues(alpha: 0.5),
                          child: const Icon(Icons.music_note_rounded, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                  ),
                ),
              ),
            );
          }(),
        // Anillo que se expande al caer en la ganadora.
        if (_ring.isAnimating || (_ring.value > 0 && _ring.value < 1))
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _ring,
                builder: (context, _) => CustomPaint(
                  painter: _GachaRingPainter(
                    progress: _ring.value,
                    center: Offset(box.maxWidth / 2, centerY),
                    startRadius: focusSize * 0.55,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        // El puntero, a la izquierda de la carátula del centro.
        Positioned(
          left: 0,
          top: centerY - 10,
          child: AnimatedBuilder(
            animation: _kick,
            builder: (context, child) => Transform.rotate(
              angle: -_kick.value * 0.5,
              alignment: Alignment.centerLeft,
              child: child,
            ),
            child: CustomPaint(
              size: const Size(14, 20),
              painter: _GachaPointerPainter(color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}

class _GachaPointerPainter extends CustomPainter {
  const _GachaPointerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawShadow(path, Colors.black, 3, false);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_GachaPointerPainter oldDelegate) => oldDelegate.color != color;
}

class _GachaRingPainter extends CustomPainter {
  const _GachaRingPainter({
    required this.progress,
    required this.center,
    required this.startRadius,
    required this.color,
  });

  final double progress;
  final Offset center;
  final double startRadius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final eased = Curves.easeOutCubic.transform(progress);
    final radius = startRadius * (1 + eased * 1.4);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6 * (1 - eased) + 1
        ..color = color.withValues(alpha: 0.8 * (1 - eased)),
    );
  }

  @override
  bool shouldRepaint(_GachaRingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
