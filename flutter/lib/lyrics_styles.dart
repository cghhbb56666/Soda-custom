part of 'main.dart';

// ------------------------- player styles & lyrics --------------------------
// Sizes, spacing, radii and opacities follow the iOS build's lyric
// presentation values: a 36pt base size scaled per style, row gaps of
// 25/34/40/18/22/14, follow anchors at 0.36/0.50/0.42/0.45 of the
// viewport, and inactive lines graded by distance instead of shrunk.

enum PlayerStyle { classic, fullscreen, poster, turntable, glass, vinyl }

extension PlayerStyleName on PlayerStyle {
  String get label => switch (this) {
        PlayerStyle.classic => '经典',
        PlayerStyle.fullscreen => '全屏卡拉OK',
        PlayerStyle.poster => '海报',
        PlayerStyle.turntable => '唱机',
        PlayerStyle.glass => '毛玻璃',
        PlayerStyle.vinyl => '黑胶',
      };

  String get detail => switch (this) {
        PlayerStyle.classic => '左对齐大字，当前行柔光底衬',
        PlayerStyle.fullscreen => '居中舞台大字，带进度条和下一句提示',
        PlayerStyle.poster => '衬线大字，非当前行缩进，当前行带时间标记',
        PlayerStyle.turntable => '衬线字，左侧金色时间轴节点',
        PlayerStyle.glass => '每行一张毛玻璃卡片，当前行最亮',
        PlayerStyle.vinyl => '衬线字，轨道编号、唱片环与分隔线',
      };

  /// Where the active line sits in the viewport, as a fraction of height.
  double get anchorY => switch (this) {
        PlayerStyle.fullscreen => 0.50,
        PlayerStyle.poster => 0.42,
        PlayerStyle.glass => 0.45,
        _ => 0.36,
      };

  /// Gap between lyric rows at the 36pt base size.
  double get rowSpacing => switch (this) {
        PlayerStyle.fullscreen => 34,
        PlayerStyle.poster => 40,
        PlayerStyle.turntable => 18,
        PlayerStyle.glass => 22,
        PlayerStyle.vinyl => 14,
        PlayerStyle.classic => 25,
      };

  bool get centered =>
      this == PlayerStyle.fullscreen || this == PlayerStyle.glass;

  double get fontScale => switch (this) {
        PlayerStyle.fullscreen => 1.15,
        PlayerStyle.poster => 1.08,
        PlayerStyle.turntable || PlayerStyle.vinyl => 0.72,
        PlayerStyle.glass => 0.9,
        PlayerStyle.classic => 1,
      };

  bool get serif =>
      this == PlayerStyle.poster ||
      this == PlayerStyle.turntable ||
      this == PlayerStyle.vinyl;
}

