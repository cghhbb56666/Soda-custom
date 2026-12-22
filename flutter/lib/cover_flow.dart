part of 'main.dart';

// Soda Cover Flow (Android + Windows): the same spatial cover
// browser as iOS, in two modes since Soda 6.0 — the playing
// queue, and the music library (favourite albums, favourite
// playlists, recent albums). One fractional offset drives every
// cover's 3D rotation, perspective, scale, translation, opacity,
// brightness and stacking order continuously; only a window
// around the centre is built, so list size does not change the
// frame cost.

class CoverFlowTransform {
  const CoverFlowTransform({
    required this.rotationRadians,
    required this.scale,
    required this.xFactor,
    required this.yFactor,
    required this.opacity,
    required this.brightness,
  });

  final double rotationRadians;
  final double scale;

  /// Horizontal centre displacement, in cover widths.
  final double xFactor;

  /// Vertical displacement, in cover widths.
  final double yFactor;
  final double opacity;

  /// -1...0 darkening for side covers.
  final double brightness;
}

abstract final class CoverFlowMath {
  /// Covers built on each side of the centre.
  static const radius = 4;

  /// Centre-to-centre spacing at distance one, in cover widths.
  static const spacingFactor = 0.82;

  static CoverFlowTransform transform(double distance) {
    final a = distance.abs();
    final sign = distance < 0 ? -1.0 : 1.0;
    // Far covers compress toward the centre line: the classic
    // spatial bunching at the edges of the flow.
    final x = sign * spacingFactor * pow(a, 0.86);
    final rotation = -distance.clamp(-1.15, 1.15) * 52 * pi / 180;
    final scale = 1 / (1 + 0.17 * a);
    final opacity = a <= 3 ? 1 - 0.08 * a : max(0.0, 0.76 - (a - 3) * 0.5);
    return CoverFlowTransform(
      rotationRadians: rotation,
      scale: scale,
      xFactor: x,
      yFactor: 0.012 * min(a, 3.0),
      opacity: opacity,
      brightness: -0.13 * min(a, 3.0),
    );
  }

  /// Where a released drag lands: velocity carries the inertia,
  /// damped so a hard flick crosses several covers without
  /// flying to the end of the queue.
  static int snapTarget({
    required double offset,
    required double velocityItemsPerSecond,
    required int count,
  }) {
    if (count <= 0) return 0;
    final projected = offset + velocityItemsPerSecond * 0.22;
    return projected.round().clamp(0, count - 1);
  }

  /// Indices worth building for a fractional centre offset.
  static List<int> visibleRange(double offset, int count) {
    if (count <= 0) return const [];
    final centre = offset.round();
    final lo = max(0, centre - radius);
    final hi = min(count - 1, centre + radius);
    if (lo > hi) return const [];
    return [for (var i = lo; i <= hi; i++) i];
  }

  /// Soft clamp while dragging past either end.
  static double rubberBanded(double raw, int count) {
    if (count <= 0) return 0;
    final last = (count - 1).toDouble();
    if (raw < 0) return raw * 0.35;
    if (raw > last) return last + (raw - last) * 0.35;
    return raw;
  }
}

/// Average cover colour for the dynamic backdrop, cached per
/// cover URL so swiping back and forth never refetches it.
abstract final class CoverFlowColour {
  static final Map<String, Color> _cache = {};

  static Color? cached(String? url) => url == null ? null : _cache[url];