String _lyricTimeText(double seconds) {
  final s = max(seconds.floor(), 0);
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

// Row-layout accent colours from the iOS turntable / vinyl rows.
const _lyricGold = Color(0xFFD9A640); // rgb(0.85, 0.65, 0.25)
const _lyricAmber = Color(0xFFD98C26); // rgb(0.85, 0.55, 0.15)

/// Six lyric layouts sharing one scroll/follow/seek behaviour:
/// auto-follow pauses for 3 seconds after a manual scroll, tapping a line
/// seeks to it, long-pressing copies or shares that line.
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  final _scroll = ScrollController();
  List<GlobalKey> _keys = [];
  bool _follow = true;
  Timer? _resumeTimer;
  int _lastIndex = -2;
  PlayerStyle? _lastStyle;
  int _lastLineCount = -1;
  int? _pressedIndex;
  String? _songId;

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  double get _scale => widget.store.lyricScale.clamp(0.8, 1.6).toDouble();
  bool get _browsing => !_follow;

  /// A new song starts following from the top: manual-scroll
  /// browsing, its resume timer and the follow cursor never
  /// carry over from the previous song.
  void _resetForSong(String? songId) {
    if (_songId == songId) return;
    _songId = songId;
    _follow = true;
    _resumeTimer?.cancel();
    _lastIndex = -2;
    _lastLineCount = -1;
    _pressedIndex = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  /// 36pt on a phone, growing slowly with container width, then the
  /// in-app scale and the per-style scale, exactly as on iOS.
  double _fontSize(double width, PlayerStyle style) {
    final base = min(48.0, max(36.0, 36 + (width - 600) * 0.035));
    final primary = min(96.0, max(24.0, base * _scale));
    return primary * style.fontScale;
  }

  // ------------------------- follow / scrolling -------------------------

  void _maybeFollow(int index, PlayerStyle style, int lineCount) {
    final changed = index != _lastIndex ||
        style != _lastStyle ||
        lineCount != _lastLineCount;
    _lastIndex = index;
    _lastStyle = style;
    _lastLineCount = lineCount;
    if (!changed || !_follow || index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_follow) return;
      _scrollTo(index);
    });
  }

  void _scrollTo(int index) {
    if (!_scroll.hasClients || index < 0) return;
    final alignment = widget.store.style.anchorY;
    final ctx = index < _keys.length ? _keys[index].currentContext : null;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: alignment,
        duration: SodaMotion.of(context, SodaMotion.slow),
        curve: SodaMotion.enter,
      );
      return;
    }
    // Far jump (seek): the target line is not built yet, so jump near it
    // first, then settle precisely on the next frame.
    final count = widget.player.lyricLines.length;
    if (count <= 1) return;
    final maxExtent = _scroll.position.maxScrollExtent;
    _scroll.jumpTo((maxExtent * index / (count - 1)).clamp(0.0, maxExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || index >= _keys.length) return;
      final c = _keys[index].currentContext;
      if (c != null) {
        Scrollable.ensureVisible(
          c,
          alignment: alignment,
          duration: SodaMotion.of(context, SodaMotion.standard),
          curve: SodaMotion.enter,
        );
      }
    });
  }

  bool _onScrollNotification(ScrollNotification notification) {
    // ScrollDirection.idle is index 0; the type itself is not exported by
    // material and a part file cannot add the rendering import.
    if (notification is UserScrollNotification &&
        notification.direction.index != 0) {
      // Manual scroll: stop following until 3 seconds after it settles.
      if (_follow) setState(() => _follow = false);
      _resumeTimer?.cancel();
    } else if (notification is ScrollEndNotification && !_follow) {
      _resumeTimer?.cancel();
      _resumeTimer = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        setState(() => _follow = true);
        _scrollTo(widget.player.lyricIndex);
      });
    }
    return false;
  }

  // ----------------------------- line actions ----------------------------

  void _seekToLine(int i) {
    _resumeTimer?.cancel();
    if (!_follow) setState(() => _follow = true);
    final lines = widget.player.lyricLines;
    if (i < 0 || i >= lines.length) return;
    widget.player.seek(Duration(milliseconds: (lines[i].time * 1000).round()));
  }

  void _lineActions(BuildContext context, int i) {
    final player = widget.player;
    if (i < 0 || i >= player.lyricLines.length) return;
    final line = player.lyricLines[i];
    final song = player.current;
    final shareText = song == null
        ? line.text
        : '${line.text}\n——《${song.name}》${song.artist}';
    final wholeText = player.lyricLines
        .map((l) => l.text)
        .where((t) => t.isNotEmpty)
        .join('\n');
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading:
                  Icon(CupertinoIcons.doc_on_doc, color: context.sodaAccent),
              title: const Text('复制这句歌词'),
              subtitle: Text(
                line.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                await Clipboard.setData(ClipboardData(text: line.text));
                if (!context.mounted) return;
                toast(context, '已复制这句歌词');
              },
            ),
            ListTile(
              leading: Icon(
                CupertinoIcons.doc_on_doc_fill,
                color: context.sodaAccent,
              ),
              title: const Text('复制整段歌词'),
              onTap: () async {
                Navigator.pop(sheetContext);
                await Clipboard.setData(ClipboardData(text: wholeText));
                if (!context.mounted) return;
                toast(context, '已复制整段歌词');
              },
            ),
            ListTile(
              leading: Icon(CupertinoIcons.share, color: context.sodaAccent),
              title: const Text('分享这句歌词'),
              subtitle: Text(
                shareText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                Share.share(shareText);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _tappable(BuildContext context, int i, Widget child) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _seekToLine(i),
      onTapDown: (_) => setState(() => _pressedIndex = i),
      onTapUp: (_) => setState(() => _pressedIndex = null),
      onTapCancel: () => setState(() => _pressedIndex = null),
      onLongPress: () {
        HapticFeedback.selectionClick();
        _lineActions(context, i);
      },
      child: child,
    );
  }

  // ------------------------------ shared bits ----------------------------

  /// Active line fully opaque; sung lines sit at 0.30, upcoming lines
  /// fade from 0.58 by distance; while browsing everything is 0.72.
  double _opacity(int i, int current) {
    if (i == current) return 1;
    if (_browsing) return 0.72;
    final distance = i - current;
    if (distance < 0) return 0.30;
    return max(0.30, 0.58 - distance.abs() * 0.055);
  }

  double _blur(int i, int current) {
    final distance = (i - current).abs();
    if (i == current || _browsing || distance > 4) return 0;
    return min(2.4, distance * 0.6);
  }

  /// The sung line itself. Only real service word timing drives
  /// the per-word wipe; spread line timing is estimated and the
  /// line stays whole rather than pretending to be word-timed.
  Widget _mainText(
    BuildContext context,
    LyricLine line, {
    required bool isCurrent,
    required double fontSize,
    required PlayerStyle style,
  }) {
    final tint = Theme.of(context).colorScheme.onSurface;
    final align = style.centered ? TextAlign.center : TextAlign.left;
    final size = line.isBackground ? fontSize * 0.72 : fontSize;
    final base = TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w700,
      fontFamily: style.serif ? 'serif' : null,
      height: 1.22,
      color: style == PlayerStyle.classic && isCurrent
          ? context.sodaAccentLight
          : tint,
      shadows: isCurrent
          ? [Shadow(color: tint.withValues(alpha: 0.14), blurRadius: 12)]
          : null,
    );
    final words = line.words;
    if (isCurrent && line.hasWordTiming && words != null && words.isNotEmpty) {
      final now = widget.player.position.inMilliseconds / 1000;
      return Text.rich(
        TextSpan(children: [
          for (final word in words)
            TextSpan(
              text: word.text,
              style: base.copyWith(
                color: now >= word.start && now < word.end
                    ? context.sodaAccentLight
                    : (style == PlayerStyle.classic
                            ? context.sodaAccentLight
                            : tint)
                        .withValues(alpha: now >= word.end ? 1 : 0.35),
              ),
            ),
        ]),
        textAlign: align,
      );
    }
    return Text(
      line.text.isEmpty ? '♪' : line.text,
      textAlign: align,
      style: base,
    );
  }

  /// Main line plus romaji / translation annotations. Annotation size is
  /// title3 (20) times the in-app scale; romaji is 0.85 of that.
  Widget _content(
    BuildContext context,
    LyricLine line, {
    required bool isCurrent,
    required double fontSize,
    required PlayerStyle style,
  }) {
    final store = widget.store;
    final tint = Theme.of(context).colorScheme.onSurface;
    final align = style.centered ? TextAlign.center : TextAlign.left;
    final annotation = 20 * _scale;
    return Column(
      crossAxisAlignment:
          style.centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        _mainText(context, line,
            isCurrent: isCurrent, fontSize: fontSize, style: style),
        if (store.showRomaji && line.romaji.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              line.romaji,
              textAlign: align,
              style: TextStyle(
                fontSize: annotation * 0.85,
                fontWeight: FontWeight.w500,
                color: tint.withValues(alpha: isCurrent ? 0.62 : 0.22),
              ),
            ),
          ),
        if (store.showTranslation && line.translation.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 7, bottom: 4),
            child: Text(
              line.translation,
              textAlign: align,
              style: TextStyle(
                fontSize: annotation,
                fontWeight: FontWeight.w700,
                color: tint.withValues(alpha: isCurrent ? 0.76 : 0.25),
              ),
            ),
          ),
      ],
    );
  }

  double _lineProgress(int i) {
    final lines = widget.player.lyricLines;
    final start = lines[i].time;
    final end = lines[i].end > start ? lines[i].end : start;
    if (end <= start) return 0;
    final t = widget.player.position.inMilliseconds / 1000;
    return ((t - start) / (end - start)).clamp(0.0, 1.0).toDouble();
  }

  /// Prelude (first line at 5s+) / interlude (3s+ sung gap) before a line.
  (double, double)? _interludeBefore(int i) {
    final lines = widget.player.lyricLines;
    if (i == 0) {
      return lines[0].time >= 5 ? (0, lines[0].time) : null;
    }
    final prevEnd = lines[i - 1].end;
    return lines[i].time - prevEnd >= 3 ? (prevEnd, lines[i].time) : null;
  }

  Widget _interludeRow(BuildContext context, double start, double end) {
    final tint = Theme.of(context).colorScheme.onSurface;
    final now = widget.player.position.inMilliseconds / 1000;
    final isCurrent = now >= start && now < end;
    final duration = end - start;
    final progress =
        isCurrent ? ((now - start) / duration).clamp(0.0, 1.0) : 0.0;
    return Row(
      children: [
        Row(
          children: [
            for (var dot = 0; dot < 3; dot++) ...[
              if (dot > 0) const SizedBox(width: 3),
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tint.withValues(
                    alpha: progress > dot / 3 ? (isCurrent ? 0.9 : 0.5) : 0.3,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(width: 8),
        Text(
          start == 0 ? '前奏' : '间奏',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: tint.withValues(alpha: isCurrent ? 0.65 : 0.35),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          isCurrent ? '${(end - now).ceil()}s' : '${duration.floor()}s',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: tint.withValues(alpha: isCurrent ? 0.65 : 0.35),
          ),
        ),
      ],
    );
  }

  // ------------------------------ six layouts ----------------------------

  /// 经典: left-aligned large type; the current line rests on a soft
  /// accent wash (no side bar), inactive lines stay bare.
  Widget _classicLine(
    BuildContext context,
    LyricLine line, {
    required bool isCurrent,
    required double fontSize,
  }) {
    return AnimatedContainer(
      duration: SodaMotion.of(context, SodaMotion.standard),
      curve: SodaMotion.enter,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: isCurrent
            ? LinearGradient(
                colors: [
                  context.sodaAccent.withValues(alpha: 0.13),
                  context.sodaAccent.withValues(alpha: 0.04),
                ],
              )
            : null,
      ),
      child: _content(
        context,
        line,
        isCurrent: isCurrent,
        fontSize: fontSize,
        style: PlayerStyle.classic,
      ),
    );
  }

  /// 全屏卡拉OK: centred stage, 正在演唱 / 下一句 cue, 160x4 progress.
  Widget _karaokeLine(
    BuildContext context,
    int i,
    LyricLine line, {
    required bool isCurrent,
    required bool isNext,
    required double fontSize,
  }) {
    final tint = Theme.of(context).colorScheme.onSurface;
    return Column(
      children: [
        if (isCurrent)
          Text(
            '正在演唱',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
              color: context.sodaAccentLight.withValues(alpha: 0.8),
            ),
          )
        else if (isNext)
          Text(
            '下一句',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 2,
              color: tint.withValues(alpha: 0.45),
            ),
          ),
        if (isCurrent || isNext) const SizedBox(height: 10),
        _content(
          context,
          line,
          isCurrent: isCurrent,
          fontSize: fontSize,
          style: PlayerStyle.fullscreen,
        ),
        if (isCurrent) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: 160,
            height: 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: _lineProgress(i),
                minHeight: 4,
                backgroundColor: tint.withValues(alpha: 0.18),
                valueColor: AlwaysStoppedAnimation(context.sodaAccentLight),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 海报: serif, inactive lines indented 36, active line time mark above.
  Widget _posterLine(
    BuildContext context,
    LyricLine line, {
    required bool isCurrent,
    required double fontSize,
  }) {
    final tint = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: EdgeInsets.only(left: isCurrent ? 0 : 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isCurrent) ...[
            Text(
              _lyricTimeText(line.time),
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 1,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: tint.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 6),
          ],
          _content(
            context,
            line,
            isCurrent: isCurrent,
            fontSize: fontSize,
            style: PlayerStyle.poster,
          ),
        ],
      ),
    );
  }

  /// 唱机: gold timeline node (10 active in an 18 ring, 6 idle), 1pt rail.
  Widget _turntableLine(
    BuildContext context,
    LyricLine line, {
    required bool isCurrent,
    required double fontSize,
  }) {
    final tint = Theme.of(context).colorScheme.onSurface;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 18,
            child: Column(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (isCurrent)
                        Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _lyricGold.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                      Container(
                        width: isCurrent ? 10 : 6,
                        height: isCurrent ? 10 : 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isCurrent
                              ? _lyricGold
                              : tint.withValues(alpha: 0.3),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Container(
                    width: 1,
                    constraints: const BoxConstraints(minHeight: 24),
                    color: tint.withValues(alpha: 0.2),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _content(
              context,
              line,
              isCurrent: isCurrent,
              fontSize: fontSize,
              style: PlayerStyle.turntable,
            ),
          ),
        ],
      ),
    );
  }

  /// 毛玻璃: every line on a layered glass card, radius 22. The page
  /// wash behind is already blurred, so lines use a gradient fill rather
  /// than a backdrop filter each — same look, far cheaper to scroll.
  Widget _glassLine(
    BuildContext context,
    LyricLine line, {
    required bool isCurrent,
    required double fontSize,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedContainer(
      duration: SodaMotion.of(context, SodaMotion.standard),
      curve: SodaMotion.enter,
      width: double.infinity,
      padding: EdgeInsets.all(isCurrent ? 20 : 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [
                  Colors.white.withValues(alpha: isCurrent ? 0.16 : 0.07),
                  Colors.white.withValues(alpha: isCurrent ? 0.07 : 0.03),
                ]
              : [
                  Colors.white.withValues(alpha: isCurrent ? 0.72 : 0.42),
                  Colors.white.withValues(alpha: isCurrent ? 0.42 : 0.22),
                ],
        ),
        border: Border.all(
          color: isCurrent
              ? context.sodaAccent.withValues(alpha: 0.20)
              : Colors.white.withValues(alpha: dark ? 0.10 : 0.45),
          width: 0.5,
        ),
        boxShadow: isCurrent
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.30 : 0.10),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: _content(
        context,
        line,
        isCurrent: isCurrent,
        fontSize: fontSize,
        style: PlayerStyle.glass,
      ),
    );
  }

  /// 黑胶: amber groove ring, TRACK number, time, hairline divider.
  Widget _vinylLine(
    BuildContext context,
    int i,
    LyricLine line, {
    required bool isCurrent,
    required double fontSize,
  }) {
    final tint = Theme.of(context).colorScheme.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _lyricAmber.withValues(
                          alpha: isCurrent ? 0.9 : 0.35,
                        ),
                      ),
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _lyricAmber.withValues(alpha: 0.35),
                        width: 0.5,
                      ),
                    ),
                  ),
                  Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _lyricAmber.withValues(
                        alpha: isCurrent ? 1 : 0.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'TRACK ${(i + 1).toString().padLeft(2, '0')}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: _lyricAmber.withValues(alpha: isCurrent ? 1 : 0.5),
              ),
            ),
            const Spacer(),
            Text(
              _lyricTimeText(line.time),
              style: TextStyle(
                fontSize: 11,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: tint.withValues(alpha: 0.45),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _content(
          context,
          line,
          isCurrent: isCurrent,
          fontSize: fontSize,
          style: PlayerStyle.vinyl,
        ),
        const SizedBox(height: 8),
        Container(height: 0.5, color: tint.withValues(alpha: 0.12)),
      ],
    );
  }

  Widget _line(
    BuildContext context,
    int i,
    int current,
    double fontSize,
    double gap,
  ) {
    final style = widget.store.style;
    final line = widget.player.lyricLines[i];
    final isCurrent = i == current;
    final layout = switch (style) {
      PlayerStyle.classic => _classicLine(
          context,
          line,
          isCurrent: isCurrent,
          fontSize: fontSize,
        ),
      PlayerStyle.fullscreen => _karaokeLine(
          context,
          i,
          line,
          isCurrent: isCurrent,
          isNext: i == current + 1,
          fontSize: fontSize,
        ),
      PlayerStyle.poster => _posterLine(
          context,
          line,
          isCurrent: isCurrent,
          fontSize: fontSize,
        ),
      PlayerStyle.turntable => _turntableLine(
          context,
          line,
          isCurrent: isCurrent,
          fontSize: fontSize,
        ),
      PlayerStyle.glass => _glassLine(
          context,
          line,
          isCurrent: isCurrent,
          fontSize: fontSize,
        ),
      PlayerStyle.vinyl => _vinylLine(
          context,
          i,
          line,
          isCurrent: isCurrent,
          fontSize: fontSize,
        ),
    };
    final blur = SodaMotion.reduced(context) ? 0.0 : _blur(i, current);
    Widget row = AnimatedOpacity(
      duration: SodaMotion.of(context, SodaMotion.standard),
      curve: SodaMotion.enter,
      opacity: _opacity(i, current),
      child: AnimatedScale(
        duration: SodaMotion.of(context, SodaMotion.fast),
        curve: SodaMotion.enter,
        scale: _pressedIndex == i ? 0.96 : (isCurrent || _browsing ? 1 : 0.98),
        alignment: style.centered ? Alignment.center : Alignment.centerLeft,
        child: layout,
      ),
    );
    if (blur > 0) {
      row = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: row,
      );
    }
    final interlude = _interludeBefore(i);
    return Padding(
      padding: EdgeInsets.only(bottom: gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (interlude != null) ...[
            _interludeRow(context, interlude.$1, interlude.$2),
            SizedBox(height: gap),
          ],
          KeyedSubtree(key: _keys[i], child: _tappable(context, i, row)),
        ],
      ),
    );
  }

  Widget _empty(
    BuildContext context,
    Song? song, {
    required bool instrumental,
    bool loading = false,
  }) {
    final tint = Theme.of(context).colorScheme.onSurface;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tint.withValues(alpha: 0.06),
                border: Border.all(
                  color: tint.withValues(alpha: 0.08),
                  width: 0.5,
                ),
              ),
              child: Icon(
                CupertinoIcons.music_note_list,
                size: 24,
                color: tint.withValues(alpha: 0.8),
              ),
            ),
            const SizedBox(height: 12),
            if (loading && song != null) ...[
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(height: 10),
            ],
            Text(
              song == null
                  ? '还没有播放歌曲'
                  : loading
                      ? '歌词加载中…'
                      : (instrumental ? '纯音乐，请欣赏' : '暂无歌词'),
              style: TextStyle(
                fontSize: 15,
                color: tint.withValues(alpha: instrumental ? 0.55 : 0.45),
              ),
            ),
            if (song != null) ...[
              const SizedBox(height: 6),
              Text(
                '${song.name} · ${song.artist}',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: tint.withValues(alpha: 0.4),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.store, widget.player]),
      builder: (context, _) {
        final store = widget.store;
        final player = widget.player;
        _resetForSong(player.current?.id);
        final lines = player.lyricLines;
        if (lines.isEmpty) {
          return _empty(context, player.current,
              instrumental: player.lyricsInstrumental,
              loading: player.lyricsLoading);
        }
        if (_keys.length != lines.length) {
          _keys = List.generate(lines.length, (_) => GlobalKey());
        }
        final current = player.lyricIndex;
        _maybeFollow(current, store.style, lines.length);
        return LayoutBuilder(
          builder: (context, constraints) {
            final style = store.style;
            final fontSize = _fontSize(constraints.maxWidth, style);
            final gap = style.rowSpacing * fontSize / 36;
            // Top/bottom fade mask, like the iOS viewport mask.
            return Stack(
              children: [
                ShaderMask(
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black,
                  Colors.black,
                  Colors.transparent,
                ],
                stops: [0, 0.10, 0.90, 1],
              ).createShader(rect),
              blendMode: BlendMode.dstIn,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                child: ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.only(
                    top: constraints.maxHeight * style.anchorY,
                    bottom: constraints.maxHeight * (1 - style.anchorY),
                  ),
                  itemCount: lines.length,
                  itemBuilder: (context, i) =>
                      _line(context, i, current, fontSize, gap),
                ),
              ),
                ),
                if (_browsing)
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        _resumeTimer?.cancel();
                        setState(() => _follow = true);
                        _scrollTo(widget.player.lyricIndex);
                      },
                      icon: const Icon(CupertinoIcons.location_fill,
                          size: 14),
                      label: const Text('回到当前歌词'),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