  static Future<Color?> of(String? url) async {
    if (url == null || url.isEmpty) return null;
    final hit = _cache[url];
    if (hit != null) return hit;
    try {
      final Uint8List bytes;
      if (url.startsWith('http')) {
        final response = await http.get(Uri.parse(url), headers: const {
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
        }).timeout(const Duration(seconds: 10));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        bytes = response.bodyBytes;
      } else {
        bytes = await File(url).readAsBytes();
      }
      // Decode straight to 1x1: the codec averages the frame.
      final codec =
          await instantiateImageCodec(bytes, targetWidth: 1, targetHeight: 1);
      final frame = await codec.getNextFrame();
      final data =
          await frame.image.toByteData(format: ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (data == null || data.lengthInBytes < 3) return null;
      final colour = Color.fromARGB(
          255, data.getUint8(0), data.getUint8(1), data.getUint8(2));
      _cache[url] = colour;
      return colour;
    } catch (_) {
      return null;
    }
  }
}

class CoverFlowPage extends StatefulWidget {
  const CoverFlowPage({
    super.key,
    required this.store,
    required this.player,
    this.initialMode = CoverFlowMode.queue,
    this.initialCategory = CoverFlowLibraryCategory.albums,
  });

  final Store store;
  final PlayerCtl player;
  final CoverFlowMode initialMode;
  final CoverFlowLibraryCategory initialCategory;

  @override
  State<CoverFlowPage> createState() => _CoverFlowPageState();
}

class _CoverFlowPageState extends State<CoverFlowPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settle;
  late CoverFlowMode _mode;
  late CoverFlowLibraryCategory _category;
  double _offset = 0;
  bool _dragging = false;
  bool _settlingToPlay = false;
  double? _scrubValue;
  double _wheelAccum = 0;
  final FocusNode _focus = FocusNode();

  bool get _isQueue => _mode == CoverFlowMode.queue;

  List<Song> get _songs => widget.player.queue.isNotEmpty
      ? widget.player.queue
      : (widget.player.current == null ? const [] : [widget.player.current!]);

  List<CoverFlowLibraryItem> get _libraryItems =>
      soda60LibraryItems(widget.store, _category);

  int get _count => _isQueue ? _songs.length : _libraryItems.length;

  int get _currentIndex {
    final current = widget.player.current;
    if (current == null) return 0;
    final index = _songs.indexWhere((s) => s.id == current.id);
    return index < 0 ? 0 : index;
  }

  int get _centreIndex {
    if (_count == 0) return 0;
    return _offset.round().clamp(0, _count - 1);
  }

  Song? get _centreSong => _songs.isEmpty ? null : _songs[_centreIndex];

  CoverFlowLibraryItem? get _centreItem =>
      _libraryItems.isEmpty ? null : _libraryItems[_centreIndex];

  String? get _centreCover =>
      _isQueue ? _centreSong?.cover : _centreItem?.cover;

  String get _positionKey =>
      _isQueue ? 'queue' : 'library:${_category.name}';

  void _rememberPosition() {
    if (_count == 0) return;
    Soda30Data.instance.rememberCoverFlow(
      category: _isQueue ? null : _category.index,
      key: _positionKey,
      position: _centreIndex,
    );
  }