// ------------------------------ lyric poster -------------------------------
// Card follows the iOS poster: 300x400 (3:4), radius 18, teal gradient
// under the blurred cover, 120 cover at radius 14, 24pt bold centred
// line, song / artist / Soda stacked at the foot. A line list below the
// card picks which line goes on the poster.

class LyricPosterPage extends StatefulWidget {
  const LyricPosterPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<LyricPosterPage> createState() => _LyricPosterPageState();
}

class _LyricPosterPageState extends State<LyricPosterPage> {
  String? _selected;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  List<String> get _lines {
    final seen = <String>{};
    return [
      for (final line in player.lyricLines)
        if (line.text.trim().isNotEmpty && seen.add(line.text.trim()))
          line.text.trim(),
    ];
  }

  String get _currentText {
    final lines = player.lyricLines;
    if (lines.isEmpty) return '';
    final i = player.lyricIndex;
    return lines[i >= 0 && i < lines.length ? i : 0].text.trim();
  }

  String _translationFor(String text) {
    for (final line in player.lyricLines) {
      if (line.text.trim() == text) return line.translation.trim();
    }
    return '';
  }

  String _posterText(Song song, String line) =>
      '「$line」\n——《${song.name}》· ${song.artist}\nSoda';

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final song = player.current;
        final lines = _lines;
        final selected = _selected ??
            (_currentText.isNotEmpty
                ? _currentText
                : (lines.isEmpty ? '' : lines.first));
        return Scaffold(
          body: SodaBackground(
            child: SafeArea(
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: '关闭歌词海报',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(CupertinoIcons.chevron_down),
                      ),
                      const Text(
                        '歌词海报',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (song != null)
                        IconButton(
                          tooltip: store.isLiked(song) ? '取消喜欢' : '我喜欢',
                          onPressed: () => store.toggleLiked(song),
                          icon: Icon(
                            store.isLiked(song)
                                ? CupertinoIcons.heart_fill
                                : CupertinoIcons.heart,
                            color:
                                store.isLiked(song) ? context.sodaAccent : null,
                          ),
                        ),
                    ],
                  ),
                  Expanded(
                    child: song == null
                        ? const Center(child: Text('还没有播放歌曲'))
                        : Column(
                            children: [
                              const SizedBox(height: 12),
                              Flexible(
                                child: LayoutBuilder(
                                  builder: (context, constraints) => _poster(
                                    context,
                                    song,
                                    selected,
                                    maxHeight: constraints.maxHeight,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Expanded(
                                child: lines.isEmpty
                                    ? Text(
                                        player.lyricsLoading
                                            ? '歌词加载中…'
                                            : '这首歌还没有歌词',
                                        style: TextStyle(
                                          fontSize: 15,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      )
                                    : ListView.builder(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20,
                                        ),
                                        itemCount: lines.length,
                                        itemBuilder: (context, i) {
                                          final line = lines[i];
                                          return ListTile(
                                            contentPadding: EdgeInsets.zero,
                                            title: Text(
                                              line,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 17,
                                              ),
                                            ),
                                            trailing: line == selected
                                                ? Icon(
                                                    CupertinoIcons.checkmark,
                                                    color: context.sodaAccent,
                                                  )
                                                : null,
                                            onTap: () => setState(
                                              () => _selected = line,
                                            ),
                                          );
                                        },
                                      ),
                              ),
                            ],
                          ),
                  ),
                  if (song != null) _actions(context, song, selected),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _poster(
    BuildContext context,
    Song song,
    String selected, {
    required double maxHeight,
  }) {
    final width = min(
      300.0,
      min(
        max(160.0, MediaQuery.sizeOf(context).width - 48),
        maxHeight * 3 / 4,
      ),
    );
    final height = width * 4 / 3;
    final unit = width / 300;
    final cover = song.cover;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF0D596B), Color(0xFF051A29)],
                ),
              ),
            ),
            if (cover != null && cover.isNotEmpty)
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                child: Image.network(
                  sodaCoverUrl(cover)!,
                  fit: BoxFit.cover,
                  cacheWidth: 1080,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            Container(color: Colors.black.withValues(alpha: 0.45)),
            Padding(
              padding: EdgeInsets.symmetric(vertical: 28 * unit),
              child: Column(
                children: [
                  Cover(url: song.cover, size: 120 * unit, radius: 14),
                  SizedBox(height: 18 * unit),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24 * unit),
                    child: Text(
                      selected.isEmpty ? '选一句歌词' : selected,
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 24 * unit,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (store.showTranslation &&
                      _translationFor(selected).isNotEmpty)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        24 * unit,
                        10 * unit,
                        24 * unit,
                        0,
                      ),
                      child: Text(
                        _translationFor(selected),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14 * unit,
                          color: Colors.white.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                  const Spacer(),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20 * unit),
                    child: Column(
                      children: [
                        Text(
                          song.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17 * unit,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15 * unit,
                            color: Colors.white.withValues(alpha: 0.7),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Soda',
                            style: TextStyle(
                              fontSize: 12 * unit,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context, Song song, String lineText) {
    final text = _posterText(song, lineText);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (!context.mounted) return;
                toast(context, '海报文案已复制');
              },
              icon: const Icon(CupertinoIcons.doc_on_doc, size: 18),
              label: const Text(
                '复制海报文案',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: const StadiumBorder(),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.icon(
              onPressed: () => Share.share(text),
              icon: const Icon(CupertinoIcons.share, size: 18),
              label: const Text(
                '分享海报',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: context.sodaAccent,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(50),
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------- comments ---------------------------------
// Follows the iOS comments page: eyebrow + large song title header, then
// one card per comment (padding 12, radius 18, primary at 3.5%), 36pt
// round avatar, 15 semibold nickname, thumbs-up count at caption size,
// 17 body, caption time underneath.

class CommentsPage extends StatefulWidget {
  const CommentsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<CommentsPage> createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  Future<List<SongComment>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final song = widget.player.current;
    _future = song == null
        ? Future.value(const <SongComment>[])
        : ApiExtra.comments(song);
  }

  void _retry() => setState(_load);

  @override
  Widget build(BuildContext context) {
    final song = widget.player.current;
    return Scaffold(
      body: SodaBackground(
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: '关闭评论',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(CupertinoIcons.chevron_down),
                  ),
                  const Text(
                    '评论',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '重新加载评论',
                    onPressed: _retry,
                    icon: const Icon(CupertinoIcons.refresh),
                  ),
                ],
              ),
              Expanded(
                child: FutureBuilder<List<SongComment>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return _loading(context);
                    }
                    if (snapshot.hasError) {
                      return _message(
                        context,
                        icon: CupertinoIcons.wifi_slash,
                        title: '评论加载失败',
                        subtitle: '网络不通，或这条线路暂时拿不到评论',
                        actionLabel: '重试',
                      );
                    }
                    final comments = snapshot.data ?? const <SongComment>[];
                    if (song == null) {
                      return _message(
                        context,
                        icon: CupertinoIcons.music_note,
                        title: '还没有播放歌曲',
                        subtitle: '播放一首歌，这里会显示它的评论',
                      );
                    }
                    if (comments.isEmpty) {
                      return _message(
                        context,
                        icon: CupertinoIcons.chat_bubble_2,
                        title: '暂无评论',
                        subtitle: '这首歌还没有评论。',
                        actionLabel: '刷新',
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 90),
                      itemCount: comments.length + 1,
                      separatorBuilder: (context, i) =>
                          SizedBox(height: i == 0 ? 16 : 10),
                      itemBuilder: (context, i) => i == 0
                          ? _header(context, song)
                          : _commentTile(context, comments[i - 1]),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Song song) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'SODA · COMMENTS',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.6,
            color: context.sodaAccent,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          song.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          song.artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _loading(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: context.sodaAccent),
          const SizedBox(height: 12),
          Text(
            '加载评论',
            style: TextStyle(
              fontSize: 15,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _message(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    String? actionLabel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: context.sodaAccent),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _retry,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(88, 44),
                  shape: const StadiumBorder(),
                ),
                child: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _commentTile(BuildContext context, SongComment comment) {
    final scheme = Theme.of(context).colorScheme;
    final avatar = comment.avatar ?? '';
    final initial = comment.user.trim().isEmpty
        ? '?'
        : comment.user.trim().characters.first;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: context.sodaAccent.withValues(alpha: 0.15),
            backgroundImage: avatar.isEmpty ? null : NetworkImage(sodaCoverUrl(avatar)!),
            onBackgroundImageError: avatar.isEmpty ? null : (_, __) {},
            child: avatar.isEmpty
                ? Text(
                    initial,
                    style: TextStyle(
                      color: context.sodaAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        comment.user,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      CupertinoIcons.hand_thumbsup,
                      size: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${comment.likedCount}',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  comment.content,
                  style: const TextStyle(fontSize: 17, height: 1.35),
                ),
                if (comment.timeText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    comment.timeText,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