  double _rememberedOffset() {
    final saved = Soda30Data.instance.coverFlowPositions[_positionKey] ?? 0;
    if (_count == 0) return 0;
    return saved.clamp(0, _count - 1).toDouble();
  }

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    // Library mode reopens where browsing left off: same
    // category, same centre cover.
    _category = _isQueue
        ? widget.initialCategory
        : CoverFlowLibraryCategory.values[Soda30Data
            .instance.coverFlowCategory
            .clamp(0, CoverFlowLibraryCategory.values.length - 1)];
    _offset = _isQueue ? _currentIndex.toDouble() : _rememberedOffset();
    _settle = AnimationController.unbounded(vsync: this, value: _offset)
      ..addListener(() {
        if (!_dragging) setState(() => _offset = _settle.value);
      });
    widget.player.addListener(_syncFromPlayer);
  }

  @override
  void dispose() {
    widget.player.removeListener(_syncFromPlayer);
    _settle.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// External track changes (next/previous, auto-advance, media
  /// keys) move the queue centre to match the playing song. The
  /// library mode is browsing, so playback never yanks it away.
  void _syncFromPlayer() {
    if (!mounted || !_isQueue || _dragging || _settlingToPlay) return;
    final target = _currentIndex.toDouble();
    if (target == _offset) return;
    if ((target - _offset).abs() > 8) {
      _settle.value = target;
      setState(() => _offset = target);
    } else {
      _animateTo(target);
    }
  }

  void _animateTo(double target) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _settle.animateTo(
      target,
      duration: reduceMotion
          ? const Duration(milliseconds: 160)
          : Duration(
              milliseconds: (320 + (target - _offset).abs() * 90)
                  .clamp(320, 700)
                  .round()),
      curve: Curves.easeOutCubic,
    );
  }

  /// Queue mode: land on a cover and make it the playing song,
  /// so the centre and the player can never disagree.
  void _settleTo(int target) {
    if (target < 0 || target >= _count) return;
    _animateTo(target.toDouble());
    Soda30Data.instance.rememberCoverFlow(
        category: _isQueue ? null : _category.index,
        key: _positionKey,
        position: target);
    _precacheNeighbours(target);
    if (_isQueue && target != _currentIndex) {
      _settlingToPlay = true;
      widget.player.playQueue(_songs, target).whenComplete(() {
        _settlingToPlay = false;
      });
    }
  }

  void _step(int delta) {
    if (_count == 0) return;
    _settleTo((_centreIndex + delta).clamp(0, _count - 1));
  }

  void _precacheNeighbours(int centre) {
    for (final index in CoverFlowMath.visibleRange(centre.toDouble(), _count)) {
      final url = _isQueue ? _songs[index].cover : _libraryItems[index].cover;
      if (url != null && url.startsWith('http')) {
        precacheImage(NetworkImage(url), context).catchError((_) {});
      }
    }
  }

  void _switchMode(CoverFlowMode mode) {
    if (mode == _mode) return;
    _rememberPosition();
    _settle.stop();
    setState(() {
      _mode = mode;
      _offset = _isQueue ? _currentIndex.toDouble() : _rememberedOffset();
      _settle.value = _offset;
    });
    _focus.requestFocus();
  }

  void _switchCategory(CoverFlowLibraryCategory category) {
    if (category == _category) return;
    _rememberPosition();
    _settle.stop();
    setState(() {
      _category = category;
      _offset = _rememberedOffset();
      _settle.value = _offset;
    });
    Soda30Data.instance.rememberCoverFlow(category: category.index);
    _focus.requestFocus();
  }

  void _openCentreItem() {
    final item = _centreItem;
    if (item == null) return;
    soda60OpenLibraryItem(context,
        store: widget.store, player: widget.player, item: item);
  }

  Future<void> _playCentreItem() async {
    final item = _centreItem;
    if (item == null) return;
    final songs = await soda60LibraryItemSongs(item);
    if (!mounted) return;
    if (songs.isEmpty) {
      toast(context, '暂时没有拿到「${item.title}」的歌曲');
      return;
    }
    await widget.player.playQueue(songs, 0, source: 'coverflow');
    if (mounted) _switchMode(CoverFlowMode.queue);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.player, widget.store]),
      builder: (context, _) {
        // Favourites can shrink under the flow (unfavourited in a
        // detail page); pull the centre back inside the list.
        if (!_dragging && _count > 0 && (_offset < 0 || _offset > _count - 1)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _dragging || _count == 0) return;
            final clamped = _offset.clamp(0.0, (_count - 1).toDouble());
            _settle.value = clamped;
            setState(() => _offset = clamped);
          });
        }
        final empty = _count == 0;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _step(1),
            const SingleActivator(LogicalKeyboardKey.space): () =>
                _isQueue ? widget.player.toggle() : _openCentreItem(),
            const SingleActivator(LogicalKeyboardKey.enter): () =>
                _isQueue ? widget.player.toggle() : _openCentreItem(),
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.pop(context),
          },
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            child: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  SodaDynamicBackdrop(cover: _centreCover, dark: true),
                  SafeArea(
                    child: empty ? _empty(context) : _content(context),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _empty(BuildContext context) {
    return Column(
      children: [
        _topBar(context),
        if (!_isQueue) _categoryBar(context),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.music_note,
                      size: 44, color: Colors.white70),
                  const SizedBox(height: 12),
                  Text(
                    _isQueue ? '队列里还没有歌曲' : _category.emptyTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _isQueue ? '播放任意歌曲后，队列的封面会出现在这里。' : _category.emptyMessage,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _topBar(BuildContext context) {
    Widget segment(CoverFlowMode mode, String label) {
      final selected = _mode == mode;
      return SodaPressable(
        radius: 999,
        semanticLabel: label,
        selected: selected,
        onTap: () => _switchMode(mode),
        child: AnimatedContainer(
          duration: SodaMotion.of(context, SodaMotion.fast),
          curve: SodaMotion.enter,
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected ? Colors.white : Colors.transparent,
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.black : Colors.white70,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: '关闭 Cover Flow',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(CupertinoIcons.chevron_down, color: Colors.white),
            style: IconButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.14),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Cover Flow',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 15)),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      segment(CoverFlowMode.queue, '队列'),
                      segment(CoverFlowMode.library, '音乐库'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _categoryBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      // One scrolling row: five categories never wrap into a
      // second row and squeeze the flow below.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
          for (final category in CoverFlowLibraryCategory.values)
            SodaPressable(
              radius: 999,
              semanticLabel: category.label,
              selected: _category == category,
              onTap: () => _switchCategory(category),
              child: AnimatedContainer(
                duration: SodaMotion.of(context, SodaMotion.fast),
                curve: SodaMotion.enter,
                constraints: const BoxConstraints(minHeight: 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: _category == category
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.14),
                ),
                child: Center(
                  child: Text(
                    category.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color:
                          _category == category ? Colors.black : Colors.white70,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: SodaLayout.sm),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    // The flow takes whatever height the fixed chrome leaves,
    // and the cover is sized from that measured space, so no
    // window height can overflow the column.
    return Column(
      children: [
        _topBar(context),
        if (!_isQueue) _categoryBar(context),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cover = max(
                72.0,
                min(
                  min(constraints.maxWidth * 0.58,
                      (constraints.maxHeight - 16) / 1.42),
                  320.0,
                ),
              );
              return Center(
                child: _flow(context, cover, constraints.maxWidth),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        if (_isQueue) _info(context, _centreSong!) else _libraryInfo(context),
        if (_isQueue) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: _progress(context),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 18),
            child: _controls(context),
          ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 22),
            child: _libraryActions(context),
          ),
      ],
    );
  }

  Widget _flow(BuildContext context, double cover, double width) {
    final indices = CoverFlowMath.visibleRange(_offset, _count)
      // Farthest first so the centre cover paints on top.
      ..sort((a, b) => (b - _offset).abs().compareTo((a - _offset).abs()));
    final spacing = cover * CoverFlowMath.spacingFactor;
    final centreLabel =
        _isQueue ? (_centreSong?.name ?? '') : (_centreItem?.title ?? '');
    return Semantics(
      label: 'Cover Flow，当前 $centreLabel',
      child: Listener(
        // Mouse wheel flips covers one at a time and snaps to
        // the centre (same settle as a drag release). Deltas
        // accumulate so trackpad trickles don't skip covers.
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent || _count == 0) return;
          // Vertical wheel, or a horizontal tilt wheel when
          // that is the axis the mouse reports.
          _wheelAccum += event.scrollDelta.dy != 0
              ? event.scrollDelta.dy
              : event.scrollDelta.dx;
          if (_wheelAccum >= 60) {
            _wheelAccum = 0;
            _step(1);
          } else if (_wheelAccum <= -60) {
            _wheelAccum = 0;
            _step(-1);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            _settle.stop();
            _dragging = true;
          },
          onHorizontalDragUpdate: (details) {
            final before = _centreIndex;
            setState(() {
              _offset = CoverFlowMath.rubberBanded(
                _offset - details.delta.dx / spacing,
                _count,
              );
            });
            if (_centreIndex != before) {
              HapticFeedback.selectionClick();
              _precacheNeighbours(_centreIndex);
            }
          },
          onHorizontalDragCancel: () {
            _dragging = false;
            _settleTo(_centreIndex);
          },
          onHorizontalDragEnd: (details) {
            _dragging = false;
            final velocity = -(details.primaryVelocity ?? 0) / spacing;
            _settleTo(CoverFlowMath.snapTarget(
              offset: _offset,
              velocityItemsPerSecond: velocity,
              count: _count,
            ));
          },
          onTapUp: (details) {
            final dx = (details.localPosition.dx - width / 2) / spacing;
            final tapped = (_offset + dx).round().clamp(0, _count - 1);
            if (tapped == _centreIndex && _offset == tapped.toDouble()) {
              // Centre tap: queue toggles playback, library opens
              // the item's detail page.
              if (_isQueue) {
                widget.player.toggle();
              } else {
                _openCentreItem();
              }
            } else {
              _settleTo(tapped);
            }
          },
          child: SizedBox(
            width: width,
            height: cover * 1.42,
            child: Stack(
              alignment: Alignment.topCenter,
              clipBehavior: Clip.none,
              children: [
                for (final index in indices) _coverItem(context, index, cover),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _coverItem(BuildContext context, int index, double cover) {
    final String title;
    final String subtitle;
    final String? coverUrl;
    if (_isQueue) {
      final song = _songs[index];
      title = song.name;
      subtitle = song.artist;
      coverUrl = song.cover;
    } else {
      final item = _libraryItems[index];
      title = item.title;
      subtitle = item.subtitle;
      coverUrl = item.cover;
    }
    final t = CoverFlowMath.transform(index - _offset);
    final isCentre = index == _centreIndex;
    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0012)
      ..rotateY(t.rotationRadians)
      ..scaleByDouble(t.scale, t.scale, 1, 1);
    return Transform.translate(
      offset: Offset(t.xFactor * cover, t.yFactor * cover),
      child: Opacity(
        opacity: t.opacity,
        child: Transform(
          alignment: Alignment.center,
          transform: matrix,
          child: ColorFiltered(
            colorFilter: ColorFilter.matrix([
              1 + t.brightness,
              0,
              0,
              0,
              0,
              0,
              1 + t.brightness,
              0,
              0,
              0,
              0,
              0,
              1 + t.brightness,
              0,
              0,
              0,
              0,
              0,
              1,
              0,
            ]),
            child: Semantics(
              label: '$title，$subtitle',
              selected: isCentre,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black
                              .withValues(alpha: isCentre ? 0.45 : 0.3),
                          blurRadius: isCentre ? 24 : 12,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Cover(url: coverUrl, size: cover, radius: 10),
                  ),
                  const SizedBox(height: 6),
                  _reflection(coverUrl, cover),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The reflection is the same artwork flipped under a fading
  /// mask inside the cover's own 3D transform, so side covers
  /// reflect in their own perspective instead of pasted flat.
  Widget _reflection(String? coverUrl, double cover) {
    return IgnorePointer(
      child: Opacity(
        opacity: 0.5,
        child: ShaderMask(
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x8C000000), Colors.transparent],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: SizedBox(
            width: cover,
            height: cover * 0.34,
            child: ClipRect(
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(1, -1, 1),
                child: Cover(url: coverUrl, size: cover, radius: 10),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _info(BuildContext context, Song song) {
    final player = widget.player;
    final detail = [
      if (song.album.isNotEmpty) song.album,
      player.activeQuality.label,
      player.playing ? '正在播放' : (player.buffering ? '加载中' : '已暂停'),
    ].join(' · ');
    return _infoText(
      context,
      key: song.id,
      title: song.name,
      subtitle: song.artist,
      detail: detail,
    );
  }

  Widget _libraryInfo(BuildContext context) {
    final item = _centreItem!;
    return _infoText(
      context,
      key: item.key,
      title: item.title,
      subtitle: item.subtitle,
      detail: '${item.badge} · ${_centreIndex + 1} / $_count',
    );
  }

  Widget _infoText(
    BuildContext context, {
    required String key,
    required String title,
    required String subtitle,
    required String detail,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        child: Column(
          key: ValueKey(key),
          children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 15)),
            const SizedBox(height: 3),
            Text(detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _libraryActions(BuildContext context) {
    Widget pill({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      required bool primary,
    }) {
      return SodaPressable(
        radius: 999,
        semanticLabel: label,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color:
                primary ? Colors.white : Colors.white.withValues(alpha: 0.16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 16, color: primary ? Colors.black : Colors.white),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: primary ? Colors.black : Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            pill(
              icon: CupertinoIcons.play_fill,
              label: '播放全部',
              primary: false,
              onTap: _playCentreItem,
            ),
            const SizedBox(width: SodaLayout.md),
            pill(
              icon: CupertinoIcons.square_stack_3d_up,
              label: '打开详情',
              primary: true,
              onTap: _openCentreItem,
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          '左右滑或按方向键翻封面，点中间封面打开详情',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _progress(BuildContext context) {
    final player = widget.player;
    final total = max(player.duration.inMilliseconds, 1).toDouble();
    final value = (_scrubValue ?? player.position.inMilliseconds.toDouble())
        .clamp(0.0, total);
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white24,
            thumbColor: Colors.white,
            overlayColor: Colors.white24,
          ),
          child: Slider(
            value: value,
            max: total,
            onChanged: (v) => setState(() => _scrubValue = v),
            onChangeEnd: (v) {
              player.seek(Duration(milliseconds: v.round()));
              setState(() => _scrubValue = null);
            },
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_fmt(Duration(milliseconds: value.round())),
                style: const TextStyle(color: Colors.white60, fontSize: 11)),
            Text(_fmt(player.duration),
                style: const TextStyle(color: Colors.white60, fontSize: 11)),
          ],
        ),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final player = widget.player;
    Widget button(IconData icon, String tooltip, VoidCallback onPressed,
        {bool active = false, double size = 20}) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon,
            size: size, color: active ? Colors.white : Colors.white70),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        button(
          CupertinoIcons.shuffle,
          '随机播放',
          () => setState(() => player.shuffle = !player.shuffle),
          active: player.shuffle,
        ),
        const SizedBox(width: 10),
        button(CupertinoIcons.backward_fill, '上一首', player.previous, size: 26),
        const SizedBox(width: 10),
        IconButton(
          tooltip: player.playing ? '暂停' : '播放',
          onPressed: player.toggle,
          icon: Icon(
            player.playing
                ? CupertinoIcons.pause_fill
                : CupertinoIcons.play_fill,
            size: 30,
            color: Colors.black,
          ),
          style: IconButton.styleFrom(
            backgroundColor: Colors.white,
            fixedSize: const Size(64, 64),
            shadowColor: Colors.black54,
            elevation: 8,
          ),
        ),
        const SizedBox(width: 10),
        button(CupertinoIcons.forward_fill, '下一首', () => player.next(),
            size: 26),
        const SizedBox(width: 10),
        button(
          player.repeat == RepeatMode.one
              ? CupertinoIcons.repeat_1
              : CupertinoIcons.repeat,
          '循环',
          () => setState(() {
            player.repeat = switch (player.repeat) {
              RepeatMode.all => RepeatMode.one,
              RepeatMode.one => RepeatMode.off,
              RepeatMode.off => RepeatMode.all,
            };
          }),
          active: player.repeat != RepeatMode.off,
        ),
        const SizedBox(width: 10),
        button(CupertinoIcons.list_bullet, '播放列表', () => _queue(context)),
      ],
    );
  }

  void _queue(BuildContext context) {
    final songs = _songs;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView.builder(
        itemCount: songs.length,
        itemBuilder: (context, i) => SongRow(
          key: ValueKey('cf-q$i-${songs[i].id}'),
          song: songs[i],
          index: i,
          playing: i == _currentIndex,
          equalizerPlaying: widget.player.playing,
          onTap: () {
            Navigator.pop(context);
            _settleTo(i);
          },
        ),
      ),
    );
  }
}
